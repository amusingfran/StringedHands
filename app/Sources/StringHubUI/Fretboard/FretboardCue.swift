import AppKit
import StringHubDesign
import SwiftUI

/// Template artwork is tinted at display time so it follows the current appearance.
struct FretboardCue: NSViewRepresentable {
    enum Symbol: String, CaseIterable {
        case hit = "check-circle", position = "crosshair-simple", timeout = "timer"

        var tint: NSColor {
            switch self {
            case .hit: Tokens.statusOK.nsColor
            case .position: Tokens.inkPrimary.nsColor
            case .timeout: Tokens.statusWarn.nsColor
            }
        }

        func image() -> NSImage? {
            HubIcons.image(rawValue)
        }
    }

    let symbol: Symbol
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> CueImageView {
        let view = CueImageView()
        view.wantsLayer = true
        view.imageScaling = .scaleProportionallyUpOrDown
        view.setAccessibilityElement(false)
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: CueImageView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 20, height: proposal.height ?? 20)
    }

    func updateNSView(_ view: CueImageView, context: Context) {
        view.show(symbol, reduceMotion: reduceMotion)
    }

    static func dismantleNSView(_ view: CueImageView, coordinator: ()) {
        view.layer?.removeAllAnimations()
    }
}

final class CueImageView: NSImageView {
    private var shown: FretboardCue.Symbol?

    func show(_ symbol: FretboardCue.Symbol, reduceMotion: Bool) {
        if reduceMotion { layer?.removeAllAnimations() }
        guard shown != symbol else { return }
        shown = symbol
        image = symbol.image()
        contentTintColor = symbol.tint
        guard !reduceMotion else { return }
        let reveal = CABasicAnimation(keyPath: "opacity")
        reveal.fromValue = 0
        reveal.toValue = 1
        reveal.duration = 0.15
        reveal.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
        layer?.add(reveal, forKey: "reveal")
    }

}
