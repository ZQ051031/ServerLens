import Foundation

enum Fmt {
    private static let local = TimeZone.autoupdatingCurrent
    private static let locale = Locale(identifier: "en_US_POSIX")
    static let dash = "—"
    static func integer(_ value: Int?) -> String { value.map(String.init) ?? dash }
    static func percent(_ value: Double) -> String { String(format: "%.1f%%", locale: locale, value) }
    static func whole(_ value: Double) -> String { String(format: "%.0f%%", locale: locale, value) }
    static func load(_ value: Double) -> String { String(format: "%.2f", locale: locale, value) }
    static func mem(_ value: Int?) -> String {
        guard let value else { return dash }
        let n = Double(value) / 1_048_576
        if value > 0 && n < 1 { return "<1 MiB" }
        if n < 1024 { return String(format: "%.0f MiB", locale: locale, n) }
        return String(format: "%.2f GiB", locale: locale, n / 1024)
    }
    static func disk(_ value: Int) -> String {
        String(format: "%.2f GB", locale: locale, Double(value) / 1e9)
    }
    static func bytes(_ value: Int?) -> String {
        guard let value else { return dash }
        let labels = ["B", "KB", "MB", "GB", "TB"]
        var unit = 0, n = Double(value)
        while n >= 1000 && unit < labels.count - 1 { n /= 1000; unit += 1 }
        return String(format: unit == 0 || n >= 100 ? "%.0f" : "%.1f", locale: locale, n) + " " + labels[unit]
    }
    static func rate(_ value: Int?) -> String { value == nil ? dash : bytes(value) + "/s" }
    static func duration(_ seconds: Int?) -> String {
        guard let n = seconds, n >= 0 else { return dash }
        let d = n / 86400, h = n / 3600 % 24, m = n / 60 % 60
        if d > 0 { return "\(d) 天 \(h) 小时" }
        if h > 0 { return "\(h) 小时 \(m) 分" }
        if m > 0 { return "\(m) 分钟" }
        return "\(n) 秒"
    }
    private static func make(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = local
        f.dateFormat = format
        return f
    }
    private static let clockFmt = make("HH:mm:ss")
    private static let hourFmt = make("HH:mm")
    private static let dayFmt = make("M 月 d 日 HH:mm")
    private static let fullFmt = make("MM-dd HH:mm:ss")
    private static func render(_ stamp: Int?, _ f: DateFormatter) -> String {
        guard let stamp, stamp > 0 else { return dash }
        return f.string(from: Date(timeIntervalSince1970: TimeInterval(stamp)))
    }
    static func clock(_ stamp: Int?) -> String { render(stamp, clockFmt) }
    static func hour(_ stamp: Int?) -> String { render(stamp, hourFmt) }
    static func date(_ stamp: Int?) -> String { render(stamp, dayFmt) }
    static func full(_ stamp: Int?) -> String { render(stamp, fullFmt) }
    static func brief(_ stamp: Int?, at: Int) -> String {
        guard let stamp else { return dash }
        var c = Calendar(identifier: .gregorian); c.timeZone = local
        let now = Date(timeIntervalSince1970: Double(at)), t = Date(timeIntervalSince1970: Double(stamp))
        if c.isDate(now, inSameDayAs: t) { return "今天 " + hour(stamp) }
        if c.isDate(now.addingTimeInterval(-86400), inSameDayAs: t) { return "昨天 " + hour(stamp) }
        return date(stamp)
    }
}

enum RefreshRate: Int, CaseIterable, Identifiable {
    case fast = 30, normal = 60, relaxed = 120, slow = 300, manual = 0
    var id: Int { rawValue }
    var label: String {
        switch self {
        case .fast: return "每 30 秒"
        case .normal: return "每分钟"
        case .relaxed: return "每 2 分钟"
        case .slow: return "每 5 分钟"
        case .manual: return "仅手动"
        }
    }
}

enum BarMetric: String, CaseIterable, Identifiable {
    case online = "在线数", cpu = "CPU", ram = "内存", disk = "磁盘", icon = "仅图标"
    var id: String { rawValue }
    func text(_ s: Snapshot) -> String {
        switch self {
        case .cpu: return Fmt.whole(s.resources.cpu)
        case .ram: return Fmt.whole(s.resources.memoryPercent)
        case .disk: return Fmt.whole(s.resources.diskPercent)
        case .online, .icon: return ""
        }
    }
    var symbol: String {
        switch self {
        case .online: return "server.rack"
        case .cpu, .icon: return "waveform.path.ecg"
        case .ram: return "memorychip"
        case .disk: return "internaldrive"
        }
    }
}
