import AppKit
import SwiftUI

// Flat design system. One rule: colour and type do the work. There are no
// gradients, bevels, glows or inner shadows. The only shadow in the app is a
// one-point contact shadow under things that can be pressed or dragged, so a
// button or a slider thumb reads as separate from the surface it sits on.

extension View {
    /// The single, light shadow used to tell controls from the surface.
    func liftShadow(_ on: Bool = true) -> some View {
        shadow(color: .black.opacity(on ? 0.14 : 0), radius: 0.8, x: 0, y: 1)
    }

    /// A flat group of related controls.
    func panel(radius: CGFloat = 14) -> some View {
        modifier(PanelBackground(radius: radius))
    }
}

private struct PanelBackground: ViewModifier {
    @Environment(\.finish) private var finish
    let radius: CGFloat

    func body(content: Content) -> some View {
        content.background(
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(finish.panel)
        )
    }
}

extension Finish {
    /// Surface of a group of controls: the body, one step darker.
    var panel: Color { bodyShade.opacity(isDark ? 0.55 : 0.45) }
    /// Hairlines and empty tracks.
    var line: Color { ink.opacity(isDark ? 0.16 : 0.14) }
}

// MARK: Buttons

/// Flat key. `prominent` fills it with the signal colour (the play key);
/// `latched` inverts it (a state that is on).
struct FlatKey: ButtonStyle {
    @Environment(\.finish) private var finish
    @Environment(\.isEnabled) private var enabled
    var radius: CGFloat = 8
    var prominent = false
    var latched = false

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let fill: Color = prominent ? finish.signal : (latched ? finish.ink : finish.key)
        let ink: Color = prominent ? finish.onSignal : (latched ? finish.body : finish.keyInk)
        configuration.label
            .foregroundStyle(ink)
            .background(shape.fill(fill).liftShadow(!down))
            .overlay(shape.fill(Color.black.opacity(down ? 0.12 : 0)))
            .opacity(enabled ? 1 : 0.4)
            .contentShape(shape)
            .onChange(of: down) { _, isDown in if isDown { Haptic.press() } }
    }
}

/// A key holding one SF Symbol.
struct IconKey: View {
    let symbol: String
    let label: String
    var size: CGFloat = 28
    var latched = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .bold))
                .frame(width: size, height: size)
        }
        .buttonStyle(FlatKey(radius: size * 0.28, latched: latched))
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Bare symbol, no key behind it (secondary actions).
struct GhostIcon: View {
    @Environment(\.finish) private var finish
    let symbol: String
    let label: String
    var size: CGFloat = 24
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.5, weight: .semibold))
                .foregroundStyle(finish.inkDim)
                .frame(width: size, height: size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: Number with arrows

/// A whole number with up and down arrows. The arrows repeat while held; the
/// number can also be scrolled, or clicked and typed.
struct ArrowStepper: View {
    @Environment(\.finish) private var finish
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var width: CGFloat = 62
    var height: CGFloat = 34
    var suffix = ""

    @ViewState private var editing = false
    @ViewState private var draft = ""
    @FocusState private var focused: Bool

    private func set(_ v: Int) {
        let c = min(max(v, range.lowerBound), range.upperBound)
        if c != value {
            value = c
            Haptic.detent()
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            Group {
                if editing {
                    TextField("", text: $draft)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.center)
                        .focused($focused)
                        .onSubmit { commit() }
                        .onExitCommand { editing = false }
                        .onChange(of: focused) { _, f in if !f { commit() } }
                } else {
                    Text("\(value)\(suffix)")
                        .contentTransition(.numericText(value: Double(value)))
                        .animation(.snappy(duration: 0.15), value: value)
                        .onTapGesture {
                            draft = "\(value)"
                            editing = true
                            focused = true
                        }
                }
            }
            .font(Face.numeral(height * 0.5))
            .foregroundStyle(finish.keyInk)
            .frame(maxWidth: .infinity)

            VStack(spacing: 1) {
                arrow("chevron.up", "Increase \(label)", by: 1)
                arrow("chevron.down", "Decrease \(label)", by: -1)
            }
            .padding(.trailing, 3)
        }
        .frame(width: width, height: height)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(finish.key).liftShadow())
        .background(ScrollCatcher { set(value + $0) })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(value)")
        .accessibilityAdjustableAction { set(value + ($0 == .increment ? 1 : -1)) }
        .help("\(label): arrows, scroll wheel or click to type")
    }

    private func commit() {
        guard editing else { return }
        editing = false
        if let v = Int(draft.filter(\.isNumber)) { set(v) }
    }

    private func arrow(_ symbol: String, _ help: String, by delta: Int) -> some View {
        RepeatButton(action: { set(value + delta) }) {
            Image(systemName: symbol)
                .font(.system(size: height * 0.26, weight: .heavy))
                .foregroundStyle(finish.keyInk.opacity(0.75))
                .frame(width: height * 0.62, height: height * 0.44)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(finish.keyInk.opacity(0.08)))
                .contentShape(Rectangle())
        }
        .help(help)
    }
}

