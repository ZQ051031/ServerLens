import SwiftUI

struct ServerList: View {
    @ObservedObject var fleet: Fleet
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:14) {
                VStack(alignment:.leading,spacing:6) {
                    Text("全部服务器").font(.system(size:25,weight:.semibold)).foregroundStyle(Paint.text)
                    Text(subtitle).font(.system(size:13)).foregroundStyle(Paint.muted)
                }
                Spacer()
                if fleet.demo {
                    Button("退出示例") { fleet.reload() }.controlSize(.large)
                } else if fleet.editable {
                    Button { fleet.edit() } label: {
                        Label("添加服务器",systemImage:"plus")
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                }
            }
            if let issue = fleet.loadError {
                IssueCallout(title:"连接配置暂时不可用",message:issue, tint:Paint.red, button:"重新读取") { fleet.reload() }
            } else if fleet.servers.isEmpty {
                empty
            } else {
                HStack(spacing:8) {
                    ForEach(ServerFilter.allCases) { option in filterButton(option) }
                    Spacer(minLength:4)
                    if fleet.servers.count > 1 || !fleet.search.isEmpty {
                        HStack(spacing:6) {
                            Image(systemName:"magnifyingglass").foregroundStyle(Paint.muted)
                            TextField("搜索名称",text:$fleet.search).textFieldStyle(.plain)
                            if !fleet.search.isEmpty {
                                Button { fleet.search = "" } label: { Image(systemName:"xmark.circle.fill") }
                                    .buttonStyle(.plain).accessibilityLabel("清空搜索")
                            }
                        }.padding(.horizontal,10).frame(minWidth:112,maxWidth:200,minHeight:31)
                        .background(Paint.panel,in:Capsule()).overlay(Capsule().strokeBorder(Paint.line))
                    }
                }
                if fleet.visible.isEmpty {
                    ContentUnavailableView {
                        Label("没有符合条件的服务器",systemImage:"line.3.horizontal.decrease.circle")
                    } actions: {
                        Button("查看全部") { fleet.search = ""; fleet.filter = .all }
                    }.frame(minHeight:285)
                } else {
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:302), spacing:16)],alignment:.leading,spacing:16) {
                        ForEach(fleet.visible) { m in
                            ServerCard(fleet:fleet,model:m)
                        }
                        if fleet.servers.count == 1 && fleet.editable && fleet.filter == .all {
                            Button { fleet.edit() } label: {
                                VStack(spacing:10) {
                                    Image(systemName:"plus.circle").font(.system(size:29)).foregroundStyle(Paint.blue)
                                    Text("添加下一台服务器").font(.headline).foregroundStyle(Paint.text)
                                    Text("通过 SSH 连接 Linux 主机").font(.callout).foregroundStyle(Paint.muted)
                                }
                                .frame(maxWidth:.infinity,minHeight:221)
                                .background(Paint.panel.opacity(0.5),in:RoundedRectangle(cornerRadius:16))
                                .overlay(RoundedRectangle(cornerRadius:16).strokeBorder(Paint.muted.opacity(0.42),
                                         style:StrokeStyle(lineWidth:1,dash:[6,5])))
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
                if fleet.servers.count == 1, let m = fleet.visible.first, let s = m.snapshot, m.current {
                    ResourceGraph(model:m,s:s,compact:true,expand:{ fleet.select(m,page:.trends) })
                }
            }
        }
    }

    private var subtitle: String {
        if fleet.demo { return "示例数据 · 未发起网络连接" }
        if fleet.servers.isEmpty { return "连接一台主机，或者先看看多台服务器的效果。" }
        if fleet.busy { return "正在读取服务器状态…" }
        if fleet.attention > 0 { return "\(fleet.attention) 台需要查看，点卡片看详情。" }
        if fleet.active == 0 { return "所有服务器都已暂停采集" }
        return "点击卡片查看详情" + (fleet.rate == .manual ? "   ·   手动刷新" : "   ·   " + fleet.rate.label + "刷新")
    }

    private func filterButton(_ f: ServerFilter) -> some View {
        let on = fleet.filter == f
        let n = fleet.servers.filter(f.matches).count
        return Button { fleet.filter = f } label: {
            HStack(spacing:6) {
                if f != .all {
                    Circle().fill(f == .online ? Paint.green : f == .attention ? Paint.amber : Paint.muted)
                        .frame(width:6,height:6)
                }
                Text(f.rawValue)
                Text(String(n)).monospacedDigit().fontWeight(.semibold)
            }.font(.system(size:12.5,weight:on ? .semibold : .regular))
                .padding(.horizontal,11).frame(height:31)
                .foregroundStyle(on ? Paint.blue : Paint.text)
                .background(on ? Paint.blue.opacity(0.11) : Paint.panel,in:Capsule())
                .overlay(Capsule().strokeBorder(on ? Paint.blue.opacity(0.42) : contrast == .increased ? Paint.muted : Paint.line))
                .contentShape(Capsule())
        }.buttonStyle(.plain)
            .accessibilityAddTraits(on ? .isSelected : [])
            .help(f == .attention ? "包括连接异常、数据过期和在线但有告警的服务器" : f.rawValue)
    }

    private var empty: some View {
        Panel {
            VStack(spacing:17) {
                Glyph(symbol:"server.rack",color:Paint.blue,size:65)
                Text("把服务器放在一起看").font(.title2.weight(.semibold)).foregroundStyle(Paint.text)
                Text("用 Mac 上已有的 SSH 密钥查看 CPU、内存、磁盘和网络。\n服务器有 Python 3.9 或更新版本就能开始，无需额外安装常驻程序。")
                    .font(.body).foregroundStyle(Paint.muted).multilineTextAlignment(.center).lineSpacing(5)
                HStack(spacing:12) {
                    Button("查看示例") { fleet.showDemo() }
                    Button("添加第一台服务器") { fleet.edit() }.buttonStyle(.borderedProminent)
                }.controlSize(.large)
            }.frame(maxWidth:.infinity,minHeight:350)
        }
    }
}

