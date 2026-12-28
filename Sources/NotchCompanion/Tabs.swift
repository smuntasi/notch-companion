import SwiftUI
import UniformTypeIdentifiers

// MARK: - Home

struct HomeTab: View {
    var body: some View {
        HStack(spacing: 10) {
            NowPlayingCard()
            TelemetryCard().frame(width: 164)
        }
        .padding(.trailing, 2).padding(.bottom, 2)   // room for the pink offset print
    }
}

struct NowPlayingCard: View {
    @EnvironmentObject var state: CompanionState
    @EnvironmentObject var audio: AudioLevels

    var body: some View {
        let playing = state.track?.isPlaying ?? false
        RisoCard(padding: EdgeInsets(top: 9, leading: Theme.skin == .ticket ? 14 : 10, bottom: 9, trailing: 14), tear: 93) {
            HStack(alignment: .center, spacing: Theme.skin == .ticket ? 16 : 12) {
                Cover(original: state.originalArt, riso: state.risoArt)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Eyebrow("Now Playing")
                        if audio.status == .denied {
                            Button { audio.openPrivacySettings() } label: {
                                Text("enable live bars").font(Theme.serif(9, italic: true)).foregroundColor(Theme.pink)
                                    .underline()
                            }
                            .buttonStyle(.plain)
                            .help("Allow System Audio Recording for Notch Companion so the bars follow Spotify for real")
                        }
                        Spacer(minLength: 4)
                        // Same setting as the switch in the Lyrics tab.
                        Text("lyrics").font(Theme.serif(10, italic: true)).foregroundColor(Theme.inkSoft)
                        PaperToggle(on: $state.showRibbon)
                            .help("Show the current lyric line under the notch while music plays")
                    }
                    Text(state.track?.title ?? "Nothing playing")
                        .font(Theme.serif(21, bold: true))
                        .tracking(Theme.skin == .riso ? -0.6 : 0)
                        .minimumScaleFactor(0.7)
                        .foregroundColor(Theme.ink)
                        .lineLimit(1)
                        .padding(.top, 3)
                    Text(state.track?.artist ?? "Play something in Spotify or Music")
                        .font(Theme.serif(11, italic: true))
                        .foregroundColor(Theme.inkSoft)
                        .lineLimit(1)
                        .padding(.top, 2)
                    if state.track != nil {
                        HStack(spacing: 5) {
                            InkButton(icon: .prev, label: "Previous track") { state.media("previous track") }
                            InkButton(icon: playing ? .pause : .play, primary: true, label: playing ? "Pause" : "Play") { state.media("playpause") }
                            InkButton(icon: .next, label: "Next track") { state.media("next track") }
                            Spacer(minLength: 0)
                            if Theme.skin == .ticket, let length = state.track?.duration, length > 0 {
                                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                                    Barcode(fraction: state.playhead.time(at: max(ctx.date, Date())) / length)
                                }
                                .frame(maxWidth: 130).frame(height: 18)
                            } else {
                                PinkBars(peaks: [14, 18, 15, 11, 16, 10, 7], bands: [0, 1, 2, 3, 4, 5, 6])
                            }
                        }
                        .padding(.top, 5)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
        }
    }
}

/// Album art with a halftone riso placeholder.
/// Album art reprinted in riso inks; hover to see the original.
struct Cover: View {
    let original: NSImage?
    let riso: NSImage?
    @State private var hover = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        ZStack {
            Color(hex: "#ecbbad")
            Circle().fill(Theme.pink).frame(width: 40, height: 40).offset(x: 2, y: 2)
            Circle().fill(Theme.blue).frame(width: 32, height: 32).offset(x: -3, y: -2)
            DotGrid(spacing: 4).blendMode(.screen)
            if let original {
                Image(nsImage: original).resizable().scaledToFill()
            }
            if let riso {
                Image(nsImage: riso).resizable().interpolation(.high).scaledToFill()
                    .opacity(hover ? 0 : 1)
            }
        }
        .frame(width: 72, height: 72)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.blue, lineWidth: 1))
        .onHover { hover = $0 }
        .animation(.easeInOut(duration: 0.25), value: hover)
        .help("Hover to see the original cover")
    }
}

