import AppKit
import Carbon.HIToolbox
import SwiftUI

// MARK: - Model

final class SearchModel: ObservableObject {
    enum Filter: Hashable { case all, kind(SearchKind) }
    enum Period: CaseIterable {
        case any, today, week
        var title: String {
            switch self {
            case .any: return "any time"
            case .today: return "today"
            case .week: return "this week"
            }
        }
        var since: Date? {
            let cal = Calendar.current
            switch self {
            case .any: return nil
            case .today: return cal.startOfDay(for: Date())
            case .week: return cal.date(byAdding: .day, value: -7, to: Date())
            }
        }
    }

    @Published var query = "" { didSet { if query != oldValue { refresh() } } }
    @Published var filter: Filter = .all { didSet { refresh() } }
    @Published var period: Period = .any { didSet { refresh() } }
    @Published private(set) var results: [SearchItem] = []
    @Published var selection = 0
    @Published private(set) var indexedCount = 0
    @Published var note: String?           // footer message after an action ("copied")
    @Published private(set) var generation = 0
    /// First-run (or catch-up) screenshot reading: (done, total), nil when idle.
    @Published var indexing: (done: Int, total: Int)?

    var filters: [Filter] { [.all, .kind(.note), .kind(.clip), .kind(.screenshot)] }
    var tokens: [String] { SearchIndex.tokens(query) }
    var isRecent: Bool { tokens.isEmpty }

    /// Results grouped by kind, in the fixed group order.
    var groups: [(kind: SearchKind, items: [SearchItem])] {
        if isRecent { return [] }
        return SearchKind.allCases.compactMap { k in
            let items = results.filter { $0.kind == k }
            return items.isEmpty ? nil : (k, items)
        }
    }

    /// Flat order matching what's on screen, for arrow-key selection.
    var ordered: [SearchItem] { isRecent ? results : groups.flatMap(\.items) }
    var selected: SearchItem? { ordered.indices.contains(selection) ? ordered[selection] : nil }

    func refresh() {
        let kinds: Set<SearchKind>
        switch filter {
        case .all: kinds = Set(SearchKind.allCases)
        case .kind(let k): kinds = [k]
        }
        generation += 1
        let gen = generation
        SearchIndex.shared.search(query, kinds: kinds, since: period.since) { [weak self] items in
            guard let self, gen == self.generation else { return }   // drop stale answers
            self.results = items
            self.selection = 0
        }
        SearchIndex.shared.count { [weak self] in self?.indexedCount = $0 }
    }

    func move(_ delta: Int) {
        let n = ordered.count
        guard n > 0 else { return }
        selection = (selection + delta + n) % n
    }

    func cycleFilter() {
        let all = filters
        let i = all.firstIndex(of: filter) ?? 0
        filter = all[(i + 1) % all.count]
    }

    func cyclePeriod() {
        let all = Period.allCases
        period = all[((all.firstIndex(of: period) ?? 0) + 1) % all.count]
    }

    func text(of item: SearchItem) -> String {
        switch item.kind {
        case .clip: return item.body
        case .note: return item.title
        case .screenshot: return item.body.isEmpty ? item.title : item.body
        }
    }
}

// MARK: - Controller (menu bar icon, hotkey, panel)

final class SearchController: NSObject {
    private let state: CompanionState
    private let model = SearchModel()
    private var statusItem: NSStatusItem?
    private var panel: SearchPanelWindow?
    private var hotKey: HotKey?
    private var keyMonitor: Any?
    private var nubX: CGFloat = 480
    var onOpenNotes: (() -> Void)?

    static let panelWidth: CGFloat = 520
    static let margin: CGFloat = 28      // transparent room around the card for its shadow
    static let windowHeight: CGFloat = 640

    init(state: CompanionState) {
        self.state = state
        super.init()
    }

    func start() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Self.webLensIcon()
        item.button?.toolTip = "Search (Control-Option-S)"
        item.button?.target = self
        item.button?.action = #selector(toggle)
        statusItem = item

        hotKey = HotKey(keyCode: kVK_ANSI_S, modifiers: controlKey | optionKey, id: 2) { [weak self] in self?.toggle() }

