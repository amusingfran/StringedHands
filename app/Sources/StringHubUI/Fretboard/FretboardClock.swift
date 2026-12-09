import AppKit
import StringHubDesign
import SwiftUI

struct FretboardClock: NSViewRepresentable {
    let start: Double
    let duration: Double
    let secondsLeft: Int
    var still = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> ClockTrack { ClockTrack() }
    func updateNSView(_ view: ClockTrack, context: Context) {
        view.configure(start: start, duration: duration, reduced: reduceMotion || still, secondsLeft: secondsLeft)
    }
    static func dismantleNSView(_ view: ClockTrack, coordinator: ()) { view.fill.removeAllAnimations() }
}

final class ClockTrack: NSView {
    let fill = CALayer()
    private var start: Double?
    private var reduced = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        fill.anchorPoint = CGPoint(x: 0, y: 0.5)
        layer?.addSublayer(fill)
        NotificationCenter.default.addObserver(self, selector: #selector(colors), name: .studioThemeChanged, object: nil)
        colors()
    }
    required init?(coder: NSCoder) { nil }

    @objc private func colors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = Tokens.surfaceSubtle.nsColor.cgColor
            fill.backgroundColor = Tokens.accentSignal.nsColor.cgColor
        }
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); colors() }
    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.bounds = CGRect(origin: .zero, size: bounds.size)
        fill.position = CGPoint(x: 0, y: bounds.midY)
        CATransaction.commit()
    }
    func configure(start: Double, duration: Double, reduced: Bool, secondsLeft: Int) {
        guard reduced || self.start != start || self.reduced != reduced else { return }
        self.start = start
        self.reduced = reduced
        let remaining = max(0, min(duration, start + duration - ProcessInfo.processInfo.systemUptime))
        fill.removeAllAnimations()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.transform = CATransform3DMakeScale(reduced ? Double(secondsLeft) / duration : 0, 1, 1)
        CATransaction.commit()
        if !reduced && remaining > 0 {
            let run = CABasicAnimation(keyPath: "transform.scale.x")
            run.fromValue = remaining / duration
            run.toValue = 0
            run.duration = remaining
            run.timingFunction = CAMediaTimingFunction(name: .linear)
            fill.add(run, forKey: "deadline")
        }
    }
}
