import SwiftUI
import AppKit

struct ServerWindow: View {
    @ObservedObject var fleet: Fleet
    @LocalState private var copiedID: UUID? = nil
    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min:170,ideal:193,max:255)
        } detail: {
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    if fleet.demo && fleet.route != .all {
                        IssueCallout(title:"示例模式",message:"以下数值为模拟数据，未连接服务器。",
                                     symbol:"rectangle.on.rectangle",tint:Paint.blue,button:"退出示例") { fleet.reload() }
                    }
                    if let m = fleet.selected {
                        HostDetails(fleet:fleet,model:m,copied:copiedID == m.id)
                    } else if fleet.route == .settings {
                        Preferences(fleet:fleet)
                    } else {
                        ServerList(fleet:fleet)
                    }
                }.padding(.horizontal,22).padding(.top,17).padding(.bottom,22)
                 .frame(maxWidth:1260).frame(maxWidth:.infinity)
            }
            .id(fleet.selected.map { $0.id.uuidString + $0.page.rawValue } ?? (fleet.route == .settings ? "settings" : "all"))
            .background(Paint.canvas)
            .navigationTitle(fleet.selected?.name ?? (fleet.route == .settings ? "偏好设置" : "服务器概览"))
            .toolbar {
                if let m = fleet.selected {
                    ToolbarItem(placement:.navigation) {
                        Button { fleet.route = .all } label: { Label("全部服务器",systemImage:"chevron.backward") }
                            .help("返回全部服务器 ⌘1")
                    }
                    ToolbarItem(placement:.primaryAction) {
                        Button {
                            m.copySummary()
                            copiedID = m.id
                            Task { @MainActor in
                                try? await Task.sleep(for:.seconds(2))
                                if copiedID == m.id { copiedID = nil }
                            }
                        } label: {
                            Label("复制摘要",systemImage:copiedID == m.id ? "checkmark" : "doc.on.doc")
                        }.disabled(m.snapshot == nil || fleet.demo).help("复制不含地址和密钥的状态摘要")
                    }
                    if fleet.editable {
                        ToolbarItem(placement:.primaryAction) { ServerActions(fleet:fleet,model:m) }
                    }
                }
                ToolbarItemGroup(placement:.primaryAction) {
                    Menu {
                        Picker("刷新间隔",selection:$fleet.rate) {
                            ForEach(RefreshRate.allCases) { Text($0.label).tag($0) }
                        }.pickerStyle(.inline)
                    } label: { Label(fleet.rate.label,systemImage:"timer") }
                    .disabled(fleet.demo).help("刷新间隔 · " + fleet.rate.label)
                    Button { fleet.refresh() } label: {
                        if fleet.selected?.working ?? fleet.busy { ProgressView().controlSize(.small).frame(width:18,height:18) }
                        else { Label(fleet.selected == nil ? "刷新全部" : "刷新",systemImage:"arrow.clockwise") }
                    }.disabled(!fleet.canRefresh)
                    .help(fleet.selected == nil ? "刷新全部服务器 ⌘R" : "刷新这台服务器 ⌘R")
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth:889,idealWidth:1040,minHeight:625,idealHeight:750)
        .tint(Paint.blue)
        .sheet(item:$fleet.editor) { target in ServerEditor(fleet:fleet,target:target) }
        .alert("从这台 Mac 移除连接？", isPresented:Binding(get:{fleet.removal != nil},set:{if !$0 { fleet.removal = nil }}),
               presenting:fleet.removal) { item in
            Button("取消",role:.cancel) {}
            Button("移除",role:.destructive) { fleet.remove(item.id) }
        } message: { item in
            Text("只会移除“\(item.name)”的连接设置。服务器、服务和 SSH 密钥都会保留。")
        }
        .alert("未能保存",isPresented:Binding(get:{fleet.notice != nil},set:{if !$0 {fleet.notice = nil}})) {
            Button("知道了") { fleet.notice = nil }
        } message: { Text(fleet.notice ?? "") }
    }

    private var sidebar: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:10) {
                Image(nsImage:NSApplication.shared.applicationIconImage)
                    .resizable().frame(width:39,height:39).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:3) {
                    Text("ServerLens").font(.system(size:16,weight:.semibold))
                    Text(fleet.demo ? "示例模式" : "服务器状态").font(.system(size:11.5)).foregroundStyle(.secondary)
                }
            }.padding(.leading,15).padding(.top,13)
            List(selection:Binding<Route?>(get:{fleet.route},set:{ candidate in
                guard let candidate else { return }
                if case .server(let id) = candidate, let m = fleet.servers.first(where:{ $0.id == id }) {
                    if candidate != fleet.route { fleet.select(m) }
                } else { fleet.route = candidate }
            })) {
                Label("全部服务器",systemImage:"square.grid.2x2").tag(Route.all).padding(.vertical,5)
                if !fleet.servers.isEmpty {
                    Section("服务器") {
                        ForEach(fleet.servers) { m in
                            SidebarHost(model:m).tag(Route.server(m.id))
                        }
                    }
                }
                Section("应用") {
                    Label("偏好设置",systemImage:"gearshape").tag(Route.settings).padding(.vertical,4)
                }
            }.listStyle(.sidebar)
            VStack(alignment:.leading,spacing:13) {
                if fleet.editable {
                    Button { fleet.edit() } label: { Label("添加服务器",systemImage:"plus.circle") }
                        .buttonStyle(.plain).foregroundStyle(Paint.blue).font(.system(size:13,weight:.medium))
                }
                Divider()
                Label(fleet.demo ? "离线示例" : "SSH 只读采集",systemImage:fleet.demo ? "rectangle.on.rectangle" : "lock.shield")
                    .font(.system(size:12,weight:.medium)).foregroundStyle(.secondary)
            }.padding(.horizontal,17).padding(.bottom,17)
        }
    }
}

