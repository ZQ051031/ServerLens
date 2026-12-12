import SwiftUI

struct Overview: View {
    @ObservedObject var model: Monitor
    let s: Snapshot
    var r: Resources { s.resources }
    var c: Checks { s.checks }
    var body: some View {
        VStack(spacing: 16) {
            if let first = s.issues.first, model.current {
                IssueCallout(title: first.title, message: first.detail, tint: first.level.color, button: "查看检查") {
                    model.page = .checks
                }
            }
            HStack(spacing: 14) {
                MetricTile(title: "CPU 使用率", amount: r.cpu, detail: "\(r.cores) 核  ·  负载 " + Fmt.load(r.load[0]),
                           tint: Paint.blue, symbol: "cpu")
                MetricTile(title: "内存使用率", amount: r.memoryPercent, detail: "可用 " + Fmt.mem(r.available),
                           tint: Paint.indigo, symbol: "memorychip")
                MetricTile(title: "磁盘使用率", amount: r.diskPercent, detail: "可用 " + Fmt.disk(r.diskFree),
                           tint: r.diskPercent >= 85 ? Paint.amber : Paint.teal, symbol: "internaldrive", whole:true)
            }
            ResourceGraph(model: model, s: s, compact: true)
            HStack(alignment:.top,spacing:14) {
                Panel(inset: 17) {
                    VStack(spacing: 10) {
                        TitleRow("系统状态") {
                            InlineLink(title: "查看服务") { model.page = .services }
                        }
                        QuickRow(symbol:"square.stack.3d.up.fill",title:"系统失败单元",tint:Paint.blue,
                                 detail:c.failed.map { "\($0) 个" } ?? "未提供",
                                 level:c.failed.map { $0 > 0 ? .warning : .good } ?? .neutral)
                        Divider()
                        QuickRow(symbol:"gearshape.2.fill",title:"关注的服务",tint:Paint.indigo,
                                 detail:s.units.isEmpty ? "编辑连接即可添加" : "共 \(s.units.count) 项",
                                 level:s.business.map(\.level).max() ?? .neutral)
                        Divider()
                        QuickRow(symbol:"clock.fill",title:"时间同步",tint:Paint.teal,
                                 detail:c.synced.map { $0 ? "已同步" : "未同步" } ?? "未提供",
                                 level:c.synced.map { $0 ? .good : .warning } ?? .neutral)
                    }
                }.frame(maxWidth:.infinity)
                Panel(inset: 17) {
                    VStack(alignment:.leading, spacing: 10) {
                        TitleRow("网络速率") {
                            Text(r.interface ?? "—").font(.system(size:12,design:.monospaced)).foregroundStyle(Paint.muted)
                        }.frame(minHeight: 24)
                        SpeedRow(incoming: true, speed:r.download, total:r.received)
                        Divider()
                        SpeedRow(incoming: false, speed:r.upload, total:r.sent)
                        Divider()
                        VStack(alignment:.leading,spacing:3) {
                            Text("开机后累计流量").foregroundStyle(Paint.muted).font(.system(size:12))
                            Text(netTotal).font(.system(size:15,weight:.semibold,design:.rounded)).foregroundStyle(Paint.text)
                        }.frame(minHeight:39)
                    }
                }.frame(minWidth:232, idealWidth:266, maxWidth:305)
            }
        }
    }
    var netTotal: String {
        guard let a = r.received, let b = r.sent, !a.addingReportingOverflow(b).overflow else { return Fmt.dash }
        return Fmt.bytes(a + b)
    }
}

struct QuickRow: View {
    let symbol, title: String
    let tint: Color
    let detail: String
    let level: Level
    var body: some View {
        HStack(spacing: 10) {
            Glyph(symbol:symbol, color:tint)
            VStack(alignment:.leading,spacing:3) {
                Text(title).font(.system(size:13.5,weight:.medium)).foregroundStyle(Paint.text)
                Text(detail).font(.system(size:12)).monospacedDigit().foregroundStyle(Paint.muted)
                    .lineLimit(1).minimumScaleFactor(0.85).help(detail)
            }
            Spacer(minLength:0)
            StatusPill(level:level)
        }.frame(minHeight:39).accessibilityElement(children:.combine)
    }
}

