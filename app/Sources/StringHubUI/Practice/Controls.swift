import AppKit
import CoreMIDI
import StringHubKit
import SwiftUI

/// Everything a key or a MIDI pedal can trigger (Ajustes › Controles).
public enum HubAction: String, CaseIterable, Identifiable, Codable, Sendable {
    case playPause, goToStart, previousBar, nextBar, slower, faster, loopStart, loopEnd, loopToggle, songClick
    case metronome, tap, record, sessionPause, nextBlock, focus, notebook

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .playPause: "Play / pause"
        case .goToStart: "Go to start"
        case .previousBar: "Previous bar"
        case .nextBar: "Next bar"
        case .songClick: "Song click"
        case .slower: "Slower"
        case .faster: "Faster"
        case .loopStart: "Section start"
        case .loopEnd: "Section end"
        case .loopToggle: "Repeat on / off"
        case .metronome: "Metronome"
        case .tap: "Tap tempo"
        case .record: "Record / stop"
        case .sessionPause: "Pause / resume session"
        case .nextBlock: "Next block"
        case .focus: "Focus mode"
        case .notebook: "Show / hide notebook"
        }
    }

    var defaultShortcut: Shortcut? {
        switch self {
        case .playPause: Shortcut(key: " ")
        case .goToStart: Shortcut(key: "\r")
        case .previousBar: Shortcut(key: ",")
        case .nextBar: Shortcut(key: ".")
        case .songClick: Shortcut(key: "k")
        case .slower: Shortcut(key: "-")
        case .faster: Shortcut(key: "=")
        case .loopStart: Shortcut(key: "[")
        case .loopEnd: Shortcut(key: "]")
        case .loopToggle: Shortcut(key: "l", modifiers: .option)
        case .metronome: Shortcut(key: "m", modifiers: [.command, .option])
        case .tap: Shortcut(key: "t")
        case .record: Shortcut(key: "r", modifiers: .command)
        case .sessionPause: Shortcut(key: "p", modifiers: [.command, .option])
        case .nextBlock: Shortcut(key: "n", modifiers: [.command, .option])
        case .focus: Shortcut(key: "f", modifiers: [.command, .shift])
        case .notebook: Shortcut(key: "s", modifiers: [.command, .option])
        }
    }
}

public struct Shortcut: Codable, Hashable, Sendable {
    public var key: String
    public var raw: UInt

    init(key: String, modifiers: NSEvent.ModifierFlags = []) {
        self.key = key
        raw = modifiers.intersection([.command, .option, .control, .shift]).rawValue
    }

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: raw) }

    var swiftUI: KeyboardShortcut {
        var m: EventModifiers = []
        if flags.contains(.command) { m.insert(.command) }
        if flags.contains(.option) { m.insert(.option) }
        if flags.contains(.control) { m.insert(.control) }
        if flags.contains(.shift) { m.insert(.shift) }
        let k: KeyEquivalent = switch key {
        case " ": .space
        case "\r": .return
        case "\u{1b}": .escape
        case "\t": .tab
        default: KeyEquivalent(Character(key))
        }
        return KeyboardShortcut(k, modifiers: m)
    }

    /// True for bare keys (Space, T, [ …) that a text field must keep receiving.
    var isBare: Bool { !flags.contains(.command) && !flags.contains(.control) }

    public var label: String {
        var s = ""
        if flags.contains(.control) { s += "⌃" }
        if flags.contains(.option) { s += "⌥" }
        if flags.contains(.shift) { s += "⇧" }
        if flags.contains(.command) { s += "⌘" }
        switch key {
        case " ": s += "Space"
        case "\r": s += "↩"
        case "\t": s += "⇥"
        default: s += key.uppercased()
        }
        return s
    }
}

/// A MIDI message that triggers an action: a note-on or a controller going over 63 (sustain pedal).
public struct MIDITrigger: Codable, Hashable, Sendable {
    public var status: UInt8 // 0x9n note-on, 0xBn control change
    public var data1: UInt8

