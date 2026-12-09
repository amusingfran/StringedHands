import Foundation

/// Coalesces bursts of calls into one, `delay` seconds after the last. The scheduler is injectable for tests.
@MainActor
public final class Debouncer {
    public typealias Cancel = @MainActor () -> Void
    public typealias Schedule = @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Cancel

    private let delay: TimeInterval
    private let schedule: Schedule
    private var cancel: Cancel?

    public init(delay: TimeInterval = 0.2, schedule: @escaping Schedule = Debouncer.liveSchedule) {
        self.delay = delay
        self.schedule = schedule
    }

    public func call(_ action: @escaping @MainActor () -> Void) {
        cancel?()
        cancel = schedule(delay, action)
    }

    public func cancelPending() { cancel?(); cancel = nil }

    public static let liveSchedule: Schedule = { delay, action in
        let task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled { action() }
        }
        return { task.cancel() }
    }
}
