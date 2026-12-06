import SwiftUI

// MARK: - Flow layout (wraps words onto new lines)

struct FlowLayout: Layout {
    var spacing: CGFloat = 4
    var lineSpacing: CGFloat = 2
    var center = true

    private func rows(_ subviews: Subviews, maxWidth: CGFloat) -> [[(Int, CGSize)]] {
        var rows: [[(Int, CGSize)]] = [[]]
        var x: CGFloat = 0
        for (i, sv) in subviews.enumerated() {
            let size = sv.sizeThatFits(.unspecified)
            if x > 0, x + spacing + size.width > maxWidth {
                rows.append([]); x = 0
            }
            x += (x > 0 ? spacing : 0) + size.width
            rows[rows.count - 1].append((i, size))
        }
        return rows
    }

    private func rowWidth(_ r: [(Int, CGSize)]) -> CGFloat {
        var w: CGFloat = 0
        for (_, size) in r { w += size.width }
        return w + spacing * CGFloat(max(0, r.count - 1))
    }

    private func rowHeight(_ r: [(Int, CGSize)]) -> CGFloat {
        var h: CGFloat = 0
        for (_, size) in r { h = max(h, size.height) }
        return h
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        let rs = rows(subviews, maxWidth: maxW)
        var width: CGFloat = 0
        var height: CGFloat = 0
        for r in rs {
            width = max(width, rowWidth(r))
            height += rowHeight(r)
        }
        height += lineSpacing * CGFloat(max(0, rs.count - 1))
        return CGSize(width: min(width, maxW), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for r in rows(subviews, maxWidth: bounds.width) {
            let rowW = rowWidth(r)
            let rowH = rowHeight(r)
            var x = center ? bounds.minX + (bounds.width - rowW) / 2 : bounds.minX
            for (i, size) in r {
                subviews[i].place(at: CGPoint(x: x, y: y + (rowH - size.height)), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += rowH + lineSpacing
        }
    }
}

// MARK: - Karaoke line

/// A lyric line where each word fills with ink as it's sung; the current word gets a pink underline.
struct KaraokeLine: View {
    let line: LyricLine
    let time: Double
    var font: Font
    var ink: Color = Theme.ink
    var faint: Color = Theme.ink.opacity(0.28)
    var underline = true
    var center = true
    var spacing: CGFloat = 4

    var body: some View {
        FlowLayout(spacing: spacing, lineSpacing: 1, center: center) {
            ForEach(Array(line.words.enumerated()), id: \.offset) { _, word in
                let current = time >= word.start && time < word.end
                HStack(spacing: 0) {
                    ForEach(Array(word.pieces.enumerated()), id: \.offset) { _, piece in
                        let text = piece.text.trimmingCharacters(in: .whitespaces)
                        let f = piece.end > piece.start ? min(1, max(0, (time - piece.start) / (piece.end - piece.start)))
                                                        : (time >= piece.start ? 1 : 0)
                        Text(text).font(font).foregroundColor(faint)
                            .overlay(alignment: .leading) {
                                Text(text).font(font).foregroundColor(ink)
                                    .mask(Rectangle().scaleEffect(x: f, anchor: .leading))
                            }
                    }
                }
                .overlay(alignment: .bottom) {
                    if underline {
                        Capsule().fill(Theme.pink)
                            .frame(height: 2)
                            .offset(y: 2)
                            .opacity(current ? 1 : 0)
                    }
                }
                .offset(y: current ? -1 : 0)
                .animation(.easeOut(duration: 0.12), value: current)
            }
        }
    }
}

/// Three pulsing pink dots for instrumental breaks.
struct BreakDots: View {
    let date: Date
    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3) { i in
                let phase = date.timeIntervalSinceReferenceDate * 2.4 - Double(i) * 0.5
                Circle().fill(Theme.pink)
                    .frame(width: 5, height: 5)
                    .opacity(0.35 + 0.65 * max(0, sin(phase)))
                    .offset(y: -2 * max(0, sin(phase)))
            }
        }
        .frame(height: 16)
    }
}

extension Lyrics {
    /// True while nothing is being sung: before the first line, on empty lines, or in a long gap.
    func isBreak(at t: Double, index: Int?) -> Bool {
        guard let i = index else { return true }
        let line = lines[i]
        if line.isBreak { return true }
        let next = i + 1 < lines.count ? lines[i + 1].start : .infinity
        return t > line.end + 1.5 && next - t > 2.0
    }
}

// MARK: - Ribbon under the collapsed notch

struct LyricRibbon: View {
    @EnvironmentObject var state: CompanionState

