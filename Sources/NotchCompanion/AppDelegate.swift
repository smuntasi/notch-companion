import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

/// Borderless panel that can sit on top of the menu bar and take keyboard focus
/// (for Notes) without activating the app.
final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: NotchPanel!
    let state = CompanionState()
    private var pollTimer: Timer?
    private var leaveDate: Date?
    private var lastDragCount = NSPasteboard(name: .drag).changeCount
    private var dragActive = false
    /// Hidden while a fullscreen app or fullscreen video is on the notch screen.
    private var hiddenForFullscreen = false
    private var fullscreenTimer: Timer?
    private var captureHotKey: HotKey?
    private var search: SearchController?

    private var panelSize: NSSize {
        NSSize(width: Metrics.expandedWidth + 2 * Metrics.flare + 2 * Metrics.windowPadding,
               height: Metrics.mirrorHeight + Metrics.windowPadding)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = NotchPanel(contentRect: .zero,
                           styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true

        let root = NotchRootView()
            .environmentObject(state)
            .environmentObject(state.audio)
        panel.contentView = NSHostingView(rootView: root)
        position()
        panel.orderFrontRegardless()

        state.start()
        enableLaunchAtLogin()

        // Quick capture from anywhere: Control-Option-Space.
        state.onCloseRequest = { [weak self] in self?.close() }
        state.onCaptureRequest = { [weak self] in self?.startCapture() }
        let search = SearchController(state: state)
        search.onOpenNotes = { [weak self] in
            guard let self, !self.hiddenForFullscreen else { return }
            self.state.tab = .notes
            self.open()
        }
        search.start()
        self.search = search
        state.onPeekRequest = { [weak self] seconds in self?.peekOverFullscreen(for: seconds) }
        captureHotKey = HotKey(keyCode: kVK_Space, modifiers: controlKey | optionKey, id: 1) { [weak self] in
            self?.startCapture()
        }
        // Clicking anywhere else while capturing closes the card.
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            guard let self, self.state.capturing else { return }
            self.state.endCapture()
        }

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.poll() }
        RunLoop.main.add(t, forMode: .common)
        pollTimer = t

        // Hide during fullscreen video / fullscreen apps: react to Space and app switches right away,
        // and re-check every 0.75 s as a fallback.
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            ws.addObserver(self, selector: #selector(checkFullscreenSoon), name: name, object: nil)
        }
        let ft = Timer(timeInterval: 0.75, repeats: true) { [weak self] _ in self?.checkFullscreen() }
        RunLoop.main.add(ft, forMode: .common)
        fullscreenTimer = ft
        checkFullscreen()

        // Debug hooks used for screenshots: NOTCH_DEBUG_EXPANDED=1 NOTCH_DEBUG_TAB=shelf
        let env = ProcessInfo.processInfo.environment
        if let tab = env["NOTCH_DEBUG_TAB"], let t = Tab.allCases.first(where: { $0.rawValue.lowercased() == tab.lowercased() }) {
            state.tab = t
        }
        if env["NOTCH_DEBUG_CAPTURE"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.startCapture() }
        }
        if env["NOTCH_DEBUG_EXPANDED"] != nil {
            state.debugPinnedOpen = true
            open()
        }
    }

    /// Registers as a login item, but only for the installed copy in /Applications
    /// (so test builds in build/ never add themselves). Remove it in System Settings > General > Login Items.
    private func enableLaunchAtLogin() {
        guard Bundle.main.bundlePath.hasPrefix("/Applications/") else { return }
        let service = SMAppService.mainApp
        guard service.status != .enabled else { return }
        do {
            try service.register()
        } catch {
            NSLog("NotchCompanion: could not register login item: \(error.localizedDescription)")
        }
    }

    private func targetScreen() -> NSScreen {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    @objc private func screensChanged() { position() }

    private func position() {
        let screen = targetScreen()
        state.notch = NotchGeometry(screen: screen)
        let size = panelSize
        panel.setFrame(NSRect(x: screen.frame.midX - size.width / 2,
                              y: screen.frame.maxY - size.height,
                              width: size.width, height: size.height), display: true)
    }

    /// Rect (screen coords) of the visible black shape.
    private func shapeRect(expanded: Bool, extraBelow: CGFloat = 0) -> NSRect {
        let f = panel.frame
        let g = state.notch
        let w = (expanded ? Metrics.expandedWidth : g.collapsedWidth) + 2 * Metrics.flare
        let h = (expanded ? state.expandedHeight : g.height) + extraBelow
        // +4 above the top so the very top pixel row counts as inside.
        return NSRect(x: f.midX - w / 2, y: f.maxY - h, width: w, height: h + 4)
    }

    @objc private func checkFullscreenSoon() {
        checkFullscreen()
        // The Space type settles a moment after the switch animation.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.checkFullscreen() }
    }

    private func checkFullscreen() {
        guard !state.debugPinnedOpen else { return }
        let fullscreen = ProcessInfo.processInfo.environment["NOTCH_DEBUG_FULLSCREEN"] != nil || FullscreenDetector.isFullscreen(on: targetScreen())
        guard fullscreen != hiddenForFullscreen else { return }
        hiddenForFullscreen = fullscreen
        state.isHidden = fullscreen
        if fullscreen { state.act = nil; state.songCard = nil }
        if fullscreen {
            if state.expanded { close() }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.2
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                guard let self, self.hiddenForFullscreen else { return }
                self.panel.orderOut(nil)
            })
        } else {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                panel.animator().alphaValue = 1
            }
        }
    }

    /// Briefly shows the notch over a fullscreen window (for a catch), then hides it again.
    private var peekEnd: DispatchWorkItem?
    private func peekOverFullscreen(for seconds: TimeInterval) {
        guard hiddenForFullscreen else { return }
        state.isHidden = false
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            panel.animator().alphaValue = 1
        }
        peekEnd?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.hiddenForFullscreen else { return }   // left fullscreen meanwhile: stay
            self.state.isHidden = true
            self.state.act = nil
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                self.panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                guard let self, self.hiddenForFullscreen, self.state.isHidden else { return }
                self.panel.orderOut(nil)
            })
        }
        peekEnd = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        Log.write("peek over fullscreen for a catch")
    }

    private func poll() {
        if hiddenForFullscreen { return }
        let mouse = NSEvent.mouseLocation

        // Detect a file drag in progress anywhere on screen.
        let dragPB = NSPasteboard(name: .drag)
        let leftDown = NSEvent.pressedMouseButtons & 1 != 0
        if dragPB.changeCount != lastDragCount {
            lastDragCount = dragPB.changeCount
            if leftDown { dragActive = true }
        }
        if !leftDown { dragActive = false }
        let draggingFile = dragActive && (dragPB.types?.contains(.fileURL) ?? false)

        let inside: Bool
        if state.expanded {
            inside = shapeRect(expanded: true).insetBy(dx: -4, dy: 0).contains(mouse)
        } else if draggingFile {
            inside = shapeRect(expanded: false, extraBelow: 40).insetBy(dx: -40, dy: 0).contains(mouse)
        } else {
            inside = shapeRect(expanded: false).contains(mouse)
        }

        if inside {
            leaveDate = nil
            if !state.expanded { open() }
            if draggingFile && !state.dragHover {
                state.dragHover = true
                state.tab = .shelf
            }
        } else if state.expanded && !state.debugPinnedOpen && !state.capturing {
            if let left = leaveDate {
                if Date().timeIntervalSince(left) > 0.18 { close() }
            } else {
                leaveDate = Date()
            }
        }
        if !draggingFile && state.dragHover { state.dragHover = false }
    }

    private func startCapture() {
        guard !hiddenForFullscreen else { return }
        if state.capturing { state.endCapture(); return }   // the shortcut toggles
        state.capturing = true
        open()
        panel.makeKeyAndOrderFront(nil)   // take keystrokes without switching apps
    }

    private func open() {
        panel.ignoresMouseEvents = false
        state.setExpanded(true)
    }

    private func close() {
        leaveDate = nil
        panel.ignoresMouseEvents = true
        state.setExpanded(false)
        // Hand keyboard focus back to whatever app the user was in (e.g. after typing a note).
        if panel.isKeyWindow {
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
    }
}
