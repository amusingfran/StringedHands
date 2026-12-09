import Foundation
import Observation

public struct AudioInputDevice: Sendable, Identifiable, Hashable {
    /// Persistent UID (never a numeric device ID).
    public let uid: String
    public let name: String
    public let channelCount: Int
    public let isBuiltIn: Bool
    /// Opening a Bluetooth headset's microphone switches it to the call profile (HFP): every app's
    /// output, Apple Music included, drops to telephone quality until the microphone is released.
    public let isBluetooth: Bool
    public var id: String { uid }
    public init(uid: String, name: String, channelCount: Int, isBuiltIn: Bool, isBluetooth: Bool = false) {
        self.uid = uid; self.name = name; self.channelCount = channelCount; self.isBuiltIn = isBuiltIn
        self.isBluetooth = isBluetooth
    }
}
public typealias AudioOutputDevice = AudioInputDevice

/// Platform source of devices. `setChangeHandler`'s handler may be called from any thread.
public protocol AudioDeviceProvider: AnyObject, Sendable {
    func inputs() -> [AudioInputDevice]
    func outputs() -> [AudioOutputDevice]
    func defaultInputUID() -> String?
    func setChangeHandler(_ handler: @escaping @Sendable () -> Void)
}

/// Pure selection rules (testable without hardware).
public enum DeviceSelection {
    /// Saved device if present (the user's explicit choice, Bluetooth included). Otherwise the system
    /// default unless it is a Bluetooth headset, then a multi-channel interface (not a phone's continuity
    /// mic), the built-in mic, anything.
    public static func resolve(devices: [AudioInputDevice], savedUID: String?, defaultUID: String?)
        -> (device: AudioInputDevice?, isFallback: Bool) {
        if let savedUID, let d = devices.first(where: { $0.uid == savedUID }) { return (d, false) }
        let wired = devices.filter { !$0.isBluetooth }
        let alt = wired.first { $0.uid == defaultUID } ?? wired.first { !$0.isBuiltIn && $0.channelCount >= 2 } ?? wired.first { $0.isBuiltIn } ?? wired.first
            ?? devices.first { $0.uid == defaultUID } ?? devices.first
        return (alt, savedUID != nil && alt != nil)
    }

    /// Channel choice valid for a device: -1 = mix (only when there are 2+ channels), else a 0-based index.
    public static func clampChannel(_ channel: Int, count: Int) -> Int {
        if count <= 1 { return 0 }
        return min(max(channel, -1), count - 1)
    }

    /// Selectable choices for a device, in UI order.
    public static func channelChoices(count: Int) -> [Int] {
        count <= 1 ? [0] : Array(0..<min(count, 8)) + [-1]
    }
}

@MainActor
@Observable
public final class AudioDeviceManager {
    public enum Change: Sendable { case input, channel }

    enum Keys { static let input = "audio.inputUID", output = "audio.outputUID", channel = "audio.channel" }

    public private(set) var inputs: [AudioInputDevice] = []
    public private(set) var outputs: [AudioOutputDevice] = []
    public private(set) var activeInput: AudioInputDevice?
    public private(set) var isUsingFallback = false
    /// The user's saved input (may be absent right now).
    public private(set) var savedInputUID: String?
    public private(set) var savedOutputUID: String?
    private var savedChannel: Int

    /// Called when the engine must react (active input changed or channel changed).
    @ObservationIgnored public var onChange: (@MainActor (Change) -> Void)?
    @ObservationIgnored private let provider: any AudioDeviceProvider
    @ObservationIgnored private let defaults: UserDefaults

    public init(provider: any AudioDeviceProvider, defaults: UserDefaults = .standard) {
        self.provider = provider
        self.defaults = defaults
        savedInputUID = defaults.string(forKey: Keys.input)
        savedOutputUID = defaults.string(forKey: Keys.output)
        savedChannel = defaults.object(forKey: Keys.channel) as? Int ?? 0
        refresh(notify: false)
        provider.setChangeHandler { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } }
        }
    }

    /// Channel in effect for the active device.
    public var channel: Int { DeviceSelection.clampChannel(savedChannel, count: activeInput?.channelCount ?? 1) }
    public var channelChoices: [Int] { DeviceSelection.channelChoices(count: activeInput?.channelCount ?? 1) }
    /// UID to apply to the audio unit (always the resolved device, so a restored one is re-selected).
    public var inputUIDToApply: String? { activeInput?.uid }
    public var activeOutput: AudioOutputDevice? { outputs.first { $0.uid == savedOutputUID } }

    public func refresh(notify: Bool = true) {
        let oldUID = activeInput?.uid
        let oldChannel = channel
        inputs = provider.inputs()
        outputs = provider.outputs()
        let r = DeviceSelection.resolve(devices: inputs, savedUID: savedInputUID, defaultUID: provider.defaultInputUID())
        activeInput = r.device
        isUsingFallback = r.isFallback
        guard notify else { return }
        if activeInput?.uid != oldUID { onChange?(.input) } else if channel != oldChannel { onChange?(.channel) }
    }

    public func selectInput(uid: String) {
        savedInputUID = uid
        defaults.set(uid, forKey: Keys.input)
        refresh()
    }

    public func selectChannel(_ c: Int) {
        let before = channel
        savedChannel = c
        defaults.set(c, forKey: Keys.channel)
        if channel != before { onChange?(.channel) }
    }

    /// nil = system default output.
    public func selectOutput(uid: String?) {
        savedOutputUID = uid
        defaults.set(uid, forKey: Keys.output)
    }
}