/// Fires once on press, then repeatedly while held.
struct RepeatButton<Label: View>: View {
    var action: () -> Void
    @ViewBuilder var label: Label
    @ViewState private var task: Task<Void, Never>?
    @ViewState private var down = false

    var body: some View {
        label
            .opacity(down ? 0.5 : 1)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !down else { return }
                        down = true
                        action()
                        task = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(380))
                            while !Task.isCancelled {
                                action()
                                try? await Task.sleep(for: .milliseconds(70))
                            }
                        }
                    }
                    .onEnded { _ in
                        down = false
                        task?.cancel()
                        task = nil
                    }
            )
    }
}

/// Reports scroll-wheel steps (one per notch, accumulated for trackpads).
struct ScrollCatcher: View {
    @Environment(\.staticRender) private var staticRender
    var onStep: (Int) -> Void

    var body: some View {
        // AppKit views cannot be drawn when rendering to an image.
        if staticRender { Color.clear } else { ScrollCatcherView(onStep: onStep) }
    }
}

private struct ScrollCatcherView: NSViewRepresentable {
    var onStep: (Int) -> Void

    func makeNSView(context: Context) -> ScrollView { ScrollView() }
    func updateNSView(_ v: ScrollView, context: Context) { v.onStep = onStep }

    final class ScrollView: NSView {
        var onStep: ((Int) -> Void)?
        private var acc: CGFloat = 0

        override func scrollWheel(with e: NSEvent) {
            acc += e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / 14 : e.scrollingDeltaY
            let steps = Int(acc.rounded(.towardZero))
            if steps != 0 {
                acc -= CGFloat(steps)
                onStep?(steps)
            }
        }
    }
}

// MARK: Slider

/// A thin line with a round thumb. Whole numbers only.
struct FlatSlider: View {
    @Environment(\.finish) private var finish
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var tint: Color?
    /// Value the thumb snaps back to on double click, if any.
    var resetTo: Int?
    var thumb: CGFloat = 16

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width - thumb, 1)
            let t = CGFloat(value - range.lowerBound) / CGFloat(max(range.upperBound - range.lowerBound, 1))
            let x = thumb / 2 + w * min(max(t, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(finish.line).frame(height: 3).padding(.horizontal, thumb / 2)
                Capsule().fill(tint ?? finish.ink).frame(width: max(x - thumb / 2, 0), height: 3).padding(.leading, thumb / 2)
                Circle()
                    .fill(finish.isDark ? finish.ink : finish.keyLit)
                    .overlay(Circle().strokeBorder(finish.ink.opacity(finish.isDark ? 0 : 0.18), lineWidth: 1))
                    .frame(width: thumb, height: thumb)
                    .liftShadow()
                    .position(x: x, y: geo.size.height / 2)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { g in
                    let f = min(max((g.location.x - thumb / 2) / w, 0), 1)
                    let v = range.lowerBound + Int((f * CGFloat(range.upperBound - range.lowerBound)).rounded())
                    if v != value { value = v }
                }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { if let resetTo { value = resetTo } })
        }
        .frame(height: max(thumb + 4, 20))
        .background(ScrollCatcher { value = min(max(value + $0, range.lowerBound), range.upperBound) })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(value)")
        .accessibilityAdjustableAction { d in
            value = min(max(value + (d == .increment ? 1 : -1), range.lowerBound), range.upperBound)
        }
    }
}