        // Keep the index fed: notes now and whenever they change; every copied text from here on.
        SearchIndex.shared.syncNotes(state.notes)
        state.onNotesSaved = { SearchIndex.shared.syncNotes($0) }
        for clip in state.clips.reversed() { if let t = clip.text { SearchIndex.shared.addClip(t, date: clip.date) } }
        state.onTextCopied = { SearchIndex.shared.addClip($0) }
        state.onClipsCleared = { SearchIndex.shared.clearClips() }

        // Screenshots: read the ones already there (only new or changed ones after the first time),
        // then each new one as it's taken.
        if let folder = DebugHooks.env["NOTCH_DEBUG_SHOT_DIR"].map({ URL(fileURLWithPath: $0) }) ?? Screenshots.folder {
            SearchIndex.shared.scanScreenshots(in: folder) { [weak self] done, total in
                guard let self else { return }
                self.model.indexing = done < total ? (done, total) : nil
                if done == total || done % 5 == 0 { self.model.refresh() }
            }
        }
        state.onScreenshotCaught = { [weak self] url in
            SearchIndex.shared.addScreenshot(url)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.model.refresh() }
        }

        // Debug: NOTCH_DEBUG_SEARCH="query" opens the panel with that query.
        if let q = DebugHooks.env["NOTCH_DEBUG_SEARCH"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.show()
                self?.model.query = q
            }
        }
    }

    @objc func toggle() {
        if panel?.isVisible == true { hide() } else { show() }
    }

    private var panelTheme = ""

    private func show() {
        if panelTheme != Theme.current.id { panel = nil }     // build it again in the new colors
        panelTheme = Theme.current.id
        let panel = self.panel ?? makePanel()
        self.panel = panel
        model.note = nil
        model.refresh()
        position(panel)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            panel.animator().alphaValue = 1
        }
        statusItem?.button?.highlight(true)
        installKeys()
        NotificationCenter.default.post(name: .searchPanelOpened, object: nil)
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        statusItem?.button?.highlight(false)
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            panel.orderOut(nil)
            self?.model.query = ""
        })
    }

    private func makePanel() -> SearchPanelWindow {
        let p = SearchPanelWindow(contentRect: NSRect(x: 0, y: 0, width: Self.panelWidth + Self.margin * 2, height: 400),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        let root = SearchPanelView(nubX: { [weak self] in self?.nubX ?? 480 },
                                   open: { [weak self] in self?.open($0) },
                                   copy: { [weak self] in self?.copy($0) })
            .environmentObject(model)
        p.contentView = NSHostingView(rootView: root)
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: p, queue: .main) { [weak self] _ in
            self?.hide()
        }
        return p
    }

    /// Right under the menu bar icon, nub pointing at it; top right of the screen if the menu bar is hidden.
    private func position(_ panel: NSPanel) {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        var iconMidX = screen.frame.maxX - 120
        var top = screen.frame.maxY - 34
        if let w = statusItem?.button?.window, w.frame.maxY > screen.frame.maxY - 60, screen.frame.contains(NSPoint(x: w.frame.midX, y: w.frame.midY)) {
            iconMidX = w.frame.midX
            top = w.frame.minY - 2
        }
        let cardX = min(iconMidX + 34 - Self.panelWidth, screen.frame.maxX - 10 - Self.panelWidth)
        nubX = iconMidX - cardX
        // Fixed tall window with the card pinned to its top, so results can grow without moving it.
        // The empty space below is fully transparent, so clicks there go through to whatever is behind.
        let size = NSSize(width: Self.panelWidth + Self.margin * 2, height: Self.windowHeight)
        panel.setFrame(NSRect(x: cardX - Self.margin, y: top - size.height + Self.margin - 14,
                              width: size.width, height: size.height), display: true)
    }

    /// Arrow keys, Return, Esc, Tab and Command-C while the panel is open.
    private func installKeys() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, let panel = self.panel, e.window === panel else { return e }
            let cmd = e.modifierFlags.contains(.command)
            switch Int(e.keyCode) {
            case kVK_DownArrow: self.model.move(1); return nil
            case kVK_UpArrow: self.model.move(-1); return nil
            case kVK_Return, kVK_ANSI_KeypadEnter:
                if let item = self.model.selected { self.open(item) }
                return nil
            case kVK_Escape: self.hide(); return nil
            case kVK_Tab: self.model.cycleFilter(); return nil
            case kVK_ANSI_C where cmd:
                // Copy the result, unless text is selected in the field.
                if let editor = panel.firstResponder as? NSTextView, editor.selectedRange().length > 0 { return e }
                if let item = self.model.selected { self.copy(item); return nil }
                return e
            default: return e
            }
        }
    }

    private func open(_ item: SearchItem) {
        switch item.kind {
        case .screenshot:
            hide()
            if let url = item.fileURL { NSWorkspace.shared.open(url) }
        case .note:
            hide()
            onOpenNotes?()
        case .clip:
            let text = item.body.trimmingCharacters(in: .whitespacesAndNewlines)
            if item.subtitle == "Copied link", let url = URL(string: text.hasPrefix("www.") ? "https://" + text : text),
               ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                hide()
                NSWorkspace.shared.open(url)
            } else {
                copy(item)
            }
        }
    }

    private func copy(_ item: SearchItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let url = item.fileURL, let image = NSImage(contentsOf: url) {
            pb.writeObjects([url as NSURL, image])      // paste as the picture, or as the file in Finder
        } else {
            pb.setString(model.text(of: item), forType: .string)
        }
        withAnimation(.easeOut(duration: 0.15)) { model.note = "copied" }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            withAnimation(.easeOut(duration: 0.2)) { self?.model.note = nil }
        }
    }

    /// Magnifier whose lens is a spider web, as a template image (white in the menu bar).
    static func webLensIcon(size: CGFloat = 18, color: NSColor = .black) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            let s = size / 18
            color.setStroke()
            func line(_ w: CGFloat, _ build: (NSBezierPath) -> Void) {
                let p = NSBezierPath()
                p.lineWidth = w * s
                p.lineCapStyle = .round
                p.lineJoinStyle = .round
                build(p)
                p.stroke()
            }
            func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x * s, y: y * s) }
            line(1.3) { $0.appendOval(in: NSRect(x: 1.5 * s, y: 1.5 * s, width: 12 * s, height: 12 * s)) }
            line(2.2) { $0.move(to: pt(12, 12)); $0.line(to: pt(16.5, 16.5)) }
            line(0.7) { p in
                p.move(to: pt(7.5, 2.2)); p.line(to: pt(7.5, 12.8))
                p.move(to: pt(2.2, 7.5)); p.line(to: pt(12.8, 7.5))
                p.move(to: pt(3.8, 3.8)); p.line(to: pt(11.2, 11.2))
                p.move(to: pt(11.2, 3.8)); p.line(to: pt(3.8, 11.2))
                // Inner ring of the web.
                p.move(to: pt(7.5, 4.6)); p.line(to: pt(9.5, 5.5)); p.line(to: pt(10.4, 7.5)); p.line(to: pt(9.5, 9.5))
                p.line(to: pt(7.5, 10.4)); p.line(to: pt(5.5, 9.5)); p.line(to: pt(4.6, 7.5)); p.line(to: pt(5.5, 5.5)); p.close()
            }
            return true
        }
        img.isTemplate = true
        return img
    }
}