struct TelemetryCard: View {
    @EnvironmentObject var state: CompanionState

    private static let clock: DateFormatter = { let f = DateFormatter(); f.dateFormat = "h:mm"; return f }()
    private static let ampm: DateFormatter = { let f = DateFormatter(); f.dateFormat = "a"; return f }()
    private static let date: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEE, MMM d"; return f }()

    var body: some View {
        let b = state.battery
        RisoCard(padding: EdgeInsets(top: 9, leading: 13, bottom: 9, trailing: 13)) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(Self.clock.string(from: state.now))
                        .font(Theme.serif(29, bold: true))
                        .tracking(Theme.skin == .riso ? -1.2 : 0)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .monospacedDigit()
                    Text(Self.ampm.string(from: state.now))
                        .font(Theme.serif(12, bold: true))
                }
                .foregroundColor(Theme.ink)
                Text(Self.date.string(from: state.now))
                    .font(Theme.serif(11, italic: true))
                    .foregroundColor(Theme.inkSoft)
                HStack(spacing: 5) {
                    InkBattery(level: b.level, low: state.lowBattery)
                    if b.charging { InkIcon(kind: .bolt, color: Theme.pink).frame(width: 7, height: 10) }
                    Text("\(b.level)%").font(Theme.serif(11, bold: true))
                        .foregroundColor(state.lowBattery ? Theme.red : Theme.ink)
                    Text(b.statusText.lowercased()).font(Theme.serif(10, italic: true)).foregroundColor(Theme.inkSoft)
                        .lineLimit(1)
                }
                .padding(.top, 5)
            }
            .frame(maxHeight: .infinity)
        }
    }
}

// MARK: - Shelf

struct ShelfTab: View {
    @EnvironmentObject var state: CompanionState
    @State private var targeted = false

    var body: some View {
        let highlight = targeted || state.dragHover
        let shape = Theme.shape(16)
        let line = highlight ? Theme.spark : Theme.current.onSheet
        HStack(spacing: 10) {
            VStack(spacing: 7) {
                InkIcon(kind: .tray, color: line).frame(width: 20, height: 18)
                Text(highlight ? "let go to park it" : "drop files here")
                    .font(Theme.serif(11, italic: true))
                    .foregroundColor(line)
            }
            .frame(width: 142)
            .frame(maxHeight: .infinity)
            .background(shape.fill(highlight ? Theme.pink.opacity(0.12) : Color.clear))
            .overlay(shape.strokeBorder(line, style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])))
            .scaleEffect(highlight ? 1.02 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: highlight)

            RisoCard {
                HStack {
                    Eyebrow("Shelf · \(state.shelf.count) item\(state.shelf.count == 1 ? "" : "s")")
                    Spacer()
                    if !state.shelf.isEmpty {
                        InkButton(icon: .close, size: 18, iconSize: 7, label: "Clear shelf") { state.clearShelf() }
                    }
                }
                .padding(.bottom, 6)
                if state.shelf.isEmpty {
                    Text("Park files here, then drag them out into any app.")
                        .font(Theme.serif(11, italic: true)).foregroundColor(Theme.inkSoft)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(state.shelf) { item in ShelfTile(item: item) }
                        }
                        .padding(.bottom, 2).padding(.trailing, 2)
                    }
                }
            }
            .padding(.trailing, 2).padding(.bottom, 2)
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $targeted) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { state.addToShelf(url) }
                }
            }
            return true
        }
    }
}

struct ShelfTile: View {
    @EnvironmentObject var state: CompanionState
    let item: ShelfItem
    @State private var hover = false

    @State private var thumb: NSImage?

