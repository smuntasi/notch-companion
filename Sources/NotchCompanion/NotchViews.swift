import SwiftUI

/// Black notch shape: straight top edge with small outward flares, rounded bottom corners.
struct NotchShape: Shape {
    var flare: CGFloat
    var bottomRadius: CGFloat

    var animatableData: CGFloat {
        get { bottomRadius }
        set { bottomRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let f = flare, r = min(bottomRadius, rect.height / 2)
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.minX + f, y: rect.minY + f),
                       control: CGPoint(x: rect.minX + f, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + f, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + f + r, y: rect.maxY),
                       control: CGPoint(x: rect.minX + f, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - f - r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - f, y: rect.maxY - r),
                       control: CGPoint(x: rect.maxX - f, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - f, y: rect.minY + f))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                       control: CGPoint(x: rect.maxX - f, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

struct NotchRootView: View {
    @EnvironmentObject var state: CompanionState

    var body: some View {
        let g = state.notch
        let f = Metrics.flare
        // Plain: tuck the shape in behind the real notch, where it can't be seen.
        let bodyW = state.expanded ? Metrics.expandedWidth : (state.isPlain ? g.width - 2 * f : g.collapsedWidth)
        let bodyH = state.expanded ? state.expandedHeight : g.height
        let radius = state.expanded ? Metrics.expandedRadius : Metrics.collapsedRadius
        let shape = NotchShape(flare: f, bottomRadius: radius)

        ZStack(alignment: .top) {
            // Black around the hardware notch; the paper sheet below fades in as it opens.
            shape.fill(Color.black)
            PaperSheet(radius: radius)
                .id(state.theme)
                .padding(.horizontal, f)
                .padding(.top, g.height)
                .opacity(state.expanded ? 1 : 0)

            if state.showContent {
                ExpandedView()
                    .id(state.theme)     // redraw everything in the new colors
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(y: -6)).combined(with: .scale(scale: 0.97, anchor: .top)),
                        removal: .opacity))
            } else if !state.isPlain {     // nothing to animate behind the real notch
                CollapsedView()
                    .frame(width: g.collapsedWidth, height: g.height)
                    .transition(.opacity)
            }
        }
        .frame(width: bodyW + 2 * f, height: bodyH)
        .clipShape(shape)
        .opacity(state.isPlain ? 0 : 1)
        .shadow(color: Color(hex: "#171319").opacity(state.expanded ? 0.22 : 0), radius: 11, y: 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(LyricRibbon())  // current lyric line on a paper strip below the notch
        .overlay(SongCardView())  // ticket that drops down when a new song starts
        .overlay(SpiderRig())    // swings below the notch, outside the clipped shape
        .overlay(VolumeHUDView()) // volume ticket while the volume keys are pressed
    }
}

/// Cream paper with the printed dot grid, rounded at the bottom to match the notch shape.
struct PaperSheet: View {
    let radius: CGFloat
    var body: some View {
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous)
        ZStack {
            SheetPrint()
        }
        .clipShape(shape)
    }
}

// MARK: - Collapsed

struct CollapsedView: View {
    @EnvironmentObject var state: CompanionState

    var body: some View {
        HStack(spacing: 0) {
            SpiderBadge(sprite: state.mood.miniSprite, away: state.act != nil)
                .frame(width: Metrics.wing, height: state.notch.height)
                .overlay(WingTrim(leading: true))
            Spacer().frame(width: state.notch.width)
            RightWing()
                .frame(width: Metrics.wing, height: state.notch.height)
                .overlay(WingTrim(leading: false))
        }
    }
}

/// The mini spider on a blue rounded "sticker".
struct SpiderBadge: View {
    let sprite: String
    var away = false   // out swinging on its thread
    var body: some View {
        DancingSprite(name: sprite, size: 18)
            .opacity(away ? 0 : 1)
            .frame(width: 26, height: 24)
            .background(Theme.shape(8).fill(Theme.current.badge))
    }
}

struct RightWing: View {
    @EnvironmentObject var state: CompanionState

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if state.lowBattery {
                    HStack(spacing: 3) {
                        InkBattery(level: state.battery.level, low: true)
                        Text("\(state.battery.level)%").font(Theme.serif(10, bold: true)).foregroundColor(Theme.red)
                    }
                } else {
                    PinkBars(color: Theme.spark)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !state.shelf.isEmpty {
                Circle().fill(Theme.spark).frame(width: 5, height: 5)
                    .padding(.top, 5).padding(.trailing, 5)
            }
        }
        .accessibilityLabel(state.shelf.isEmpty ? "Notch Companion" : "Notch Companion, \(state.shelf.count) on shelf")
    }
}

