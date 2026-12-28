import ServiceManagement
import SwiftUI

/// The customization dashboard, opened from the sliders button in the header.
/// Left: a live preview and the pages. Right: the options of the current page.
struct SettingsTab: View {
    @EnvironmentObject var state: CompanionState

    var body: some View {
        HStack(spacing: 10) {
            VStack(spacing: 8) {
                Group {
                    if state.settingsPage == .charging { ChargePreview(look: state.shownLook, lit: state.chargeLight) }
                    else { AvatarPreview() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.current.onSheet.opacity(0.8), lineWidth: 1))
                VStack(spacing: 2) {
                    ForEach(SettingsPage.allCases, id: \.self) { page in
                        Pill(page.rawValue, selected: state.settingsPage == page, leading: true) { state.settingsPage = page }
                            .frame(height: 22)
                    }
                }
            }
            .frame(width: 124)

            RisoCard(padding: EdgeInsets(top: 11, leading: 14, bottom: 9, trailing: 14)) {
                switch state.settingsPage {
                case .theme: ThemePage()
                case .look: LookPage()
                case .charging: ChargingPage()
                case .island: IslandPage()
                case .system: SystemPage()
                }
            }
        }
        .padding(.trailing, 2).padding(.bottom, 2)   // room for the pink offset print
    }
}

// MARK: - Pages

private struct LookPage: View {
    @EnvironmentObject var state: CompanionState

    var body: some View {
        Heading("Character", SpriteLibrary.shared.avatars.first { $0.id == state.avatar }?.name)
        HStack(spacing: 6) {
            ForEach(SpriteLibrary.shared.avatars) { a in
                Tile(selected: state.avatar == a.id, label: a.name) { state.avatar = a.id } content: {
                    TimelineView(.animation(minimumInterval: 0.1)) { ctx in
                        SpriteImage(name: state.avatar == a.id ? "mini_happy" : "mini_idle", date: ctx.date, avatar: a.id, size: 40)
                    }
                }
                .frame(height: 56)
            }
        }
        .padding(.bottom, 18)

        Heading("Color", Coat.all.first { $0.id == state.coat }?.name)
        HStack(spacing: 0) {
            ForEach(Coat.all) { coat in
                Dot(selected: state.coat == coat.id, label: coat.name) { state.coat = coat.id } fill: {
                    if let ramp = coat.ramp {
                        LinearGradient(colors: [Color(hex: ramp["L"]!), Color(hex: ramp["R"]!), Color(hex: ramp["D"]!)], startPoint: .top, endPoint: .bottom)
                    } else {
                        SpriteImage(name: "mini_idle", date: .distantPast, coat: "own", size: 20).scaleEffect(1.5)
                    }
                }
            }
        }
    }
}

/// Every theme as a tiny island drawn in its own shapes and letters.
private struct ThemePage: View {
    @EnvironmentObject var state: CompanionState
    var body: some View {
        VStack(spacing: 7) {
            grid(ThemeColors.looks, columns: 4, height: 54)
            Spacer(minLength: 0)
            grid(ThemeColors.colors, columns: 6, height: 40)
        }
    }

    private func grid(_ themes: [ThemeColors], columns: Int, height: CGFloat) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 7) {
            ForEach(themes) { t in
                ThemeTile(theme: t, selected: state.theme == t.id) { state.theme = t.id }.frame(height: height)
            }
        }
    }
}