struct SpeedRow: View {
    let incoming: Bool
    let speed, total: Int?
    var body: some View {
        HStack(spacing: 9) {
            Glyph(symbol: incoming ? "arrow.down" : "arrow.up", color: incoming ? Paint.teal : Paint.blue, size:29)
            VStack(alignment:.leading,spacing:3) {
                Text(incoming ? "接收" : "发送").font(.system(size:12)).foregroundStyle(Paint.muted)
                Text(Fmt.rate(speed)).monospacedDigit().font(.system(size:15,weight:.semibold,design:.rounded))
                    .foregroundStyle(Paint.text).lineLimit(1)
            }
            Spacer(minLength: 0)
            Text(Fmt.bytes(total)).foregroundStyle(Paint.muted).font(.system(size:12)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8)
        }.frame(minHeight:39)
    }
}

struct ResourceGraph: View {
    @ObservedObject var model: Monitor
    let s: Snapshot
    var compact = false
    var network = false
    var expand: (() -> Void)? = nil
    var body: some View {
        let graph = GraphData(kind: network ? .network : .resources, span:model.span, snap:s, all:model.series)
        Panel {
            VStack(alignment:.leading,spacing:15) {
                HStack(spacing:18) {
                    HStack(spacing:5) {
                        Text(network ? "网络流量" : compact ? "资源趋势" : "CPU 与内存")
                            .font(.system(size:16,weight:.semibold)).foregroundStyle(Paint.text)
                        if compact {
                            Button { if let expand { expand() } else { model.page = .trends } } label: {
                                Image(systemName:"arrow.up.right").font(.system(size:13,weight:.semibold))
                                    .foregroundStyle(Paint.muted).frame(width:22,height:22).contentShape(Rectangle())
                            }.buttonStyle(.plain).help("打开资源趋势")
                        }
                    }
                    ChartHeader(graph:graph)
                    Spacer(minLength:2)
                    if !network { SpanSelector(model:model) }
                    else { Text("最近 \(model.span.title)").foregroundStyle(Paint.muted).font(.callout) }
                }
                TrendChart(graph:graph).frame(height:compact ? 152 : 180)
                if !compact {
                    HStack(spacing: 8) {
                        ForEach([false,true], id:\.self) { second in
                            let top = graph.points.compactMap { graph.value($0, second:second) }.max()
                            Stat(name:(second ? graph.secondName : graph.firstName) + " 采样峰值",value:graph.text(top),
                                 color:second ? graph.secondary : graph.primary,size:17)
                        }
                        Stat(name:"可见采样点", value:"\(graph.points.count)", size:17)
                    }
                }
            }
        }
    }
}

struct Trends: View {
    @ObservedObject var model: Monitor
    let s: Snapshot
    var r: Resources { s.resources }
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            ResourceGraph(model:model,s:s)
            ResourceGraph(model:model,s:s,network:true)
            if model.historyMissing {
                Note("服务器暂时未提供历史采样，图上只显示本次打开应用后取得的读数。")
            } else {
                Note("历史来自服务器的 sysstat，采样间隔由服务器决定。图中还包含应用打开期间的读数。竖虚线表示最近一次重启，长时间没有采样会断线。时间跟随 Mac。")
            }
            Panel {
                VStack(alignment:.leading, spacing:14) {
                    TitleRow("当前资源") { Text("本次采样 " + String(format:"%.1f 秒",r.interval)).font(.callout).foregroundStyle(Paint.muted) }
                    HStack {
                        Stat(name:"1 分钟负载", value:Fmt.load(r.load[0]))
                        Stat(name:"5 分钟负载", value:Fmt.load(r.load[1]))
                        Stat(name:"15 分钟负载", value:Fmt.load(r.load[2]))
                    }
                    Divider()
                    PairRow("CPU 使用率", Fmt.percent(r.cpu) + "  ·  " + String(r.cores) + " 核")
                    PairRow("等待磁盘 I/O", Fmt.percent(r.wait))
                    PairRow("虚拟化抢占", Fmt.percent(r.steal))
                    PairRow("内存 · 使用 / 总量", "\(Fmt.mem(r.ram-r.available))  /  \(Fmt.mem(r.ram))")
                    PairRow("交换空间 · 使用 / 总量", "\(Fmt.mem(r.swap-r.swapFree))  /  \(Fmt.mem(r.swap))")
                    PairRow("根分区 · 使用 / 总量", "\(Fmt.disk(r.diskUsed))  /  \(Fmt.disk(r.disk))")
                    PairRow("普通用户可用空间", Fmt.disk(r.diskFree))
                    PairRow("文件节点使用率", r.inodes.map(Fmt.percent) ?? "—")
                    Divider()
                    Note("CPU 使用率不含空闲、I/O 等待和虚拟化抢占。内存按总量减可用量计算。磁盘使用率沿用 df 的口径，不将系统保留空间计入可用量。")
                }
            }
        }
    }
}