extension Notification.Name {
    static let searchPanelOpened = Notification.Name("searchPanelOpened")
}

/// Borderless panel that can take typing without activating the app.
final class SearchPanelWindow: NSPanel {
    override var canBecomeKey: Bool { true }
}

// MARK: - Views

struct SearchPanelView: View {
    @EnvironmentObject var model: SearchModel
    let nubX: () -> CGFloat
    let open: (SearchItem) -> Void
    let copy: (SearchItem) -> Void
    @FocusState private var fieldFocused: Bool

    var body: some View {
        let shape = Theme.shape(16)
        VStack(alignment: .leading, spacing: 0) {
            field
            chips.padding(.top, 10)
            if let p = model.indexing {
                IndexingLine(done: p.done, total: p.total).padding(.top, 10)
            }
            content.padding(.top, 10)
            footer.padding(.top, 8)
        }
        .padding(12)
        .frame(width: SearchController.panelWidth)
        .background(shape.fill(Theme.paper))
        .overlay(shape.strokeBorder(Theme.ink.opacity(0.18), lineWidth: 1))
        .overlay(alignment: .topLeading) { nub }
        .shadow(color: .black.opacity(0.4), radius: 11, y: 8)
        .padding(SearchController.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onReceive(NotificationCenter.default.publisher(for: .searchPanelOpened)) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { fieldFocused = true }
        }
    }

