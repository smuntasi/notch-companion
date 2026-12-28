import AppKit
import Carbon.HIToolbox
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
    private var videoStoppedAt: Date?
    private var captureHotKey: HotKey?
    private var search: SearchController?
    private let chargeEffect = ChargeEffectController()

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

        state.onChargerConnected = { [weak self] in
            guard let self else { return }
            self.chargeEffect.play(on: self.targetScreen(), notch: self.state.notch,
                                   below: self.panel.level, fromRight: ChargePort.isOnRight(),
                                   look: self.state.chargeLook,
                                   plain: self.state.isPlain, light: self.state.chargeLight, withSound: self.state.chargeSound)
        }
        state.onSoundAudition = { [weak self] in
            guard let self else { return }
            self.chargeEffect.audition(self.state.chargeLook)
        }
        state.start()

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
        poll()

        // Hide during fullscreen video / fullscreen apps: react to Space and app switches right away,
        // and re-check every 0.75 s as a fallback.
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            ws.addObserver(self, selector: #selector(checkFullscreenSoon), name: name, object: nil)
        }
        let ft = Timer(timeInterval: 0.75, repeats: true) { [weak self] _ in self?.checkFullscreen() }
        ft.tolerance = 0.15
        RunLoop.main.add(ft, forMode: .common)
        fullscreenTimer = ft
        checkFullscreen()

        // Debug hooks used for screenshots: NOTCH_DEBUG_EXPANDED=1 NOTCH_DEBUG_TAB=shelf
        let env = DebugHooks.env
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
        let w = expanded ? Metrics.expandedWidth + 2 * Metrics.flare
            : state.hideUntilHover ? g.width            // only the notch itself, not the menu bar beside it
            : g.collapsedWidth + 2 * Metrics.flare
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
        // Stay visible on fullscreen Spaces (fullscreen editors, terminals, browsers) and only
        // get out of the way when something is actually being watched there.
        let watching = DebugHooks.env["NOTCH_DEBUG_FULLSCREEN"] != nil
            || (FullscreenDetector.isFullscreen(on: targetScreen()) && VideoDetector.frontAppIsPlayingVideo())
        var fullscreen = watching
        if watching {
            videoStoppedAt = nil
        } else if hiddenForFullscreen {
            // Paused or buffering: wait a moment before popping back in.
            let stopped = videoStoppedAt ?? Date()
            videoStoppedAt = stopped
            if Date().timeIntervalSince(stopped) < 2.5 { fullscreen = true }
        }
        guard fullscreen != hiddenForFullscreen else { return }
        videoStoppedAt = nil
        hiddenForFullscreen = fullscreen
        if fullscreen && state.expanded {
            // Video started while the notch is open under the cursor: let the user finish,
            // and hide once they move away.
            hoverRevealed = true
            return
        }
        if !fullscreen && hoverRevealed {
            hoverRevealed = false   // already on screen; skip the fade-in
            return
        }
        state.isHidden = fullscreen
        if fullscreen { state.act = nil; state.songCard = nil }
        if fullscreen {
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
            guard let self, self.hiddenForFullscreen, !self.hoverRevealed else { return }   // left fullscreen or hovering: stay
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

    /// Looks at the cursor 60 times a second while the notch is open, the cursor is near it or a button
    /// is down (a file may be on its way), and 12 times a second otherwise.
    private func poll() {
        checkCursor()
        state.audio.watched = !state.isPlain && !state.isHidden
        let near = shapeRect(expanded: true).insetBy(dx: -150, dy: -100).contains(NSEvent.mouseLocation)
        let fast = state.expanded || near || NSEvent.pressedMouseButtons != 0
        let t = Timer(timeInterval: fast ? 1.0 / 60 : 1.0 / 12, repeats: false) { [weak self] _ in self?.poll() }
        if !fast { t.tolerance = 0.02 }
        RunLoop.main.add(t, forMode: .common)
        pollTimer = t
    }

    private func checkCursor() {
        let mouse = NSEvent.mouseLocation
        if hiddenForFullscreen && !hoverRevealed {
            // Hidden for a video: pushing the cursor up into the notch still brings it out.
            guard shapeRect(expanded: false).insetBy(dx: -6, dy: 0).contains(mouse) else { return }
            revealForHover()
        }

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
        if hoverRevealed { endHoverReveal() }
    }

    /// Shown over a video because the cursor went up to the notch.
    private var hoverRevealed = false

    private func revealForHover() {
        hoverRevealed = true
        peekEnd?.cancel()
        state.isHidden = false
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 1
        }
        Log.write("revealed over fullscreen video by hover")
    }

    private func endHoverReveal() {
        hoverRevealed = false
        guard hiddenForFullscreen else { return }   // video stopped meanwhile: stay visible
        state.isHidden = true
        state.act = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, self.hiddenForFullscreen, !self.hoverRevealed else { return }
            self.panel.orderOut(nil)
        })
    }
}
