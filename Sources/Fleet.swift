import Foundation
import Combine
import SwiftUI

enum Route: Hashable {
    case all, server(UUID), settings
}

struct EditorTarget: Identifiable {
    let id = UUID()
    let original: ServerProfile?
}

enum ServerFilter: String, CaseIterable, Identifiable {
    case all = "全部", online = "在线", attention = "待查", paused = "暂停"
    var id: String { rawValue }

    @MainActor func matches(_ m: Monitor) -> Bool {
        switch self {
        case .all: return true
        case .online: return m.current
        case .attention: return m.needsAttention
        case .paused: return m.paused
        }
    }
}

@MainActor final class Fleet: ObservableObject {
    @Published private(set) var servers: [Monitor] = []
    @Published var route: Route = .all
    @Published var editor: EditorTarget?
    @Published var removal: ServerProfile?
    @Published var filter: ServerFilter = .all
    @Published var search = ""
    @Published var notice: String?
    @Published private(set) var loadError: String?
    @Published private(set) var demo = false
    @Published var focusedID: UUID? {
        didSet { if persistent && !demo { defaults.set(focusedID?.uuidString, forKey:"focus") } }
    }
    @Published var rate: RefreshRate {
        didSet {
            if persistent && !demo { defaults.set(rate.rawValue, forKey:"interval") }
            servers.forEach { $0.rate = rate }
        }
    }
    @Published var metric: BarMetric {
        didSet { if persistent && !demo { defaults.set(metric.rawValue, forKey:"barMetric") } }
    }
    let store: ProfileStore
    private let defaults: UserDefaults
    private let persistent: Bool
    private let start: Bool
    private var subscriptions = Set<AnyCancellable>()

    init(store: ProfileStore = .standard, start: Bool = true, demo: Bool = false,
         defaults: UserDefaults = .standard, persistent: Bool = true) {
        self.store = store
        self.defaults = defaults
        self.persistent = persistent
        self.start = start
        self.rate = RefreshRate(rawValue:(defaults.object(forKey:"interval") as? Int) ?? 60) ?? .normal
        self.metric = BarMetric(rawValue:defaults.string(forKey:"barMetric") ?? "") ?? .online
        self.focusedID = defaults.string(forKey:"focus").flatMap(UUID.init(uuidString:))
        if demo { showDemo() } else { reload() }
    }

    func reload() {
        route = .all
        search = ""
        filter = .all
        demo = false
        focusedID = defaults.string(forKey:"focus").flatMap(UUID.init(uuidString:))
        do {
            let items = try store.load()
            loadError = nil
            install(items)
        } catch {
            loadError = error.localizedDescription
            install([])
        }
    }

    func showDemo() {
        demo = true
        route = .all
        search = ""
        filter = .all
        install(Examples.profiles)
        Examples.populate(servers)
    }

    private func install(_ profiles: [ServerProfile]) {
        subscriptions.removeAll()
        let old = servers
        servers = profiles.map { item in
            if let before = old.first(where:{ $0.id == item.id }),
               before.profile.connection == item.connection,
               before.profile.services == item.services,
               before.profile.enabled == item.enabled {
                if before.name != item.name { before.rename(item.name) }
                return before
            }
            return Monitor(item,start:start && !demo,rate:rate)
        }
        for m in old where !servers.contains(where: { $0 === m }) { m.retire() }
        if !servers.contains(where:{ $0.id == focusedID }) { focusedID = servers.first?.id }
        if case .server(let id) = route, !servers.contains(where: { $0.id == id }) { route = .all }
        for m in servers {
            m.objectWillChange.receive(on:RunLoop.main).sink { [weak self] _ in
                self?.objectWillChange.send()
            }.store(in:&subscriptions)
        }
    }

    var selected: Monitor? {
        guard case .server(let id) = route else { return nil }
        return servers.first { $0.id == id }
    }
    var focused: Monitor? { servers.first { $0.id == focusedID } ?? servers.first }
    var visible: [Monitor] {
        let q = search.trimmingCharacters(in:.whitespacesAndNewlines)
        return servers.filter { filter.matches($0) && (q.isEmpty || $0.name.localizedCaseInsensitiveContains(q)) }
    }
    var online: Int { servers.filter(\.current).count }
    var attention: Int { servers.filter(\.needsAttention).count }
    var active: Int { servers.filter { !$0.paused }.count }
    var busy: Bool { servers.contains(where:\.working) }
    var editable: Bool { loadError == nil && !demo }
    var canRefresh: Bool { selected?.canRefresh ?? servers.contains(where:\.canRefresh) }
    var barText: String {
        if demo { return "示例" }
        guard loadError == nil, !servers.isEmpty else { return "" }
        if metric == .online { return active == 0 ? "" : "\(online)/\(active)" }
        guard let m = focused, m.current, let s = m.snapshot else { return "" }
        return metric.text(s)
    }
    var countText: String { active == 0 ? (servers.isEmpty ? "暂无主机" : "全部暂停") : "\(online)/\(active) 在线" }
    var barSymbol: String {
        if loadError != nil || attention > 0 { return "exclamationmark.triangle" }
        if active == 0 && !servers.isEmpty { return "pause.circle" }
        if active > 0 && online == 0 && busy { return "ellipsis.circle" }
        return metric.symbol
    }

    func select(_ m: Monitor, page: Page = .overview) {
        focusedID = m.id
        m.page = page
        route = .server(m.id)
    }

    func refresh() {
        if let selected { selected.refresh() }
        else { refreshAll() }
    }
    func refreshAll() {
        for m in servers where m.canRefresh { m.refresh() }
    }

    func edit(_ m: Monitor? = nil) {
        guard editable else { return }
        editor = EditorTarget(original:m?.profile)
    }

    func save(_ item: ServerProfile) throws {
        guard editable else { throw ProfileError.unsafe }
        let original = servers.map(\.profile)
        var next = original
        let adding: Bool
        if let i = next.firstIndex(where:{ $0.id == item.id }) {
            next[i] = item
            adding = false
        } else {
            next.append(item)
            adding = true
        }
        try store.save(next,replacing:original)
        install(next)
        if adding { route = .all; filter = .all; search = "" }
    }

    func toggle(_ m: Monitor) {
        var item = m.profile
        item.enabled.toggle()
        do { try save(item) } catch { notice = error.localizedDescription }
    }

    func remove(_ id: UUID) {
        guard editable else { return }
        let original = servers.map(\.profile)
        let next = original.filter { $0.id != id }
        do {
            try store.save(next,replacing:original)
            install(next)
            filter = .all
            search = ""
        } catch { notice = error.localizedDescription }
    }
}