/// Fluoro-pink print bars driven by the audio bands.
struct PinkBars: View {
    @EnvironmentObject var audio: AudioLevels
    var peaks: [CGFloat] = [15, 17, 14, 12, 9]
    var bands: [Int] = [0, 1, 3, 5, 6]
    var width: CGFloat = 3
    var gap: CGFloat = 3
    var color = Theme.pink

    var body: some View {
        HStack(alignment: .center, spacing: gap) {
            ForEach(peaks.indices, id: \.self) { i in
                let level = audio.bands[min(bands[i], audio.bands.count - 1)]
                let height = 3 + (peaks[i] - 3) * level
                switch Theme.skin {
                case .ticket:       // barcode bars
                    Rectangle().fill(color).frame(width: [1.5, 3.5, 1.5, 2.5, 1.5][i % 5], height: height)
                case .handheld:     // stacked pixels
                    VStack(spacing: 1) { ForEach(0..<max(1, Int(height / 4)), id: \.self) { _ in Rectangle().fill(color).frame(width: 3, height: 3) } }
                        .frame(height: 18, alignment: .bottom)
                default:
                    RoundedRectangle(cornerRadius: 1).fill(color).frame(width: width, height: height)
                }
            }
        }
        .frame(height: 18)
        .opacity(audio.isActive ? 1 : 0.4)
        .animation(.easeOut(duration: 0.18), value: audio.isActive)
    }
}

// MARK: - Expanded

struct ExpandedView: View {
    @EnvironmentObject var state: CompanionState

    var body: some View {
        VStack(spacing: 0) {
            HeaderView()
                .frame(height: Metrics.headerHeight)
                .padding(.horizontal, 16)
            if state.capturing {
                QuickCaptureView()
                    .padding(.top, 8).padding(.horizontal, 12).padding(.bottom, 12)
                    .transition(.opacity)
            } else {
            VStack(alignment: .leading, spacing: 8) {
                TabStrip().frame(height: Metrics.tabHeight)
                Group {
                    switch state.tab {
                    case .home: HomeTab()
                    case .lyrics: LyricsTab()
                    case .shelf: ShelfTab()
                    case .notes: NotesTab()
                    case .clips: ClipsTab()
                    case .mirror: MirrorTab()
                    case .settings: SettingsTab()
                    }
                }
                .id(state.tab)
                .transition(.opacity.combined(with: .offset(y: 3)))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.top, 8)
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
            }
        }
        .frame(width: Metrics.expandedWidth, height: state.expandedHeight)
    }
}

/// On the black band: spider + mood on the left, battery, time and quit on the right.
struct HeaderView: View {
    @EnvironmentObject var state: CompanionState

    private static let timeFormat: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "h:mm a"; return f
    }()

    var body: some View {
        HStack(spacing: 8) {
            MascotStage()
                .frame(width: 44, height: Metrics.headerHeight)
                .clipped()
            Text(state.mood.label.lowercased())
                .font(Theme.serif(12, italic: true))
                .foregroundColor(state.mood == .alarmed ? Theme.spark : Theme.cream)
            // Quick capture from the island (same as Control-Option-Space).
            JotButton(active: state.capturing) { state.onCaptureRequest?() }
            Spacer()
            if let w = state.weather {
                Text(w.display).font(Theme.serif(11)).foregroundColor(Theme.cream)
                    .help("Feels like \(Int(w.feelsLikeC.rounded()))°C")
            }
            HStack(spacing: 5) {
                InkBattery(level: state.battery.level, color: Theme.cream, low: state.lowBattery)
                Text("\(state.battery.level)%").font(Theme.serif(11)).foregroundColor(Theme.cream)
            }
            Text(Self.timeFormat.string(from: state.now))
                .font(Theme.serif(11))
                .foregroundColor(Theme.cream)
            InkButton(icon: .sliders, size: 20, iconSize: 10, color: state.tab == .settings ? Theme.spark : Theme.cream, label: "Settings") {
                if state.capturing { return }
                withAnimation(CompanionState.tabSpring) { state.tab = state.tab == .settings ? .home : .settings }
            }
            InkButton(icon: .power, size: 20, iconSize: 9, color: Theme.cream, label: "Quit Notch Companion") {
                NSApp.terminate(nil)
            }
        }
    }
}

