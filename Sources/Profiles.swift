import Foundation
import Darwin

struct ServerProfile: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var connection: Connection
    var services: [String]
    var enabled: Bool

    init(id: UUID = UUID(), name: String, connection: Connection, services: [String] = [], enabled: Bool = true) {
        self.id = id
        self.name = name
        self.connection = connection
        self.services = services
        self.enabled = enabled
    }

    static func cleanServices(_ raw: String) -> [String] {
        var seen = Set<String>()
        return raw.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "，" })
            .map(String.init).filter { seen.insert($0).inserted }
    }

    static func validName(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in:.whitespacesAndNewlines)
        return !trimmed.isEmpty && value == trimmed && value.count <= 40 && value.utf8.count <= 160
            && !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }

    static func validServices(_ list: [String]) -> Bool {
        list.count <= 24 && Set(list).count == list.count && list.allSatisfy {
            $0.range(of:"^[a-zA-Z0-9_][a-zA-Z0-9_.@-]{0,79}$",options:.regularExpression) == $0.startIndex..<$0.endIndex
        }
    }

    var valid: Bool { Self.validName(name) && connection.isValid && Self.validServices(services) }
}

enum ProfileError: LocalizedError {
    case corrupted, invalid, duplicate, outdated, unsafe, write
    var errorDescription: String? {
        switch self {
        case .corrupted: return "配置无法读取。已保留原文件，请检查内容后重新打开应用。"
        case .invalid: return "请检查名称、地址、端口、用户名、密钥文件名和服务名。"
        case .duplicate: return "名称或连接已存在。可以直接编辑已有的服务器。"
        case .outdated: return "配置已在别处修改，本次未覆盖。请重新打开应用再试。"
        case .unsafe: return "请检查配置目录和文件的所有者、权限，且不要使用符号链接。"
        case .write: return "无法保存连接，请检查本机空间和配置目录权限。"
        }
    }
}

// 仅保存连接参数。单独目录、严格权限、临时文件原子替换，坏数据不会触发覆盖。
struct ProfileStore {
    struct Document: Codable {
        let version: Int
        let servers: [ServerProfile]
    }
    static let standard = ProfileStore(directory:FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/ServerLens Community",isDirectory:true))
    let directory: URL
    var path: URL { directory.appendingPathComponent("servers.json") }
    var exists: Bool { (try? FileManager.default.attributesOfItem(atPath:path.path)) != nil }

    private func verify(_ url: URL, type: FileAttributeType) throws {
        guard let meta = try? FileManager.default.attributesOfItem(atPath:url.path),
              meta[.type] as? FileAttributeType == type,
              (meta[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              let mode = (meta[.posixPermissions] as? NSNumber)?.intValue,
              mode & 0o077 == 0 else { throw ProfileError.unsafe }
        if type == .typeRegular && ((meta[.size] as? NSNumber)?.intValue ?? Int.max) > 524_288 {
            throw ProfileError.corrupted
        }
    }

    static func validate(_ profiles: [ServerProfile]) throws {
        guard profiles.count <= 128, profiles.allSatisfy(\.valid) else { throw ProfileError.invalid }
        var ids = Set<UUID>(), names = Set<String>(), targets = Set<String>()
        for profile in profiles {
            let c = profile.connection
            guard ids.insert(profile.id).inserted, names.insert(profile.name.lowercased()).inserted,
                  targets.insert("\(c.user)@[\(c.host.lowercased())]:\(c.port)").inserted
            else { throw ProfileError.duplicate }
        }
    }

    func load() throws -> [ServerProfile] {
        if (try? FileManager.default.attributesOfItem(atPath:directory.path)) != nil {
            try verify(directory,type:.typeDirectory)
        }
        guard exists else { return [] }
        try verify(path,type:.typeRegular)
        guard let bytes = try? Data(contentsOf:path), bytes.count <= 524_288,
              let doc = try? JSONDecoder().decode(Document.self,from:bytes), doc.version == 1
        else { throw ProfileError.corrupted }
        try Self.validate(doc.servers)
        return doc.servers
    }

    func save(_ servers: [ServerProfile], replacing original: [ServerProfile]) throws {
        try Self.validate(servers)
        let fm = FileManager.default
        if !fm.fileExists(atPath:directory.path) {
            try fm.createDirectory(at:directory, withIntermediateDirectories:true,
                                   attributes:[.posixPermissions:0o700])
        }
        try verify(directory,type:.typeDirectory)
        let dirFD = open(directory.path,O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dirFD >= 0 else { throw ProfileError.unsafe }
        defer { close(dirFD) }
        guard flock(dirFD,LOCK_EX | LOCK_NB) == 0 else { throw ProfileError.outdated }
        defer { flock(dirFD,LOCK_UN) }
        guard try load() == original else { throw ProfileError.outdated }
        let data = try JSONEncoder().encode(Document(version:1,servers:servers))
        guard data.count <= 524_288 else { throw ProfileError.invalid }
        let tmp = directory.appendingPathComponent(".servers-" + UUID().uuidString)
        let fd = open(tmp.path,O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,0o600)
        guard fd >= 0 else { throw ProfileError.write }
        let file = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer { try? fm.removeItem(at:tmp) }
        do {
            try file.write(contentsOf:data)
            try file.synchronize()
            try file.close()
            guard rename(tmp.path,path.path) == 0 else { throw ProfileError.write }
        } catch { throw ProfileError.write }
    }
}