    var body: some View {
        let shape = Theme.shape(10)
        let photo = RoundedRectangle(cornerRadius: 5, style: .continuous)
        VStack(alignment: .leading, spacing: 3) {
            // Polaroid window: the picture itself for images, the file's icon otherwise.
            ZStack(alignment: .bottomTrailing) {
                ZStack {
                    Theme.tile
                    if let thumb {
                        let ratio = thumb.size.width / max(thumb.size.height, 1)
                        if ratio > 3 || ratio < 1 / 3 {
                            // Slivers (a strip of the menu bar) would crop to nothing: show them whole.
                            Image(nsImage: thumb).resizable().scaledToFit()
                        } else {
                            Image(nsImage: thumb).resizable().scaledToFill()
                        }
                    } else {
                        Image(nsImage: item.icon).resizable().scaledToFit().frame(width: 28, height: 28)
                    }
                }
                .frame(width: 80, height: 42)
                .clipShape(photo)
                .overlay(photo.strokeBorder(Theme.blue.opacity(0.4), lineWidth: 0.5))
                if !item.sizeText.isEmpty {
                    Text(item.sizeText)
                        .font(Theme.serif(7.5, italic: true))
                        .foregroundColor(Theme.ink)
                        .padding(.horizontal, 3).padding(.vertical, 1)
                        .background(Capsule().fill(Theme.paper.opacity(0.92)))
                        .overlay(Capsule().strokeBorder(Theme.blue.opacity(0.35), lineWidth: 0.5))
                        .padding(3)
                }
            }
            Text(item.name)
                .font(Theme.serif(10, bold: true))
                .foregroundColor(Theme.ink)
                .lineLimit(1).truncationMode(.middle)
        }
        .task(id: item.url) {
            guard item.isImage else { thumb = nil; return }
            thumb = ShelfThumbnails.cached(item.url)
            if thumb == nil { thumb = await ShelfThumbnails.load(item.url) }
        }
        .padding(4)
        .frame(width: 88, alignment: .leading)
        .background(shape.fill(hover ? Theme.tileHover : Theme.paper))
        .overlay(shape.strokeBorder(Theme.blue.opacity(hover ? 1 : 0.5), lineWidth: 1))
        .offset(y: hover ? -1 : 0)
        .animation(.spring(response: 0.25, dampingFraction: 0.75), value: hover)
        .onHover { hover = $0 }
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(item.url) }
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(item.url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Button("Remove from Shelf") { state.removeFromShelf(item) }
        }
        .help(item.url.path)
    }
}

// MARK: - Notes

struct NotesTab: View {
    @EnvironmentObject var state: CompanionState

    var body: some View {
        RisoCard(fill: Theme.paper) {
            HStack(spacing: 6) {
                InkIcon(kind: .note, color: Theme.blue).frame(width: 10, height: 9)
                Eyebrow("Scratchpad")
                Spacer()
                HStack(spacing: 4) {
                    if state.notesSaved { InkIcon(kind: .check, color: Theme.blue).frame(width: 9, height: 8) }
                    Text(state.notesSaved ? "saved" : "saving")
                        .font(Theme.serif(10, italic: true)).foregroundColor(Theme.inkSoft)
                }
            }
            .padding(.bottom, 4)
            ZStack(alignment: .topLeading) {
                // Ruled notebook lines in blue ink.
                Canvas { c, size in
                    var y: CGFloat = 17
                    while y < size.height {
                        var p = Path(); p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y))
                        c.stroke(p, with: .color(Theme.blue.opacity(0.15)), lineWidth: 1)
                        y += 17
                    }
                }
                .allowsHitTesting(false)
                TextEditor(text: $state.notes)
                    .font(Theme.serif(13))
                    .foregroundColor(Theme.ink)
                    .scrollContentBackground(.hidden)
                    .lineSpacing(1.5)
                    .tint(Theme.pink)
            }
        }
        .padding(.trailing, 2).padding(.bottom, 2)
    }
}

// MARK: - Clips

struct ClipsTab: View {
    @EnvironmentObject var state: CompanionState

    var body: some View {
        RisoCard {
            Eyebrow("Clipboard · last \(state.clips.count)")
                .padding(.bottom, 6)
            if state.clips.isEmpty {
                Text("Copy something and it shows up here. Click a clip to copy it again.")
                    .font(Theme.serif(11, italic: true)).foregroundColor(Theme.inkSoft)
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 4) {
                        ForEach(state.clips) { clip in ClipRow(clip: clip) }
                    }
                }
            }
        }
        .padding(.trailing, 2).padding(.bottom, 2)
    }
}

struct ClipRow: View {
    @EnvironmentObject var state: CompanionState
    let clip: Clip
    @State private var hover = false
    @State private var copied = false