private struct ThemeTile: View {
    let theme: ThemeColors
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let frame = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let card = SkinShape(skin: theme.skin, radius: 5)
        Button(action: action) {
            VStack(spacing: 0) {
                HStack {
                    theme.badge.frame(width: 7, height: 5)
                    Spacer()
                    HStack(spacing: 1) { ForEach([4, 6, 3], id: \.self) { theme.spark.frame(width: 1.5, height: $0) } }
                }
                .padding(.horizontal, 6).frame(height: 9).background(.black)
                Text(theme.name)
                    .font(Theme.font(theme.skin, theme.skin == .riso ? 10 : 11, bold: true))
                    .foregroundColor(theme.ink).lineLimit(1).minimumScaleFactor(0.6)
                    .padding(.horizontal, 5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(card.fill(theme.tile))
                    .overlay(card.strokeBorder(theme.edge, lineWidth: 1))
                    .background(card.fill(theme.shift == 0 ? .clear : theme.shade).offset(x: 1.5, y: 1.5))
                    .padding(6)
                    .background(SheetPrint(theme: theme, scale: 0.6))
            }
            .clipShape(frame)
            .overlay(frame.strokeBorder(Theme.ink.opacity(0.25), lineWidth: 1))
            .overlay(frame.inset(by: -2.5).stroke(selected ? Theme.pink : .clear, lineWidth: 2.5))
            .scaleEffect(hover ? 1.04 : 1)
            .contentShape(frame)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hover)
        .help(theme.name)
        .accessibilityLabel(theme.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ChargingPage: View {
    @EnvironmentObject var state: CompanionState
    @State private var sounds = ChargeSounds.names()

    private var menuOpen: Bool { state.styleMenu && state.chargeLight }

    private var colorName: String {
        ChargeLook.swatches.first { $0.paint == state.chargeLook.paint }?.name ?? "Custom"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Heading("Light", colorName)
                Spacer()
                PaperToggle(on: $state.chargeLight).accessibilityLabel("Charging light")
            }
            Group {
                StyleField().padding(.bottom, 7)
                HStack(spacing: 0) {
                    ForEach(ChargeLook.swatches, id: \.name) { s in
                        Dot(selected: state.chargeLook.paint == s.paint, size: 18, label: s.name) { state.chargeLook.paint = s.paint } fill: {
                            if s.paint == .rainbow {
                                AngularGradient(colors: (0...6).map { Color(hue: Double($0) / 6, saturation: 0.65, brightness: 1) }, center: .center)
                            } else {
                                ChargeLook(paint: s.paint).ink(at: 0).hot
                            }
                        }
                    }
                }
                HueSlider(paint: $state.chargeLook.paint).padding(.vertical, 4)
            }
            .disabled(!state.chargeLight)
            .opacity(state.chargeLight ? 1 : 0.4)

            HStack(spacing: 8) {
                Heading("Sound", nil)
                Spacer()
                PaperToggle(on: $state.chargeSound).accessibilityLabel("Charging sound")
            }
            .padding(.top, 6)
            HStack(spacing: 8) {
                if sounds.isEmpty {
                    Text("Add your own sound files").font(Theme.serif(11, italic: true)).foregroundColor(Theme.inkSoft)
                } else {
                    InkButton(icon: .prev, size: 20, iconSize: 8, label: "Previous sound") { step(-1) }
                    Text(ChargeSounds.title(sounds.contains(state.chargeLook.sound) ? state.chargeLook.sound : sounds[0]))
                        .font(Theme.serif(12, bold: true)).foregroundColor(Theme.ink).lineLimit(1).frame(width: 118)
                    InkButton(icon: .next, size: 20, iconSize: 8, label: "Next sound") { step(1) }
                    PaperSlider(value: $state.chargeLook.volume, label: "Volume") { state.onSoundAudition?() }
                }
                Spacer(minLength: 0)
                InkButton(icon: .file, size: 20, iconSize: 10, label: "Open the sounds folder") { ChargeSounds.openFolder() }
            }
            .frame(height: 24)
            .disabled(!state.chargeSound)
            .opacity(state.chargeSound ? 1 : 0.4)

            Spacer(minLength: 0)
            HStack(spacing: 10) {
                Eyebrow("Speed")
                Choice(options: ChargeLook.Speed.allCases, title: \.rawValue, value: $state.chargeLook.speed).frame(width: 170)
                Spacer(minLength: 0)
                Pill("Try it", selected: true) { state.tryChargeLight() }.frame(width: 84)
            }
            .frame(height: 22)
            .disabled(!state.chargeLight && !state.chargeSound)
            .opacity(state.chargeLight || state.chargeSound ? 1 : 0.4)
        }
        // The open menu takes the place of everything below the field.
        .mask(alignment: .top) { Rectangle().padding(-6).frame(maxHeight: menuOpen ? 45 : .infinity, alignment: .top) }
        .overlay {
            if menuOpen { StyleMenu().padding(.top, 48) }
        }
        .animation(.easeOut(duration: 0.12), value: state.styleMenu)
        .onAppear { sounds = ChargeSounds.names() }
        .onDisappear { state.styleMenu = false; state.styleHover = nil }
    }

    private func step(_ by: Int) {
        let i = sounds.firstIndex(of: state.chargeLook.sound) ?? 0
        state.chargeLook.sound = sounds[(i + by + sounds.count) % sounds.count]
        state.onSoundAudition?()
    }
}

/// The closed dropdown: the picked style and what it does.
private struct StyleField: View {
    @EnvironmentObject var state: CompanionState
    @State private var hover = false
    var body: some View {
        let shape = Theme.shape(8), style = state.chargeLook.style
        Button { state.styleMenu.toggle(); state.styleHover = nil } label: {
            HStack(spacing: 7) {
                Text(style.rawValue).font(Theme.serif(12, bold: true)).foregroundColor(Theme.ink)
                Text(style.about).font(Theme.serif(10, italic: true)).foregroundColor(Theme.inkSoft)
                Spacer(minLength: 4)
                Path { p in p.move(to: .zero); p.addLine(to: CGPoint(x: 9, y: 0)); p.addLine(to: CGPoint(x: 4.5, y: 6)); p.closeSubpath() }
                    .fill(Theme.ink).frame(width: 9, height: 6)
                    .rotationEffect(.degrees(state.styleMenu ? 180 : 0))
            }
            .lineLimit(1)
            .padding(.horizontal, 10).frame(height: 24)
            .background(shape.fill(Theme.ink.opacity(hover ? 0.1 : 0.04)))
            .overlay(shape.strokeBorder(Theme.ink.opacity(0.45), lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel("Light style, \(style.rawValue)")
    }
}

/// The open dropdown. Resting on a style plays it in the preview; clicking picks it.
private struct StyleMenu: View {
    @EnvironmentObject var state: CompanionState
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(ChargeLook.Style.groups, id: \.name) { group in
                        Eyebrow(group.name).padding(.leading, 8).padding(.top, 6).padding(.bottom, 2)
                        ForEach(group.styles, id: \.self) { row($0).id($0) }
                    }
                }
                .padding(4)
            }
            .onAppear { scroll.scrollTo(state.chargeLook.style, anchor: .center) }
        }
        .padding(.vertical, 4)
        .background(shape.fill(Theme.paper))
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.ink.opacity(0.6), lineWidth: 1))
        .onHover { if !$0 { state.styleHover = nil } }
    }

    private func row(_ s: ChargeLook.Style) -> some View {
        let picked = state.chargeLook.style == s, over = state.styleHover == s
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        return Button { state.chargeLook.style = s; state.styleHover = nil; state.styleMenu = false } label: {
            HStack(spacing: 7) {
                Text(s.rawValue).font(Theme.serif(12, bold: true)).foregroundColor(picked ? Theme.onMain : Theme.ink).frame(width: 78, alignment: .leading)
                Text(s.about).font(Theme.serif(10, italic: true)).foregroundColor(picked ? Theme.onMain.opacity(0.85) : Theme.inkSoft)
                Spacer(minLength: 0)
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 8).frame(height: 22)
            .background(shape.fill(picked ? Theme.current.main : Theme.ink.opacity(over ? 0.1 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if $0 { state.styleHover = s } }
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

private struct IslandPage: View {
    @EnvironmentObject var state: CompanionState

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SettingRow("Hide until I hover", note: "Plain notch until your cursor goes up to it", on: $state.hideUntilHover)
                .padding(.bottom, 4)
            Group {
                SettingRow("Song cards", on: $state.showSongCards)
                SettingRow("Lyrics under the notch", on: $state.showRibbon)
                SettingRow("Character drops down", on: $state.showActs)
            }
            .disabled(state.hideUntilHover)      // hidden anyway
            .opacity(state.hideUntilHover ? 0.4 : 1)
            SettingRow("Weather outfits", on: $state.weatherOutfits)
        }
        .animation(.easeOut(duration: 0.15), value: state.hideUntilHover)
    }
}

/// Everything that touches the rest of the Mac.
private struct SystemPage: View {
    @EnvironmentObject var state: CompanionState
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var cleared = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SettingRow("Open at login", on: Binding(get: { atLogin }, set: setLogin))
            SettingRow("Volume ticket", note: "Replaces Apple's popup. Needs Accessibility", on: $state.volumeTicket)
            SettingRow("Clipboard history", note: "Kept on this Mac. Skips password managers", on: $state.keepClips)
            Spacer(minLength: 0)
            HStack {
                Text("Forget everything copied").font(Theme.serif(12, bold: true)).foregroundColor(Theme.ink)
                Spacer()
                Pill(cleared ? "Cleared" : "Clear", selected: true) { state.clearClips(); cleared = true }.frame(width: 84, height: 22)
            }
        }
        .onAppear { atLogin = SMAppService.mainApp.status == .enabled }
    }

    private func setLogin(_ on: Bool) {
        do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
        catch { Log.write("login item: \(error.localizedDescription)") }
        atLogin = SMAppService.mainApp.status == .enabled
        if on, SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}

// MARK: - Previews

/// The avatar as it is right now, on a small piece of the island.
private struct AvatarPreview: View {
    @EnvironmentObject var state: CompanionState
    var body: some View {
        ZStack {
            SheetPrint()
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                VStack(spacing: 0) {
                    Rectangle().fill(Theme.current.onSheet.opacity(0.7)).frame(width: 1, height: 10)
                    SpriteImage(name: "full_wave", date: ctx.date, size: 64)
                }
                .rotationEffect(.degrees(still ? 0 : 7 * sin(t * 1.9)), anchor: .top)
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }
}

/// A tiny screen with the light looping around its edge, drawn by the real effect.
private struct ChargePreview: View {
    let look: ChargeLook
    let lit: Bool
    @State private var start = Date()

    var body: some View {
        GeometryReader { geo in
            // The real scene at a quarter of the size, on a dark desktop.
            let k: CGFloat = 0.25
            let size = CGSize(width: geo.size.width / k, height: geo.size.height / k)
            let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let notch = NotchGeometry(width: 120, height: 32)
            let scene = ChargeScene(size: size, notch: notch, fromRight: false, look: look, calm: calm)
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                Canvas { c, _ in
                    c.fill(Path(CGRect(origin: .zero, size: geo.size)), with: .color(Color(hex: "#2a2740")))
                    c.scaleBy(x: k, y: k)
                    if lit {
                        var glow = c
                        scene.draw(&glow, t: max(0, ctx.date.timeIntervalSince(start)).truncatingRemainder(dividingBy: look.duration + 0.4))
                    }
                    let w = notch.collapsedWidth
                    c.fill(NotchShape(flare: 8, bottomRadius: 12).path(in: CGRect(x: size.width / 2 - w / 2 - 8, y: 0, width: w + 16, height: notch.height)), with: .color(.black))
                }
            }
        }
        .onChange(of: look) { start = Date() }
        .accessibilityHidden(true)
    }
}

// MARK: - Controls

private struct Heading: View {
    let text: String, value: String?
    init(_ text: String, _ value: String?) { self.text = text; self.value = value }
    var body: some View {
        HStack(spacing: 6) {
            Eyebrow(text)
            if let value { Text(value.lowercased()).font(Theme.serif(10, italic: true)).foregroundColor(Theme.inkSoft) }
        }
        .frame(height: 14)
        .padding(.bottom, 5)
    }
}

/// Filled when selected, like the tabs.
private struct Pill: View {
    let title: String, selected: Bool, leading: Bool, action: () -> Void
    @State private var hover = false
    init(_ title: String, selected: Bool, leading: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.selected = selected; self.leading = leading; self.action = action
    }
    var body: some View {
        let shape = Theme.shape(8)
        // The page list lies on the sheet, the rest on a card.
        let look = Theme.current
        let fill = leading ? look.tab : look.main, on = leading ? look.onTab : look.onMain, off = leading ? look.onSheet : look.ink
        Button(action: action) {
            Text(title)
                .font(Theme.serif(11, bold: true))
                .foregroundColor(selected ? on : off)
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, leading ? 10 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: leading ? .leading : .center)
                .background(shape.fill(selected ? fill : (hover ? off.opacity(0.1) : .clear)))
                .background(shape.fill(selected ? Theme.shade : .clear).offset(x: Theme.shift * 0.75, y: Theme.shift * 0.75))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// One of a few words in a row.
private struct Choice<Value: Hashable>: View {
    let options: [Value]
    let title: (Value) -> String
    @Binding var value: Value
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { o in Pill(title(o), selected: value == o) { value = o } }
        }
    }
}

private struct Tile<Content: View>: View {
    let selected: Bool
    let label: String
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var hover = false
    var body: some View {
        let shape = Theme.shape(11)
        Button(action: action) {
            content
                .scaleEffect(hover ? 1.08 : 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(shape.fill(selected ? Theme.paper : Theme.ink.opacity(hover ? 0.08 : 0.03)))
                .overlay(shape.strokeBorder(selected ? Theme.blue : .clear, lineWidth: 1.5))
                .background(shape.fill(selected ? Theme.shade : .clear).offset(x: Theme.shift * 0.75, y: Theme.shift * 0.75))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hover)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Round color swatch with a ring when selected.
private struct Dot<Fill: View>: View {
    let selected: Bool
    var size: CGFloat = 20
    let label: String
    let action: () -> Void
    @ViewBuilder let fill: Fill
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            fill
                .frame(width: size, height: size)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Theme.ink.opacity(0.35), lineWidth: 1))
                .padding(3)
                .overlay(Circle().strokeBorder(selected ? Theme.blue : .clear, lineWidth: 2))
                .scaleEffect(hover ? 1.1 : 1)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hover)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Any color at all: drag along the rainbow.
private struct HueSlider: View {
    @Binding var paint: ChargeLook.Paint
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width - 14
            ZStack(alignment: .leading) {
                Capsule().fill(LinearGradient(colors: (0...12).map { Color(hue: Double($0) / 12, saturation: 0.6, brightness: 1) }, startPoint: .leading, endPoint: .trailing))
                    .overlay(Capsule().strokeBorder(Theme.ink.opacity(0.35), lineWidth: 1))
                    .frame(height: 8)
                if case .hue(let h) = paint {
                    Circle().fill(Color(hue: h, saturation: 0.6, brightness: 1))
                        .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                        .overlay(Circle().strokeBorder(Theme.blue, lineWidth: 1))
                        .frame(width: 14, height: 14)
                        .offset(x: w * h)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { paint = .hue(min(1, max(0, ($0.location.x - 7) / w))) })
        }
        .frame(height: 14)
        .accessibilityLabel("Custom color")
    }
}

private struct PaperSlider: View {
    @Binding var value: Double
    let label: String
    let done: () -> Void
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width - 12
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.blue.opacity(0.2)).frame(height: 4)
                Capsule().fill(Theme.blue).frame(width: 6 + w * value, height: 4)
                Circle().fill(Theme.blue).frame(width: 12, height: 12).offset(x: w * value)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value = min(1, max(0, ($0.location.x - 6) / w)) }
                .onEnded { _ in done() })
        }
        .frame(width: 84, height: 16)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue("\(Int(value * 100)) percent")
    }
}

private struct SettingRow: View {
    let title: String
    let note: String?
    @Binding var on: Bool

    init(_ title: String, note: String? = nil, on: Binding<Bool>) {
        self.title = title; self.note = note; _on = on
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Theme.serif(12, bold: true)).foregroundColor(Theme.ink)
                if let note { Text(note).font(Theme.serif(10, italic: true)).foregroundColor(Theme.inkSoft) }
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            PaperToggle(on: $on)
                .accessibilityLabel(title)
        }
        .frame(minHeight: 28)
        .contentShape(Rectangle())
        .onTapGesture { on.toggle() }
    }
}