    /// Little pointer up to the menu bar icon.
    private var nub: some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(Theme.paper)
            .frame(width: 12, height: 12)
            .rotationEffect(.degrees(45))
            .offset(x: nubX() - 6, y: -5)
    }

    private var field: some View {
        let shape = Theme.shape(10)
        return HStack(spacing: 10) {
            Image(nsImage: SearchController.webLensIcon(size: 18, color: NSColor(Theme.blue)))
                .renderingMode(.template)
                .foregroundColor(Theme.blue)
            ZStack(alignment: .leading) {
                if model.query.isEmpty {
                    Text("find anything...")
                        .font(Theme.serif(20, italic: true))
                        .foregroundColor(Theme.inkSoft.opacity(0.75))
                        .allowsHitTesting(false)
                }
                TextField("", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(Theme.serif(20))
                    .foregroundColor(Theme.ink)
                    .tint(Theme.pink)
                    .focused($fieldFocused)
            }
            KeyCap("ctrl opt S")
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(shape.fill(Theme.paper))
        .overlay(shape.strokeBorder(Theme.blue, lineWidth: 1))
        .background(shape.fill(Theme.shade).offset(x: Theme.shift, y: Theme.shift))
    }

    private var chips: some View {
        HStack(spacing: 5) {
            ForEach(model.filters, id: \.self) { f in
                SearchChip(title: title(f), active: model.filter == f) { model.filter = f }
            }
            Spacer()
            SearchChip(title: model.period.title + "  v", active: false) { model.cyclePeriod() }
                .help("Click to change: any time, today, this week")
        }
    }

    private func title(_ f: SearchModel.Filter) -> String {
        switch f {
        case .all: return "All"
        case .kind(let k): return k.title
        }
    }

    @ViewBuilder private var content: some View {
        if model.results.isEmpty && model.indexing != nil && model.isRecent {
            EmptyView()     // the reading line says what's happening
        } else if model.results.isEmpty {
            emptyState
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 4) {
                        if model.isRecent {
                            HStack(alignment: .bottom) {
                                GroupLabel(text: "Recent")
                                Spacer()
                                SpriteView(name: "mini_idle", size: 32).padding(.bottom, -4)
                            }
                            rows(model.results, offset: 0)
                        } else {
                            ForEach(Array(groupOffsets.enumerated()), id: \.offset) { _, g in
                                GroupLabel(text: "\(g.kind.title) · \(g.items.count)").padding(.top, 4)
                                rows(g.items, offset: g.start)
                            }
                        }
                    }
                    .padding(.trailing, 3).padding(.bottom, 3)
                }
                .frame(maxHeight: 412)
                .fixedSize(horizontal: false, vertical: true)
                .onChange(of: model.selection) { sel in
                    if let id = model.ordered[safe: sel]?.id { withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(id) } }
                }
            }
        }
    }

    private var groupOffsets: [(kind: SearchKind, items: [SearchItem], start: Int)] {
        var start = 0
        return model.groups.map { g in
            defer { start += g.items.count }
            return (g.kind, g.items, start)
        }
    }

    private func rows(_ items: [SearchItem], offset: Int) -> some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
            SearchRow(item: item, tokens: model.tokens, selected: model.selection == offset + i)
                .id(item.id)
                .onTapGesture(count: 2) { open(item) }
                .onTapGesture { model.selection = offset + i }
                .onDrag {
                    if let url = item.fileURL, let provider = NSItemProvider(contentsOf: url) { return provider }
                    return NSItemProvider(object: model.text(of: item) as NSString)
                }
                .transition(.opacity.combined(with: .offset(y: 3)))
        }
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            SpriteView(name: model.isRecent ? "mini_sleepy" : "mini_alarmed", size: 48)
            if model.isRecent {
                Text("nothing here yet")
                    .font(Theme.serif(14, bold: true, italic: true)).foregroundColor(Theme.ink)
                Text("jot a note or copy something and it shows up here")
                    .font(Theme.serif(12, italic: true)).foregroundColor(Theme.inkSoft)
            } else {
                Text("nothing for '\(model.query)' yet")
                    .font(Theme.serif(14, bold: true, italic: true)).foregroundColor(Theme.ink)
                Text("try fewer words, or another filter")
                    .font(Theme.serif(12, italic: true)).foregroundColor(Theme.inkSoft)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 112)
    }

    private var footer: some View {
        VStack(spacing: 6) {
            Rectangle().fill(Theme.ink.opacity(0.15)).frame(height: 1)
            HStack {
                Text("\(model.indexedCount) things indexed · all on this Mac")
                    .font(Theme.serif(11)).foregroundColor(Theme.inkSoft)
                Spacer()
                if let note = model.note {
                    Text(note).font(Theme.serif(11, bold: true, italic: true)).foregroundColor(Theme.pink)
                } else if model.selected != nil {
                    Text("return opens · cmd C copies · drag to use")
                        .font(Theme.serif(10, italic: true)).foregroundColor(Theme.inkSoft)
                }
            }
            .frame(minHeight: 17)
        }
    }
}

