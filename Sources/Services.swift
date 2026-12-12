import SwiftUI
import AppKit

struct ServicePage: View {
    let s: Snapshot
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            if s.units.isEmpty {
                Panel {
                    VStack(alignment:.leading,spacing:10) {
                        TitleRow("关注的服务") { EmptyView() }
                        Text("还没有选择服务").font(.headline).foregroundStyle(Paint.text)
                        Note("在工具栏的更多菜单中打开“编辑连接”，填入这台服务器上需要持续运行的 systemd 服务名。")
                    }
                }
            } else {
                ServiceTable(s:s)
            }
            FindingsBlock(title:"系统状态",items:s.infrastructure)
            Note("服务内存由 systemd 统计，可能包含缓存。只添加应当持续运行的单元。按需启动或运行一次就退出的单元，停止时也会被标记。")
        }
    }
}

struct ServiceTable: View {
    let s: Snapshot
    var body: some View {
        Panel {
            VStack(alignment:.leading,spacing:12) {
                TitleRow("关注的服务") { Text("\(s.units.count) 项").foregroundStyle(Paint.muted) }
                HStack {
                    Text("单元").frame(maxWidth:.infinity,alignment:.leading)
                    Text("连续运行").frame(width:106,alignment:.trailing)
                    Text("内存").frame(width:90,alignment:.trailing)
                    Text("自动重启").frame(width:64,alignment:.trailing)
                    Text("状态").frame(width:90,alignment:.trailing)
                }.font(.callout).foregroundStyle(Paint.muted)
                ForEach(s.units.keys.sorted(),id:\.self) { key in
                    Divider()
                    if let u = s.units[key] {
                        HStack {
                            VStack(alignment:.leading,spacing:4) {
                                Text(key).font(.system(size:13,weight:.medium,design:.monospaced))
                                    .lineLimit(2).help(key)
                                Text(u.state ?? "未找到或无权读取").font(.caption).foregroundStyle(Paint.muted)
                            }.frame(maxWidth:.infinity,alignment:.leading)
                            Text(Fmt.duration(u.age(s.uptime))).frame(width:106,alignment:.trailing)
                            Text(Fmt.mem(u.memory)).frame(width:90,alignment:.trailing)
                            Text(Fmt.integer(u.restarts)).frame(width:64,alignment:.trailing)
                            StatusPill(level:s.serviceLevel(key)).frame(width:90,alignment:.trailing)
                        }.font(.system(size:12.5)).monospacedDigit().foregroundStyle(Paint.text)
                    }
                }
            }
        }
    }
}

struct Preferences: View {
    @ObservedObject var fleet: Fleet
    var body: some View {
        VStack(alignment:.leading,spacing:17) {
            Text("偏好设置").font(.system(size:24,weight:.semibold)).foregroundStyle(Paint.text)
            Panel {
                VStack(alignment:.leading,spacing:16) {
                    TitleRow("菜单栏与刷新") { EmptyView() }
                    Picker("菜单栏显示",selection:$fleet.metric) {
                        ForEach(BarMetric.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    if fleet.metric != .online && fleet.metric != .icon && !fleet.servers.isEmpty {
                        Picker("当前服务器", selection:$fleet.focusedID) {
                            ForEach(fleet.servers) { Text($0.name).tag(Optional($0.id)) }
                        }
                    }
                    Note("在线数只统计正在采集的服务器。选 CPU、内存或磁盘时，菜单栏跟随最近选中的服务器。其他机器有异常时也会显示提醒图标。")
                    Divider()
                    Picker("刷新间隔",selection:$fleet.rate) {
                        ForEach(RefreshRate.allCases) { Text($0.label).tag($0) }
                    }.pickerStyle(.segmented)
                    Note("关闭窗口后菜单栏仍会刷新。仅手动模式在启动时采集一次，之后按 ⌘R 刷新。切换为暂停采集后，不会再对这台机器发起自动连接。")
                }
            }.disabled(fleet.demo)
            Panel {
                VStack(alignment:.leading,spacing:12) {
                    TitleRow("连接与隐私") { Glyph(symbol:"lock.fill",color:Paint.teal,size:27) }
                    PairRow("连接方式","Mac 系统 SSH · 严格校验主机指纹")
                    PairRow("时间显示","跟随 Mac")
                    PairRow("已保存的服务器",fleet.demo ? "示例模式" : "\(fleet.servers.count) 台")
                    Divider()
                    Note("应用仅发出内置采集脚本。SSH 账号的实际权限由服务器决定，建议使用普通用户。连接参数留在本机，密钥由系统 SSH 使用。")
                    Note("本次打开期间的采样只保留在内存中。按 ⇧⌘M 看速览，⌘1 回到全部服务器，⌘Q 退出。")
                    if !fleet.demo && fleet.store.exists {
                        Button("在 Finder 中显示配置文件") { NSWorkspace.shared.activateFileViewerSelecting([fleet.store.path]) }
                    }
                }
            }
            HStack {
                Text("ServerLens  ·  2.0.0").font(.callout).foregroundStyle(Paint.muted)
                Spacer()
                Button("退出应用") { NSApplication.shared.terminate(nil) }
            }
        }
    }
}