    public var label: String {
        let ch = Int(status & 0x0F) + 1
        return status & 0xF0 == 0x90 ? "Note \(data1) · ch \(ch)" : "CC \(data1) · ch \(ch)"
    }
}

/// Rebindable keys and MIDI learn. Saved in UserDefaults; the menu commands read the bindings, and
/// MIDI messages arrive through a CoreMIDI input port connected to every source.
@MainActor @Observable
public final class ControlsStore {
    public private(set) var shortcuts: [HubAction: Shortcut] = [:]
    public private(set) var midi: [HubAction: MIDITrigger] = [:]
    /// Action waiting for its next MIDI message (MIDI learn).
    public var learning: HubAction?
    public private(set) var midiSources: [String] = []
    public private(set) var midiError: String?

    @ObservationIgnored public var perform: ((HubAction) -> Void)?
    @ObservationIgnored private var client = MIDIClientRef()
    @ObservationIgnored private var port = MIDIPortRef()
    private static let keysKey = "controlShortcuts"
    private static let midiKey = "controlMIDI"

    public init(midiEnabled: Bool = true) {
        let d = UserDefaults.standard
        let savedKeys = d.data(forKey: Self.keysKey).flatMap { try? JSONDecoder().decode([String: Shortcut?].self, from: $0) } ?? [:]
        for a in HubAction.allCases {
            if let saved = savedKeys[a.rawValue] { shortcuts[a] = saved } else { shortcuts[a] = a.defaultShortcut }
        }
        let savedMIDI = d.data(forKey: Self.midiKey).flatMap { try? JSONDecoder().decode([String: MIDITrigger].self, from: $0) } ?? [:]
        for (k, v) in savedMIDI { if let a = HubAction(rawValue: k) { midi[a] = v } }
        if midiEnabled { startMIDI() }
    }

    public func shortcut(_ a: HubAction) -> KeyboardShortcut? { shortcuts[a].map(\.swiftUI) }
    public func label(_ a: HubAction) -> String { shortcuts[a]?.label ?? "—" }

    /// Runs an action from its menu command. A bare key typed into a text field goes to the field.
    public func run(_ a: HubAction) {
        if let s = shortcuts[a], s.isBare, let ev = NSApp.currentEvent, ev.type == .keyDown,
           let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.isEditable {
            tv.keyDown(with: ev)
            return
        }
        perform?(a)
    }

    public func setShortcut(_ s: Shortcut?, for a: HubAction) {
        if let s { for (other, v) in shortcuts where v == s && other != a { shortcuts[other] = nil } }
        shortcuts[a] = s
        save()
    }

    public func resetShortcuts() {
        for a in HubAction.allCases { shortcuts[a] = a.defaultShortcut }
        save()
    }

    public func clearMIDI(_ a: HubAction) {
        midi[a] = nil
        save()
    }

    /// Who already uses a key, for the conflict note.
    public func owner(of s: Shortcut) -> HubAction? { shortcuts.first { $0.value == s }?.key }

    private func save() {
        let d = UserDefaults.standard
        // Every action is written, unbound ones as null, so clearing a default key sticks.
        let keys: [String: Shortcut?] = Dictionary(uniqueKeysWithValues: HubAction.allCases.map { ($0.rawValue, shortcuts[$0]) })
        d.set(try? JSONEncoder().encode(keys), forKey: Self.keysKey)
        let m = Dictionary(uniqueKeysWithValues: midi.map { ($0.key.rawValue, $0.value) })
        d.set(try? JSONEncoder().encode(m), forKey: Self.midiKey)
    }

    // MARK: MIDI

    private func startMIDI() {
        var c = MIDIClientRef()
        let status = MIDIClientCreateWithBlock("Stringed Hands" as CFString, &c, Self.notifyBlock(self))
        guard status == noErr else { midiError = "MIDI unavailable (\(status))."; return }
        client = c
        var p = MIDIPortRef()
        let ps = MIDIInputPortCreateWithProtocol(client, "Input" as CFString, ._1_0, &p, Self.receiveBlock(self))
        guard ps == noErr else { midiError = "Could not open the MIDI input (\(ps))."; return }
        port = p
        connectSources()
    }

