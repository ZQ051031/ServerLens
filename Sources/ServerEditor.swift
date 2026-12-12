import SwiftUI
import AppKit

struct ServerEditor: View {
    @ObservedObject var fleet: Fleet
    let original: ServerProfile?
    @Environment(\.dismiss) private var dismiss
    @LocalState private var name: String
    @LocalState private var host: String
    @LocalState private var port: String
    @LocalState private var user: String
    @LocalState private var key: String
    @LocalState private var units: String
    @LocalState private var testing = false
    @LocalState private var result: String? = nil
    @LocalState private var success = false
    @LocalState private var testJob: Operation? = nil
    private let id: UUID

    init(fleet: Fleet, target: EditorTarget) {
        self.fleet = fleet
        let p = target.original
        self.original = p
        self.id = p?.id ?? target.id
        _name = LocalState(initialValue:p?.name ?? "")
        _host = LocalState(initialValue:p?.connection.host ?? "")
        _user = LocalState(initialValue:p?.connection.user ?? "")
        _port = LocalState(initialValue:String(p?.connection.port ?? 22))
        _key = LocalState(initialValue:p?.connection.keyName ?? "id_ed25519")
        _units = LocalState(initialValue:p?.services.joined(separator:", ") ?? "")
    }
    private func trim(_ s: String) -> String { s.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var draft: ServerProfile {
        var address = trim(host)
        if address.first == "[", address.last == "]", address.contains(":") {
            address = String(address.dropFirst().dropLast())
        }
        let conn = Connection(host:address,user:trim(user),keyName:trim(key),port:Int(trim(port)) ?? 0)
        return ServerProfile(id:id,name:trim(name),connection:conn,services:ServerProfile.cleanServices(units),
                             enabled:original?.enabled ?? true)
    }
    private var error: String? {
        let p = draft
        if !ServerProfile.validName(p.name) { return "给这台服务器起一个 1 至 40 字的名称。" }
        if trim(host).isEmpty { return "请输入 IP 地址或域名。" }
        if !(1...65535).contains(p.connection.port) { return "端口范围是 1 至 65535。" }
        if trim(user).isEmpty { return "请输入 SSH 用户名。" }
        if !p.connection.isValid { return "请检查地址、用户和密钥文件名。地址无需协议，密钥请填文件名，不带路径或 .pub。" }
        if !ServerProfile.validServices(p.services) { return "最多填写 24 个 systemd 单元，每项最多 80 个字符。请用逗号或空格隔开。" }
        if (try? ProfileStore.validate(fleet.servers.map(\.profile).filter { $0.id != id } + [p])) == nil {
            return ProfileError.duplicate.localizedDescription
        }
        return nil
    }

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:11) {
                Glyph(symbol:"server.rack",size:36)
                VStack(alignment:.leading,spacing:3) {
                    Text(original == nil ? "添加服务器" : "编辑连接").font(.title2.weight(.semibold))
                    Text("Linux  ·  SSH 密钥登录  ·  Python 3.9+").font(.callout).foregroundStyle(.secondary)
                }
            }
            Divider()
            Grid(alignment:.leading,horizontalSpacing:14,verticalSpacing:14) {
                GridRow {
                    Text("显示名称")
                    TextField("例如，家里的 NAS",text:$name).accessibilityLabel("显示名称")
                }
                GridRow {
                    Text("服务器地址")
                    HStack(spacing:10) {
                        TextField("IP 地址或域名",text:$host).accessibilityLabel("服务器地址")
                        Text("端口")
                        TextField("22",text:$port).frame(width:72).accessibilityLabel("端口")
                    }
                }
                GridRow {
                    Text("SSH 用户")
                    TextField("例如，monitor",text:$user).accessibilityLabel("SSH 用户")
                }
                GridRow {
                    Text("密钥文件")
                    HStack(spacing:7) {
                        Text("~/.ssh/").font(.system(.body,design:.monospaced)).foregroundStyle(.secondary)
                        TextField("id_ed25519",text:$key).accessibilityLabel("密钥文件名")
                        Button("选择…") { pickKey() }
                    }
                }
                GridRow {
                    Text("关注的服务")
                    TextField("可选，例如 nginx, docker, sshd",text:$units).accessibilityLabel("关注的服务")
                }
            }.textFieldStyle(.roundedBorder).controlSize(.large).disabled(testing)
            Note("第一次连接，先在终端使用相同的地址和端口登录，核对主机指纹。这里只填密钥文件名，请勿粘贴密码或私钥。")
            if original?.enabled == false {
                Note("这台服务器已暂停自动采集。点“测试连接”只会读取一次。")
            }
            if testing {
                HStack { ProgressView().controlSize(.small); Text("正在通过 SSH 读取系统状态…") }.frame(minHeight:30)
            } else {
                Text(result ?? error ?? (original?.enabled == false ? "保存后仍会保持暂停。" : "保存后会自动连接。测试连接只读取一次，不保存配置。"))
                    .foregroundStyle(result == nil ? Paint.muted : success ? Paint.green : Paint.red)
                    .font(.callout).fixedSize(horizontal:false,vertical:true).frame(minHeight:30,alignment:.leading)
            }
            Divider()
            HStack {
                Button("测试连接") { test() }.disabled(testing || error != nil)
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(original == nil ? "添加" : "保存") {
                    do { try fleet.save(draft); dismiss() }
                    catch { result = error.localizedDescription; success = false }
                }.keyboardShortcut(.defaultAction).disabled(testing || error != nil)
            }.controlSize(.large)
        }
        .padding(24).frame(width:518)
        .onChange(of:draft) { _,_ in result = nil; success = false }
        .onDisappear { testJob?.cancel() }
    }

    private func pickKey() {
        let panel = NSOpenPanel()
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh",isDirectory:true)
        panel.directoryURL = root
        panel.title = "选择 ~/.ssh 文件夹里的密钥文件"
        panel.prompt = "选择"
        panel.showsHiddenFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let file = panel.url else { return }
        guard file.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path,
              !file.lastPathComponent.hasSuffix(".pub") else {
            success = false
            result = "请选择 ~/.ssh 文件夹内的密钥文件，公钥文件以 .pub 结尾，不能在这里使用。"
            return
        }
        key = file.lastPathComponent
    }

    private func test() {
        guard error == nil, !testing else { return }
        testing = true
        testJob = Sampling.submit(draft,history:false) { outcome,_ in
            testing = false
            switch outcome {
            case .success(let s):
                success = true
                result = "连接成功 · \(s.system) · \(s.resources.cores) 核"
            case .failure(let err):
                success = false
                result = err.title + "。" + err.action
            }
        }
    }
}