struct TabStrip: View {
    @EnvironmentObject var state: CompanionState

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Tab.strip) { tab in
                TabPill(tab: tab, selected: state.tab == tab) {
                    withAnimation(CompanionState.tabSpring) { state.tab = tab }
                }
            }
        }
    }
}

struct TabPill: View {
    let tab: Tab
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let shape = Theme.shape(9)
        Button(action: action) {
            Text(tab.rawValue)
                .font(Theme.serif(11, bold: true))
                .foregroundColor(selected ? Theme.current.onTab : Theme.current.onSheet)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(shape.fill(selected ? Theme.current.tab : (hover ? Theme.current.onSheet.opacity(0.1) : .clear)))
                .background(shape.fill(selected ? Theme.shade : .clear).offset(x: Theme.shift, y: Theme.shift))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
    }
}

// MARK: - Mascot (single spider, in the header)

struct MascotStage: View {
    @EnvironmentObject var state: CompanionState
    @EnvironmentObject var audio: AudioLevels
    private let x: CGFloat = 10
    private let size: CGFloat = 24

    var body: some View {
        TimelineView(.animation) { ctx in
            let now = ctx.date
            let t = now.timeIntervalSinceReferenceDate
            let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

            ZStack(alignment: .topLeading) {
                if let shot = state.oneShot, now.timeIntervalSince(shot.start) < shot.duration {
                    oneShotView(shot, now: now)
                } else {
                    switch state.mood {
                    case .alarmed:
                        SpriteImage(name: "full_alarmed", date: now, size: size).dressed("full_alarmed", size: size).offset(x: x, y: 5)
                    case .sleepy:
                        SpriteImage(name: "full_sleepy", date: now, size: size).dressed("full_sleepy", size: size).offset(x: x, y: 5)
                        sleepyZ(t: t)
                    case .happy:
                        // Swinging, with an extra kick to alternating sides on every beat.
                        let p = audio.pulse(at: now)
                        hanging(name: "full_swing", now: now,
                                angle: reduce ? 0 : 22 * sin(t * .pi / 1.7) + Double(audio.lean * 10 * p),
                                pulse: p)
                    case .idle:
                        hanging(name: "full_hang", now: now, angle: reduce ? 0 : 7 * sin(t * .pi / 1.8))
                    }
                }
            }
            .frame(width: 44, height: Metrics.headerHeight, alignment: .topLeading)
        }
    }

    private func hanging(name: String, now: Date, angle: Double, pulse: CGFloat = 0) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(Theme.thread).frame(width: 1, height: 4 + 2 * pulse)   // thread stretches on the hit
            SpriteImage(name: name, date: now, size: size)
                .dressed(name, size: size)
                .scaleEffect(x: 1 + 0.08 * pulse, y: 1 - 0.06 * pulse, anchor: .top)
        }
        .rotationEffect(.degrees(angle), anchor: .top)
        .offset(x: x, y: 1)
    }

    @ViewBuilder
    private func oneShotView(_ shot: OneShot, now: Date) -> some View {
        let p = min(1, now.timeIntervalSince(shot.start) / shot.duration)
        let eased = 1 - pow(1 - p, 3)
        switch shot.kind {
        case .shootWeb:
            let lunge = 6 * eased
            ZStack(alignment: .topLeading) {
                Path { path in
                    let start = CGPoint(x: x + lunge + size * 0.8, y: 5 + size * 0.45)
                    let len = 40 * eased
                    let a = -22 * Double.pi / 180
                    path.move(to: start)
                    path.addLine(to: CGPoint(x: start.x + len * cos(a), y: start.y + len * sin(a)))
                }
                .stroke(Theme.thread, lineWidth: 1)
                SpriteImage(name: "full_shoot_web", date: now, start: shot.start, once: true, size: size)
                    .dressed("full_shoot_web", size: size)
                    .offset(x: x + lunge, y: 5)
            }
        case .wave:
            SpriteImage(name: "full_wave", date: now, start: shot.start, once: true, size: size)
                .dressed("full_wave", size: size)
                .offset(x: x, y: 5)
        }
    }

    private func sleepyZ(t: TimeInterval) -> some View {
        let p = (t.truncatingRemainder(dividingBy: 1.4)) / 1.4
        return Text("z")
            .font(Theme.serif(10, bold: true, italic: true))
            .foregroundColor(Theme.pink)
            .opacity(1 - p)
            .offset(x: x + size - 4 + 6 * p, y: 6 - 13 * p)
    }
}
