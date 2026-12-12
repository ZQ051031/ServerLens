import SwiftUI

struct StatusMenu: View {
    @ObservedObject var fleet: Fleet
    let open: (Route) -> Void
    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Label(fleet.demo ? "离线示例" : "服务器状态",systemImage:"server.rack").font(.system(size:15,weight:.semibold))
                Spacer()
                Text(fleet.countText).monospacedDigit().font(.callout).foregroundStyle(Paint.muted)
            }
            if fleet.servers.isEmpty {
                Text(fleet.loadError ?? "打开应用，添加第一台服务器。").font(.callout).foregroundStyle(Paint.muted)
            } else {
                if fleet.servers.count > 1 {
                    ScrollView {
                        VStack(spacing:3) {
                            ForEach(fleet.servers) { m in
                                Button {
                                    fleet.focusedID = m.id
                                } label: {
                                    HStack(spacing:8) {
                                        Image(systemName:m.overall.symbol).foregroundStyle(m.overall.color)
                                        Text(m.name).lineLimit(1)
                                        Spacer(minLength:2)
                                        Text(m.current ? "CPU " + Fmt.whole(m.snapshot?.resources.cpu ?? 0) : m.status)
                                            .font(.system(size:12)).monospacedDigit().foregroundStyle(Paint.muted)
                                    }.padding(.horizontal,8).frame(height:30)
                                        .background(fleet.focusedID == m.id ? Paint.blue.opacity(0.12) : Color.clear,
                                                    in:RoundedRectangle(cornerRadius:8))
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityLabel(m.name + "，" + m.status)
                            }
                        }
                    }.frame(height:CGFloat(min(fleet.servers.count,5))*33)
                }
                if let m = fleet.focused {
                    MenuHost(model:m)
                }
            }
            Divider()
            HStack(spacing:11) {
                Button("全部服务器") { open(.all) }.controlSize(.large)
                if let m = fleet.focused {
                    Button("打开详情") { open(.server(m.id)) }.controlSize(.large).buttonStyle(.borderedProminent)
                }
                Spacer()
                Button { fleet.refreshAll() } label: { Image(systemName:"arrow.clockwise") }
                    .buttonStyle(.borderless).disabled(!fleet.servers.contains(where:\.canRefresh))
                    .accessibilityLabel("刷新全部").help("刷新全部")
                Button { open(.settings) } label: { Image(systemName:"gearshape") }
                    .buttonStyle(.borderless).accessibilityLabel("偏好设置").help("偏好设置")
            }
            HStack {
                Text(fleet.demo ? "示例数据" : fleet.busy ? "正在刷新…" : fleet.rate.label + (fleet.rate == .manual ? "刷新" : "自动刷新"))
                    .font(.system(size:11.5)).foregroundStyle(.secondary)
                Spacer()
                Button("退出") { NSApp.terminate(nil) }.buttonStyle(.borderless)
            }
        }.padding(16).frame(width:338).tint(Paint.blue)
    }
}

struct MenuHost: View {
    @ObservedObject var model: Monitor
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text(model.name).lineLimit(1).font(.headline)
                Spacer(minLength:4)
                StatusPill(level:model.overall,label:model.status)
            }
            if let error = model.failure {
                Text(error.title + "。" + error.action).font(.callout).foregroundStyle(Paint.red)
                    .fixedSize(horizontal:false,vertical:true)
            } else if model.isStale {
                Text("上次数据已过期，请刷新。").foregroundStyle(Paint.amber).font(.callout)
            } else if let s = model.snapshot, model.current {
                HStack(spacing:10) {
                    Stat(name:"CPU",value:Fmt.percent(s.resources.cpu),color:Paint.blue,size:18)
                    Stat(name:"内存",value:Fmt.percent(s.resources.memoryPercent),color:Paint.indigo,size:18)
                    Stat(name:"磁盘",value:Fmt.whole(s.resources.diskPercent),color:Paint.teal,size:18)
                }
                HStack(spacing:5) {
                    Image(systemName:"arrow.down").foregroundStyle(Paint.teal)
                    Text(Fmt.rate(s.resources.download))
                    Spacer()
                    Image(systemName:"arrow.up").foregroundStyle(Paint.blue)
                    Text(Fmt.rate(s.resources.upload))
                }.font(.callout).monospacedDigit()
                if let issue = s.issues.first {
                    Text(issue.title + " · " + issue.detail).font(.callout)
                        .foregroundStyle(issue.level.color).fixedSize(horizontal:false,vertical:true)
                }
                Text("上次更新 " + model.updated).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }
}