    var body: some View {
        let shape = Theme.shape(8)
        HStack(spacing: 8) {
            if let img = clip.image {
                Image(nsImage: img).resizable().scaledToFill()
                    .frame(width: 18, height: 12)
                    .clipShape(RoundedRectangle(cornerRadius: 2))
            }
            Text(clip.text?.replacingOccurrences(of: "\n", with: " ") ?? "Image")
                .font(Theme.serif(12))
                .foregroundColor(Theme.ink)
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            if copied {
                Text("copied").font(Theme.serif(10, bold: true, italic: true)).foregroundColor(Theme.pink)
            } else {
                Text(clip.date, style: .relative)
                    .font(Theme.serif(10, italic: true)).foregroundColor(Theme.inkSoft).lineLimit(1)
            }
            Button { state.togglePin(clip) } label: {
                InkIcon(kind: clip.pinned ? .pinned : .pin, color: clip.pinned ? Theme.pink : Theme.inkSoft)
                    .frame(width: 8, height: 11)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(clip.pinned ? "Unpin" : "Pin")
        }
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(shape.fill(hover ? Theme.tileHover : Theme.paper))
        .overlay(shape.strokeBorder(Theme.blue.opacity(hover ? 0.9 : 0.35), lineWidth: 1))
        .contentShape(shape)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
        .onTapGesture {
            state.recopy(clip)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { copied = false }
        }
    }
}

// MARK: - CH5 Mirror (retro digicam viewfinder)

struct MirrorTab: View {
    @EnvironmentObject var state: CompanionState
    @StateObject private var camera = CameraController()
    @State private var focusLockedAt: Date?
    @State private var shotsLeft = 0

    // Photo booth
    @AppStorage("boothTheme") private var stripThemeRaw = StripTheme.paper.rawValue
    @State private var shooting = false
    @State private var shotIndex = 0
    @State private var countdownStart: Date?
    @State private var flash = 0.0
    /// A printed strip waiting for keep / toss.
    @State private var review: (image: CGImage, photos: [CGImage], theme: StripTheme, date: Date)?
    @State private var savedNote = false
    private var stripTheme: StripTheme { StripTheme(rawValue: stripThemeRaw) ?? .paper }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                feed(size: geo.size)
                    .allowsHitTesting(false)        // the filled image overflows; never let it eat clicks
                if camera.filter == .vhs { VHSOverlay() }

                if camera.status == .authorized {
                    DigicamOSD(battery: state.battery, shotsLeft: shotsLeft, now: state.now,
                               focusLockedAt: focusLockedAt)
                        .allowsHitTesting(false)
                        .opacity(review == nil ? 1 : 0)
                }

                if shooting, let start = countdownStart {
                    BoothCountdown(start: start, shot: shotIndex + 1, of: PhotoBooth.shots)
                        .allowsHitTesting(false)
                }

                // Filter menu bottom left; booth controls bottom right.
                HStack(spacing: 4) {
                    ForEach(CameraFilter.allCases) { f in
                        DigicamChip(title: f.title, active: camera.filter == f) {
                            camera.filter = f
                            focusLockedAt = Date()   // brackets flash green like a half-pressed shutter
                        }
                    }
                    Spacer(minLength: 8)
                    if camera.status == .authorized {
                        DigicamChip(title: "STRIP: " + stripTheme.title, active: false) { nextTheme() }
                            .help("Strip theme: paper, riso, film or ink")
                        SnapButton(busy: shooting) { Task { await runBooth() } }
                    }
                }
                .opacity(shooting ? 0.35 : review != nil ? 0 : 1)
                .disabled(shooting || review != nil)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.horizontal, 10).padding(.bottom, 9)

                // Shutter flash.
                Color.white.opacity(flash).allowsHitTesting(false)

