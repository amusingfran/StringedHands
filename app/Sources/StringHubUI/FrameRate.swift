import AppKit
import QuartzCore

/// Every display link in the app asks for the display's top rate (120 Hz on ProMotion screens).
/// macOS would otherwise be free to run a link slower to save power.
@MainActor
enum FrameRate {
    static let range = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)

    static func link(for view: NSView, target: Any, selector: Selector) -> CADisplayLink {
        let l = view.displayLink(target: target, selector: selector)
        l.preferredFrameRateRange = range
        l.add(to: .main, forMode: .common)
        return l
    }

    /// `STRINGHUB_FPS=1`: log the frame rate a link really gets, once per second (for checking).
    nonisolated static let logging = ProcessInfo.processInfo.environment["STRINGHUB_FPS"] == "1"

    @MainActor final class Meter {
        let name: String
        private var frames = 0
        private var since: CFTimeInterval = 0
        init(_ name: String) { self.name = name }

        func tick(_ link: CADisplayLink) {
            guard FrameRate.logging else { return }
            frames += 1
            let now = link.timestamp
            if since == 0 { since = now; frames = 0; return }
            if now - since >= 1 {
                let fps = Double(frames) / (now - since)
                let interval = (link.targetTimestamp - link.timestamp) * 1000
                FileHandle.standardError.write("[fps] \(name): \(String(format: "%.1f", fps)) Hz (frame \(String(format: "%.2f", interval)) ms)\n".data(using: .utf8)!)
                frames = 0
                since = now
            }
        }
    }
}
