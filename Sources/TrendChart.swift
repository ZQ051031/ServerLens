import SwiftUI

enum ChartKind { case resources, network }

struct GraphData {
    let kind: ChartKind
    let start, end, boot: Int
    let points: [Sample]
    let upper: Double
    var primary: Color { kind == .resources ? Paint.blue : Paint.teal }
    var secondary: Color { kind == .resources ? Paint.indigo : Paint.blue }
    var firstName: String { kind == .resources ? "CPU" : "接收" }
    var secondName: String { kind == .resources ? "内存" : "发送" }
    var left: CGFloat { kind == .resources ? 38 : 75 }
    init(kind: ChartKind, span: TimeSpan, snap: Snapshot, all: [Sample]) {
        self.kind = kind; self.end = snap.at; self.boot = snap.at - snap.uptime
        let first = snap.at - span.rawValue * 3600
        self.start = first
        points = all.filter { $0.time >= first && $0.time <= snap.at }
        if kind == .resources { upper = 100 }
        else {
            let maxRate = points.map { max($0.download ?? 0, $0.upload ?? 0) }.max() ?? 0
            let peak = Double(max(1000, maxRate))
            let scale = pow(10.0, floor(log10(peak)))
            upper = ceil(peak / scale * 2) * scale / 2
        }
    }
    func value(_ point: Sample, second: Bool) -> Double? {
        if kind == .resources { return second ? point.ram : point.cpu }
        return (second ? point.upload : point.download).map(Double.init)
    }
    func x(_ t: Int, _ width: CGFloat) -> CGFloat {
        left + CGFloat(t - start) / CGFloat(end - start) * max(1, width - left - 17)
    }
    func text(_ value: Double?) -> String {
        guard let value else { return Fmt.dash }
        return kind == .resources ? Fmt.percent(value) : Fmt.rate(Int(min(value, 1e17)))
    }
    func axis(_ value: Double) -> String {
        kind == .resources ? Fmt.whole(value) : Fmt.rate(Int(min(value, 1e17)))
    }
    func nearest(x position: CGFloat, width: CGFloat) -> Sample? {
        guard position >= left, position <= width - 8 else { return nil }
        let time = Double(start) + (position-left) / max(1, width-left-17) * Double(end-start)
        return points.min { abs(Double($0.time)-time) < abs(Double($1.time)-time) }
    }
    func segments(second: Bool, size: CGSize) -> [[CGPoint]] {
        var groups: [[CGPoint]] = []
        var group: [CGPoint] = []
        var last: Int?
        for p in points {
            // 重启、较长的采样缺口和缺失值都断开，不在两点之间补造正常读数。
            let breakHere = last.map { (p.time - $0 > 1250) || ($0 < boot && p.time >= boot) } ?? false
            let v = value(p, second: second)
            if (breakHere || v == nil) && !group.isEmpty {
                groups.append(group); group = []
            }
            if let v {
                group.append(CGPoint(x: x(p.time, size.width),
                                     y: 9 + (size.height-36) * (1 - min(1,max(0,v/upper)))))
            }
            last = p.time
        }
        if !group.isEmpty { groups.append(group) }
        return groups
    }
}

struct ChartHeader: View {
    let graph: GraphData
    var body: some View {
        HStack(spacing: 14) {
            ForEach([false,true], id: \.self) { second in
                HStack(spacing: 5) {
                    Circle().fill(second ? graph.secondary : graph.primary).frame(width: 7,height: 7)
                    Text(second ? graph.secondName : graph.firstName)
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.muted)
                }
            }
        }.fixedSize()
    }
}

struct SpanSelector: View {
    @ObservedObject var model: Monitor
    var body: some View {
        Picker("时段", selection: $model.span) {
            ForEach(TimeSpan.allCases) { Text($0.title).tag($0) }
        }.pickerStyle(.segmented).labelsHidden().frame(width: 206)
    }
}

struct TrendChart: View {
    let graph: GraphData
    @LocalState private var cursor: CGFloat? = nil
    @Environment(\.colorSchemeContrast) private var contrast

