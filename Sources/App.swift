import SwiftUI
import AppKit
import Combine

// 让状态栏按钮和窗口菜单使用同一份快照。关闭详情时继续显示菜单栏。
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var subscription: AnyCancellable?
    private var openWindow: (() -> Void)?
    private weak var fleet: Fleet?
    weak var dashboard: NSWindow?

    func install(model: Fleet, open: @escaping () -> Void) {
        self.openWindow = open
        guard statusItem == nil else { return }
        self.fleet = model
        let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        statusItem = item
        if let button = item.button {
            button.imagePosition = .imageLeading
            button.imageScaling = .scaleProportionallyDown
            button.font = .monospacedDigitSystemFont(ofSize:12,weight:.medium)
            button.target = self
            button.action = #selector(togglePanel)
            button.setAccessibilityLabel("服务器状态")
        }
        popover.behavior = .transient
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let menu = StatusMenu(fleet:model, open:{ [weak self] page in self?.show(page) })
        let controller = NSHostingController(rootView:menu)
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
        update()
        subscription = model.objectWillChange.receive(on:RunLoop.main).sink { [weak self] _ in
            self?.update()
        }
    }

    private func update() {
        guard let model = fleet, let button = statusItem?.button else { return }
        let title = model.barText
        button.title = title.isEmpty ? "" : " " + title
        let image = NSImage(systemSymbolName:model.barSymbol,accessibilityDescription:"服务器状态")
        image?.isTemplate = true
        button.image = image
        button.toolTip = "\(model.countText) · \(model.attention) 台待查 · " + (model.focused?.name ?? "ServerLens")
    }

    @objc func togglePanel() {
        if popover.isShown { popover.performClose(nil); return }
        guard let button = statusItem?.button else { return }
        if let view = popover.contentViewController?.view {
            popover.contentSize = view.fittingSize
        }
        if button.window?.screen != nil {
            popover.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)
        } else if let view = dashboard?.contentView {
            // 小屏菜单栏被其他图标占满时，也允许通过窗口菜单打开速览。
            let box = NSRect(x:view.bounds.midX,y:view.bounds.maxY - 60,width:1,height:1)
            popover.show(relativeTo:box,of:view,preferredEdge:.minY)
        }
        popover.contentViewController?.view.window?.makeKey()
    }

    func show(_ page: Route) {
        if popover.isShown { popover.performClose(nil) }
        if case .server(let id) = page, let m = fleet?.servers.first(where:{ $0.id == id }) {
            fleet?.select(m)
        } else {
            if page == .all { fleet?.filter = .all; fleet?.search = "" }
            fleet?.route = page
        }
        if let w = dashboard, w.isVisible || w.isMiniaturized {
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
        } else {
            openWindow?()
        }
        NSApp.activate(ignoringOtherApps:true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender:NSApplication, hasVisibleWindows flag:Bool) -> Bool {
        if !flag && openWindow != nil { show(.all); return false }
        return true
    }
}

private struct WindowProbe: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void
    final class Tracker: NSView {
        var callback: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { callback?(window) }
        }
    }
    func makeNSView(context: Context) -> Tracker {
        let view = Tracker(); view.callback = onWindow; return view
    }
    func updateNSView(_ view: Tracker, context: Context) { view.callback = onWindow }
}

private struct RootView: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var model: Fleet
    let delegate: AppDelegate
    var body: some View {
        ServerWindow(fleet:model)
            .background(WindowProbe { [weak delegate] window in delegate?.dashboard = window }.frame(width:0,height:0))
            .onAppear {
                let action = openWindow
                delegate.install(model:model) { action(id:"server") }
            }
    }
}

@main
struct ServerLensApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = Fleet(demo:CommandLine.arguments.contains("--demo"))

    var body: some Scene {
        WindowGroup("服务器状态",id:"server") {
            RootView(model:model,delegate:delegate)
        }
        .defaultSize(width:1040,height:750)
        .commands {
            CommandGroup(replacing:.newItem) {
                Button("全部服务器") { delegate.show(.all) }
                    .keyboardShortcut("1",modifiers:.command)
                Button("添加服务器…") { delegate.show(.all); model.edit() }
                    .keyboardShortcut("n",modifiers:.command).disabled(!model.editable)
                Button("菜单栏速览") { delegate.togglePanel() }
                    .keyboardShortcut("m",modifiers:[.command,.shift])
                Divider()
                Button("立即刷新") { model.refresh() }
                    .keyboardShortcut("r",modifiers:.command).disabled(!model.canRefresh)
            }
            CommandGroup(replacing:.appSettings) {
                Button("偏好设置…") { delegate.show(.settings) }.keyboardShortcut(",",modifiers:.command)
            }
            CommandGroup(replacing:.help) {
                Button("复制服务器状态摘要") { model.selected?.copySummary() }.disabled(model.demo || model.selected?.snapshot == nil)
            }
        }
    }
}
