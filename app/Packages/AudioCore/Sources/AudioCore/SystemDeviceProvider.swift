import AVFoundation
import Synchronization

#if os(macOS)
import CoreAudio

/// Core Audio helpers; devices are always identified by UID.
enum CoreAudioHAL {
    static func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func deviceIDs() -> [AudioObjectID] {
        var a = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    static func channelCount(_ id: AudioObjectID, scope: AudioObjectPropertyScope) -> Int {
        var a = address(kAudioDevicePropertyStreamConfiguration, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var a = address(selector)
        var ref: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &ref) == noErr, let ref else { return nil }
        return ref.takeRetainedValue() as String
    }

    static func uint32(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var a = address(selector)
        var v: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    static func devices(scope: AudioObjectPropertyScope) -> [AudioInputDevice] {
        deviceIDs().compactMap { id in
            let n = channelCount(id, scope: scope)
            guard n > 0, let uid = string(id, kAudioDevicePropertyDeviceUID), !isPrivateAggregate(uid) else { return nil }
            let name = string(id, kAudioObjectPropertyName) ?? uid
            let transport = uint32(id, kAudioDevicePropertyTransportType)
            let builtIn = transport == kAudioDeviceTransportTypeBuiltIn
            let bluetooth = transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
            return AudioInputDevice(uid: uid, name: name, channelCount: n, isBuiltIn: builtIn, isBluetooth: bluetooth)
        }
    }

    /// AVAudioEngine creates hidden `CADefaultDeviceAggregate-<pid>-<n>` devices; never list or select them.
    static func isPrivateAggregate(_ uid: String) -> Bool { uid.hasPrefix("CADefaultDeviceAggregate") }

    static func deviceID(forUID uid: String) -> AudioObjectID? {
        deviceIDs().first { string($0, kAudioDevicePropertyDeviceUID) == uid }
    }

    static func defaultDeviceUID(_ selector: AudioObjectPropertySelector) -> String? {
        guard let id = uint32(AudioObjectID(kAudioObjectSystemObject), selector), id != kAudioObjectUnknown else { return nil }
        return string(id, kAudioDevicePropertyDeviceUID)
    }

    /// Points an AUHAL unit at a device (engine must be stopped). Returns the OSStatus.
    @discardableResult
    static func setDevice(on unit: AudioUnit?, uid: String) -> OSStatus {
        guard let unit, var id = deviceID(forUID: uid) else { return kAudioHardwareBadDeviceError }
        return AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                    &id, UInt32(MemoryLayout<AudioObjectID>.size))
    }
}

/// Sets the output device of an engine (for the reference tone player). Engine must be stopped.
public func applyOutputDevice(uid: String?, to engine: AVAudioEngine) -> Bool {
    guard let uid else { return true }
    return CoreAudioHAL.setDevice(on: engine.outputNode.audioUnit, uid: uid) == noErr
}

final class SystemDeviceProvider: AudioDeviceProvider, @unchecked Sendable {
    private let handler = Mutex<(@Sendable () -> Void)?>(nil)
    private var listeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    init() {
        let selectors = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultOutputDevice]
        for s in selectors {
            var addr = CoreAudioHAL.address(s)
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.fire() }
            if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main, block) == noErr {
                listeners.append((addr, block))
            }
        }
    }

    deinit {
        for (addr, block) in listeners {
            var a = addr
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, DispatchQueue.main, block)
        }
    }

    private func fire() { handler.withLock { $0 }?() }
    func setChangeHandler(_ h: @escaping @Sendable () -> Void) { handler.withLock { $0 = h } }
    func inputs() -> [AudioInputDevice] { CoreAudioHAL.devices(scope: kAudioObjectPropertyScopeInput) }
    func outputs() -> [AudioOutputDevice] { CoreAudioHAL.devices(scope: kAudioObjectPropertyScopeOutput) }
    func defaultInputUID() -> String? {
        CoreAudioHAL.defaultDeviceUID(kAudioHardwarePropertyDefaultInputDevice).flatMap { CoreAudioHAL.isPrivateAggregate($0) ? nil : $0 }
    }
}
#endif

#if os(iOS)
final class SystemDeviceProvider: AudioDeviceProvider, @unchecked Sendable {
    private let handler = Mutex<(@Sendable () -> Void)?>(nil)
    private var observers: [any NSObjectProtocol] = []

    init() {
        let nc = NotificationCenter.default
        for name in [AVAudioSession.routeChangeNotification, AVAudioSession.mediaServicesWereResetNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.fire() })
        }
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    private func fire() { handler.withLock { $0 }?() }
    func setChangeHandler(_ h: @escaping @Sendable () -> Void) { handler.withLock { $0 = h } }

    func inputs() -> [AudioInputDevice] {
        let session = AVAudioSession.sharedInstance()
        let active = session.currentRoute.inputs.first?.uid
        return (session.availableInputs ?? []).map { port in
            // Channel info is only reliable for the active port.
            let n = port.channels?.count ?? (port.uid == active ? max(1, session.inputNumberOfChannels) : 1)
            return AudioInputDevice(uid: port.uid, name: port.portName, channelCount: max(1, n), isBuiltIn: port.portType == .builtInMic,
                                    isBluetooth: port.portType == .bluetoothHFP || port.portType == .bluetoothLE)
        }
    }

    func outputs() -> [AudioOutputDevice] { [] }
    func defaultInputUID() -> String? { AVAudioSession.sharedInstance().currentRoute.inputs.first?.uid }
}
#endif

public func makeSystemDeviceProvider() -> any AudioDeviceProvider { SystemDeviceProvider() }
