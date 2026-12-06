import SwiftUI

/// Paper card for jotting a thought: opens with Control-Option-Space, Return saves to Notes, Esc closes.
struct QuickCaptureView: View {
    @EnvironmentObject var state: CompanionState
    @State private var text = ""
    @State private var saved = false
    @FocusState private var focused: Bool

    var body: some View {
        RisoCard(fill: Theme.paper) {
            HStack(spacing: 6) {
                InkIcon(kind: .note, color: Theme.blue).frame(width: 10, height: 9)
                Eyebrow("Quick capture")
                Spacer()
                Text("return saves · esc closes")
                    .font(Theme.serif(9, italic: true))
                    .foregroundColor(Theme.inkSoft)
            }
            .padding(.bottom, 8)

            ZStack(alignment: .leading) {
                if text.isEmpty && !saved {
                    Text("jot something down...")
                        .font(Theme.serif(17, italic: true))
                        .foregroundColor(Theme.ink.opacity(0.3))
                }
                if saved {
                    HStack(spacing: 6) {
                        InkIcon(kind: .check, color: Theme.pink).frame(width: 12, height: 10)
                        Text("saved to notes")
                            .font(Theme.serif(17, bold: true, italic: true))
                            .foregroundColor(Theme.pink)
                    }
                    .transition(.offset(y: 6).combined(with: .opacity))
                } else {
                    TextField("", text: $text)
                        .textFieldStyle(.plain)
                        .font(Theme.serif(17))
                        .foregroundColor(Theme.ink)
                        .tint(Theme.pink)
                        .focused($focused)
                        .onSubmit(save)
                        .onExitCommand { state.endCapture() }
                }
            }
            .frame(height: 26)
            .padding(.bottom, 4)
            // Blue ink rule under the line you're writing on.
            Rectangle().fill(Theme.blue.opacity(0.35)).frame(height: 1)

            if !state.recentCaptures.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(state.recentCaptures, id: \.self) { line in
                        Text(line)
                            .font(Theme.serif(11, italic: true))
                            .foregroundColor(Theme.inkSoft)
                            .lineLimit(1)
                    }
                }
                .padding(.top, 8)
            }
        }
        .padding(.trailing, 2).padding(.bottom, 2)
        .onAppear {
            // Give the panel a moment to become key, then put the cursor in the field.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { focused = true }
            // Debug: NOTCH_DEBUG_CAPTURE_TEXT types and saves a sample note.
            if let sample = ProcessInfo.processInfo.environment["NOTCH_DEBUG_CAPTURE_TEXT"] {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { text = sample }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { save() }
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: saved)
    }

    private func save() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { state.endCapture(); return }
        state.saveCapture(trimmed)
        text = ""
        saved = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { state.endCapture() }
    }
}

/// Small paper "jot" pill in the notch header that opens quick capture.
struct JotButton: View {
    let active: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                InkIcon(kind: .note, color: active || hover ? Theme.ink : Theme.cream).frame(width: 9, height: 8)
                Text(active ? "close" : "jot")
                    .font(Theme.serif(11, italic: true))
                    .foregroundColor(active || hover ? Theme.ink : Theme.cream)
            }
            .padding(.horizontal, 8).frame(height: 20)
            .background(Capsule().fill(active || hover ? Theme.paper : Color.white.opacity(0.08)))
            .overlay(Capsule().strokeBorder(Theme.cream.opacity(active || hover ? 0 : 0.35), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
        .help("Quick capture (Control-Option-Space)")
    }
}
