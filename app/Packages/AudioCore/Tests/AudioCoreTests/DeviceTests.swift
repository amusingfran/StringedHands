import Testing
import Foundation
@testable import AudioCore

private let builtIn = AudioInputDevice(uid: "builtin", name: "Micrófono integrado", channelCount: 1, isBuiltIn: true)
private let usb = AudioInputDevice(uid: "usb", name: "Interfaz USB", channelCount: 2, isBuiltIn: false)

final class FakeProvider: AudioDeviceProvider, @unchecked Sendable {
    var devices: [AudioInputDevice]
    var defaultUID: String?
    var handler: (@Sendable () -> Void)?
    init(_ d: [AudioInputDevice], defaultUID: String? = "builtin") { devices = d; self.defaultUID = defaultUID }
    func inputs() -> [AudioInputDevice] { devices }
    func outputs() -> [AudioOutputDevice] { [] }
    func defaultInputUID() -> String? { defaultUID }
    func setChangeHandler(_ h: @escaping @Sendable () -> Void) { handler = h }
}

private func freshDefaults() -> UserDefaults {
    let d = UserDefaults(suiteName: "test.\(UUID().uuidString)")!
    return d
}

@MainActor @Suite struct DeviceManagerTests {
    @Test func bluetoothDefaultIsAvoided() {
        let headset = AudioInputDevice(uid: "bt", name: "Headphones", channelCount: 1, isBuiltIn: false, isBluetooth: true)
        let phone = AudioInputDevice(uid: "phone", name: "iPhone Microphone", channelCount: 1, isBuiltIn: false)
        // Default is the headset: take the interface, never the headset or the phone.
        #expect(DeviceSelection.resolve(devices: [headset, phone, usb, builtIn], savedUID: nil, defaultUID: "bt").device?.uid == "usb")
        #expect(DeviceSelection.resolve(devices: [headset, phone, builtIn], savedUID: nil, defaultUID: "bt").device?.uid == "builtin")
        // Only a headset: use it. Explicitly saved headset: respect it.
        #expect(DeviceSelection.resolve(devices: [headset], savedUID: nil, defaultUID: "bt").device?.uid == "bt")
        #expect(DeviceSelection.resolve(devices: [headset, builtIn], savedUID: "bt", defaultUID: "bt").device?.uid == "bt")
        // A wired default still wins.
        #expect(DeviceSelection.resolve(devices: [headset, usb, builtIn], savedUID: nil, defaultUID: "builtin").device?.uid == "builtin")
    }

    @Test func fallbackThenRestore() {
        let defaults = freshDefaults()
        defaults.set("usb", forKey: "audio.inputUID")
        let provider = FakeProvider([builtIn])
        let m = AudioDeviceManager(provider: provider, defaults: defaults)
        var changes: [AudioDeviceManager.Change] = []
        m.onChange = { changes.append($0) }
        #expect(m.activeInput?.uid == "builtin")
        #expect(m.isUsingFallback)
        provider.devices = [builtIn, usb]          // saved device reappears
        m.refresh()
        #expect(m.activeInput?.uid == "usb")
        #expect(!m.isUsingFallback)
        provider.devices = [builtIn]               // unplugged mid-run
        m.refresh()
        #expect(m.activeInput?.uid == "builtin" && m.isUsingFallback)
        #expect(changes.count == 2)
        #expect(defaults.string(forKey: "audio.inputUID") == "usb")  // saved choice is never overwritten by fallback
    }

    @Test func selectionPersists() {
        let defaults = freshDefaults()
        let provider = FakeProvider([builtIn, usb])
        let m = AudioDeviceManager(provider: provider, defaults: defaults)
        #expect(!m.isUsingFallback && m.activeInput?.uid == "builtin")
        m.selectInput(uid: "usb")
        m.selectChannel(1)
        let m2 = AudioDeviceManager(provider: provider, defaults: defaults)
        #expect(m2.activeInput?.uid == "usb" && m2.channel == 1)
    }

    @Test func channelClamping() {
        #expect(DeviceSelection.clampChannel(1, count: 1) == 0)
        #expect(DeviceSelection.clampChannel(-1, count: 1) == 0)
        #expect(DeviceSelection.clampChannel(5, count: 2) == 1)
        #expect(DeviceSelection.clampChannel(-1, count: 2) == -1)
        #expect(DeviceSelection.channelChoices(count: 1) == [0])
        #expect(DeviceSelection.channelChoices(count: 2) == [0, 1, -1])
        let m = AudioDeviceManager(provider: FakeProvider([builtIn, usb]), defaults: freshDefaults())
        m.selectInput(uid: "usb"); m.selectChannel(1)
        m.selectInput(uid: "builtin")
        #expect(m.channel == 0)
        m.selectInput(uid: "usb")
        #expect(m.channel == 1)   // the user's choice is remembered for the 2-channel device
    }
}

