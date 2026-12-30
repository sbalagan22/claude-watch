import SwiftUI

extension View {
    /// The 36pt buttons at the bottom of a window, only as wide as their words.
    func windowButton(_ kind: AppButtonStyle.Kind) -> some View {
        buttonStyle(.app(kind, big: true)).fixedSize()
    }
}

/// Words with the wider margins those buttons have.
struct WindowButtonLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 6) }
}

/// The drawn 40×24 switch. VoiceOver and the keyboard see a normal toggle.
struct KitSwitchStyle: ToggleStyle {
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule()
                .fill(configuration.isOn ? Palette.accent : Palette.switchOff)
                .frame(width: 40, height: 24)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(Palette.text).frame(width: 18, height: 18)
                        .shadow(color: .black.opacity(0.4), radius: 1.5, y: 1)
                        .padding(3)
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// The drawn pop-up.
struct KitSelect<Value: Hashable>: View {
    let label: String
    @Binding var value: Value
    let options: [(value: Value, title: String)]

    var body: some View {
        Menu {
            Picker(label, selection: $value) {
                ForEach(options, id: \.value) { Text($0.title).tag($0.value) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 10) {
                Text(title)
                Icon(.back, size: 11).rotationEffect(.degrees(-90))
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.app)
        .fixedSize()
        .accessibilityLabel(label)
        .accessibilityValue(title)
    }

    private var title: String { options.first { $0.value == value }?.title ?? "Choose" }
}

struct KitCard<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .kitSurface(Palette.card)
    }
}

/// A settings row: title and note on the left, the control on the right.
struct KitRow<Control: View>: View {
    let title: String
    var note = ""
    var isFirst = false
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13)).foregroundStyle(Palette.text)
                if !note.isEmpty {
                    Text(note).font(.system(size: 11.5)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            control
        }
        .frame(minHeight: 58)
        .overlay(alignment: .top) { if !isFirst { Palette.line.frame(height: 1) } }
    }
}

struct KitToggleRow: View {
    let title: String
    var note = ""
    var isFirst = false
    @Binding var isOn: Bool

    var body: some View {
        KitRow(title: title, note: note, isFirst: isFirst) {
            Toggle(title, isOn: $isOn).toggleStyle(KitSwitchStyle()).accessibilityHint(note)
        }
    }
}

/// The drawn segmented control.
struct KitSegments: View {
    let label: String
    let titles: [String]
    /// More than this go on further lines.
    var perLine = Int.max
    /// Also set when the selected one is clicked again.
    @Binding var selection: Int

    var body: some View {
        VStack(spacing: 2) {
            ForEach(Array(stride(from: 0, to: titles.count, by: min(perLine, titles.count))), id: \.self) { first in
                line(first..<min(first + min(perLine, titles.count), titles.count))
            }
        }
        .padding(2)
        .background(Palette.text.opacity(0.06), in: .rect(cornerRadius: 8))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private func line(_ indices: Range<Int>) -> some View {
        HStack(spacing: 0) {
            ForEach(indices, id: \.self) { index in
                Button { selection = index } label: {
                    Text(titles[index])
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(index == selection ? Palette.text : Palette.muted)
                        .frame(maxWidth: .infinity).frame(height: 26)
                        .background(index == selection ? Palette.ringTrack : .clear, in: .rect(cornerRadius: 6))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(index == selection ? .isSelected : [])
            }
        }
    }
}

struct KeyCaps: View {
    let keys: [String]
    var spoken = ""

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(key).font(.system(size: 13)).foregroundStyle(Palette.text)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 22, minHeight: 22)
                    .background(Palette.skeleton, in: .rect(cornerRadius: 5))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
}

struct CheckLine: View {
    let text: String
    var body: some View {
        HStack(spacing: 10) {
            Icon(.check).foregroundStyle(Palette.accentText)
            Text(text).font(.system(size: 13.5)).foregroundStyle(Palette.text)
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    func kitSurface(_ fill: Color, radius: CGFloat = 12, line: Color = Palette.line) -> some View {
        background(fill, in: .rect(cornerRadius: radius))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(line).allowsHitTesting(false) }
    }

    func kitSub() -> some View { font(.system(size: 11.5)).foregroundStyle(Palette.muted) }
}

/// A state icon that moves the way the menu bar does, for showing it at work.
struct MovingIcon: View {
    let state: IconState
    var size: CGFloat = 32
    /// What is behind the icon, to hide the dot with when it blinks off.
    var ground = Palette.base
    var tint: Color?
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion || !Preferences.shared.animationEnabled || ![.working, .needsYou].contains(state) {
            Icon(state, size: size).foregroundStyle(tint ?? state.color)
        } else {
            TimelineView(.periodic(from: .now, by: 1.0 / 12)) { timeline in
                moving(timeline.date.timeIntervalSinceReferenceDate)
            }
        }
    }

    @ViewBuilder
    private func moving(_ time: TimeInterval) -> some View {
        switch state {
        case .working:
            Icon(.idle, size: size).foregroundStyle(tint ?? state.color)
                .rotationEffect(.degrees(time.truncatingRemainder(dividingBy: 2.5) / 2.5 * 360))
        default:
            Icon(state, size: size).foregroundStyle(state.color)
                .overlay(alignment: .topTrailing) {
                    Circle().fill(ground.opacity(time.truncatingRemainder(dividingBy: 1) < 0.5 ? 0 : 0.85))
                        .frame(width: size * 13 / 36, height: size * 13 / 36)
                        .offset(x: size * -0.5 / 36, y: size * 0.5 / 36)
                }
        }
    }
}

extension Palette {
    /// The near-black wells in onboarding.
    static let well = Color(hex: 0x0B0B0A)
    static let added = Color(hex: 0xBAD3AB)
}

extension View {
    /// ⌘W, and Esc unless the screen uses it. There is no main menu to do it.
    func closesWithKeyboard(escape: Bool = true) -> some View {
        background {
            Group {
                Button("Close") { NSApp.keyWindow?.performClose(nil) }.keyboardShortcut("w", modifiers: .command)
                if escape { Button("Close") { NSApp.keyWindow?.performClose(nil) }.keyboardShortcut(.cancelAction) }
            }
            .opacity(0)
            .accessibilityHidden(true)
        }
    }
}