                // The finished strip slides in on the right: keep it or toss it.
                if let review {
                    Color.black.opacity(0.35).allowsHitTesting(false).transition(.opacity)
                    HStack(alignment: .bottom, spacing: 12) {
                        Spacer()
                        VStack(alignment: .trailing, spacing: 6) {
                            if savedNote {
                                DigicamText("SAVED TO PICTURES", size: 10, color: Digicam.amber)
                                    .transition(.opacity)
                            } else {
                                DigicamText("PICK A LOOK", size: 9, color: Digicam.amber)
                                HStack(spacing: 4) {
                                    ForEach(StripTheme.allCases) { t in
                                        DigicamChip(title: t.title, active: review.theme == t) { retheme(t) }
                                    }
                                }
                                .padding(.bottom, 6)
                                DigicamText("KEEP IT?", size: 12)
                                HStack(spacing: 5) {
                                    DigicamChip(title: "TOSS", active: false) { toss() }
                                        .help("Throw this strip away")
                                    SnapButton(title: "KEEP", busy: false) { keep() }
                                        .help("Save to Pictures > Notch Booth and put it on the Shelf")
                                }
                            }
                        }
                        .padding(.bottom, 4)
                        StripPreview(image: review.image, height: max(80, geo.size.height - 20))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                    .padding(.trailing, 16).padding(.bottom, 9)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.blue, lineWidth: 1))
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.shade).offset(x: Theme.shift, y: Theme.shift))
            .onAppear {
                camera.setViewSize(geo.size)
                camera.start()
                shotsLeft = Self.estimateShotsLeft()
                focusLockedAt = Date()
                // Debug: NOTCH_DEBUG_BOOTH=1 shoots a strip shortly after the tab opens.
                if DebugHooks.env["NOTCH_DEBUG_BOOTH"] != nil {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { Task { await runBooth() } }
                }
            }
            .onChange(of: geo.size) { camera.setViewSize($0) }
            .onDisappear { camera.stop(); review = nil; savedNote = false }
        }
    }

    private func nextTheme() {
        let all = StripTheme.allCases
        let i = all.firstIndex(of: stripTheme) ?? 0
        stripThemeRaw = all[(i + 1) % all.count].rawValue
    }

    /// Three shots, one second apart, then print the strip.
    @MainActor
    private func runBooth() async {
        guard !shooting, camera.frame != nil else { return }
        withAnimation(.easeOut(duration: 0.2)) { review = nil }
        shooting = true
        var photos: [CGImage] = []
        for i in 0..<PhotoBooth.shots {
            shotIndex = i
            countdownStart = Date()
            focusLockedAt = Date()
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard let frame = camera.frame else { break }
            photos.append(frame)
            PhotoBooth.playShutter()
            flash = 0.9
            withAnimation(.easeOut(duration: 0.35)) { flash = 0 }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        countdownStart = nil
        shooting = false
        guard photos.count == PhotoBooth.shots else { return }

        let date = Date()
        guard let image = PhotoBooth.render(photos: photos, theme: stripTheme, date: date) else { return }
        savedNote = false
        withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
            review = (image, photos, stripTheme, date)
        }
        // Debug: NOTCH_DEBUG_BOOTH_KEEP=1 keeps the strip by itself after a moment.
        if DebugHooks.env["NOTCH_DEBUG_BOOTH_KEEP"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { keep() }
        }
    }

    /// Save the strip, shelf it, then fold the preview away.
    private func keep() {
        guard let r = review, !savedNote,
              let url = PhotoBooth.save(r.image, theme: r.theme, date: r.date) else { return }
        // Debug runs also print the same photos in every other theme, for comparison.
        if DebugHooks.env["NOTCH_DEBUG_BOOTH_DIR"] != nil {
            for other in StripTheme.allCases where other != r.theme {
                if let img = PhotoBooth.render(photos: r.photos, theme: other, date: r.date) {
                    _ = PhotoBooth.save(img, theme: other, date: r.date)
                }
            }
        }
        shotsLeft = max(0, shotsLeft - 1)
        withAnimation(.easeOut(duration: 0.15)) { savedNote = true }
        state.boothSaved(url, image: r.image)
        let date = r.date
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            guard review?.date == date else { return }
            withAnimation(.easeOut(duration: 0.3)) { review = nil }
        }
    }

    /// Reprint the same three photos in another theme.
    private func retheme(_ theme: StripTheme) {
        guard let r = review, r.theme != theme,
              let image = PhotoBooth.render(photos: r.photos, theme: theme, date: r.date) else { return }
        stripThemeRaw = theme.rawValue
        withAnimation(.easeOut(duration: 0.15)) { review = (image, r.photos, theme, r.date) }
    }

    /// Just for fun: throw it away, nothing is saved.
    private func toss() {
        withAnimation(.easeIn(duration: 0.25)) { review = nil }
    }

    /// Free disk space divided by a 1.2 MB "FINE" JPEG, like an old camera's shot counter.
    static func estimateShotsLeft() -> Int {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let free = (try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? 0
        return min(9999, Int(free / 1_200_000))
    }

    @ViewBuilder
    private func feed(size: CGSize) -> some View {
        switch camera.status {
        case .authorized:
            if let frame = camera.frame {
                // ASCII frames are pre-rendered at exactly the preview size; camera frames fill and crop.
                Image(decorative: frame, scale: 1)
                    .resizable()
                    .interpolation(camera.filter == .pixel ? .none : .medium)
                    .aspectRatio(contentMode: camera.filter == .ascii ? .fit : .fill)
                    .frame(width: size.width, height: size.height)
                    .clipped()
            } else {
                DigicamText("WARMING UP...", size: 11)
            }
        case .denied, .restricted:
            VStack(spacing: 6) {
                DigicamText("CAMERA ACCESS OFF", size: 11)
                Button {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                        NSWorkspace.shared.open(url)
                    }
                } label: { DigicamText("OPEN SETTINGS", size: 9, color: Digicam.amber) }
                .buttonStyle(.plain)
            }
        default:
            DigicamText("NO CARD", size: 11)
        }
    }
}