/// Slider over 0…1 shown as a percentage.
struct LevelSlider: View {
    let label: String
    @Binding var value: Double
    var tint: Color?
    var range: ClosedRange<Double> = 0...1
    var resetTo: Double?

    var body: some View {
        let lo = Int((range.lowerBound * 100).rounded()), hi = Int((range.upperBound * 100).rounded())
        FlatSlider(
            label: label,
            value: Binding(get: { Int((value * 100).rounded()) }, set: { value = Double($0) / 100 }),
            range: lo...hi, tint: tint, resetTo: resetTo.map { Int(($0 * 100).rounded()) }, thumb: 13
        )
    }
}

// MARK: Choices

/// Flat segmented choice.
struct Segments<T: Hashable>: View {
    @Environment(\.finish) private var finish
    let label: String
    let options: [(T, String)]
    @Binding var selection: T
    var height: CGFloat = 26

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                let on = o.0 == selection
                Button {
                    selection = o.0
                } label: {
                    Text(o.1.uppercased())
                        .font(Face.silk(9.5))
                        .tracking(1)
                        .foregroundStyle(on ? finish.body : finish.inkDim)
                        .padding(.horizontal, 9)
                        .frame(height: height - 4)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? finish.ink : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(finish.line))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// Flat on/off switch.
struct FlatSwitch: View {
    @Environment(\.finish) private var finish
    let label: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
            Haptic.press()
        } label: {
            Capsule()
                .fill(isOn ? finish.signal : finish.line)
                .frame(width: 34, height: 20)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle().fill(isOn ? finish.onSignal : finish.keyLit).frame(width: 14, height: 14).padding(3).liftShadow()
                }
                .animation(.snappy(duration: 0.16), value: isOn)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "on" : "off")
        .accessibilityAddTraits(.isToggle)
    }
}

/// A plain menu drawn as flat text with a chevron.
struct FlatMenu: View {
    @Environment(\.finish) private var finish
    let label: String
    let options: [String]
    @Binding var selection: Int

    var body: some View {
        Menu {
            ForEach(Array(options.enumerated()), id: \.offset) { i, name in
                Button(name) { selection = i }
            }
        } label: {
            HStack(spacing: 4) {
                Text(selection < options.count ? options[selection] : "—").font(Face.name(11.5)).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(finish.ink)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(finish.line))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(label)
    }
}

// MARK: Haptics

@MainActor
enum Haptic {
    static func detent() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    static func press() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }
}

// MARK: Static rendering

private struct StaticRenderKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True when the interface is being rendered to an image (design review
    /// without a screen): scroll views and text fields do not draw there.
    public var staticRender: Bool {
        get { self[StaticRenderKey.self] }
        set { self[StaticRenderKey.self] = newValue }
    }
}

/// A scroll view that becomes a plain container when rendering to an image.
struct Scroller<Content: View>: View {
    @Environment(\.staticRender) private var staticRender
    var axis: Axis.Set = .vertical
    @ViewBuilder var content: Content

    var body: some View {
        if staticRender {
            Color.clear
                .overlay(alignment: axis == .horizontal ? .leading : .top) {
                    content.fixedSize(horizontal: axis == .horizontal, vertical: axis == .vertical)
                }
                .clipped()
        } else {
            ScrollView(axis, showsIndicators: axis == .vertical) { content }
        }
    }
}

/// Plain text field for names. Draws as text when rendering to an image.
struct NameField: View {
    @Environment(\.staticRender) private var staticRender
    let label: String
    @Binding var text: String
    var size: CGFloat = 13
    var color: Color

    var body: some View {
        if staticRender {
            Text(text).font(Face.name(size)).foregroundStyle(color).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            TextField(label, text: $text)
                .textFieldStyle(.plain)
                .font(Face.name(size))
                .foregroundStyle(color)
                .accessibilityLabel(label)
        }
    }
}