    func draw(_ ctx: inout GraphicsContext, size: CGSize, active: Sample?) {
        let left = graph.left, top = CGFloat(9), bottom = size.height - 27, right = size.width - 17
        guard right > left, bottom > top else { return }
        let labelFont = Font.system(size: 10.5, weight: .regular).monospacedDigit()
        let lines = contrast == .increased ? Paint.muted : Paint.line
        for i in 0...4 {
            let v = Double(i)/4
            let y = bottom - (bottom-top)*v
            let label = Text(graph.axis(v * graph.upper)).font(labelFont).foregroundColor(Paint.muted)
            ctx.draw(label, at: CGPoint(x: left - 8, y: y), anchor: .trailing)
            var line = Path()
            line.move(to: CGPoint(x: left, y: y)); line.addLine(to: CGPoint(x: right, y: y))
            ctx.stroke(line, with:.color(lines), style: StrokeStyle(lineWidth: 0.75, dash: i == 0 ? [] : [3, 4]))
        }
        for i in 0...6 {
            let time = graph.start + (graph.end - graph.start)*i/6
            let label = Text(Fmt.hour(time)).font(labelFont).foregroundColor(Paint.muted)
            ctx.draw(label, at: CGPoint(x: graph.x(time, size.width), y: size.height-7))
        }
        if graph.boot > graph.start && graph.boot < graph.end {
            let x = graph.x(graph.boot, size.width)
            var path = Path()
            path.move(to: CGPoint(x:x, y:top)); path.addLine(to: CGPoint(x:x, y:bottom))
            ctx.stroke(path, with: .color(Paint.muted.opacity(0.58)), style: StrokeStyle(lineWidth:1, dash:[4,4]))
            let label = Text("重启").font(.system(size:10, weight:.medium)).foregroundColor(Paint.muted)
            let anchor: UnitPoint = x > right-35 ? .trailing : .leading
            ctx.draw(label, at: CGPoint(x:x + (x > right-35 ? -5 : 5), y:top), anchor: anchor)
        }
        for second in [true,false] {
            let color = second ? graph.secondary : graph.primary
            for segment in graph.segments(second:second, size:size) {
                guard let start = segment.first, let end = segment.last else { continue }
                if segment.count > 1 {
                    var curve = Path()
                    curve.move(to: start)
                    for p in segment.dropFirst() { curve.addLine(to: p) }
                    var fill = curve
                    fill.addLine(to: CGPoint(x:end.x,y:bottom))
                    fill.addLine(to: CGPoint(x:start.x,y:bottom))
                    fill.closeSubpath()
                    ctx.fill(fill, with:.linearGradient(Gradient(colors:[color.opacity(0.16),color.opacity(0.015)]),
                                                       startPoint:CGPoint(x:0,y:top),endPoint:CGPoint(x:0,y:bottom)))
                    ctx.stroke(curve, with:.color(color), style:StrokeStyle(lineWidth:second ? 1.9 : 2,
                                                                           lineCap:.round,lineJoin:.round))
                }
                if segment.count == 1 || end.x > right-1 {
                    dot(&ctx, at:end, color:color)
                }
            }
        }
        if let p = active {
            let x = graph.x(p.time,size.width)
            var guide = Path()
            guide.move(to: CGPoint(x:x,y:top)); guide.addLine(to: CGPoint(x:x,y:bottom))
            ctx.stroke(guide, with:.color(Paint.muted.opacity(0.6)), lineWidth: 1)
            for second in [false,true] {
                if let v = graph.value(p,second:second) {
                    dot(&ctx,at:CGPoint(x:x,y:bottom-(bottom-top)*v/graph.upper),
                        color: second ? graph.secondary : graph.primary)
                }
            }
        }
    }
    func dot(_ ctx: inout GraphicsContext, at point: CGPoint, color: Color) {
        let path = Path(ellipseIn: CGRect(x:point.x-3.8,y:point.y-3.8,width:7.6,height:7.6))
        ctx.fill(path,with:.color(color)); ctx.stroke(path,with:.color(Paint.panel),lineWidth:1.5)
    }
    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let selected = cursor.flatMap { graph.nearest(x:$0, width:width) }
            ZStack(alignment:.topLeading) {
                Canvas { ctx, size in draw(&ctx,size:size,active:selected) }
                if graph.points.count < 2 {
                    Text("等待更多采样").foregroundStyle(Paint.muted).font(.callout)
                        .frame(maxWidth:.infinity, maxHeight:.infinity)
                }
                if let selected {
                    let x = graph.x(selected.time, width)
                    let pos = x + 170 > width ? x - 164 : x + 12
                    VStack(alignment:.leading,spacing:5) {
                        Text(Fmt.full(selected.time)).fontWeight(.semibold)
                        ForEach([false,true],id:\.self) { second in
                            HStack(spacing:5) {
                                Circle().fill(second ? graph.secondary : graph.primary).frame(width:6,height:6)
                                Text(second ? graph.secondName : graph.firstName)
                                Spacer()
                                Text(graph.text(graph.value(selected,second:second)))
                            }
                        }
                    }.font(.system(size:11.5)).monospacedDigit().foregroundStyle(Paint.text)
                        .padding(11).frame(width:152)
                        .background(Paint.panel, in: RoundedRectangle(cornerRadius:10))
                        .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(Paint.line))
                        .shadow(color:.black.opacity(0.12),radius:6,y:2)
                        .offset(x:max(0,pos),y:4).allowsHitTesting(false)
                }
            }.contentShape(Rectangle()).onContinuousHover { phase in
                switch phase {
                case .active(let location): cursor = location.x
                case .ended: cursor = nil
                }
            }
        }
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("\(graph.firstName)与\(graph.secondName)趋势，共 \(graph.points.count) 个采样点")
    }
}