// MARK: - Digicam OSD pieces

enum Digicam {
    static let amber = Color(hex: "#ff9a2e")      // date imprint orange
    static let focus = Color(hex: "#5dff7a")      // focus-lock green
}

/// Chunky white OSD text with a hard black outline, like a 2003 pocket camera's LCD.
struct DigicamText: View {
    let text: String
    var size: CGFloat = 10
    var color: Color = .white
    init(_ text: String, size: CGFloat = 10, color: Color = .white) {
        self.text = text; self.size = size; self.color = color
    }
    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .heavy).monospacedDigit())
            .foregroundColor(color)
            .shadow(color: .black, radius: 0, x: 1, y: 0)
            .shadow(color: .black, radius: 0, x: -1, y: 0)
            .shadow(color: .black, radius: 0, x: 0, y: 1)
            .shadow(color: .black, radius: 0, x: 0, y: -1)
            .lineLimit(1)
            .fixedSize()
    }
}

struct DigicamOSD: View {
    let battery: BatteryInfo
    let shotsLeft: Int
    let now: Date
    let focusLockedAt: Date?

    private static let imprint: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "''yy  M  d"; return f
    }()

    var body: some View {
        ZStack {
            // Top row: mode + resolution on the left, battery + shot counter on the right.
            HStack(alignment: .center, spacing: 6) {
                DigicamText("AUTO", size: 9)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(.white, lineWidth: 1.2))
                    .shadow(color: .black, radius: 0, x: 1, y: 1)
                DigicamText("640x480", size: 9)
                DigicamText("FINE", size: 9)
                Spacer()
                BatteryGlyph(level: battery.level, low: battery.isLow)
                DigicamText("[ \(String(format: "%04d", shotsLeft)) ]", size: 10)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, 10).padding(.top, 8)

            // Center: autofocus brackets.
            FocusBrackets(locked: focusLockedAt.map { now.timeIntervalSince($0) < 1.2 } ?? false)
                .frame(width: 64, height: 46)

            // Bottom right: orange date imprint.
            Text(Self.imprint.string(from: now))
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundColor(Digicam.amber)
                .shadow(color: Digicam.amber.opacity(0.6), radius: 3)
                .shadow(color: .black.opacity(0.6), radius: 0, x: 1, y: 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 12).padding(.bottom, 32)   // sits above the booth controls
        }
    }
}

