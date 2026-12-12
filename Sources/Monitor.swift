import SwiftUI
import AppKit
import Combine

enum Page: String, CaseIterable, Identifiable {
    case overview = "概览", trends = "资源趋势", services = "服务状态", checks = "系统检查"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .trends: return "chart.xyaxis.line"
        case .services: return "server.rack"
        case .checks: return "checkmark.shield"
        }
    }
}

enum TimeSpan: Int, CaseIterable, Identifiable {
    case hour = 1, six = 6, day = 24
    var id: Int { rawValue }
    var title: String { "\(rawValue) 小时" }
}

enum Sampling {
    // 同时最多四个短连接，避免服务器多时把 Mac 或网关打满。
    private static let pool: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 4
        q.qualityOfService = .utility
        return q
    }()
    static func submit(_ server: ServerProfile, history: Bool,
                       finish: @escaping @MainActor (Result<Snapshot,MonitorError>, Date) -> Void) -> Operation {
        let work = BlockOperation {
            let started = Date()
            let result: Result<Snapshot,MonitorError>
            do { result = .success(try Transport.fetch(server, history:history)) }
            catch let e as MonitorError { result = .failure(e) }
            catch { result = .failure(.badData) }
            Task { @MainActor in finish(result,started) }
        }
        pool.addOperation(work)
        return work
    }
}

@MainActor final class Monitor: ObservableObject, Identifiable {
    nonisolated let id: UUID
    @Published private(set) var profile: ServerProfile
    private var pending: Operation?
    private var retired = false
    var paused: Bool { !profile.enabled }
    var name: String { profile.name }
    var enabled: Bool { profile.enabled && startTimers && !retired }
    @Published var page: Page = .overview
    @Published var span: TimeSpan {
        didSet { UserDefaults.standard.set(span.rawValue, forKey: "hours") }
    }
    @Published var rate: RefreshRate {
        didSet {
            scheduleTick()
            if failure?.retryable != false && rate != .manual && (isStale || Date().timeIntervalSince(lastAttempt) > Double(rate.rawValue)) {
                refresh()
            }
        }
    }
    @Published private(set) var snapshot: Snapshot?
    @Published private(set) var series: [Sample] = []
    @Published private(set) var failure: MonitorError?
    @Published private(set) var working = false
    @Published private(set) var isStale = false
    @Published private(set) var cooldown = false
    @Published private(set) var duration: Double = 0
    @Published private(set) var historyMissing = false
    private var lastHistory = Date.distantPast
    private var lastAttempt = Date.distantPast
    private var lastSuccess = Date.distantPast
    private var timer: Timer?
    private var awakeObserver: NSObjectProtocol?
    private var errors = 0
    private var cached: [Sample] = []
    private var live: [Sample] = []
    private var sleeping = false
    private var sleepObserver: NSObjectProtocol?
    private let startTimers: Bool

