import Synchronization

/// Lock-free single-producer/single-consumer ring of Float samples.
/// Producer = audio tap thread (no allocation, no locks); consumer = analysis queue.
/// Indices grow monotonically; a full buffer drops the newest samples (counted in `droppedSamples`).
public final class SPSCRingBuffer: @unchecked Sendable {
    public let capacity: Int
    private let mask: Int
    private let storage: UnsafeMutablePointer<Float>
    private let head = Atomic<Int>(0)   // total samples written
    private let tail = Atomic<Int>(0)   // total samples read
    private let dropped = Atomic<Int>(0)

    /// `capacity` is rounded up to a power of two.
    public init(capacity requested: Int) {
        var c = 2
        while c < requested { c <<= 1 }
        capacity = c
        mask = c - 1
        storage = .allocate(capacity: c)
        storage.initialize(repeating: 0, count: c)
    }

    deinit { storage.deallocate() }

    public var availableToRead: Int { head.load(ordering: .acquiring) - tail.load(ordering: .acquiring) }
    public var droppedSamples: Int { dropped.load(ordering: .relaxed) }

    /// Producer side. Returns the number of samples stored.
    @discardableResult
    public func write(_ src: UnsafePointer<Float>, count: Int) -> Int {
        push(count) { src[$0] }
    }

    /// Producer side: stores the per-frame average of `channelCount` non-interleaved channels.
    @discardableResult
    public func writeMixed(channels: UnsafePointer<UnsafeMutablePointer<Float>>, channelCount: Int, count: Int) -> Int {
        let inv = 1 / Float(max(1, channelCount))
        return push(count) { i in
            var s: Float = 0
            for c in 0..<channelCount { s += channels[c][i] }
            return s * inv
        }
    }

    @inline(__always)
    private func push(_ count: Int, _ sample: (Int) -> Float) -> Int {
        let h = head.load(ordering: .relaxed)
        let t = tail.load(ordering: .acquiring)
        let n = min(count, capacity - (h - t))
        if n > 0 {
            for i in 0..<n { storage[(h + i) & mask] = sample(i) }
            head.store(h + n, ordering: .releasing)
        }
        if n < count { dropped.add(count - n, ordering: .relaxed) }
        return max(0, n)
    }

    /// Consumer side. Returns the number of samples copied.
    public func read(into dst: UnsafeMutablePointer<Float>, maxCount: Int) -> Int {
        let t = tail.load(ordering: .relaxed)
        let h = head.load(ordering: .acquiring)
        let n = min(maxCount, h - t)
        if n <= 0 { return 0 }
        for i in 0..<n { dst[i] = storage[(t + i) & mask] }
        tail.store(t + n, ordering: .releasing)
        return n
    }
}