/// Classic four-corner AF frame; turns green briefly when "focus locks".
struct FocusBrackets: View {
    let locked: Bool
    var body: some View {
        Canvas { c, size in
            let l: CGFloat = 10
            var p = Path()
            for (x, y, dx, dy) in [(0.0, 0.0, 1.0, 1.0), (size.width, 0, -1, 1), (0, size.height, 1, -1), (size.width, size.height, -1, -1)] {
                p.move(to: CGPoint(x: x + dx * l, y: y)); p.addLine(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x, y: y + dy * l))
            }
            c.stroke(p, with: .color(.black.opacity(0.7)), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            c.stroke(p, with: .color(locked ? Digicam.focus : .white), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }
        .animation(.easeOut(duration: 0.15), value: locked)
    }
}

/// Outlined battery with three bars, drawn like a camera LCD icon.
struct BatteryGlyph: View {
    let level: Int
    let low: Bool
    var body: some View {
        let bars = level > 66 ? 3 : level > 33 ? 2 : level > 10 ? 1 : 0
        Canvas { c, size in
            let body = CGRect(x: 1, y: 1, width: size.width - 4, height: size.height - 2)
            let nub = CGRect(x: size.width - 3, y: size.height / 2 - 2, width: 2, height: 4)
            for (color, width) in [(Color.black, 3.0), (low ? Theme.red : .white, 1.2)] {
                c.stroke(Path(roundedRect: body, cornerRadius: 1.5), with: .color(color), lineWidth: width)
                c.fill(Path(nub), with: .color(color))
            }
            let barW = (body.width - 5) / 3
            for i in 0..<bars {
                let r = CGRect(x: body.minX + 2 + CGFloat(i) * (barW + 0.5), y: body.minY + 2, width: barW - 0.5, height: body.height - 4)
                c.fill(Path(r), with: .color(low ? Theme.red : .white))
            }
        }
        .frame(width: 20, height: 10)
    }
}

/// Camera-menu style filter chip: outlined white text, the active one inverted.
struct DigicamChip: View {
    let title: String
    let active: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 9, weight: .heavy))
                .tracking(0.4)
                .foregroundColor(active ? .black : .white)
                .padding(.horizontal, 6)
                .frame(height: 16)
                .background(active ? Color.white : Color.black.opacity(hover ? 0.75 : 0.5),
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(.white.opacity(active ? 1 : 0.85), lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: active)
    }
}

/// Round amber shutter button.
struct SnapButton: View {
    var title = "SNAP"
    let busy: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 9, weight: .heavy))
                .tracking(0.6)
                .foregroundColor(.black)
                .padding(.horizontal, 9)
                .frame(height: 16)
                .background(Capsule().fill(hover ? Color.white : Digicam.amber))
                .overlay(Capsule().stroke(.black.opacity(0.6), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
        .help("Take a 3-photo strip")
    }
}

/// One-second timer: amber ring filling around the shot number.
struct BoothCountdown: View {
    let start: Date
    let shot: Int
    let of: Int
    var body: some View {
        TimelineView(.animation) { ctx in
            let p = min(1, ctx.date.timeIntervalSince(start) / 1.0)
            ZStack {
                Circle().stroke(.black.opacity(0.55), lineWidth: 6)
                Circle().trim(from: 0, to: p)
                    .stroke(Digicam.amber, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    DigicamText("\(shot)", size: 24)
                    DigicamText("OF \(of)", size: 8, color: Digicam.amber)
                }
            }
            .frame(width: 58, height: 58)
        }
    }
}

/// The just-printed strip, tilted a little.
struct StripPreview: View {
    let image: CGImage
    let height: CGFloat
    var body: some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(height: height)
            .shadow(color: .black.opacity(0.5), radius: 6, y: 3)
            .rotationEffect(.degrees(3))
    }
}

/// Scanlines every 2 pt at 35% plus a slow rolling bright band (VHS filter only).
struct VHSOverlay: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { ctx in
            Canvas { c, size in
                var y: CGFloat = 0
                while y < size.height {
                    c.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(.black.opacity(0.35)))
                    y += 2
                }
                let t = ctx.date.timeIntervalSinceReferenceDate
                let band = CGFloat(t.truncatingRemainder(dividingBy: 6) / 6) * (size.height + 20) - 10
                c.fill(Path(CGRect(x: 0, y: band, width: size.width, height: 6)), with: .color(.white.opacity(0.08)))
            }
        }
        .allowsHitTesting(false)
    }
}