@Suite struct LevelTests {
    @Test func sineLevels() {
        let sine = (0..<4800).map { Float(sin(2 * Double.pi * 100 * Double($0) / 48000)) * 0.5 }
        let m = LevelMath.measure(sine)
        #expect(abs(LevelMath.dB(m.peak) - (-6.02)) < 0.1)
        #expect(abs(LevelMath.dB(m.rms) - (-9.03)) < 0.1)
        #expect(LevelMath.dB(0) == LevelMath.floorDB)
    }

    @Test func mixOfChannels() {
        let a = UnsafeMutablePointer<Float>.allocate(capacity: 8); a.initialize(repeating: 1, count: 8)
        let b = UnsafeMutablePointer<Float>.allocate(capacity: 8); b.initialize(repeating: 0, count: 8)
        let scratch = UnsafeMutablePointer<Float>.allocate(capacity: 3)  // forces chunking
        defer { a.deallocate(); b.deallocate(); scratch.deallocate() }
        var chans = [a, b]
        var peak: Float = 0, sumSq: Float = 0
        chans.withUnsafeMutableBufferPointer {
            LevelMath.accumulateMix(channels: UnsafePointer($0.baseAddress!), channelCount: 2, count: 8, scratch: scratch,
                                    scratchCapacity: 3, peak: &peak, sumSq: &sumSq)
        }
        #expect(peak == 0.5 && abs(sumSq - 2) < 1e-6)
    }

    @Test func probeKeepsPeakUntilTaken() {
        let p = LevelProbe()
        p.publish(peak: 0.2, rms: 0.1); p.publish(peak: 0.7, rms: 0.3); p.publish(peak: 0.4, rms: 0.2)
        let t = p.take()
        #expect(t.peak == 0.7 && t.rms == 0.2)
        #expect(p.take().peak == 0)
    }

    @Test func clipLatchAndHoldDecay() {
        var s = LevelMeterState()
        s.update(peak: 1.0, rms: 0.5, now: 0, gateOpen: true)
        #expect(s.isClipping && s.warning == .clipping)
        s.update(peak: 0.1, rms: 0.05, now: 0.9, gateOpen: true)
        #expect(s.isClipping)
        s.update(peak: 0.1, rms: 0.05, now: 1.1, gateOpen: true)
        #expect(!s.isClipping)
        #expect(s.peakDB < -10 && s.peakDB > -20 - 1)  // decayed from 0 dB at 40 dB/s over ~1.1 s, floored by the new peak
    }

    @Test func lowSignalWarning() {
        var s = LevelMeterState()
        s.update(peak: 0.001, rms: 0.001, now: 0, gateOpen: false)   // -60 dB
        #expect(!s.isLow)
        s.update(peak: 0.001, rms: 0.001, now: 2.1, gateOpen: false)
        #expect(s.warning == .low)
        var g = LevelMeterState()
        g.update(peak: 0.001, rms: 0.001, now: 0, gateOpen: true)
        #expect(g.isLow)
        g.update(peak: 0.3, rms: 0.1, now: 0.1, gateOpen: true)
        #expect(!g.isLow)
    }
}

@MainActor @Suite struct DebounceTests {
    @MainActor final class FakeClock {
        var now = 0.0
        var pending: [(id: Int, at: Double, action: @MainActor () -> Void)] = []
        var next = 0
        lazy var schedule: Debouncer.Schedule = { [unowned self] delay, action in
            let id = next; next += 1
            pending.append((id, now + delay, action))
            return { [unowned self] in pending.removeAll { $0.id == id } }
        }
        func advance(_ dt: Double) {
            now += dt
            let due = pending.filter { $0.at <= now }
            pending.removeAll { $0.at <= now }
            due.forEach { $0.action() }
        }
    }

    @Test func burstCollapsesToOneCall() {
        let clock = FakeClock()
        let d = Debouncer(delay: 0.2, schedule: clock.schedule)
        var count = 0
        for _ in 0..<5 { d.call { count += 1 }; clock.advance(0.1) }
        #expect(count == 0)
        clock.advance(0.2)
        #expect(count == 1)
        d.call { count += 1 }
        d.cancelPending()
        clock.advance(1)
        #expect(count == 1)
    }
}