struct ServerCard: View {
    @ObservedObject var fleet: Fleet
    @ObservedObject var model: Monitor
    @LocalState private var hover = false
    private var s: Snapshot? { model.snapshot }
    private var tone: Color {
        if model.needsAttention { return model.overall.color }
        return model.paused ? Paint.muted : Paint.blue
    }
    private var sub: String {
        if model.paused { return "已停止本机采集" }
        guard let snap = s else { return model.working ? "首次连接中…" : "尚无快照" }
        return "\(snap.system)   ·   \(snap.resources.cores) 核"
    }
    private var note: String {
        if model.paused { return "服务器上的服务不受影响" }
        if let failure = model.failure { return failure.title }
        if model.isStale { return "数据已过期" }
        if let issue = s?.issues.first { return issue.title + " · " + issue.detail }
        if let snap = s { return "已运行 " + Fmt.duration(snap.uptime) }
        return "等待首次采样"
    }
    var body: some View {
        Button { fleet.select(model) } label: {
            VStack(alignment:.leading,spacing:0) {
                HStack(spacing:10) {
                    Glyph(symbol:"server.rack",color:tone,size:35)
                    VStack(alignment:.leading,spacing:4) {
                        Text(model.name).font(.system(size:16,weight:.semibold)).foregroundStyle(Paint.text).lineLimit(1)
                        Text(sub).font(.system(size:11.5)).foregroundStyle(Paint.muted).lineLimit(1)
                    }
                    Spacer(minLength:0)
                    StatusPill(level:model.overall,label:model.current ? (model.needsAttention ? "在线 · 待查" : "在线") : model.status)
                }.frame(height:42)
                Spacer(minLength:8)
                if let snap = s, model.current {
                    let r = snap.resources
                    HStack(spacing:15) {
                        mini("CPU",r.cpu,Paint.blue)
                        mini("内存",r.memoryPercent,Paint.indigo)
                        mini("磁盘",r.diskPercent,r.diskPercent >= 85 ? Paint.amber : Paint.teal,whole:true)
                    }
                    Spacer(minLength:9)
                    HStack(spacing:14) {
                        Label(Fmt.rate(r.download),systemImage:"arrow.down").foregroundStyle(Paint.teal)
                        Label(Fmt.rate(r.upload),systemImage:"arrow.up").foregroundStyle(Paint.blue)
                        Spacer(minLength:0)
                        Image(systemName:"chevron.right").font(.system(size:11,weight:.semibold)).foregroundStyle(Paint.muted)
                    }.font(.system(size:12.5,weight:.medium)).monospacedDigit().lineLimit(1)
                } else {
                    HStack(spacing:12) {
                        if model.working { ProgressView().controlSize(.small) }
                        else { Image(systemName:model.paused ? "pause.circle" : "icloud.slash").font(.title2) }
                        Text(model.paused ? "可以在更多菜单中恢复采集" :
                            model.working ? "通过 SSH 读取中…" :
                            s == nil ? "查看详情，检查连接设置" : "查看上次快照 · " + Fmt.full(s?.at))
                            .font(.callout).fixedSize(horizontal:false,vertical:true)
                    }.foregroundStyle(Paint.muted).frame(maxWidth:.infinity,alignment:.leading)
                }
                Spacer(minLength:9)
                Divider().padding(.bottom,10)
                HStack(spacing:6) {
                    Image(systemName:model.needsAttention ? "exclamationmark.triangle.fill" : "clock")
                    Text(note).lineLimit(1).help(note)
                    Spacer(minLength:0)
                    if model.working { ProgressView().controlSize(.mini) }
                    else if model.current { Text(model.updated).monospacedDigit().foregroundStyle(Paint.muted) }
                }.foregroundStyle(model.needsAttention ? tone : Paint.muted)
                .padding(.trailing,fleet.editable ? 23 : 0)
                .font(.system(size:11.5)).frame(height:17)
            }
            .padding(17).frame(maxWidth:.infinity).frame(height:221)
            .background(Paint.panel,in:RoundedRectangle(cornerRadius:16,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:16,style:.continuous)
                .strokeBorder(hover ? Paint.blue.opacity(0.65) : Paint.line,lineWidth:hover ? 1.5 : 1))
            .contentShape(RoundedRectangle(cornerRadius:16))
        }.buttonStyle(.plain).onHover { hover = $0 }
            .accessibilityLabel(model.name + "，" + model.status + "，" + note)
            .accessibilityHint("打开详情")
            .overlay(alignment:.bottomTrailing) {
                if fleet.editable {
                    ServerActions(fleet:fleet,model:model).frame(width:22,height:20).padding(.trailing,12).padding(.bottom,15)
                }
            }
    }
    private func mini(_ title: String, _ value: Double, _ color: Color, whole: Bool = false) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(title).font(.system(size:12)).foregroundStyle(Paint.muted)
            Text(whole ? Fmt.whole(value) : Fmt.percent(value))
                .monospacedDigit().font(.system(size:19,weight:.semibold,design:.rounded))
                .lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(Paint.text)
            GeometryReader { rect in
                Capsule().fill(color.opacity(0.13)).overlay(alignment:.leading) {
                    Capsule().fill(color).frame(width:rect.size.width * min(1,max(0,value/100)))
                }
            }.frame(height:5)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

struct ServerActions: View {
    @ObservedObject var fleet: Fleet
    @ObservedObject var model: Monitor
    var body: some View {
        Menu {
            Button("编辑连接…") { fleet.edit(model) }
            Button(model.paused ? "恢复采集" : "暂停采集") { fleet.toggle(model) }
            Button("立即刷新") { model.refresh() }.disabled(!model.canRefresh)
            Divider()
            Button("从列表移除…",role:.destructive) { fleet.removal = model.profile }
        } label: {
            Image(systemName:"ellipsis.circle").font(.system(size:15)).foregroundStyle(Paint.muted)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(model.name + "的更多操作").help("编辑、暂停或移除")
    }
}