    init(_ server: ServerProfile, start: Bool = true, rate: RefreshRate = .normal) {
        self.id = server.id
        self.profile = server
        self.rate = rate
        startTimers = start
        let p = UserDefaults.standard
        span = TimeSpan(rawValue: p.integer(forKey: "hours")) ?? .day
        guard start, server.enabled else { return }
        let center = NSWorkspace.shared.notificationCenter
        awakeObserver = center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.didWake()
            }
        }
        sleepObserver = center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.willSleep() }
        }
        refresh()
    }

    func rename(_ name: String) { profile.name = name }

    func retire() {
        retired = true
        timer?.invalidate()
        pending?.cancel()
        let center = NSWorkspace.shared.notificationCenter
        if let awakeObserver { center.removeObserver(awakeObserver) }
        if let sleepObserver { center.removeObserver(sleepObserver) }
    }

    var canRefresh: Bool { enabled && !sleeping && !working && !cooldown }
    var current: Bool { !paused && snapshot != nil && !isStale && failure == nil }
    var updated: String { Fmt.clock(snapshot?.at) }
    var status: String {
        if paused { return "已暂停" }
        if failure != nil { return "连接异常" }
        if snapshot == nil { return "连接中" }
        if isStale { return "数据已过期" }
        if let s = snapshot, s.overall >= .unknown { return "在线 · \(s.issues.count) 项待查" }
        return "在线"
    }
    var overall: Level {
        if paused { return .neutral }
        if failure != nil { return .bad }
        if !current { return .unknown }
        return snapshot?.overall ?? .unknown
    }
    var needsAttention: Bool {
        !paused && (failure != nil || isStale || (current && overall >= .unknown))
    }

    func willSleep() {
        sleeping = true
        timer?.invalidate()
    }

    func didWake(now: Date = Date()) {
        sleeping = false
        expireIfNeeded(now: now)
        guard enabled else { return }
        if rate == .manual || failure?.retryable == false {
            scheduleTick()
            return
        }
        let before = lastAttempt
        Task { @MainActor [weak self] in
            try? await Task.sleep(for:.seconds(2))
            guard let self, !self.sleeping, before == self.lastAttempt, self.rate != .manual else { return }
            if self.canRefresh { self.refresh() }
            else { self.scheduleTick() }
        }
    }

    func expireIfNeeded(now: Date = Date()) {
        let age = now.timeIntervalSince(lastSuccess)
        isStale = snapshot != nil && (age < -5 || age > max(135, Double(rate.rawValue + 35)))
    }

    // 使用一次性计时器。手动模式也会让旧快照过期，但不会在后台连接服务器。
    private func scheduleTick() {
        timer?.invalidate()
        expireIfNeeded()
        guard enabled, !sleeping, !working else { return }
        let canPoll = rate != .manual && failure?.retryable != false
        if !canPoll && (isStale || snapshot == nil || failure != nil) { return }
        let retryDelay = min(600.0, Double(rate.rawValue) * pow(2.0, Double(min(max(0, errors - 1), 4))))
        let wait = canPoll ? min(retryDelay,max(1, retryDelay - Date().timeIntervalSince(lastAttempt))) :
            max(1, 136 - Date().timeIntervalSince(lastSuccess))
        let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.sleeping else { return }
                self.expireIfNeeded()
                if canPoll { self.refresh() }
            }
        }
        timer.tolerance = min(3, wait * 0.05)
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func refresh() {
        guard canRefresh else { return }
        timer?.invalidate()
        lastAttempt = Date()
        let start = lastAttempt
        let wantHistory = cached.isEmpty || start.timeIntervalSince(lastHistory) > 570 ||
            start.timeIntervalSince(lastHistory) < 0
        working = true
        cooldown = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            self?.cooldown = false
        }
        pending = Sampling.submit(profile,history:wantHistory) { [weak self] result, connected in
            guard let self, !self.retired else { return }
            self.pending = nil
            self.apply(result, started:connected)
        }
    }

    func apply(_ result: Result<Snapshot, MonitorError>, started: Date) {
        working = false
        switch result {
        case .success(let s):
            duration = max(0, Date().timeIntervalSince(started))
            lastSuccess = duration > 30 ? started : Date()
            errors = 0
            failure = nil
            if let previous = snapshot, previous.at > s.at || s.uptime < previous.uptime {
                live = []
                if s.history == nil { lastHistory = .distantPast }
            }
            if let history = s.history {
                historyMissing = history.isEmpty
                lastHistory = lastSuccess
                cached = history
            }
            live = live.filter { $0.time > s.at - 86400 && $0.time < s.at }
            if let last = live.last, s.at - last.time < 20 { live.removeLast() }
            live.append(s.sample)
            var merged: [Int:Sample] = [:]
            for p in cached where p.time >= s.at - 86400 && p.time <= s.at { merged[p.time] = p }
            for p in live { merged[p.time] = p }
            series = merged.values.sorted { $0.time < $1.time }
            snapshot = s
        case .failure(let error):
            failure = error
            errors += 1
        }
        scheduleTick()
    }

    func copySummary() {
        guard let s = snapshot else { return }
        let r = s.resources
        let message = [
            "服务器状态 · \(Fmt.full(s.at)) 本地时间" + (current ? "" : "（上次快照）"),
            "\(s.system) · \(s.kernel) · 运行 \(Fmt.duration(s.uptime))",
            "CPU \(Fmt.percent(r.cpu)) · 内存 \(Fmt.percent(r.memoryPercent)) · 磁盘 \(Fmt.whole(r.diskPercent))",
            "受监测的服务 \(s.units.count) 项 · 系统失败单元 \(Fmt.integer(s.checks.failed))",
            s.issues.isEmpty ? "本次检查未发现异常" : "\(s.issues.count) 项待查"
        ].joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(message, forType: .string)
    }
}
