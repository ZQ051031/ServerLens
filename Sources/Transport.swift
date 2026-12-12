import Foundation
import Darwin

struct Connection: Codable, Equatable {
    let host, user, keyName: String
    let port: Int

    var isValid: Bool {
        let reg = { (value: String, pattern: String) in
            value.range(of: pattern, options: .regularExpression) == value.startIndex..<value.endIndex
        }
        var address = in6_addr()
        let ipv6 = host.withCString { inet_pton(AF_INET6, $0, &address) == 1 }
        let domain = host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy {
                !$0.isEmpty && reg(String($0), "^[a-zA-Z0-9][a-zA-Z0-9-]{0,62}$") && !$0.hasSuffix("-")
            }
        return (1...65535).contains(port) && !host.isEmpty && host.utf8.count <= 253
            && !host.contains("\0") && (domain || ipv6)
            && !user.isEmpty && reg(user, "^[a-zA-Z_][a-zA-Z0-9_.-]{0,63}$")
            && !keyName.isEmpty && !keyName.hasSuffix(".pub") && reg(keyName, "^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,127}$")
    }

    var key: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
            .appendingPathComponent(keyName)
    }

    func arguments(history: Bool) -> [String] {
        // 连接信息限本机配置，远端只允许两个固定的采集入口。绝不拼接用户输入作为命令。
        ["-F", "/dev/null", "-T", "-i", key.path, "-p", String(port), "-l", user,
         "-o", "BatchMode=yes", "-o", "IdentitiesOnly=yes", "-o", "NumberOfPasswordPrompts=0",
         "-o", "StrictHostKeyChecking=yes", "-o", "UpdateHostKeys=no",
         "-o", "ForwardAgent=no", "-o", "ClearAllForwardings=yes", "-o", "PermitLocalCommand=no",
         "-o", "ForwardX11=no", "-o", "ControlMaster=no", "-o", "ConnectionAttempts=1",
         "-o", "ConnectTimeout=8", "-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=1",
         "-o", "LogLevel=ERROR", "--", host,
         history ? "/usr/bin/python3 -I -B - history" : "/usr/bin/python3 -I -B -"]
    }
}

enum MonitorError: Error, Equatable {
    case configuration, key, hostKey, denied, timeout, cannotConnect, badData, collector, local

    var title: String {
        switch self {
        case .configuration: return "连接配置不可用"
        case .key: return "找不到 SSH 密钥"
        case .hostKey: return "服务器身份未通过验证"
        case .denied: return "SSH 登录未通过"
        case .timeout: return "本次连接超时"
        case .cannotConnect: return "暂时连不上服务器"
        case .badData: return "状态数据不完整"
        case .collector: return "服务器未完成采集"
        case .local: return "无法启动本机 SSH"
        }
    }
    var action: String {
        switch self {
        case .configuration: return "请检查连接信息和本机配置文件的权限。"
        case .key: return "请检查 ~/.ssh 下的密钥文件名和读取权限。"
        case .hostKey: return "已停止连接。请先在终端使用相同地址和端口连接，并通过可信渠道核对 SSH 主机指纹。"
        case .denied: return "请检查密钥授权和文件权限，应用不会询问密码。"
        case .timeout, .cannotConnect: return "请检查 Mac 网络或稍后重试。连接失败无法证明服务器已关机。"
        case .badData: return "未采用本次结果，请稍后重试。"
        case .collector: return "请确认远端为 Linux，有 /usr/bin/python3（3.9 或更新版本）和读取权限。"
        case .local: return "请检查 macOS 的 /usr/bin/ssh 是否可用。"
        }
    }
    static func classify(_ data: Data, status: Int32) -> MonitorError {
        let message = String(decoding: data.prefix(8192), as: UTF8.self).lowercased()
        if message.contains("host key") || message.contains("identification has changed") { return .hostKey }
        if message.contains("permission denied") || message.contains("bad permissions") || message.contains("load key") { return .denied }
        if message.contains("timed out") || message.contains("timeout") || message.contains("not responding") { return .timeout }
        if status == 255 { return .cannotConnect }
        return .collector
    }
    var retryable: Bool { self == .cannotConnect || self == .timeout || self == .collector || self == .badData }
}

enum Transport {
    static func payload(_ profile: ServerProfile) throws -> Data {
        guard profile.valid else { throw MonitorError.configuration }
        var data = Data("WATCHED = ".utf8)
        data.append(try JSONEncoder().encode(profile.services))
        data.append(0x0a)
        data.append(EmbeddedCollector.program)
        return data
    }

    // 只在工作线程执行。SSH 负责签名，应用从不读取私钥内容。
    static func fetch(_ profile: ServerProfile, history: Bool) throws -> Snapshot {
        guard profile.valid else { throw MonitorError.configuration }
        let connection = profile.connection
        let program = try payload(profile)
        guard let meta = try? FileManager.default.attributesOfItem(atPath: connection.key.path),
              (meta[.type] as? FileAttributeType) == .typeRegular,
              FileManager.default.isReadableFile(atPath: connection.key.path) else { throw MonitorError.key }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        task.arguments = connection.arguments(history: history)
        task.environment = ["PATH":"/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL":"C",
                            "HOME":FileManager.default.homeDirectoryForCurrentUser.path,
                            "SSH_ASKPASS_REQUIRE":"never"]
        if let socket = ProcessInfo.processInfo.environment["SSH_AUTH_SOCK"] {
            task.environment?["SSH_AUTH_SOCK"] = socket
        }
        let input = Pipe(), output = Pipe()
        task.standardInput = input
        task.standardOutput = output
        task.standardError = output
        let writer = input.fileHandleForWriting, reader = output.fileHandleForReading
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        defer { try? reader.close() }
        do { try task.run() } catch { try? writer.close(); throw MonitorError.local }
        let timeout = DispatchWorkItem {
            if task.isRunning { task.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 22, execute: timeout)
        defer { timeout.cancel() }
        // 异步写入，避免 SSH 先产生较长的诊断输出时堵住管道。
        DispatchQueue.global(qos: .utility).async {
            try? writer.write(contentsOf: program)
            try? writer.close()
        }
        var raw = Data()
        do {
            while let piece = try reader.read(upToCount: 16384), !piece.isEmpty {
                guard raw.count + piece.count <= 262144 else {
                    if task.isRunning { task.terminate() }
                    throw MonitorError.badData
                }
                raw.append(piece)
            }
        } catch {
            if task.isRunning { task.terminate() }
            throw MonitorError.badData
        }
        task.waitUntilExit()
        if task.terminationReason == .uncaughtSignal { throw MonitorError.timeout }
        guard task.terminationStatus == 0 else {
            throw MonitorError.classify(raw, status: task.terminationStatus)
        }
        do { return try Snapshot.parse(raw) } catch { throw MonitorError.badData }
    }
}