struct SearchRow: View {
    let item: SearchItem
    let tokens: [String]
    let selected: Bool

    var body: some View {
        let shape = Theme.shape(9)
        HStack(spacing: 8) {
            thumb
            VStack(alignment: .leading, spacing: 1) {
                Text(Highlight.attributed(item.title, tokens: tokens))
                    .font(Theme.serif(13, bold: true))
                    .foregroundColor(Theme.ink)
                    .lineLimit(1)
                Text(secondLine)
                    .font(Theme.serif(12))
                    .foregroundColor(Theme.inkSoft)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(Self.age(item.date))
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(Theme.inkSoft)
        }
        .padding(.horizontal, 7).padding(.vertical, 4)
        .frame(minHeight: 45)
        .background(shape.fill(Theme.tile))
        .overlay(shape.strokeBorder(Theme.blue, lineWidth: selected ? 1 : 0))
        .background(shape.fill(Theme.shade).offset(x: Theme.shift, y: Theme.shift).opacity(selected ? 1 : 0))
        .contentShape(shape)
        .animation(.easeOut(duration: 0.1), value: selected)
    }

    /// Where the match is in a long clip or a screenshot's text, or the plain source label.
    private var secondLine: AttributedString {
        if item.kind != .note, item.body != item.title,
           let excerpt = Highlight.excerpt(item.body, tokens: tokens), !Highlight.matches(item.title, tokens: tokens) {
            return Highlight.attributed(excerpt, tokens: tokens)
        }
        return AttributedString(item.subtitle)
    }

    private var thumb: some View {
        let shape = Theme.shape(6)
        return ZStack {
            shape.fill(Theme.paper)
            shape.strokeBorder(Theme.blue.opacity(0.5), lineWidth: 1)
            switch item.kind {
            case .screenshot: ShotThumb(url: item.fileURL)
            case .note: InkIcon(kind: .note, color: Theme.blue).frame(width: 13, height: 12)
            case .clip: PaperClipIcon().stroke(Theme.blue, style: StrokeStyle(lineWidth: 1.4, lineCap: .round)).frame(width: 9, height: 17)
            }
        }
        .frame(width: 38, height: 32)
    }

    static func age(_ date: Date) -> String {
        let s = Date().timeIntervalSince(date)
        if s < 60 { return "now" }
        if s < 3600 { return "\(Int(s / 60))m ago" }
        if s < 86_400 { return "\(Int(s / 3600))h ago" }
        if s < 2 * 86_400 { return "yesterday" }
        return "\(Int(s / 86_400))d ago"
    }
}

/// Marks matched words with a pink highlighter.
enum Highlight {
    private static func fold(_ s: Substring) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static func wordRanges(_ text: String) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = []
        var start: String.Index?
        var i = text.startIndex
        while i < text.endIndex {
            let isWord = text[i].isLetter || text[i].isNumber
            if isWord, start == nil { start = i }
            if !isWord, let s = start { out.append(s..<i); start = nil }
            i = text.index(after: i)
        }
        if let s = start { out.append(s..<text.endIndex) }
        return out
    }

    private static func hit(_ word: Substring, _ tokens: [String]) -> Bool {
        let w = fold(word)
        return tokens.contains { w.hasPrefix($0) }
    }

    static func matches(_ text: String, tokens: [String]) -> Bool {
        !tokens.isEmpty && wordRanges(text).contains { hit(text[$0], tokens) }
    }

