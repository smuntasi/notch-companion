import AppKit
import SwiftUI

/// The paper ticket that drops below the notch when a new song starts.
struct SongCard: Equatable {
    let title: String
    let artist: String
    let art: NSImage?
    let start: Date

    static let drop: TimeInterval = 0.45
    static let hold: TimeInterval = 2.75
    static let fold: TimeInterval = 0.4
    static var duration: TimeInterval { drop + hold + fold }

    static func == (a: SongCard, b: SongCard) -> Bool { a.start == b.start && a.title == b.title }
}

enum ArtLoader {
    /// Downloads album art, giving up after a short wait so the card is never late.
    static func load(_ url: URL?) async -> NSImage? {
        // Only fetch from the web over HTTPS (never file:// or other schemes a player might report).
        guard let url, url.scheme?.lowercased() == "https" else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 1.5)
        req.cachePolicy = .returnCacheDataElseLoad
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              data.count < 10_000_000 else { return nil }
        return NSImage(data: data)
    }
}

/// Rounded ticket with two semicircle notches marking the perforation between stub and body.
struct TicketShape: Shape {
    var perforation: CGFloat
    var radius: CGFloat = 10
    var notch: CGFloat = 5

    func path(in rect: CGRect) -> Path {
        let base = Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
        let x = rect.minX + perforation
        var cuts = Path()
        cuts.addEllipse(in: CGRect(x: x - notch, y: rect.minY - notch, width: notch * 2, height: notch * 2))
        cuts.addEllipse(in: CGRect(x: x - notch, y: rect.maxY - notch, width: notch * 2, height: notch * 2))
        return base.subtracting(cuts)
    }
}

struct SongCardView: View {
    @EnvironmentObject var state: CompanionState
    private let stub: CGFloat = 70   // width of the art stub, where the perforation sits

    var body: some View {
        if let card = state.songCard, !state.expanded, state.volumeHUD == nil {
            GeometryReader { geo in
                TimelineView(.animation) { ctx in
                    let t = ctx.date.timeIntervalSince(card.start)
                    let m = motion(t)
                    ticket(card)
                        .scaleEffect(x: 1, y: m.scaleY, anchor: .top)
                        .rotationEffect(.degrees(m.tilt), anchor: .top)
                        .offset(y: m.dy)
                        .opacity(m.opacity)
                        .position(x: geo.size.width / 2, y: state.notch.height + 10 + 31)
                }
            }
            .allowsHitTesting(false)
        }
    }

    private func ticket(_ card: SongCard) -> some View {
        let shape = Theme.skin == .riso ? AnyShape(TicketShape(perforation: stub)) : AnyShape(Theme.shape(10, tear: stub))
        let ticket = Theme.skin == .ticket
        return HStack(spacing: 0) {
            CardArt(image: card.art)
                .frame(width: stub)
            // Perforation between the stub and the body.
            Path { p in p.move(to: CGPoint(x: 0, y: 6)); p.addLine(to: CGPoint(x: 0, y: 56)) }
                .stroke(Theme.blue.opacity(ticket ? 1 : 0.45), style: ticket ? TearLine.style : StrokeStyle(lineWidth: 1, dash: [2, 3]))
                .frame(width: 1, height: 62)
            VStack(alignment: .leading, spacing: 2) {
                Text("now playing")
                    .font(Theme.serif(9, bold: true, italic: true))
                    .foregroundColor(Theme.pink)
                Text(card.title)
                    .font(Theme.serif(15, bold: true))
                    .tracking(-0.3)
                    .foregroundColor(Theme.ink)
                    .lineLimit(1)
                Text(card.artist)
                    .font(Theme.serif(11, italic: true))
                    .foregroundColor(Theme.inkSoft)
                    .lineLimit(1)
            }
            .padding(.leading, 12).padding(.trailing, 16)
            .frame(maxWidth: 230, alignment: .leading)
        }
        .frame(height: 62)
        .fixedSize()
        .background(shape.fill(Theme.paper))
        .overlay(shape.stroke(Theme.edge, lineWidth: Theme.current.line))
        .background(shape.fill(Theme.shade).offset(x: Theme.shift, y: Theme.shift))
    }

    /// Drop with a little bounce and tilt, hold, then fold back up into the notch.
    private func motion(_ t: Double) -> (dy: CGFloat, tilt: Double, scaleY: CGFloat, opacity: Double) {
        let d = SongCard.drop, h = SongCard.hold, f = SongCard.fold
        if t < d {
            let p = max(0, t / d)
            let c1 = 1.70158, c3 = c1 + 1
            let back = 1 + c3 * pow(p - 1, 3) + c1 * pow(p - 1, 2)
            return (CGFloat(-50 * (1 - back)), -5 * (1 - p), 1, min(1, p * 3))
        }
        if t < d + h {
            let s = t - d
            return (0, 1.2 * exp(-s * 3) * sin(s * 9), 1, 1)   // small settling wobble
        }
        let p = min(1, (t - d - h) / f)
        let ease = p * p
        return (CGFloat(-14 * ease), 0, CGFloat(max(0.02, 1 - ease)), 1 - ease)
    }
}

/// Album art on the ticket stub (a riso placeholder when there's no art).
struct CardArt: View {
    let image: NSImage?
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        ZStack {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Color(hex: "#ecbbad")
                Circle().fill(Theme.pink).frame(width: 26, height: 26).offset(x: 2, y: 2)
                Circle().fill(Theme.blue).frame(width: 20, height: 20).offset(x: -2, y: -1)
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.blue, lineWidth: 1))
    }
}