    private func connectSources() {
        var names: [String] = []
        for i in 0..<MIDIGetNumberOfSources() {
            let src = MIDIGetSource(i)
            MIDIPortDisconnectSource(port, src)
            MIDIPortConnectSource(port, src, nil)
            var name: Unmanaged<CFString>?
            if MIDIObjectGetStringProperty(src, kMIDIPropertyDisplayName, &name) == noErr, let n = name?.takeRetainedValue() {
                names.append(n as String)
            }
        }
        midiSources = names
    }

    // CoreMIDI calls these blocks on its own threads. Built here, outside the main actor, they
    // are not main-actor closures, so the runtime does not trap; they only hop to the main queue.
    private nonisolated static func notifyBlock(_ owner: ControlsStore) -> MIDINotifyBlock {
        { [weak owner] n in
            guard n.pointee.messageID == .msgSetupChanged else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { owner?.connectSources() } }
        }
    }

    private nonisolated static func receiveBlock(_ owner: ControlsStore) -> MIDIReceiveBlock {
        { [weak owner] list, _ in
            for (status, data1, data2) in decode(list) {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { owner?.received(status: status, data1: data1, data2: data2) }
                }
            }
        }
    }

    /// MIDI 1.0 channel-voice messages packed in UMP words (type 2).
    nonisolated static func decode(_ list: UnsafePointer<MIDIEventList>) -> [(UInt8, UInt8, UInt8)] {
        var out: [(UInt8, UInt8, UInt8)] = []
        for packet in list.unsafeSequence() {
            for word in packet.words() where word >> 28 == 0x2 {
                out.append((UInt8((word >> 16) & 0xFF), UInt8((word >> 8) & 0x7F), UInt8(word & 0x7F)))
            }
        }
        return out
    }

    func received(status: UInt8, data1: UInt8, data2: UInt8) {
        let kind = status & 0xF0
        let pressed = (kind == 0x90 && data2 > 0) || (kind == 0xB0 && data2 >= 64)
        if kind == 0xB0 && data2 < 64 { heldCC.remove(MIDITrigger(status: status, data1: data1)) }
        guard pressed else { return }
        let t = MIDITrigger(status: status, data1: data1)
        if let a = learning {
            for (other, v) in midi where v == t { midi[other] = nil }
            midi[a] = t
            learning = nil
            save()
            return
        }
        // A controller held down sends many values ≥ 64; act once per press.
        if kind == 0xB0 {
            if heldCC.contains(t) { return }
            heldCC.insert(t)
        }
        if let a = midi.first(where: { $0.value == t })?.key { perform?(a) }
    }

    @ObservationIgnored private var heldCC: Set<MIDITrigger> = []
}

extension SessionStore {
    /// What each action does; shared by menu commands, MIDI and the intent.
    public func perform(_ a: HubAction) {
        // The page in front may own a key (Space on an audio track, T while syncing a recording).
        if actionOverride?(a) == true { return }
        let ready = hub.document != nil
        switch a {
        case .playPause: if ready { hub.togglePlay() }
        case .goToStart: if ready { hub.goToStart() }
        case .previousBar: if ready { hub.stepBar(-1) }
        case .nextBar: if ready { hub.stepBar(1) }
        case .songClick: if ready { hub.click.toggle() }
        case .slower: if ready { hub.setSpeed(hub.speed - 0.05) }
        case .faster: if ready { hub.setSpeed(hub.speed + 0.05) }
        case .loopStart: if ready { hub.markLoopStart() }
        case .loopEnd: if ready { hub.markLoopEnd() }
        case .loopToggle: if ready { hub.toggleLoop() }
        case .metronome: toggleMetronome()
        case .tap: metronome.tap()
        case .record: toggleRecording()
        case .sessionPause: togglePause()
        case .nextBlock: skip()
        case .focus: if focus { exitFocus() } else { enterFocus(closing: []) }
        case .notebook:
            let d = UserDefaults.standard
            d.set(!d.bool(forKey: "showRightColumn"), forKey: "showRightColumn")
        }
    }
}