    static func attributed(_ text: String, tokens: [String]) -> AttributedString {
        var out = AttributedString(text)
        guard !tokens.isEmpty else { return out }
        for r in wordRanges(text) where hit(text[r], tokens) {
            // Highlight just the matched prefix, like a marker swipe.
            let len = tokens.filter { fold(text[r]).hasPrefix($0) }.map(\.count).max() ?? 0
            let end = text.index(r.lowerBound, offsetBy: min(len, text.distance(from: r.lowerBound, to: r.upperBound)))
            guard let lo = AttributedString.Index(r.lowerBound, within: out),
                  let hi = AttributedString.Index(end, within: out) else { continue }
            out[lo..<hi].backgroundColor = Theme.pink.opacity(0.85)
        }
        return out
    }

    /// About 90 characters around the first match, on one line.
    static func excerpt(_ text: String, tokens: [String]) -> String? {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        guard let first = wordRanges(flat).first(where: { hit(flat[$0], tokens) }) else { return nil }
        let startOffset = max(0, flat.distance(from: flat.startIndex, to: first.lowerBound) - 30)
        let start = flat.index(flat.startIndex, offsetBy: startOffset)
        let end = flat.index(start, offsetBy: 90, limitedBy: flat.endIndex) ?? flat.endIndex
        return (startOffset > 0 ? "..." : "") + flat[start..<end] + (end < flat.endIndex ? "..." : "")
    }
}

/// Small screenshot preview, loaded off the main thread and cached.
struct ShotThumb: View {
    let url: URL?
    @State private var image: NSImage?
    private static let cache = NSCache<NSString, NSImage>()

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                InkIcon(kind: .file, color: Theme.blue.opacity(0.5)).frame(width: 11, height: 13)
            }
        }
        .frame(width: 38, height: 32)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .task(id: url) {
            guard let url else { return }
            if let hit = Self.cache.object(forKey: url.path as NSString) { image = hit; return }
            let loaded = await Task.detached(priority: .userInitiated) { Screenshots.thumbnail(url, maxPixels: 120) }.value
            if let loaded { Self.cache.setObject(loaded, forKey: url.path as NSString) }
            image = loaded
        }
    }
}

/// "reading screenshots... 12 of 51" with the spider walking a web thread as the progress bar.
struct IndexingLine: View {
    let done: Int
    let total: Int
    var body: some View {
        let p = total > 0 ? CGFloat(done) / CGFloat(total) : 0
        HStack(spacing: 10) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.ink.opacity(0.15)).frame(height: 2)
                    Capsule().fill(Theme.pink).frame(width: max(4, geo.size.width * p), height: 2)
                    SpriteView(name: "mini_idle", size: 22)
                        .offset(x: max(0, geo.size.width * p - 11), y: -1)
                }
                .frame(height: geo.size.height)
            }
            .frame(width: 180, height: 24)
            .animation(.easeOut(duration: 0.3), value: done)
            Text("reading screenshots... \(done) of \(total)")
                .font(Theme.serif(11, italic: true))
                .foregroundColor(Theme.inkSoft)
            Spacer()
        }
    }
}

struct GroupLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(Theme.serif(10, bold: true))
            .tracking(0.85)
            .foregroundColor(Theme.inkSoft)
    }
}

struct SearchChip: View {
    let title: String
    let active: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        let shape = Theme.shape(8)
        Button(action: action) {
            Text(title)
                .font(Theme.serif(11))
                .foregroundColor(active ? Theme.onMain : Theme.ink)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(shape.fill(active ? Theme.blue : (hover ? Theme.paper : Theme.tile)))
                .overlay(shape.strokeBorder(active ? Theme.blue : Theme.ink.opacity(0.22), lineWidth: 1))
                .background(shape.fill(Theme.shade).offset(x: Theme.shift, y: Theme.shift).opacity(active ? 1 : 0))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct KeyCap: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: 10, design: .monospaced))
            .foregroundColor(Theme.inkSoft)
            .padding(.horizontal, 5).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.tile))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.ink.opacity(0.2), lineWidth: 1))
    }
}

struct PaperClipIcon: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let w = r.width, h = r.height
        p.move(to: CGPoint(x: w * 0.75, y: h * 0.3))
        p.addLine(to: CGPoint(x: w * 0.75, y: h * 0.8))
        p.addArc(center: CGPoint(x: w * 0.5, y: h * 0.8), radius: w * 0.25, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: w * 0.25, y: h * 0.15))
        p.addArc(center: CGPoint(x: w * 0.5, y: h * 0.15), radius: w * 0.25, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: w * 0.75, y: h * 0.6))
        return p
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