    var body: some View {
        if state.ribbonVisible, let lyrics = state.lyrics {
            GeometryReader { geo in
                TimelineView(.animation) { ctx in
                    let t = state.playhead.time(at: ctx.date)
                    let idx = lyrics.lineIndex(at: t)
                    let resting = lyrics.isBreak(at: t, index: idx)
                    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

                    ZStack {
                        if resting {
                            BreakDots(date: ctx.date)
                        } else if let i = idx {
                            let line = lyrics.lines[i]
                            let sinceStart = t - line.start
                            ZStack {
                                // Pink misprint flash for a moment when a new line lands.
                                if sinceStart < 0.3 {
                                    KaraokeLine(line: line, time: -1, font: Theme.serif(13, italic: true),
                                                faint: Theme.pink, underline: false)
                                        .offset(x: 2, y: 1)
                                        .opacity(0.7 * (1 - sinceStart / 0.3))
                                }
                                KaraokeLine(line: line, time: t, font: Theme.serif(13, italic: true))
                            }
                            .id(i)
                            .transition(.asymmetric(insertion: .offset(y: 8).combined(with: .opacity),
                                                    removal: .offset(y: -8).combined(with: .opacity)))
                        }
                    }
                    // Hug the line's natural width, wrapping only past 400 pt.
                    .frame(maxWidth: 400)
                    .fixedSize()
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(shape.fill(Theme.paper))
                    .overlay(shape.strokeBorder(Theme.blue, lineWidth: 1))
                    .background(shape.fill(Theme.pink).offset(x: 2, y: 2))
                    .animation(.spring(response: 0.35, dampingFraction: 0.86), value: idx)
                    .animation(.spring(response: 0.35, dampingFraction: 0.86), value: resting)
                    .position(x: geo.size.width / 2, y: state.notch.height + 22)
                }
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }
}

// MARK: - Lyrics tab

struct LyricsTab: View {
    @EnvironmentObject var state: CompanionState

    var body: some View {
        RisoCard(fill: Theme.paper) {
            HStack(spacing: 6) {
                Eyebrow("Lyrics")
                if let l = state.lyrics {
                    Text(l.wordSynced ? "word sync" : "line sync, words estimated")
                        .font(Theme.serif(9, italic: true)).foregroundColor(Theme.inkSoft)
                }
                Spacer()
                Text("ribbon").font(Theme.serif(10, italic: true)).foregroundColor(Theme.inkSoft)
                PaperToggle(on: $state.showRibbon)
            }
            .padding(.bottom, 4)

            if let lyrics = state.lyrics {
                TimelineView(.animation) { ctx in
                    let t = state.playhead.time(at: ctx.date)
                    let idx = lyrics.lineIndex(at: t)
                    let prev = idx.flatMap { $0 > 0 ? lyrics.lines[$0 - 1] : nil }
                    let nextIndex = (idx ?? -1) + 1
                    let next = nextIndex < lyrics.lines.count ? lyrics.lines[nextIndex] : nil
                    VStack(spacing: 5) {
                        Text(prev?.text ?? " ")
                            .font(Theme.serif(11, italic: true)).foregroundColor(Theme.inkSoft.opacity(0.7))
                            .lineLimit(1)
                        Group {
                            if lyrics.isBreak(at: t, index: idx) {
                                BreakDots(date: ctx.date)
                            } else if let i = idx {
                                KaraokeLine(line: lyrics.lines[i], time: t, font: Theme.serif(18, bold: true), spacing: 5)
                                    .id(i)
                                    .transition(.asymmetric(insertion: .offset(y: 10).combined(with: .opacity),
                                                            removal: .offset(y: -10).combined(with: .opacity)))
                            }
                        }
                        .frame(minHeight: 26)
                        Text(next?.text ?? " ")
                            .font(Theme.serif(11, italic: true)).foregroundColor(Theme.inkSoft)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .animation(.spring(response: 0.35, dampingFraction: 0.86), value: idx)
                }
            } else {
                Text(message)
                    .font(Theme.serif(12, italic: true))
                    .foregroundColor(Theme.inkSoft)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.trailing, 2).padding(.bottom, 2)
    }

    private var message: String {
        switch state.lyricsStatus {
        case .idle: return "play something on spotify"
        case .loading: return "finding the lyrics..."
        case .instrumental: return "instrumental. just vibes."
        case .plainOnly: return "only untimed lyrics exist for this one"
        case .notFound, .found: return "no synced lyrics for this song yet"
        }
    }
}

/// Small paper switch: blue when on, outlined when off.
struct PaperToggle: View {
    @Binding var on: Bool
    var body: some View {
        Button { withAnimation(.spring(response: 0.25, dampingFraction: 0.75)) { on.toggle() } } label: {
            ZStack(alignment: on ? .trailing : .leading) {
                Capsule().fill(on ? Theme.blue : Theme.paper)
                    .overlay(Capsule().strokeBorder(Theme.blue, lineWidth: 1))
                Circle().fill(on ? Theme.cream : Theme.blue).frame(width: 9, height: 9).padding(2.5)
            }
            .frame(width: 26, height: 14)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Lyric ribbon")
        .accessibilityValue(on ? "On" : "Off")
    }
}
