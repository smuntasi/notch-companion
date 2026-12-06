import AppKit
import SwiftUI

/// Looks for the finished photo strip.
enum StripTheme: String, CaseIterable, Identifiable {
    case paper, riso, film, ink
    var id: String { rawValue }
    var title: String { rawValue.uppercased() }

    var background: Color {
        switch self {
        case .paper: return Theme.paper
        case .riso: return Theme.pink
        case .film: return Color(hex: "#161616")
        case .ink: return Theme.ink
        }
    }
    /// Frame line around each photo.
    var frame: Color {
        switch self {
        case .paper: return Theme.blue
        case .riso, .ink: return Theme.cream
        case .film: return .clear
        }
    }
    /// Off-register "misprint" block behind each photo.
    var misprint: Color? {
        switch self {
        case .paper, .ink: return Theme.pink
        case .riso: return Theme.blue
        case .film: return nil
        }
    }
    var text: Color {
        switch self {
        case .paper: return Theme.ink
        case .riso, .ink: return Theme.cream
        case .film: return Digicam.amber
        }
    }
    var accent: Color {
        switch self {
        case .paper: return Theme.blue
        case .riso: return Theme.ink
        case .ink: return Theme.pink
        case .film: return Theme.cream.opacity(0.7)
        }
    }
}

/// The printed strip: three photos stacked, a footer with the spider, the name and the date.
struct PhotoStripView: View {
    let photos: [CGImage]
    let theme: StripTheme
    let date: Date

    static let width: CGFloat = 220
    static let photoSize = CGSize(width: 192, height: 144)

    private static let stamp: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "''yy  M  d"; return f
    }()
    private static let footerDate: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "MMMM d, yyyy"; return f
    }()

    var body: some View {
        VStack(spacing: 10) {
            ForEach(photos.indices, id: \.self) { i in photo(photos[i]) }
            footer
        }
        .padding(.top, 14).padding(.bottom, 12)
        .frame(width: Self.width)
        .background(theme.background)
        .overlay { if theme == .film { sprockets } }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func photo(_ image: CGImage) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return Image(decorative: image, scale: 1)
            .resizable()
            .interpolation(.medium)
            .aspectRatio(contentMode: .fill)
            .frame(width: Self.photoSize.width, height: Self.photoSize.height)
            .clipped()
            .overlay(alignment: .bottomTrailing) {
                // Orange digicam date burned into the corner.
                Text(Self.stamp.string(from: date))
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(Digicam.amber)
                    .shadow(color: Digicam.amber.opacity(0.6), radius: 2)
                    .shadow(color: .black.opacity(0.5), radius: 0, x: 1, y: 1)
                    .padding(.trailing, 7).padding(.bottom, 5)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(theme.frame, lineWidth: theme == .paper ? 1.5 : 3))
            .background {
                if let misprint = theme.misprint { shape.fill(misprint).offset(x: 3, y: 3) }
            }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            SpriteImage(name: "mini_happy", date: date, size: 30)
            VStack(alignment: .leading, spacing: 1) {
                if theme == .film {
                    Text("NOTCH BOOTH")
                        .font(.system(size: 13, weight: .heavy, design: .monospaced))
                        .foregroundColor(theme.text)
                    Text(Self.stamp.string(from: date))
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(theme.accent)
                } else {
                    Text("notch booth")
                        .font(Theme.serif(17, bold: true, italic: true))
                        .tracking(-0.4)
                        .foregroundColor(theme.text)
                    Text(Self.footerDate.string(from: date).lowercased())
                        .font(Theme.serif(10, italic: true))
                        .foregroundColor(theme.accent)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(width: Self.photoSize.width)
        .padding(.top, 2)
    }

    /// Film theme: rounded perforations down both edges.
    private var sprockets: some View {
        GeometryReader { geo in
            let count = Int(geo.size.height / 16)
            ForEach(0..<count, id: \.self) { i in
                let y = 8 + CGFloat(i) * 16
                Group {
                    RoundedRectangle(cornerRadius: 1.5).frame(width: 6, height: 8).position(x: 6, y: y)
                    RoundedRectangle(cornerRadius: 1.5).frame(width: 6, height: 8).position(x: geo.size.width - 6, y: y)
                }
                .foregroundColor(Theme.cream.opacity(0.85))
            }
        }
    }
}

enum PhotoBooth {
    static let shots = 3

    /// Renders the strip at 3x (a 660 px wide PNG).
    @MainActor
    static func render(photos: [CGImage], theme: StripTheme, date: Date = Date()) -> CGImage? {
        let renderer = ImageRenderer(content: PhotoStripView(photos: photos, theme: theme, date: date))
        renderer.scale = 3
        return renderer.cgImage
    }

    /// ~/Pictures/Notch Booth (or NOTCH_DEBUG_BOOTH_DIR for test runs).
    static var folder: URL {
        if let dir = ProcessInfo.processInfo.environment["NOTCH_DEBUG_BOOTH_DIR"] { return URL(fileURLWithPath: dir) }
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
        return pictures.appendingPathComponent("Notch Booth")
    }

    static func save(_ image: CGImage, theme: StripTheme, date: Date = Date()) -> URL? {
        let dir = folder
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let url = dir.appendingPathComponent("Booth \(f.string(from: date)) \(theme.rawValue).png")
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return nil }
        do { try data.write(to: url) } catch {
            Log.write("booth: save failed \(error.localizedDescription)")
            return nil
        }
        return url
    }

    private static let shutter: NSSound? = NSSound(
        contentsOfFile: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Shutter.aif",
        byReference: true)

    static func playShutter() {
        guard ProcessInfo.processInfo.environment["NOTCH_DEBUG_BOOTH_DIR"] == nil else { return }
        shutter?.stop()
        shutter?.play()
    }
}
