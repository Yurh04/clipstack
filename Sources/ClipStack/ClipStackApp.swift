import SwiftUI
import AppKit
import ClipStackCore
import KeyboardShortcuts

@main
struct ClipStackApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings { ClipStackSettingsView() }
    }
}

// MARK: - AppDelegate

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private static let windowOriginDefaultsKey = "ClipStack.windowOrigin"
    private static let ballOriginDefaultsKey = "ClipStack.ballOrigin"

    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var window: NSWindow?
    private var islandWindow: NSWindow?
    private let islandPresentation = DynamicIslandPresentation()
    private var islandInteraction = DynamicIslandInteraction()
    private var islandExpansionTask: Task<Void, Never>?
    private var islandExpansionCancellationTask: Task<Void, Never>?
    private var islandCollapseTask: Task<Void, Never>?
    private var islandInteractionProtectedUntil = Date.distantPast
    private var islandActivatedApplication = false
    private var islandScreen: NSScreen?
    private var islandEventMonitors: [Any] = []
    private var islandProximityTimer: Timer?
    private var islandScreenObserver: NSObjectProtocol?
    private var ballWindow: NSWindow?
    private var prewarmWindow: NSWindow?
    private var ballPanelGraceUntil = Date.distantPast
    private var ballDragStartBallOrigin: NSPoint?
    private var ballDragStartPanelOrigin: NSPoint?
    private var historyStore: HistoryStore!
    private var imageStorage: ImageStorage!
    private var clipboardMonitor: ClipboardMonitor!
    private var deletionCleanupTask: Task<Void, Never>?
    private var pasteQueue = SequentialPasteQueue()
    private var lastSequencePaste = Date.distantPast
    private var pasteService: PasteService!

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 仅作为菜单栏应用运行：不显示 Dock 图标和 App 切换器图标。
        NSApp.setActivationPolicy(.accessory)

        let dbPath = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClipStack", isDirectory: true)
            .appendingPathComponent("history.db")
            .path
        imageStorage = ImageStorage(storageDirectory: ImageStorage.defaultDirectory())
        do {
            historyStore = try HistoryStore(path: dbPath, maxItems: 500)
            Task {
                do { try await ClipboardPipeline.shared.bootstrap(store: historyStore, storage: imageStorage) }
                catch { AppSettings.shared.message = "启动整理失败：\(error.localizedDescription)" }
            }
        } catch {
            fatalError("初始化数据库失败: \(error)")
        }
        clipboardMonitor = ClipboardMonitor(store: historyStore, imageStorage: imageStorage)
        pasteService = PasteService(imageStorage: imageStorage)

        if !PasteService.hasAccessibilityPermission {
            PasteService.requestAccessibilityPermission()
        }
        clipboardMonitor.start()
        let store = historyStore!, storage = imageStorage!
        deletionCleanupTask = Task {
            var revision: Int?
            var nextDeadline: Date?
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(1))
                    let currentRevision = try store.changeCount()
                    if currentRevision != revision {
                        nextDeadline = try store.nextDeletionDeadline()
                        revision = currentRevision
                    }
                    if let deadline = nextDeadline, deadline <= Date() {
                        try await ClipboardPipeline.shared.finalizeDeletions(store: store, storage: storage)
                        nextDeadline = try store.nextDeletionDeadline()
                        revision = try store.changeCount()
                    }
                } catch is CancellationError { return }
                catch { AppSettings.shared.message = "删除清理失败：\(error.localizedDescription)" }
            }
        }

        // 菜单栏图标
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = ClipStackIcon.menuBarImage()
            button.action = #selector(statusClicked)
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "ClipStack · 左键打开，右键设置"
        }
        AppSettings.shared.onPauseChange = { [weak self] paused in
            if paused { self?.clipboardMonitor.stop() }
            else { self?.clipboardMonitor.start() }
            self?.statusItem.button?.appearsDisabled = paused
        }
        AppSettings.shared.onMaintenance = { [weak self] in self?.performMaintenance() }
        AppSettings.shared.onStorageRefresh = { [weak self] in self?.refreshStorageSummary() }
        AppSettings.shared.onClearHistory = { [weak self] includingFavorites in self?.clearHistory(includingFavorites: includingFavorites) }
        AppSettings.shared.onClearCache = { [weak self] in self?.clearRegenerableCaches() }
        AppSettings.shared.onPanelModeChange = { [weak self] mode in self?.applyPanelMode(mode) }

        AppSettings.shared.onStartSequence = { [weak self] ids in
            guard let self, !ids.isEmpty else { return }
            self.pasteQueue.start(ids: ids)
            AppSettings.shared.sequenceActive = true
            self.updateSequenceStatus()
            self.closeWindow()
            self.pasteService.restorePreviousApplication()
        }
        AppSettings.shared.onStopSequence = { [weak self] in self?.stopSequence() }
        KeyboardShortcuts.onKeyUp(for: .pasteNext) { [weak self] in self?.pasteNextInSequence() }

        // 全局快捷键 ⌘⌃J
        KeyboardShortcuts.onKeyUp(for: .togglePanel) { [weak self] in
            self?.toggleWindow()
        }

        if AppSettings.shared.panelMode == .island {
            _ = ensureIslandWindow()
            islandWindow?.orderFrontRegardless()
            refreshIslandPointerState()
        } else {
            // 面板首次显示要对 SwiftUI 内容做冷渲染（实测 ~400ms）。启动时
            // 在屏幕外全透明渲染一次，之后打开面板可以立即显示。
            prewarmPanelWindow()
            if AppSettings.shared.panelMode == .ball {
                showBall()
            }
        }
    }

    /// 屏幕外预热面板窗口，消除首次打开的冷渲染延迟。
    private func prewarmPanelWindow() {
        let w = ensureFloatingWindow()
        prewarmWindow = w
        w.alphaValue = 0
        w.orderFrontRegardless()
        DispatchQueue.main.async { [weak self] in
            // 只有预热窗口还在等待时才撤下；期间用户真的打开了面板的话，
            // prewarmWindow 已被置空，这里不会动它。
            guard let self, self.prewarmWindow === w else { return }
            self.prewarmWindow = nil
            w.orderOut(nil)
        }
    }

    private func updateSequenceStatus() {
        AppSettings.shared.sequenceNextID = pasteQueue.nextID
        let status = "顺序粘贴 \(pasteQueue.position)/\(pasteQueue.ids.count) · ⌘⌃V 下一条"
        AppSettings.shared.sequenceStatus = status
        statusItem.button?.title = " \(pasteQueue.position)/\(pasteQueue.ids.count)"
        statusItem.button?.toolTip = status
    }

    @objc private func stopSequence() {
        pasteQueue.stop()
        AppSettings.shared.sequenceNextID = nil
        AppSettings.shared.sequenceActive = false
        AppSettings.shared.sequenceStatus = ""
        statusItem.button?.title = ""
        statusItem.button?.toolTip = "ClipStack · 左键打开，右键设置"
    }

    private func pasteNextInSequence() {
        guard let id = pasteQueue.nextID else {
            AppSettings.shared.sequenceStatus = "请先选择正序或倒序，再点击“开始顺序粘贴”"
            AppSettings.shared.message = "顺序粘贴尚未启动。"
            showWindow()
            return
        }
        guard Date().timeIntervalSince(lastSequencePaste) > 0.4 else { return }
        guard PasteService.hasAccessibilityPermission else {
            AppSettings.shared.sequenceStatus = "请先授予辅助功能权限，再按 ⌘⌃V 重试"
            showSequenceError()
            NSSound.beep()
            return
        }
        do {
            guard let item = try historyStore.all().first(where: { $0.id == id }),
                  item.missingFilePaths.isEmpty else {
                AppSettings.shared.sequenceStatus = "下一条已删除或文件失效，队列未前进；请停止后重新选择"
                showSequenceError()
                NSSound.beep()
                return
            }
            let sent = pasteService.pasteIntoCurrentApplication(item: item)
            clipboardMonitor.ignorePasteboardChangeCount(NSPasteboard.general.changeCount)
            guard sent else {
                AppSettings.shared.sequenceStatus = "未发送粘贴，请聚焦目标应用的输入框后重试"
                showSequenceError()
                NSSound.beep()
                return
            }
            lastSequencePaste = Date()
            pasteQueue.advance()
            updateSequenceStatus()
            if pasteQueue.nextID == nil {
                let count = pasteQueue.ids.count
                stopSequence()
                AppSettings.shared.sequenceStatus = "已发送全部 \(count) 条粘贴"
            }
        } catch {
            AppSettings.shared.sequenceStatus = "读取失败：\(error.localizedDescription)"
            showSequenceError()
        }
    }

    private func showSequenceError() {
        let alert = NSAlert()
        alert.messageText = "顺序粘贴未发送"
        alert.informativeText = AppSettings.shared.sequenceStatus
        alert.addButton(withTitle: "知道了")
        let needsPermission = !PasteService.hasAccessibilityPermission
        if needsPermission { alert.addButton(withTitle: "打开辅助功能设置") }
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let window {
            persistWindowOrigin(window.frame.origin)
        }
        deletionCleanupTask?.cancel()
        clipboardMonitor.stop()
    }

    private func performMaintenance() {
        let store = historyStore!, storage = imageStorage!
        AppSettings.shared.busy = true
        Task {
            do {
                try await ClipboardPipeline.shared.maintain(store: store, storage: storage, retentionDays: AppSettings.shared.retentionDays)
                AppSettings.shared.message = "普通历史已按规则整理。"
                refreshStorageSummary()
            } catch { AppSettings.shared.message = "整理失败：\(error.localizedDescription)" }
            AppSettings.shared.busy = false
        }
    }

    private func refreshStorageSummary() {
        let storage = imageStorage!
        Task {
            let managed = (try? storage.managedStorageBytes()) ?? 0
            let cache = (try? await ImageProcessing.shared.cacheBytes()) ?? 0
            let formatter = ByteCountFormatter()
            formatter.countStyle = .file
            AppSettings.shared.storageSummary = "托管图片：\(formatter.string(fromByteCount: Int64(managed)))；可再生缓存：\(formatter.string(fromByteCount: Int64(cache)))。本地原文件不计入且不会删除。"
        }
    }

    private func clearHistory(includingFavorites: Bool) {
        let store = historyStore!, storage = imageStorage!
        AppSettings.shared.busy = true
        Task {
            defer { AppSettings.shared.busy = false }
            do {
                try await ClipboardPipeline.shared.clearHistory(store: store, storage: storage, includingFavorites: includingFavorites)
                AppSettings.shared.message = includingFavorites ? "全部历史已清空。" : "普通历史已清空，收藏已保留。"
                refreshStorageSummary()
            } catch { AppSettings.shared.message = "清空失败：\(error.localizedDescription)" }
        }
    }

    private func clearRegenerableCaches() {
        AppSettings.shared.busy = true
        Task {
            do { try await ImageProcessing.shared.clearCaches(); AppSettings.shared.message = "缩略图与 OCR 缓存已清理，需要时会重新生成。" }
            catch { AppSettings.shared.message = "缓存清理失败：\(error.localizedDescription)" }
            AppSettings.shared.busy = false
            refreshStorageSummary()
        }
    }

    // MARK: - 窗口控制

    @objc private func statusClicked() {
        guard NSApp.currentEvent?.type == .rightMouseUp else { toggleWindow(); return }
        let menu = NSMenu()
        for (title, action) in [
            ("打开面板", #selector(openPanel)),
            (AppSettings.shared.paused ? "恢复记录" : "暂停记录", #selector(toggleRecording)),
            ("设置…", #selector(openSettings)),
            ("退出 ClipStack", #selector(quitApp))
        ] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        if AppSettings.shared.sequenceActive {
            menu.addItem(.separator())
            let stop = NSMenuItem(title: "停止顺序粘贴", action: #selector(stopSequence), keyEquivalent: "")
            stop.target = self
            menu.addItem(stop)
        }
        guard let button = statusItem.button else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY), in: button)
    }

    @objc private func openPanel() { showWindow() }
    @objc private func toggleRecording() { AppSettings.shared.togglePause() }
    @objc private func quitApp() { NSApp.terminate(nil) }
    @objc private func openSettings() {
        if settingsWindow == nil {
            let controller = NSHostingController(rootView: ClipStackSettingsView())
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 540, height: 610),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            w.contentViewController = controller
            w.title = "ClipStack 设置"
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 480, height: 480)
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func toggleWindow() {
        switch AppSettings.shared.panelMode {
        case .floating: toggleFloatingWindow()
        case .island: toggleIsland()
        case .ball: toggleBallPanel()
        }
    }

    private func showWindow() {
        switch AppSettings.shared.panelMode {
        case .floating: showFloatingWindow()
        case .island: setIslandExpanded(true)
        case .ball: showBallPanel()
        }
    }

    private func closeWindow() {
        switch AppSettings.shared.panelMode {
        case .floating: closeFloatingWindow()
        case .island: setIslandExpanded(false)
        case .ball: closeBallPanel(restoreFocus: true)
        }
    }

    private func toggleFloatingWindow() {
        if let window, window.isVisible {
            // 窗口已经是当前 key window 时，点击图标表示隐藏；
            // 窗口只是打开但被其他应用挡住时，点击图标在原位置重新置前。
            if window.isKeyWindow && NSApp.isActive {
                closeFloatingWindow()
            } else {
                showFloatingWindow()
            }
        } else {
            showFloatingWindow()
        }
    }

    private func makePanelView() -> HistoryPanelView {
        HistoryPanelView(
            historyStore: historyStore,
            imageStorage: imageStorage,
            onPaste: { [weak self] item in
                guard let self else { return }
                _ = self.pasteService.paste(item: item)
                // 成功写入或失败后恢复原剪贴板，均忽略这次由 ClipStack
                // 产生的 changeCount，避免把内部操作重新记录进历史。
                self.clipboardMonitor.ignorePasteboardChangeCount(NSPasteboard.general.changeCount)
                // 选择任何类型的历史项后都保留面板，方便继续浏览或连续粘贴。
            },
            onCopy: { [weak self] item in
                guard let self else { return }
                _ = self.pasteService.copyToPasteboard(item: item)
                self.clipboardMonitor.ignorePasteboardChangeCount(NSPasteboard.general.changeCount)
            },
            onPinnedChange: { [weak self] isPinned in
                self?.setWindowPinned(isPinned)
            }
        )
    }

    private func ensureFloatingWindow() -> NSWindow {
        if let window {
            if !window.isVisible, let savedOrigin = persistedWindowOrigin(for: window.frame.size) {
                window.setFrameOrigin(savedOrigin)
            }
            return window
        }

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 430),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.level = (UserDefaults.standard.object(forKey: "ClipStack.pinned") as? Bool ?? true) ? .floating : .normal
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.isMovableByWindowBackground = true
        w.hidesOnDeactivate = false
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 380, height: 280)
        w.delegate = self

        let hostingView = NSHostingView(rootView: makePanelView())
        w.contentView = hostingView
        hostingView.autoresizingMask = [.width, .height]
        window = w
        if let encoded = UserDefaults.standard.string(forKey: "ClipStack.windowSize") {
            let size = NSSizeFromString(encoded)
            if size.width.isFinite, size.height.isFinite, size.width >= 380, size.height >= 280 {
                let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1200, height: 900)
                w.setContentSize(NSSize(width: min(size.width, screen.width), height: min(size.height, screen.height - 30)))
            }
        }

        if let savedOrigin = persistedWindowOrigin(for: w.frame.size) {
            w.setFrameOrigin(savedOrigin)
        } else {
            positionWindow()
        }
        return w
    }

    private func showFloatingWindow() {
        pasteService.rememberFrontmostApp()
        let w = ensureFloatingWindow()
        prewarmWindow = nil
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        AppSettings.shared.panelVisible = true
    }

    func windowDidResize(_ notification: Notification) {
        guard let w = notification.object as? NSWindow, w === window else { return }
        UserDefaults.standard.set(NSStringFromSize(w.contentRect(forFrameRect: w.frame).size), forKey: "ClipStack.windowSize")
    }

    func windowDidMove(_ notification: Notification) {
        guard let w = notification.object as? NSWindow, w === window else { return }
        // While the panel is following the ball, its origin is transient.
        // Persist once after the drag instead of on every mouse move.
        guard ballDragStartBallOrigin == nil else { return }
        persistWindowOrigin(w.frame.origin)
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let w = notification.object as? NSWindow else { return }
        if w === islandWindow {
            guard islandPresentation.isExpanded, !islandInteraction.isPointerInside else { return }
            performIslandCommand(.scheduleCollapse)
            return
        }
        if w === window,
           AppSettings.shared.panelMode == .ball,
           window?.isVisible == true,
           Date() >= ballPanelGraceUntil,
           !isBallPanelInteractionProtected {
            // Defer slightly: when clicking another app the deactivation can
            // arrive just after the resign. Internal popovers keep the app
            // active, so they must not minimize the panel.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(60))
                guard let self else { return }
                guard AppSettings.shared.panelMode == .ball,
                      let panel = self.window,
                      panel.isVisible,
                      !panel.isKeyWindow,
                      !NSApp.isActive else { return }
                self.closeBallPanel(restoreFocus: false)
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let closingWindow = notification.object as? NSWindow else { return }
        if closingWindow === ballWindow {
            UserDefaults.standard.set(NSStringFromPoint(closingWindow.frame.origin), forKey: Self.ballOriginDefaultsKey)
            ballWindow = nil
            return
        }
        if closingWindow === window {
            AppSettings.shared.panelVisible = false
        }
        persistWindowOrigin(closingWindow.frame.origin)
    }

    private func positionWindow() {
        guard let panel = window else { return }

        let panelSize = panel.frame.size
        let mouseLocation = NSEvent.mouseLocation
        // 鼠标坐标和 NSScreen.frame 使用同一个全局屏幕坐标系（原点在左下角）。
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) })
            ?? NSScreen.main
        guard let screen else { return }

        var x = mouseLocation.x - panelSize.width / 2
        var y = mouseLocation.y - panelSize.height / 2

        // 不超出屏幕边界
        let visibleFrame = screen.visibleFrame
        x = max(visibleFrame.minX + 4, min(x, visibleFrame.maxX - panelSize.width - 4))
        y = max(visibleFrame.minY + 4, min(y, visibleFrame.maxY - panelSize.height - 4))

        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func closeFloatingWindow() {
        if let window {
            persistWindowOrigin(window.frame.origin)
        }
        window?.orderOut(nil)
        AppSettings.shared.panelVisible = false
    }

    // MARK: - 悬浮球

    private func ensureBallWindow() -> NSWindow {
        if let ballWindow { return ballWindow }

        let w = FloatingBallPanel(
            contentRect: NSRect(origin: .zero, size: FloatingBallMetrics.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        w.isMovable = false
        w.isReleasedWhenClosed = false
        w.hidesOnDeactivate = false
        w.isFloatingPanel = true
        w.level = .statusBar
        w.becomesKeyOnlyIfNeeded = true
        w.animationBehavior = .none
        w.delegate = self

        let ball = FloatingBallView(frame: NSRect(origin: .zero, size: FloatingBallMetrics.size))
        ball.autoresizingMask = [.width, .height]
        ball.onTap = { [weak self] in self?.toggleBallPanel() }
        ball.onDragBegan = { [weak self] in self?.ballDragBegan() }
        ball.onDragMoved = { [weak self] in self?.ballDragMoved() }
        ball.onDragEnded = { [weak self] in self?.ballDragEnded() }
        w.contentView = ball
        w.setFrameOrigin(restoredBallOrigin())
        ballWindow = w
        return w
    }

    private func restoredBallOrigin() -> NSPoint {
        let size = FloatingBallMetrics.size
        if let encoded = UserDefaults.standard.string(forKey: Self.ballOriginDefaultsKey) {
            let origin = NSPointFromString(encoded)
            let frame = NSRect(origin: origin, size: size)
            let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(frame) })
                ?? NSScreen.main
                ?? NSScreen.screens.first
            if let visibleFrame = screen?.visibleFrame {
                return clampedBallOrigin(origin, in: visibleFrame)
            }
        }
        let visibleFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1200, height: 900)
        return NSPoint(
            x: visibleFrame.maxX - size.width - 6,
            y: visibleFrame.midY - size.height / 2
        )
    }

    private func clampedBallOrigin(_ origin: NSPoint, in visibleFrame: NSRect) -> NSPoint {
        let size = FloatingBallMetrics.size
        return NSPoint(
            x: max(visibleFrame.minX + 2, min(origin.x, visibleFrame.maxX - size.width - 2)),
            y: max(visibleFrame.minY + 2, min(origin.y, visibleFrame.maxY - size.height - 2))
        )
    }

    private func visibleFrame(containing frame: NSRect) -> NSRect {
        let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(frame) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        return screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 900)
    }

    private func ballDragBegan() {
        ballDragStartBallOrigin = ballWindow?.frame.origin
        ballDragStartPanelOrigin = window?.isVisible == true ? window?.frame.origin : nil
    }

    /// Keep the open panel beside the ball while the ball is dragged. The
    /// offset is preserved and clamped to the screen so the panel never
    /// disappears past an edge.
    private func ballDragMoved() {
        guard let ball = ballWindow,
              let startBall = ballDragStartBallOrigin,
              let startPanel = ballDragStartPanelOrigin,
              let panel = window,
              panel.isVisible else { return }
        let origin = FloatingPanelGeometry.panelOriginFollowingBall(
            panelStart: startPanel,
            ballStart: startBall,
            ballCurrent: ball.frame.origin,
            panelSize: panel.frame.size,
            visibleFrame: visibleFrame(containing: ball.frame)
        )
        panel.setFrameOrigin(origin)
    }

    private func ballDragEnded() {
        ballDragStartBallOrigin = nil
        ballDragStartPanelOrigin = nil
        guard let w = ballWindow else { return }
        let clamped = clampedBallOrigin(w.frame.origin, in: visibleFrame(containing: w.frame))
        if w.frame.origin != clamped {
            w.setFrameOrigin(clamped)
        }
        UserDefaults.standard.set(NSStringFromPoint(w.frame.origin), forKey: Self.ballOriginDefaultsKey)
        if let window, window.isVisible {
            positionPanelNearBall()
        }
    }

    private func showBall() {
        let w = ensureBallWindow()
        w.orderFrontRegardless()
    }

    private func hideBall() {
        ballWindow?.orderOut(nil)
    }

    private func toggleBallPanel() {
        let action = FloatingPanelGeometry.ballTapAction(
            isPanelVisible: window?.isVisible == true,
            isPanelKey: window?.isKeyWindow == true,
            appIsActive: NSApp.isActive
        )
        switch action {
        case .show: showBallPanel()
        case .raise: raiseBallPanel()
        case .close: closeBallPanel(restoreFocus: true)
        }
    }

    private func raiseBallPanel() {
        guard let w = window else {
            showBallPanel()
            return
        }
        guard w.isVisible else {
            showBallPanel()
            return
        }
        pasteService.rememberFrontmostApp()
        ballPanelGraceUntil = Date().addingTimeInterval(0.35)
        AppSettings.shared.panelVisible = true
        // 先置前再激活：NSApp.activate 可能阻塞 200ms+，别挡住窗口置前。
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }

    private func showBallPanel() {
        pasteService.rememberFrontmostApp()
        let w = ensureFloatingWindow()
        prewarmWindow = nil
        positionPanelNearBall()

        ballPanelGraceUntil = Date().addingTimeInterval(0.35)
        AppSettings.shared.panelVisible = true

        w.alphaValue = 0
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()

        // 先让窗口上屏再激活：NSApp.activate 可能阻塞较久（等 WindowServer
        // 切换前台应用），放在显示之前会让球点击迟迟没有视觉反馈。
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            w.animator().alphaValue = 1
        }

        NSApp.activate(ignoringOtherApps: true)
    }

    private func closeBallPanel(restoreFocus: Bool) {
        if let window {
            persistWindowOrigin(window.frame.origin)
        }
        window?.orderOut(nil)
        AppSettings.shared.panelVisible = false
        if restoreFocus {
            pasteService.restorePreviousApplication()
        }
    }

    private func positionPanelNearBall() {
        guard let panel = window, let ball = ballWindow else { return }
        let panelSize = panel.frame.size
        // The ball window keeps transparent margin for the drop shadow, so
        // measure the gap from the visible circle instead of the window frame.
        let ballFrame = ball.frame.insetBy(dx: FloatingBallMetrics.margin, dy: FloatingBallMetrics.margin)
        let visibleFrame = visibleFrame(containing: ball.frame)
        let gap: CGFloat = 10

        var x: CGFloat
        if ballFrame.midX > visibleFrame.midX {
            x = ballFrame.minX - panelSize.width - gap
        } else {
            x = ballFrame.maxX + gap
        }
        let y = ballFrame.midY - panelSize.height / 2
        panel.setFrameOrigin(
            FloatingPanelGeometry.clampedPanelOrigin(
                NSPoint(x: x, y: y),
                size: panelSize,
                in: visibleFrame
            )
        )
    }

    /// While a sheet is attached, losing key focus is expected and must not
    /// minimize the panel back to the ball.
    private var isBallPanelInteractionProtected: Bool {
        guard let w = window else { return false }
        if NSEvent.pressedMouseButtons != 0 { return true }
        if w.attachedSheet != nil { return true }
        if let key = NSApp.keyWindow, key.sheetParent === w { return true }
        return false
    }

    // MARK: - 灵动岛

    private func ensureIslandWindow() -> NSWindow {
        if let islandWindow {
            startIslandPointerMonitoring()
            return islandWindow
        }

        let w = IslandPanel(
            contentRect: NSRect(origin: .zero, size: DynamicIslandMetrics.expandedSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        w.isOpaque = false
        w.backgroundColor = .clear
        // A fixed transparent window would get a rectangular AppKit shadow.
        // The SwiftUI surface draws a shadow that follows the actual shape.
        w.hasShadow = false
        w.isFloatingPanel = true
        w.level = .statusBar
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        w.isMovable = false
        w.isMovableByWindowBackground = false
        w.hidesOnDeactivate = false
        w.isReleasedWhenClosed = false
        w.becomesKeyOnlyIfNeeded = true
        w.acceptsMouseMovedEvents = false
        w.ignoresMouseEvents = true
        w.animationBehavior = .none
        w.delegate = self

        islandScreen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main

        let root = DynamicIslandView(
            panel: makePanelView(),
            presentation: islandPresentation,
            onEngage: { [weak self] in self?.engageIsland() },
            onCollapse: { [weak self] in self?.collapseIslandFromUI() }
        )
        let hosting = IslandHostingView(rootView: root)
        hosting.contentRectProvider = { [weak self] in self?.islandLocalInteractiveRect }
        hosting.autoresizingMask = [.width, .height]
        w.contentView = hosting
        w.onUserInteraction = { [weak self] event in self?.islandReceived(event) }
        islandWindow = w
        positionIslandWindow()
        startIslandPointerMonitoring()
        refreshIslandPointerState()
        return w
    }

    private var islandLocalInteractiveRect: CGRect {
        let size = islandPresentation.isExpanded
            ? DynamicIslandMetrics.expandedSize
            : DynamicIslandMetrics.collapsedSize
        return DynamicIslandPointerGeometry.interactiveRect(
            contentSize: size,
            windowSize: DynamicIslandMetrics.expandedSize
        )
    }

    private var islandGlobalInteractiveRect: CGRect {
        guard let w = islandWindow else { return .zero }
        return islandLocalInteractiveRect.offsetBy(dx: w.frame.minX, dy: w.frame.minY)
    }

    private func positionIslandWindow() {
        guard let w = islandWindow,
              let screen = islandScreen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let topInset = screen.safeAreaInsets.top > 0 ? 0 : DynamicIslandMetrics.topInset
        let frame = DynamicIslandPointerGeometry.topCenteredWindowFrame(
            screenFrame: screen.frame,
            windowSize: DynamicIslandMetrics.expandedSize,
            topInset: topInset,
            backingScale: screen.backingScaleFactor
        )
        if w.frame != frame { w.setFrame(frame, display: true) }
    }

    private func collapsedIslandRect(on screen: NSScreen) -> CGRect {
        let topInset = screen.safeAreaInsets.top > 0 ? 0 : DynamicIslandMetrics.topInset
        let windowFrame = DynamicIslandPointerGeometry.topCenteredWindowFrame(
            screenFrame: screen.frame,
            windowSize: DynamicIslandMetrics.expandedSize,
            topInset: topInset,
            backingScale: screen.backingScaleFactor
        )
        let localRect = DynamicIslandPointerGeometry.interactiveRect(
            contentSize: DynamicIslandMetrics.collapsedSize,
            windowSize: DynamicIslandMetrics.expandedSize
        )
        return localRect.offsetBy(dx: windowFrame.minX, dy: windowFrame.minY)
    }

    private func setIslandExpanded(_ expanded: Bool) {
        if expanded {
            performIslandCommand(islandInteraction.expandExplicitly())
        } else {
            _ = islandInteraction.collapse()
            performIslandCommand(.collapse)
        }
    }

    private func activateIsland(_ w: NSWindow) {
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()
    }

    private func toggleIsland() {
        performIslandCommand(islandInteraction.toggleExplicitly())
    }

    private func collapseIslandFromUI() {
        _ = islandInteraction.collapse()
        performIslandCommand(.collapse)
    }

    private func hideIsland() {
        islandExpansionTask?.cancel()
        islandExpansionTask = nil
        islandExpansionCancellationTask?.cancel()
        islandExpansionCancellationTask = nil
        islandCollapseTask?.cancel()
        islandCollapseTask = nil
        stopIslandPointerMonitoring()
        islandInteraction = DynamicIslandInteraction()
        islandWindow?.orderOut(nil)
        islandPresentation.isExpanded = false
        islandPresentation.isPointerInside = false
        islandActivatedApplication = false
        AppSettings.shared.panelVisible = false
    }

    private func islandPointerChanged(_ inside: Bool) {
        let command = inside
            ? islandInteraction.pointerEntered()
            : islandInteraction.pointerExited()
        performIslandCommand(command)
    }

    private func engageIsland() {
        performIslandCommand(islandInteraction.expandFromClick())
    }

    private func islandReceived(_ event: NSEvent) {
        if event.type == .keyDown {
            islandInteractionProtectedUntil = Date().addingTimeInterval(1.2)
            if event.keyCode == 53 {
                collapseIslandFromUI()
            }
        }
    }

    private func performIslandCommand(_ command: DynamicIslandInteraction.Command) {
        switch command {
        case .none:
            break
        case .scheduleExpansion:
            islandExpansionCancellationTask?.cancel()
            islandExpansionCancellationTask = nil
            guard islandExpansionTask == nil else { return }
            islandExpansionTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(150), tolerance: .milliseconds(15)) }
                catch { return }
                guard let self else { return }
                self.islandExpansionTask = nil
                self.refreshIslandPointerState()
                self.performIslandCommand(self.islandInteraction.hoverExpansionElapsed())
            }
        case .cancelPendingExpansion:
            guard islandExpansionTask != nil, islandExpansionCancellationTask == nil else { return }
            islandExpansionCancellationTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(100), tolerance: .milliseconds(10)) }
                catch { return }
                self?.islandExpansionTask?.cancel()
                self?.islandExpansionTask = nil
                self?.islandExpansionCancellationTask = nil
            }
        case .expandWithoutActivation:
            presentIsland(activate: false)
        case .expandFromClick:
            presentIsland(activate: false)
        case .expandAndActivate:
            presentIsland(activate: true)
        case .scheduleCollapse:
            islandCollapseTask?.cancel()
            islandCollapseTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(420), tolerance: .milliseconds(25)) }
                catch { return }
                guard let self else { return }
                self.islandCollapseTask = nil
                self.refreshIslandPointerState()
                let next = self.islandInteraction.autoCollapseElapsed(
                    isInteractionProtected: self.isIslandInteractionProtected
                )
                self.performIslandCommand(next)
            }
        case .cancelPendingCollapse:
            islandCollapseTask?.cancel()
            islandCollapseTask = nil
        case .collapse:
            collapseIsland()
        }
    }

    private func presentIsland(activate: Bool) {
        islandExpansionTask?.cancel()
        islandExpansionTask = nil
        islandExpansionCancellationTask?.cancel()
        islandExpansionCancellationTask = nil
        islandCollapseTask?.cancel()
        let w = ensureIslandWindow()
        let changed = !islandPresentation.isExpanded
        if changed {
            pasteService.rememberFrontmostApp()
            islandPresentation.isExpanded = true
            AppSettings.shared.panelVisible = true
            refreshIslandPointerState()
        }
        if activate {
            islandActivatedApplication = true
            activateIsland(w)
        } else {
            w.orderFrontRegardless()
        }
    }

    private func collapseIsland() {
        islandExpansionTask?.cancel()
        islandExpansionTask = nil
        islandExpansionCancellationTask?.cancel()
        islandExpansionCancellationTask = nil
        islandCollapseTask?.cancel()
        guard islandPresentation.isExpanded else { return }
        islandPresentation.isExpanded = false
        AppSettings.shared.panelVisible = false
        islandWindow?.orderFrontRegardless()
        if islandActivatedApplication {
            pasteService.restorePreviousApplication()
        }
        islandActivatedApplication = false
        refreshIslandPointerState()
    }

    private var isIslandInteractionProtected: Bool {
        guard let w = islandWindow else { return false }
        if Date() < islandInteractionProtectedUntil { return true }
        if NSEvent.pressedMouseButtons != 0 { return true }
        if w.attachedSheet != nil { return true }
        if let key = NSApp.keyWindow, key.sheetParent === w { return true }
        if w.firstResponder is NSTextView { return true }
        return false
    }

    private func startIslandPointerMonitoring() {
        guard islandEventMonitors.isEmpty else { return }

        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: moves, handler: { [weak self] _ in
            Task { @MainActor in self?.refreshIslandPointerState() }
        }) {
            islandEventMonitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: moves, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.refreshIslandPointerState() }
            return event
        }) {
            islandEventMonitors.append(monitor)
        }

        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            Task { @MainActor in self?.handleIslandOutsideClick() }
        }) {
            islandEventMonitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handleIslandOutsideClick() }
            return event
        }) {
            islandEventMonitors.append(monitor)
        }

        islandScreenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.islandDisplaysChanged() }
        }
    }

    private func stopIslandPointerMonitoring() {
        islandEventMonitors.forEach(NSEvent.removeMonitor)
        islandEventMonitors.removeAll()
        islandProximityTimer?.invalidate()
        islandProximityTimer = nil
        if let islandScreenObserver {
            NotificationCenter.default.removeObserver(islandScreenObserver)
            self.islandScreenObserver = nil
        }
        islandWindow?.ignoresMouseEvents = true
    }

    private func refreshIslandPointerState() {
        guard AppSettings.shared.panelMode == .island,
              let w = islandWindow, w.isVisible else { return }
        let location = NSEvent.mouseLocation

        // When collapsed, every display gets an invisible top-center trigger.
        // Move the single panel only after the pointer actually reaches one,
        // avoiding a distracting island that follows normal cursor movement.
        if !islandPresentation.isExpanded,
           let targetScreen = NSScreen.screens.first(where: {
               DynamicIslandPointerGeometry.contains(
                   location,
                   in: collapsedIslandRect(on: $0),
                   wasInside: islandInteraction.isPointerInside && $0 === islandScreen,
                   exitMargin: 10
               )
           }), targetScreen !== islandScreen {
            islandScreen = targetScreen
            positionIslandWindow()
        }

        let inside = DynamicIslandPointerGeometry.contains(
            location,
            in: islandGlobalInteractiveRect,
            wasInside: islandInteraction.isPointerInside,
            exitMargin: 10
        )

        if w.ignoresMouseEvents == inside { w.ignoresMouseEvents = !inside }
        if inside != islandInteraction.isPointerInside {
            islandPresentation.isPointerInside = inside
            islandPointerChanged(inside)
        }

        let near = islandGlobalInteractiveRect.insetBy(dx: -120, dy: -120).contains(location)
        updateIslandProximityPolling(needed: near || islandPresentation.isExpanded)
    }

    private func updateIslandProximityPolling(needed: Bool) {
        if needed, islandProximityTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshIslandPointerState() }
            }
            RunLoop.main.add(timer, forMode: .common)
            islandProximityTimer = timer
        } else if !needed {
            islandProximityTimer?.invalidate()
            islandProximityTimer = nil
        }
    }

    private func handleIslandOutsideClick() {
        guard islandPresentation.isExpanded,
              !islandGlobalInteractiveRect.contains(NSEvent.mouseLocation),
              !isIslandInteractionProtected else { return }
        _ = islandInteraction.collapse()
        performIslandCommand(.collapse)
    }

    private func islandDisplaysChanged() {
        let oldCenter = islandWindow.map { NSPoint(x: $0.frame.midX, y: $0.frame.midY) }
        islandScreen = oldCenter.flatMap { point in NSScreen.screens.first(where: { $0.frame.contains(point) }) }
            ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
        positionIslandWindow()
        refreshIslandPointerState()
    }

    private func applyPanelMode(_ mode: PanelPresentationMode) {
        switch mode {
        case .island:
            closeFloatingWindow()
            hideBall()
            _ = ensureIslandWindow()
            islandWindow?.orderFrontRegardless()
            refreshIslandPointerState()
        case .floating:
            hideIsland()
            hideBall()
            showFloatingWindow()
        case .ball:
            hideIsland()
            if let window, window.isVisible { closeFloatingWindow() }
            showBall()
        }
    }

    private func setWindowPinned(_ isPinned: Bool) {
        // .floating 会显示在普通窗口之上；取消置顶后回到普通窗口层级。
        // 点击菜单栏图标时仍会临时把它重新置前。
        window?.level = isPinned ? .floating : .normal
    }

    // MARK: - 窗口位置持久化

    private func persistWindowOrigin(_ origin: NSPoint) {
        UserDefaults.standard.set(
            NSStringFromPoint(origin),
            forKey: Self.windowOriginDefaultsKey
        )
    }

    private func persistedWindowOrigin(for windowSize: NSSize) -> NSPoint? {
        guard let encoded = UserDefaults.standard.string(forKey: Self.windowOriginDefaultsKey) else {
            return nil
        }
        let origin = NSPointFromString(encoded)
        let frame = NSRect(origin: origin, size: windowSize)

        let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(frame) })
            ?? NSScreen.main
        guard let visibleFrame = screen?.visibleFrame else { return nil }

        let x = max(
            visibleFrame.minX,
            min(origin.x, visibleFrame.maxX - windowSize.width)
        )
        let y = max(
            visibleFrame.minY,
            min(origin.y, visibleFrame.maxY - windowSize.height)
        )
        return NSPoint(x: x, y: y)
    }
}

/// Borderless, transparent window that can become key so the island's search
/// field accepts input while it stays above other windows.
final class IslandPanel: NSPanel {
    var onUserInteraction: ((NSEvent) -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        onUserInteraction?(event)
        if event.type == .keyDown, event.keyCode == 53 { return }
        super.sendEvent(event)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// Keeps the window fixed at its expanded size while making the transparent
/// area outside the current island surface truly non-interactive.
final class IslandHostingView<Content: View>: NSHostingView<Content> {
    var contentRectProvider: (() -> CGRect?)?

    override var isOpaque: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let rect = contentRectProvider?(), rect.contains(point) else { return nil }
        return super.hitTest(point) ?? self
    }
}