struct HostDetails: View {
    @ObservedObject var fleet: Fleet
    @ObservedObject var model: Monitor
    let copied: Bool

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(alignment:.center,spacing:10) {
                VStack(alignment:.leading,spacing:7) {
                    HStack(spacing:9) {
                        Text(model.name).font(.system(size:23,weight:.semibold)).foregroundStyle(Paint.text).lineLimit(1)
                        StatusPill(level:model.overall,label:model.status)
                    }
                    if let s = model.snapshot {
                        Text("\(s.system)   ·   \(s.resources.cores) 核   ·   已运行 \(Fmt.duration(s.uptime))")
                            .font(.system(size:12.5)).foregroundStyle(Paint.muted).monospacedDigit().lineLimit(1)
                    }
                }
                Spacer(minLength:7)
                VStack(alignment:.trailing,spacing:4) {
                    Text(copied ? "已复制状态摘要" : model.working ? "正在采集…" : model.snapshot == nil ? "尚未更新" : "上次更新")
                        .font(.system(size:12)).foregroundStyle(Paint.muted)
                    if let s = model.snapshot {
                        Text(model.current ? Fmt.clock(s.at) : Fmt.full(s.at))
                            .font(.system(size:14,weight:.medium,design:.rounded)).monospacedDigit().foregroundStyle(Paint.text)
                    }
                }
            }
            if model.paused {
                IssueCallout(title:"已暂停采集",message:"只暂停 Mac 上的状态读取，远端服务仍按原设置运行。",
                             symbol:"pause.circle",tint:Paint.blue,button:"恢复采集") { fleet.toggle(model) }
            } else {
                Picker("详情",selection:$model.page) {
                    ForEach(Page.allCases) { page in Text(page.rawValue).tag(page) }
                }.pickerStyle(.segmented).labelsHidden().controlSize(.large)
                if let issue = model.failure {
                    IssueCallout(title:issue.title,message:issue.action + (model.snapshot == nil ? "" : " 下方是上次成功采集的快照。"),
                                 symbol:"exclamationmark.icloud.fill",tint:Paint.red)
                } else if model.isStale {
                    IssueCallout(title:"当前显示上次快照",message:"数据已过期。请刷新后再判断服务器是否正常。",symbol:"clock.fill")
                }
                if let s = model.snapshot {
                    Group {
                        switch model.page {
                        case .overview: Overview(model:model,s:s)
                        case .trends: Trends(model:model,s:s)
                        case .services: ServicePage(s:s)
                        case .checks: SystemChecks(s:s)
                        }
                    }.saturation(model.current ? 1 : 0.2).opacity(model.current ? 1 : 0.78)
                } else {
                    VStack(spacing:14) {
                        if model.working {
                            ProgressView().controlSize(.large)
                            Text("正在通过 SSH 读取服务器状态…").foregroundStyle(Paint.muted)
                        } else {
                            Image(systemName:"icloud.slash").font(.system(size:36)).foregroundStyle(Paint.muted)
                            Text("尚未取得服务器数据").font(.title3.weight(.medium))
                            HStack {
                                Button("编辑连接") { fleet.edit(model) }.disabled(!fleet.editable)
                                Button("重新连接") { model.refresh() }.buttonStyle(.borderedProminent).disabled(!model.canRefresh)
                            }
                        }
                    }.frame(maxWidth:.infinity,minHeight:290)
                }
            }
        }
    }
}

// List 会复用同一台主机的行，在行内观察采样更新，避免状态点停留在首次连接。
private struct SidebarHost: View {
    @ObservedObject var model: Monitor
    var body: some View {
        HStack(spacing:8) {
            Image(systemName:model.paused ? "pause.circle" : "server.rack")
            Text(model.name).lineLimit(1)
            Spacer(minLength:0)
            Circle().fill(model.overall.color).frame(width:7,height:7)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.35),lineWidth:0.6))
        }.padding(.vertical,5)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(model.name + "，" + model.status)
        .help(model.name + " · " + model.status)
    }
}
