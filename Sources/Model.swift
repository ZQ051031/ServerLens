import Foundation

// 采集结果只包含计数、时间与运行信息，不把服务自己的数据文件传回 Mac。
struct Sample: Codable, Equatable, Identifiable {
    let time: Int
    let cpu: Double
    let ram: Double
    let download: Int?
    let upload: Int?
    var id: Int { time }
}

struct Resources: Codable {
    let cpu, wait, steal: Double
    let cores: Int
    let load: [Double]
    let ram, available, swap, swapFree: Int
    let disk, diskUsed, diskFree: Int
    let inodes: Double?
    let download, upload, received, sent: Int?
    let interface: String?
    let interval: Double

    var memoryPercent: Double { 100 * Double(ram - available) / Double(max(1, ram)) }
    var swapPercent: Double { 100 * Double(swap - swapFree) / Double(max(1, swap)) }
    // 与 df 的 Use% 一致，分母不包括 ext4 的保留空间。
    var diskPercent: Double {
        ceil(100 * Double(diskUsed) / max(1, Double(diskUsed) + Double(diskFree)))
    }
}

struct ServiceState: Codable {
    let state, sub, mode: String?
    let pid, restarts, memory, since, started, finished: Int?
    let ok: Bool?
    var active: Bool { state == "active" }
    func age(_ uptime: Int) -> Int? {
        guard active, let since, since > 0 else { return nil }
        return max(0, uptime - since / 1_000_000)
    }
}

struct Checks: Codable {
    let systemd: Bool?
    let failed: Int?
    let synced: Bool?
}

enum Level: Int, Comparable {
    case good, neutral, unknown, warning, bad
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    var title: String {
        switch self {
        case .good: return "正常"
        case .neutral: return "待命"
        case .unknown: return "未确认"
        case .warning: return "需关注"
        case .bad: return "异常"
        }
    }
    var symbol: String {
        switch self {
        case .good: return "checkmark.circle.fill"
        case .neutral: return "pause.circle.fill"
        case .unknown: return "questionmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .bad: return "exclamationmark.circle.fill"
        }
    }
}

struct Finding: Identifiable {
    let title: String
    let detail: String
    let level: Level
    var id: String { title }
    init(_ title: String, _ detail: String, _ level: Level) {
        self.title = title; self.detail = detail; self.level = level
    }
}

struct Snapshot: Codable {
    let schema, at, uptime: Int
    let system, kernel: String
    let resources: Resources
    let units: [String: ServiceState]
    let checks: Checks
    let history: [Sample]?

    static func parse(_ data: Data) throws -> Self {
        guard data.count < 262144 else { throw MonitorError.badData }
        let snap = try JSONDecoder().decode(Self.self, from: data)
        let r = snap.resources
        guard snap.schema == 1, (1_500_000_000...4_500_000_000).contains(snap.at),
              (0...3_000_000_000).contains(snap.uptime), r.ram > 0, r.disk > 0, r.cores > 0,
              r.available >= 0, r.available <= r.ram, r.swapFree >= 0, r.swapFree <= r.swap,
              (0...r.disk).contains(r.diskFree), (0...r.disk).contains(r.diskUsed),
              (0...100).contains(r.cpu), r.load.count == 3, r.interval > 0,
              r.load.allSatisfy({ $0.isFinite && $0 >= 0 && $0 < 1e9 }),
              (0...100).contains(r.wait), (0...100).contains(r.steal),
              [r.download,r.upload,r.received,r.sent].allSatisfy({ ($0 ?? 0) >= 0 }),
              snap.units.allSatisfy({
                  $0.key.utf8.count <= 96 && ($0.value.since ?? 0) >= 0 &&
                  ($0.value.memory ?? 0) >= 0 && ($0.value.restarts ?? 0) >= 0
              }),
              (snap.checks.failed ?? 0) >= 0,
              snap.system.count <= 64, snap.units.count <= 32, snap.at >= snap.uptime, snap.kernel.allSatisfy({ !$0.isNewline }), snap.system.allSatisfy({ !$0.isNewline }), snap.kernel.count < 100, (snap.history?.count ?? 0) <= 288,
              snap.history?.allSatisfy({ max(0, snap.at - 90_000) <= $0.time && $0.time <= snap.at
                   && (0...100).contains($0.ram) && (0...100).contains($0.cpu) }) ?? true
        else { throw MonitorError.badData }
        return snap
    }

    var sample: Sample {
        Sample(time: at, cpu: resources.cpu, ram: resources.memoryPercent,
               download: resources.download, upload: resources.upload)
    }

    func serviceLevel(_ name: String) -> Level {
        guard let unit = units[name] else { return .unknown }
        guard let state = unit.state else { return .unknown }
        if unit.active { return .good }
        if state == "activating" || state == "reloading" { return .warning }
        return .bad
    }

    var capacity: [Finding] {
        let r = resources
        let ramWarning = r.available < 190 * 1_048_576 || r.memoryPercent >= 90
        return [
            Finding("处理器", "本次采样 \(Fmt.percent(r.cpu)) · 1 分钟负载 \(Fmt.load(r.load[0]))",
                    r.cpu >= 90 && r.load[0] >= Double(r.cores) ? .warning : .good),
            Finding("可用内存", Fmt.mem(r.available) + " 可用", ramWarning ? .warning : .good),
            Finding("根分区", "已用 " + Fmt.whole(r.diskPercent) + " · 可用 " + Fmt.disk(r.diskFree),
                    r.diskPercent >= 95 ? .bad : r.diskPercent >= 85 ? .warning : .good)
        ]
    }

    var infrastructure: [Finding] {
        var items: [Finding] = []
        if checks.systemd == false {
            items.append(Finding("服务管理器", "未启用 systemd，跳过单元统计", .neutral))
        } else if let n = checks.failed {
            items.append(Finding("系统失败单元", "\(n) 个失败单元", n > 0 ? .warning : .good))
        } else {
            items.append(Finding("系统失败单元", "未能读取 systemd 状态", .unknown))
        }
        if let synced = checks.synced {
            items.append(Finding("时间同步", synced ? "系统时间已同步" : "时间未同步", synced ? .good : .warning))
        } else {
            items.append(Finding("时间同步", "系统未提供同步状态", .neutral))
        }
        return items
    }

    var business: [Finding] {
        units.keys.sorted().map { name in
            let level = serviceLevel(name)
            let text = units[name]?.state ?? "未找到或无权读取"
            return Finding(name, text, level)
        }
    }

    var issues: [Finding] {
        (capacity + business + infrastructure).filter { $0.level >= .unknown }.sorted { $0.level > $1.level }
    }
    var overall: Level { issues.first?.level ?? .good }
}
