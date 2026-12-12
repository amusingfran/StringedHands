import AudioCore
import StringHubDesign
import SwiftUI

/// Six games for learning the neck: find a named note, name a lit position, find every position of a
/// note, build intervals, read tab and read the staff. Answers come from the mouse or a real instrument.
/// Misses come back a few prompts later, and a mastery map remembers every position across rounds.
struct FretboardTrainer: View {
    var handoffPhase: String? = nil
    @Environment(SessionStore.self) private var session

    @AppStorage("fb.exercise") private var exerciseRaw = BoardExercise.notes.rawValue
    @AppStorage("fb.instrument") private var instrumentRaw = Instrument.guitar6.rawValue
    @AppStorage("fb.tuning") private var tuningID = ""
    @AppStorage("fb.rows") private var rowsText = ""
    @AppStorage("fb.lo") private var lo = 0
    @AppStorage("fb.hi") private var hi = 7
    @AppStorage("fb.naturals") private var naturals = true
    @AppStorage("fb.spelling") private var spelling = 2 // 0 sharps, 1 flats, 2 both
    @AppStorage("fb.length") private var length = 20
    @AppStorage("fb.limit") private var limitSeconds = 0
    @AppStorage("fb.askString") private var askString = true
    @AppStorage("fb.allIntervals") private var allIntervals = false
    @AppStorage("fb.input") private var inputRaw = BoardInput.instrument.rawValue
    @AppStorage("fb.hide") private var hideBoard = false
    @AppStorage("fb.voice") private var voice = false
    @AppStorage("fb.autoplay") private var autoplay = true
    @AppStorage("fb.sound") private var sound = true
    @AppStorage("fb.lefty") private var lefty = false
    @AppStorage("fb.map") private var showMastery = false
    @AppStorage("fb.earNotes") private var earNotes = 1

    @State private var round: BoardRound?
    @State private var history: [BoardResult] = []
    @State private var message: String?
    @State private var listening = false
    @State private var gate = BoardPitchGate()
    @State private var heard: Int?
    @State private var muteUntil = Date.distantPast
    @State private var pathPick: Int?
    @State private var secondsLeft = 0
    @State private var flash: Flash?
    @State private var wrongs: [BoardPosition] = []
    @State private var reveal: [BoardPosition] = []
    @State private var settled: BoardPrompt?
    @State private var token = 0
    @State private var saved = false

    struct Flash: Equatable {
        enum Tone { case good, warn, bad }
        let text: String
        let tone: Tone
    }

    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private var naming: NoteNaming { session.tuner.naming }

    // MARK: Derived settings

    private var exercise: BoardExercise { BoardExercise(rawValue: exerciseRaw).flatMap { BoardExercise.shown.contains($0) ? $0 : nil } ?? .notes }
    private var instrument: Instrument { Instrument(rawValue: instrumentRaw) ?? .guitar6 }
    private var tunings: [Tuning] {
        session.tuner.tunings.filter {
            $0.instrument == instrument && $0.strings.count == instrument.stringCount && $0.strings.allSatisfy { (0...115).contains($0) }
        }
    }
    private var tuning: Tuning { tunings.first { $0.id == tuningID } ?? Tuning.defaultTuning(for: instrument) }
    private var rows: Set<Int> {
        let n = tuning.strings.count
        let picked = Set(rowsText.split(separator: ",").compactMap { Int($0) }.filter { (0..<n).contains($0) })
        return picked.isEmpty ? Set(0..<n) : picked
    }
    private var zone: BoardZone { BoardZone(rows: rows, lo: min(lo, hi), hi: max(lo, hi), naturalsOnly: naturals) }
    private var input: BoardInput { exercise.allowsInstrument ? (BoardInput(rawValue: inputRaw) ?? .mouse) : .mouse }
    private var flats: Bool? { naturals ? false : spelling == 0 ? false : spelling == 1 ? true : nil }
    private var setup: BoardSetup {
        var s = BoardSetup(exercise: exercise, zone: zone, input: input, length: length,
                           limit: limitSeconds > 0 ? Double(limitSeconds) : nil, askString: askString,
                           intervals: allIntervals ? BoardInterval.allCases : BoardInterval.chordTones)
        s.earNotes = earNotes
        return s
    }
    private var pathGames: Set<BoardExercise> { [.notes, .name] }
    private var boxes: [Int: Int] { BoardMastery.boxes(history, tuning: tuning) }
    private var neckFrets: Int { min(24, max(12, round?.setup.zone.hi ?? hi)) }

    // MARK: Body

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let round {
                    if round.complete { review(round) } else { play(round) }
                } else {
                    setupPage
                }
                if let message {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.hub(TypeScale.small)).foregroundStyle(Tokens.statusDanger.color)
                }
            }
            .frame(maxWidth: 1180, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .background(Tokens.surfaceCanvas.color)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(phases: .down) { press in key(press) }
        .task(id: session.dataFolder) {
            if let handoffPhase { stageHandoff(handoffPhase); return }
            stop(); round = nil
            do { history = try BoardResult.history(in: session.dataFolder); message = nil }
            catch { history = []; message = error.localizedDescription }
            if input == .instrument { listen() }
        }
        .onChange(of: input) { _, now in if handoffPhase == nil { now == .instrument ? listen() : stop() } }
        .task(id: token) { await clock() }
        .onChange(of: session.tuner.isRunning) { _, running in
            if listening && !running && round?.complete == false {
                round = nil
                message = "Input stopped. Check the device in Settings › Audio and start again."
                stop()
            }
        }
        .onChange(of: instrumentRaw) { _, _ in tuningID = ""; rowsText = "" }
        .onChange(of: exerciseRaw) { _, _ in pathPick = nil }
        .onChange(of: tuningID) { _, _ in if listening { setRange() } }
        .onDisappear { stop(); BoardVoice.shared.stop() }
    }

    // MARK: Header

    private var header: some View {
        let known = zone.positions(tuning).filter { (boxes[$0.key] ?? -1) >= BoardMastery.known }.count
        let total = zone.positions(tuning).count
        return HStack(alignment: .center, spacing: 14) {
            HubBadgeIcon("guitars.fill", hue: Tokens.hueStats, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text("Fretboard trainer").font(.display(28))
                Text("Learn every note on the neck: find it, name it, read it, play it.")
                    .font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
            }
            Spacer()
            statPill("flame.fill", "\(BoardResult.dayStreak(history))-day streak", Tokens.hueTabs)
            statPill("checkmark.seal.fill", "\(known) of \(total) known", Tokens.hueMethods)
            statPill("trophy.fill", "\(history.filter { $0.mode == exercise }.map(\.score).max() ?? 0) best", Tokens.hueToday)
        }
    }

    private func statPill(_ symbol: String, _ text: String, _ hue: Token) -> some View {
        Label(text, systemImage: symbol)
            .font(.hub(13, .semibold))
            .foregroundStyle(hue.color)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(hue.color.opacity(0.12), in: Capsule())
    }

    // MARK: Setup

    private var setupPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                ForEach(BoardExercise.shown) { e in modeCard(e) }
            }
            if pathGames.contains(exercise) { pathCard }
            zoneCard
            HStack(alignment: .top, spacing: 16) {
                roundCard.frame(maxWidth: .infinity)
                startCard.frame(width: 360)
            }
        }
    }

    private func modeCard(_ e: BoardExercise) -> some View {
        let on = e == exercise
        return Button { exerciseRaw = e.rawValue } label: {
            HStack(spacing: 12) {
                HubBadgeIcon(e.symbol, hue: e.hue, size: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text(e.title).font(.hub(16, .semibold)).foregroundStyle(Tokens.inkPrimary.color)
                    Text(e.blurb).font(.hub(12.5)).foregroundStyle(Tokens.inkMuted.color).lineLimit(2)
                }
                Spacer(minLength: 0)
                if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(e.hue.color).font(.system(size: 18)) }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
            .background(on ? e.hue.color.opacity(0.13) : Tokens.surfaceFloating.color, in: .rect(cornerRadius: Radius.lg))
            .overlay(RoundedRectangle(cornerRadius: Radius.lg).strokeBorder(on ? e.hue.color.opacity(0.7) : Tokens.borderHairline.color, lineWidth: on ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var zoneCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("Your zone").font(.hub(16, .semibold))
                Text(zone.summary(strings: tuning.strings.count)).font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
                Spacer()
                Picker("", selection: $instrumentRaw) {
                    ForEach(Instrument.allCases, id: \.self) { i in
                        Text("\(i.isBass ? "Bass" : "Guitar") · \(i.stringCount)").tag(i.rawValue)
                    }
                }.labelsHidden().frame(width: 130)
                Picker("", selection: Binding(get: { tuning.id }, set: { tuningID = $0 })) {
                    ForEach(tunings) { t in Text(t.name).tag(t.id) }
                }.labelsHidden().frame(width: 190)
                Toggle("Left-handed", isOn: $lefty).toggleStyle(.switch).controlSize(.small).font(.hub(TypeScale.small))
            }
            FretNeck(tuning: tuning, zone: zone, lastFret: min(24, max(12, hi)), lefty: lefty,
                     marks: previewMarks, naming: naming, pick: { p in if sound { NotePlayer.shared.play([p.midi], voice: .steel, length: 1.2) } })
            HStack(spacing: 14) {
                Picker("", selection: $showMastery) {
                    Text("Note names").tag(false)
                    Text("Mastery map").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 240)
                if showMastery { heatLegend } else {
                    Text("Click any fret to hear it. Study the zone before you start.")
                        .font(.hub(12.5)).foregroundStyle(Tokens.inkMuted.color)
                }
                Spacer()
            }
            Hairline()
            HStack(alignment: .top, spacing: 26) {
                VStack(alignment: .leading, spacing: 8) {
                    label("Strings")
                    HStack(spacing: 5) {
                        ForEach((0..<tuning.strings.count).reversed(), id: \.self) { row in
                            let on = rows.contains(row)
                            chip("\(tuning.strings.count - row)", sub: NoteMapper.name(noteIndex: tuning.strings[row] % 12, naming: naming),
                                 on: on, hue: Tokens.hueToday) { toggle(row) }
                        }
                        chip("All", on: rows.count == tuning.strings.count, hue: Tokens.hueToday) { rowsText = "" }
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    label("Frets  \(min(lo, hi))–\(max(lo, hi))")
                    HStack(spacing: 5) {
                        ForEach([[0, 4], [0, 7], [5, 9], [7, 12], [0, 12], [12, 17], [0, 22]], id: \.self) { r in
                            chip("\(r[0])–\(r[1])", on: lo == r[0] && hi == r[1], hue: Tokens.hueTabs) { lo = r[0]; hi = r[1] }
                        }
                    }
                    HStack(spacing: 12) {
                        Stepper("From \(lo)", value: $lo, in: 0...24).font(.hub(TypeScale.small))
                        Stepper("To \(hi)", value: $hi, in: 1...24).font(.hub(TypeScale.small))
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    label("Notes")
                    Picker("", selection: $naturals) {
                        Text("Natural").tag(true)
                        Text("All 12").tag(false)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 170)
                    Picker("", selection: $spelling) {
                        Text("♯").tag(0); Text("♭").tag(1); Text("Both").tag(2)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 170).disabled(naturals)
                }
            }
        }
        .padding(18)
        .hubCard(tint: Tokens.hueToday)
    }

    private var previewMarks: [NeckMark] {
        zone.positions(tuning).map { p in
            let name = BoardSpelling.name(p.midi, flat: spelling == 1, naming: naming)
            return showMastery ? NeckMark(row: p.row, fret: p.fret, label: name, style: .heat(boxes[p.key]))
                               : NeckMark(row: p.row, fret: p.fret, label: name, style: .note)
        }
    }

    private var heatLegend: some View {
        HStack(spacing: 6) {
            Text("New").font(.hub(11.5)).foregroundStyle(Tokens.inkMuted.color)
            Capsule().fill(Tokens.surfaceSubtle.color).frame(width: 18, height: 10)
            Text("Missed").font(.hub(11.5)).foregroundStyle(Tokens.inkMuted.color)
            ForEach(0..<6, id: \.self) { i in Capsule().fill(FretboardStyle.heat[i].color).frame(width: 18, height: 10) }
            Text("Fast every time").font(.hub(11.5)).foregroundStyle(Tokens.inkMuted.color)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Mastery colours from missed, red, to fast every time, green")
    }

    private var roundCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Round").font(.hub(16, .semibold))
            row("Prompts") {
                Picker("", selection: $length) {
                    Text("10").tag(10); Text("20").tag(20); Text("40").tag(40); Text("1-min sprint").tag(0)
                }.pickerStyle(.segmented).labelsHidden()
            }
            row("Clock") {
                Picker("", selection: $limitSeconds) {
                    Text("Off").tag(0); Text("10 s").tag(10); Text("5 s").tag(5); Text("3 s").tag(3)
                }.pickerStyle(.segmented).labelsHidden().disabled(length == 0)
            }
            if exercise == .notes {
                row("Where") {
                    Picker("", selection: $askString) {
                        Text("On a given string").tag(true); Text("Anywhere in the zone").tag(false)
                    }.pickerStyle(.segmented).labelsHidden()
                }
            }
            if exercise == .ear {
                row("Play back") {
                    Picker("", selection: $earNotes) {
                        Text("One note").tag(1); Text("Interval").tag(2); Text("3-note lick").tag(3); Text("4-note lick").tag(4)
                    }.pickerStyle(.segmented).labelsHidden()
                }
            }
            if exercise == .intervals {
                row("Intervals") {
                    Picker("", selection: $allIntervals) {
                        Text("Chord tones (3rds, 5th)").tag(false); Text("All, m2 to octave").tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                }
            }
            row("Answer with") {
                Picker("", selection: $inputRaw) {
                    Text("My instrument").tag(BoardInput.instrument.rawValue)
                    Text("Mouse and keys").tag(BoardInput.mouse.rawValue)
                }.pickerStyle(.segmented).labelsHidden().disabled(!exercise.allowsInstrument)
            }
            if !exercise.allowsInstrument {
                Text("\(exercise.title) is answered on screen: a played note can't tell which string it came from.")
                    .font(.hub(12)).foregroundStyle(Tokens.inkMuted.color)
            } else if input == .instrument {
                instrumentPanel
            }
            Hairline()
            HStack(spacing: 18) {
                Toggle("Speak prompts", isOn: $voice)
                Toggle("Next prompt by itself", isOn: $autoplay)
                Toggle("Play each answer", isOn: $sound)
            }
            .toggleStyle(.checkbox).font(.hub(TypeScale.small))
        }
        .padding(18)
        .hubCard()
    }

    private var instrumentPanel: some View {
        let devices = session.tuner.devices
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill((heard == nil ? Tokens.inkMuted : Tokens.statusOK).color.opacity(0.14))
                    if let heard {
                        Text(BoardSpelling.name(heard, flat: false, naming: naming)).font(.display(20))
                            .foregroundStyle(Tokens.statusOK.color)
                    } else {
                        Image(systemName: "guitars.fill").font(.system(size: 18)).foregroundStyle(Tokens.inkMuted.color)
                    }
                }
                .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 3) {
                    if listening && session.tuner.isRunning {
                        Text(heard == nil ? "Listening. Play any note to test." : "Hearing \(BoardSpelling.name(heard!, flat: false, naming: naming))\((heard! / 12) - 1)")
                            .font(.hub(TypeScale.body, .semibold))
                    } else if listening {
                        Text(session.tuner.errorMessage ?? (session.tuner.permission == .denied
                            ? "Allow microphone access in System Settings › Privacy."
                            : session.tuner.permission == .undetermined
                            ? "macOS is asking to use the microphone. Click Allow in its dialog." : "Starting the input…"))
                            .font(.hub(TypeScale.body, .semibold))
                    } else {
                        Text("The input is off.").font(.hub(TypeScale.body, .semibold))
                    }
                    Text(exercise == .tab || exercise == .staff || exercise == .every
                         ? "The octave counts. Let each note ring, then mute before the next."
                         : "Any octave counts. Mute the strings between prompts.")
                        .font(.hub(12)).foregroundStyle(Tokens.inkMuted.color)
                }
                Spacer()
                if !listening || !session.tuner.isRunning {
                    Button(listening ? "Retry" : "Turn on") { stop(); listen() }
                }
            }
            HStack(spacing: 10) {
                Picker("Input", selection: Binding(get: { devices.activeInput?.uid ?? "" }, set: { devices.selectInput(uid: $0) })) {
                    if devices.inputs.isEmpty { Text("No inputs").tag("") }
                    ForEach(devices.inputs, id: \.uid) { d in Text(d.name).tag(d.uid) }
                }
                .frame(maxWidth: 300)
                if devices.channelChoices.count > 1 {
                    Picker("Channel", selection: Binding(get: { devices.channel }, set: { devices.selectChannel($0) })) {
                        ForEach(devices.channelChoices, id: \.self) { c in Text("\(c + 1)").tag(c) }
                    }
                    .frame(maxWidth: 130)
                }
                Spacer()
                Toggle("Hide the neck while playing", isOn: $hideBoard).toggleStyle(.checkbox)
            }
            .font(.hub(TypeScale.small))
            if devices.activeInput?.isBluetooth == true {
                Text("Bluetooth adds delay. An audio interface or a wired mic works best.")
                    .font(.hub(12)).foregroundStyle(Tokens.statusWarn.color)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Tokens.surfaceSubtle.color))
    }

    private var pathCard: some View {
        let steps = BoardPath.steps(strings: tuning.strings.count)
        let passed = BoardPath.passed(history: history, tuning: tuning, input: input, exercise: exercise)
        let current = BoardPath.current(history: history, tuning: tuning, input: input, exercise: exercise)
        let pick = min(pathPick ?? current, steps.count - 1)
        let blocked = input == .instrument && (!listening || !session.tuner.isRunning)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                HubBadgeIcon("point.topleft.down.to.point.bottomright.curvepath", hue: exercise.hue, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Learning path").font(.display(20))
                    Text("Start with two notes on the lowest string. Pass a step with \(BoardPath.passing) of \(BoardRound.length) right on the first try, and the zone grows. Last come all twelve notes and a clock.")
                        .font(.hub(12.5)).foregroundStyle(Tokens.inkMuted.color)
                }
                Spacer()
                Text("\(passed.count) of \(steps.count) passed").font(.hub(13, .semibold)).foregroundStyle(exercise.hue.color)
            }
            HStack(spacing: 6) {
                ForEach(steps.indices, id: \.self) { i in
                    let done = passed.contains(i), open = i <= current || done, on = i == pick
                    Button { pathPick = i } label: {
                        ZStack {
                            Capsule().fill(done ? Tokens.statusOK.color.opacity(0.85) : on ? exercise.hue.color : open ? exercise.hue.color.opacity(0.14) : Tokens.surfaceSubtle.color)
                            if done && !on {
                                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                            } else if steps[i].seconds != nil && !on {
                                Image(systemName: "timer").font(.system(size: 12, weight: .semibold)).foregroundStyle(open ? exercise.hue.color : Tokens.inkMuted.color)
                            } else {
                                Text("\(i + 1)").font(.display(14)).foregroundStyle(on ? .white : open ? exercise.hue.color : Tokens.inkMuted.color)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .overlay(Capsule().strokeBorder(on ? Tokens.inkPrimary.color.opacity(0.5) : .clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .disabled(!open)
                    .help(BoardPath.label(steps[i], tuning: tuning, naming: naming))
                }
            }
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Step \(pick + 1)\(passed.contains(pick) ? " · passed" : pick == current ? " · up next" : "")")
                        .font(.hub(TypeScale.small, .semibold)).foregroundStyle(Tokens.inkMuted.color)
                    Text(BoardPath.label(steps[pick], tuning: tuning, naming: naming)).font(.display(18))
                }
                Spacer()
                PrimaryButton(title: "Start step \(pick + 1)") {
                    var s = BoardPath.setup(step: pick, tuning: tuning, exercise: exercise, input: input)
                    s.earNotes = earNotes
                    start(s, focus: nil)
                }
                .disabled(blocked)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(exercise.hue.color.opacity(0.08), in: .rect(cornerRadius: Radius.lg))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg).strokeBorder(exercise.hue.color.opacity(0.35), lineWidth: 1))
    }

    private var startCard: some View {
        let pool = zone.positions(tuning)
        let weak = pool.filter { (boxes[$0.key] ?? 9) <= 1 }
        let known = pool.filter { (boxes[$0.key] ?? -1) >= BoardMastery.known }.count
        let blocked = input == .instrument && (!listening || !session.tuner.isRunning)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                HubBadgeIcon(exercise.symbol, hue: exercise.hue, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(exercise.title).font(.display(20))
                    Text(exercise.blurb).font(.hub(12.5)).foregroundStyle(Tokens.inkMuted.color)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("\(pool.count) positions in play · \(known) known").font(.hub(TypeScale.small, .semibold))
                Text(length == 0 ? "As many as you can in one minute." : "\(length) prompts\(limitSeconds > 0 ? ", \(limitSeconds) s each" : ", no clock").")
                    .font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
                Text("Misses come back three prompts later. Two misses on one prompt show a hint.")
                    .font(.hub(12)).foregroundStyle(Tokens.inkMuted.color)
            }
            PrimaryButton(title: "Start round") { start(setup, focus: nil) }
                .disabled(blocked || pool.isEmpty)
                .keyboardShortcut(.return, modifiers: [])
            if !weak.isEmpty {
                Button { start(setup, focus: weak) } label: {
                    Label("Drill \(weak.count) weak spot\(weak.count == 1 ? "" : "s")", systemImage: "scope")
                }
                .buttonStyle(.bordered).tint(Tokens.statusDanger.color).disabled(blocked)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(exercise.hue.color.opacity(0.08), in: .rect(cornerRadius: Radius.lg))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg).strokeBorder(exercise.hue.color.opacity(0.35), lineWidth: 1))
    }

    // MARK: Playing

    private func play(_ r: BoardRound) -> some View {
        let e = r.setup.exercise
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Label(e.title, systemImage: e.symbol).font(.hub(13, .semibold)).foregroundStyle(e.hue.color)
                    .padding(.horizontal, 12).padding(.vertical, 6).background(e.hue.color.opacity(0.13), in: Capsule())
                Text(r.result.setting.isEmpty ? (r.result.config ?? "") : r.result.setting)
                    .font(.hub(12.5)).foregroundStyle(Tokens.inkMuted.color).lineLimit(1)
                Spacer()
                Button { endRound() } label: {
                    Label("Stop", systemImage: "stop.fill").font(.hub(14, .semibold)).padding(.horizontal, 6).padding(.vertical, 2)
                }
                .buttonStyle(.borderedProminent).tint(Tokens.statusDanger.color)
                .keyboardShortcut(.escape, modifiers: [])
                .help("Stop the round (Esc)")
            }
            HStack(alignment: .top, spacing: 14) {
                promptCard(r).frame(maxWidth: .infinity, minHeight: 200)
                scoreCard(r).frame(width: 250)
            }
            if let limit = r.limit, r.prompt != nil {
                FretboardClock(start: r.start, duration: limit, secondsLeft: secondsLeft, still: handoffPhase != nil)
                    .frame(height: 6).accessibilityHidden(true)
            }
            if r.setup.input == .mouse || !hideBoard || r.prompt == nil {
                FretNeck(tuning: r.tuning, zone: r.setup.zone, lastFret: neckFrets, lefty: lefty, marks: playMarks(r),
                         highlightRow: e == .notes && r.setup.askString ? r.prompt?.target.row
                            : e == .every && r.setup.input == .instrument ? r.everyNext?.row : nil, naming: naming,
                         pick: r.setup.input == .mouse && r.prompt != nil && e != .name ? { p in
                             respond(at: p) { $0.respond(position: p, at: now) }
                         } : nil)
                    .padding(14)
                    .hubCard()
            }
            if e == .name { nameButtons(r) }
            trail(r)
            if r.prompt == nil, !autoplay || handoffPhase != nil {
                HStack {
                    PrimaryButton(title: "Next prompt") { next() }.keyboardShortcut(.space, modifiers: [])
                    Text("or press Space").font(.hub(12)).foregroundStyle(Tokens.inkMuted.color)
                }
            }
        }
    }

    @ViewBuilder
    private func promptCard(_ r: BoardRound) -> some View {
        let e = r.setup.exercise
        let p = r.prompt ?? settled
        VStack(alignment: .leading, spacing: 10) {
            if let p {
                switch e {
                case .notes:
                    eyebrow(r.setup.input == .instrument ? "Play" : "Find")
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        bigNote(p.target.midi, flat: p.flat)
                        Text(r.setup.askString ? "on string \(r.tuning.strings.count - p.target.row)" : "anywhere in the zone")
                            .font(.display(24)).foregroundStyle(Tokens.inkMuted.color)
                    }
                case .name:
                    eyebrow("Which note is this?")
                    Text("String \(r.tuning.strings.count - p.target.row) · fret \(p.target.fret)")
                        .font(.display(40))
                    Text("Click a name below, or type its letter.").font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
                case .every:
                    eyebrow("Find every")
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        bigNote(p.target.midi, flat: p.flat)
                        let total = r.answers.count
                        Text(r.prompt == nil ? "all found" : "\(r.found.count) of \(total) found")
                            .font(.display(24)).foregroundStyle(Tokens.inkMuted.color)
                        if r.setup.input == .instrument, r.prompt != nil, let next = r.everyNext {
                            Text("· now on string \(r.tuning.strings.count - next.row)")
                                .font(.display(24)).foregroundStyle(exercise.hue.color)
                        }
                    }
                case .intervals:
                    eyebrow(r.setup.input == .instrument ? "Play the" : "Find the")
                    Text(p.interval?.title ?? "Note").font(.display(46))
                    if let root = p.root {
                        HStack(spacing: 8) {
                            Text("above").font(.display(22)).foregroundStyle(Tokens.inkMuted.color)
                            notePill(root.midi, flat: p.flat, size: 22)
                            Text("string \(r.tuning.strings.count - root.row), fret \(root.fret)")
                                .font(.hub(TypeScale.body)).foregroundStyle(Tokens.inkMuted.color)
                        }
                    }
                case .tab:
                    eyebrow(r.setup.input == .instrument ? "Play this phrase" : "Click this phrase on the neck")
                    if let shown = r.phrase.isEmpty ? nil : r.phrase {
                        TabPhrasePrompt(notes: shown, step: r.phraseStep, strings: r.tuning.strings.count)
                            .frame(height: CGFloat(r.tuning.strings.count) * 20 + 30)
                    } else {
                        TabPhrasePrompt(notes: [p.target], step: 1, strings: r.tuning.strings.count)
                            .frame(height: CGFloat(r.tuning.strings.count) * 20 + 30)
                    }
                case .ear:
                    eyebrow(r.setup.input == .instrument ? "Listen, then play it back" : "Listen, then find it on the neck")
                    let notes = r.phrase.isEmpty ? [p.target] : r.phrase
                    HStack(spacing: 18) {
                        Button { playPhrase(notes) } label: {
                            Label("Hear it again", systemImage: "speaker.wave.2.fill").font(.hub(15, .semibold))
                                .padding(.horizontal, 16).padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent).tint(BoardExercise.ear.hue.color)
                        .help("Replay (R)")
                        HStack(spacing: 8) {
                            ForEach(Array(notes.enumerated()), id: \.offset) { i, n in
                                let done = r.prompt == nil || i < r.phraseStep
                                ZStack {
                                    Circle().fill(done ? FretboardStyle.pitches[n.midi % 12].color : Tokens.surfaceSubtle.color)
                                    Circle().strokeBorder(i == r.phraseStep && r.prompt != nil ? BoardExercise.ear.hue.color : Tokens.borderHairline.color,
                                                          lineWidth: i == r.phraseStep && r.prompt != nil ? 2.5 : 1)
                                    Text(done ? BoardSpelling.name(n.midi, flat: p.flat, naming: naming) : "?")
                                        .font(.display(17)).foregroundStyle(done ? FretboardStyle.noteInk.color : Tokens.inkMuted.color)
                                }
                                .frame(width: 46, height: 46)
                            }
                        }
                    }
                    Text(notes.count == 1 ? "Match the pitch, octave included." : "Play the notes in order. Each one counts as it lands.")
                        .font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
                case .staff:
                    eyebrow(r.setup.input == .instrument ? "Play this note" : "Find this exact pitch on the neck")
                    HStack(spacing: 20) {
                        StaffPrompt(midi: p.target.midi, flat: p.flat, bass: r.tuning.instrument.isBass)
                            .frame(width: 340, height: 180)
                            .background(Tokens.surfaceCanvas.color, in: .rect(cornerRadius: Radius.md))
                        if r.prompt == nil {
                            VStack(alignment: .leading) {
                                bigNote(p.target.midi, flat: p.flat)
                                Text("octave \(p.target.midi / 12 - 1)").font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
                            }
                        }
                    }
                }
            } else {
                eyebrow("Get ready")
                Text("Next prompt…").font(.display(30)).foregroundStyle(Tokens.inkMuted.color)
            }
            Spacer(minLength: 0)
            if let flash {
                Label(flash.text, systemImage: flash.tone == .good ? "checkmark.circle.fill" : flash.tone == .warn ? "lightbulb.fill" : "xmark.circle.fill")
                    .font(.hub(15, .semibold))
                    .foregroundStyle(flash.tone == .good ? Tokens.statusOK.color : flash.tone == .warn ? Tokens.statusWarn.color : Tokens.statusDanger.color)
                    .transition(.opacity)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(e.hue.color.opacity(0.07), in: .rect(cornerRadius: Radius.lg))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg).strokeBorder(e.hue.color.opacity(0.3), lineWidth: 1))
    }

    private func scoreCard(_ r: BoardRound) -> some View {
        let sprint = r.setup.length == 0
        let done = r.result.attempts.count
        let progress = sprint ? Double(secondsLeft) / BoardSetup.sprintSeconds : Double(done) / Double(max(1, r.setup.length))
        return VStack(spacing: 12) {
            ZStack {
                Circle().stroke(Tokens.surfaceSubtle.color, lineWidth: 10)
                Circle().trim(from: 0, to: max(0.001, min(1, progress)))
                    .stroke(r.setup.exercise.hue.color, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text(sprint ? "\(secondsLeft)" : "\(min(done + 1, r.setup.length))").font(.display(30))
                    Text(sprint ? "seconds" : "of \(r.setup.length)").font(.hub(12)).foregroundStyle(Tokens.inkMuted.color)
                }
            }
            .frame(width: 112, height: 112)
            HStack(spacing: 0) {
                miniMetric("\(r.result.score)", "points")
                miniMetric("\(r.result.accuracy)%", "first try")
                VStack(spacing: 1) {
                    HStack(spacing: 3) {
                        Image(systemName: "flame.fill").foregroundStyle(r.streak >= 3 ? Tokens.hueTabs.color : Tokens.inkMuted.color)
                        Text("\(r.streak)").font(.display(18))
                    }
                    Text("streak").font(.hub(11)).foregroundStyle(Tokens.inkMuted.color)
                }.frame(maxWidth: .infinity)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .hubCard()
    }

    private func miniMetric(_ value: String, _ label: String) -> some View {
        VStack(spacing: 1) {
            Text(value).font(.display(18)).monospacedDigit()
            Text(label).font(.hub(11)).foregroundStyle(Tokens.inkMuted.color)
        }.frame(maxWidth: .infinity)
    }

    private func playMarks(_ r: BoardRound) -> [NeckMark] {
        var marks: [NeckMark] = []
        let flat = (r.prompt ?? settled)?.flat ?? false
        func name(_ p: BoardPosition) -> String { BoardSpelling.name(p.midi, flat: flat, naming: naming) }
        if let p = r.prompt {
            if r.setup.exercise == .name { marks.append(NeckMark(row: p.target.row, fret: p.target.fret, style: .question)) }
            if let root = p.root { marks.append(NeckMark(row: root.row, fret: root.fret, label: name(root), style: .root)) }
            if r.setup.exercise == .every {
                for a in r.answers where r.found.contains(a.key) { marks.append(NeckMark(row: a.row, fret: a.fret, label: name(a), style: .found)) }
            }
            if r.hintVisible {
                for a in r.answers where !r.found.contains(a.key) { marks.append(NeckMark(row: a.row, fret: a.fret, style: .hint)) }
            }
        } else if let s = settled, let root = s.root {
            marks.append(NeckMark(row: root.row, fret: root.fret, label: name(root), style: .root))
        }
        for p in reveal { marks.append(NeckMark(row: p.row, fret: p.fret, label: name(p), style: .found)) }
        for w in wrongs { marks.append(NeckMark(row: w.row, fret: w.fret, style: .wrong)) }
        return marks
    }

    private func nameButtons(_ r: BoardRound) -> some View {
        let pcs = r.setup.zone.naturalsOnly ? Theory.naturals : Array(0..<12)
        return HStack(spacing: 6) {
            ForEach(pcs, id: \.self) { pc in
                Button { respond(at: nil) { $0.respond(pitchClass: pc, at: now) } } label: {
                    VStack(spacing: 0) {
                        if Theory.naturals.contains(pc) || flats != nil {
                            Text(BoardSpelling.name(pc, flat: flats ?? false, naming: naming)).font(.display(17))
                        } else {
                            Text(BoardSpelling.name(pc, flat: false, naming: naming)).font(.display(14))
                            Text(BoardSpelling.name(pc, flat: true, naming: naming)).font(.display(14))
                        }
                    }
                    .foregroundStyle(FretboardStyle.noteInk.color)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(FretboardStyle.pitches[pc].color, in: .rect(cornerRadius: Radius.md))
                }
                .buttonStyle(.plain)
                .disabled(r.prompt == nil)
                .opacity(r.prompt == nil ? 0.55 : 1)
            }
        }
    }

    private func trail(_ r: BoardRound) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(r.result.attempts.suffix(40).enumerated()), id: \.offset) { _, a in
                RoundedRectangle(cornerRadius: 3)
                    .fill(a.outcome == .correct ? Tokens.statusOK.color : a.outcome == .assisted ? Tokens.statusWarn.color : Tokens.statusDanger.color)
                    .frame(width: 14, height: 14)
            }
            if r.setup.length > 0 {
                ForEach(0..<max(0, r.setup.length - r.result.attempts.count), id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 3).fill(Tokens.surfaceSubtle.color).frame(width: 14, height: 14)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(r.result.hits) right of \(r.result.attempts.count)")
    }

    // MARK: Review

    private func review(_ r: BoardRound) -> some View {
        let result = r.result
        let previous = history.first { $0.id != result.id && result.comparable(to: $0) && $0.date < result.date }
        let spots = BoardWeakSpot.ranked(result.attempts)
        let n = r.tuning.strings.count
        var latest: [Int: BoardAttempt] = [:]
        for a in result.attempts { latest[(n - a.string) * 64 + a.fret] = a }
        let marks = latest.values.map { a in
            NeckMark(row: n - a.string, fret: a.fret, label: BoardSpelling.name(a.midi, flat: flats ?? false, naming: naming), style: .outcome(a.outcome))
        }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    eyebrow("Round complete · \(r.setup.exercise.title)")
                    Text("\(result.score)").font(.display(54))
                    Text("points").font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
                }
                Spacer()
                bigMetric("\(result.accuracy)%", "right first time", Tokens.statusOK)
                bigMetric(result.mean.map { String(format: "%.1f s", $0) } ?? "—", "per right answer", Tokens.hueToday)
                bigMetric("\(result.bestStreak ?? 0)", "best streak", Tokens.hueTabs)
                bigMetric(previous.map { String(format: "%+d", result.score - $0.score) } ?? "First", "vs last time", Tokens.hueStats)
            }
            .padding(20)
            .background(r.setup.exercise.hue.color.opacity(0.08), in: .rect(cornerRadius: Radius.lg))
            .overlay(RoundedRectangle(cornerRadius: Radius.lg).strokeBorder(r.setup.exercise.hue.color.opacity(0.3), lineWidth: 1))
            FretNeck(tuning: r.tuning, zone: r.setup.zone, lastFret: neckFrets, lefty: lefty, marks: marks, naming: naming)
                .padding(14).hubCard()
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(spots.isEmpty ? "Every position right first time." : "Positions to revisit").font(.hub(16, .semibold))
                    ForEach(spots.prefix(5)) { s in
                        HStack(spacing: 10) {
                            notePill(s.midi, flat: flats ?? false, size: 15)
                            Text("String \(s.string) · fret \(s.fret)").font(.hub(TypeScale.body))
                            Spacer()
                            Text("\(s.misses) of \(s.attempts) missed").font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color).monospacedDigit()
                        }
                    }
                }
                .padding(18).frame(maxWidth: .infinity, alignment: .leading).hubCard()
                VStack(alignment: .leading, spacing: 10) {
                    if !saved && handoffPhase == nil { Button("Save result") { save(result) } }
                    if r.setup.stage > BoardPath.base, result.hits >= BoardPath.passing,
                       r.setup.stage - BoardPath.base < BoardPath.steps(strings: n).count {
                        PrimaryButton(title: "Next step") {
                            var s = BoardPath.setup(step: r.setup.stage - BoardPath.base, tuning: r.tuning, exercise: r.setup.exercise, input: r.setup.input)
                            s.earNotes = r.setup.earNotes
                            pathPick = nil
                            start(s, focus: nil)
                        }
                    }
                    PrimaryButton(title: "Play again") { start(r.setup, focus: nil) }
                    if !spots.isEmpty {
                        Button {
                            let focus = spots.map { BoardPosition(row: n - $0.string, fret: $0.fret, midi: $0.midi) }
                            start(r.setup, focus: focus)
                        } label: { Label("Drill these \(spots.count)", systemImage: "scope") }
                            .buttonStyle(.bordered).tint(Tokens.statusDanger.color)
                    }
                    Button("Change setup") { round = nil }.buttonStyle(.borderless)
                }
                .padding(18).frame(width: 260, alignment: .leading).hubCard()
            }
        }
    }

    private func bigMetric(_ value: String, _ label: String, _ hue: Token) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.display(26)).foregroundStyle(hue.color).monospacedDigit()
            Text(label).font(.hub(12)).foregroundStyle(Tokens.inkMuted.color)
        }
        .frame(minWidth: 110, alignment: .leading)
    }

    // MARK: Small pieces

    private func eyebrow(_ text: String) -> some View {
        Text(text.uppercased()).font(.hub(11.5, .bold)).kerning(1.1).foregroundStyle(Tokens.inkMuted.color)
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.hub(12, .semibold)).foregroundStyle(Tokens.inkMuted.color)
    }

    private func bigNote(_ midi: Int, flat: Bool) -> some View {
        Text(BoardSpelling.name(midi, flat: flat, naming: naming))
            .font(.display(64))
            .foregroundStyle(FretboardStyle.noteInk.color)
            .padding(.horizontal, 22).padding(.vertical, 2)
            .background(FretboardStyle.pitches[midi % 12].color, in: .rect(cornerRadius: 18))
    }

    private func notePill(_ midi: Int, flat: Bool, size: CGFloat) -> some View {
        Text(BoardSpelling.name(midi, flat: flat, naming: naming) + String(midi / 12 - 1))
            .font(.display(size)).foregroundStyle(FretboardStyle.noteInk.color)
            .padding(.horizontal, 10).padding(.vertical, 2)
            .background(FretboardStyle.pitches[midi % 12].color, in: Capsule())
    }

    private func chip(_ title: String, sub: String? = nil, on: Bool, hue: Token, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).font(.hub(13, .semibold))
                if let sub { Text(sub).font(.hub(12)).opacity(0.75) }
            }
            .foregroundStyle(on ? Color.white : Tokens.inkPrimary.color)
            .padding(.horizontal, 10).frame(height: 28)
            .background(Capsule().fill(on ? hue.color : Tokens.surfaceSubtle.color))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func row<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.hub(TypeScale.small, .semibold)).foregroundStyle(Tokens.inkMuted.color).frame(width: 96, alignment: .leading)
            content()
        }
    }

    private func toggle(_ row: Int) {
        var set = rows
        if set.count == tuning.strings.count { set = [row] }
        else if set.contains(row) { set.remove(row) } else { set.insert(row) }
        if set.isEmpty || set.count == tuning.strings.count { rowsText = "" }
        else { rowsText = set.sorted().map(String.init).joined(separator: ",") }
    }

    // MARK: Flow

    private func start(_ s: BoardSetup, focus: [BoardPosition]?) {
        saved = false; message = nil; flash = nil; wrongs = []; reveal = []; settled = nil
        round = BoardRound(tuning: tuning, setup: s, boxes: boxes, flats: flats, focus: focus)
        next()
    }

    private func next() {
        guard var r = round, !r.complete else { return }
        wrongs = []; reveal = []; flash = nil; settled = nil
        gate = BoardPitchGate()
        r.next(at: now)
        round = r
        if let l = r.limit { secondsLeft = Int(l) }
        token += 1
        announce(r)
        if r.setup.exercise == .ear, r.phraseStep == 0, let p = r.prompt, handoffPhase == nil {
            playPhrase(r.phrase.isEmpty ? [p.target] : r.phrase)
        }
    }

    /// Plays the ear prompt. The input ignores what the speakers play, plus a short tail.
    private func playPhrase(_ notes: [BoardPosition]) {
        let gap = 0.6
        muteUntil = Date().addingTimeInterval(Double(notes.count) * gap + 0.6)
        gate = BoardPitchGate()
        Task { @MainActor in
            for n in notes {
                NotePlayer.shared.play([n.midi], voice: .steel, length: 1.0)
                try? await Task.sleep(for: .seconds(gap))
            }
        }
    }

    private func announce(_ r: BoardRound) {
        guard voice, handoffPhase == nil, let p = r.prompt else { return }
        let latin = naming == .latin
        let note = BoardSpelling.spoken(p.target.midi, flat: p.flat, naming: naming)
        let n = r.tuning.strings.count
        let text: String
        switch r.setup.exercise {
        case .notes: text = r.setup.askString ? "\(note). \(latin ? "Cuerda" : "String") \(n - p.target.row)" : note
        case .name: text = "\(latin ? "Cuerda" : "String") \(n - p.target.row), \(latin ? "traste" : "fret") \(p.target.fret)"
        case .every: text = (latin ? "Todos los " : "Every ") + note
        case .intervals:
            guard let root = p.root, let iv = p.interval else { return }
            text = "\(iv.title) \(latin ? "sobre" : "above") \(BoardSpelling.spoken(root.midi, flat: p.flat, naming: naming))"
        case .tab, .staff, .ear: return
        }
        BoardVoice.shared.say(text, latin: latin)
    }

    private func respond(at position: BoardPosition?, _ act: (inout BoardRound) -> BoardFeedback) {
        guard var r = round, let prompt = r.prompt else { return }
        let answers = r.answers
        let feedback = act(&r)
        withAnimation(.easeOut(duration: 0.15)) { round = r }
        switch feedback {
        case .correct(let points):
            flash = Flash(text: "Right  +\(points)", tone: .good)
            playAnswer(position?.midi ?? prompt.target.midi)
            settle(prompt, reveal: r.setup.exercise == .every ? [] : answers, delay: 0.55)
        case .assisted:
            flash = Flash(text: "Got it. It comes back in a few prompts.", tone: .warn)
            playAnswer(position?.midi ?? prompt.target.midi)
            settle(prompt, reveal: answers, delay: 0.9)
        case .miss(let hint):
            flash = Flash(text: hint ? "Look for the glowing spot." : "Not that one. Try again.", tone: .bad)
            if let position { withAnimation(.easeOut(duration: 0.15)) { wrongs.append(position) } }
        case .found(let left):
            flash = Flash(text: "\(left) more to find", tone: .good)
            playAnswer(position?.midi ?? prompt.target.midi)
        case .step:
            playAnswer(prompt.target.midi)
            next()
        case .ignored: break
        }
    }

    private func settle(_ prompt: BoardPrompt, reveal shown: [BoardPosition], delay: Double) {
        settled = prompt
        withAnimation(.easeOut(duration: 0.15)) { reveal = shown }
        guard let r = round else { return }
        if r.complete { finishRound(); return }
        guard autoplay, handoffPhase == nil else { return }
        let t = token
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            if token == t, round?.prompt == nil, round?.complete == false { next() }
        }
    }

    private func playAnswer(_ midi: Int) {
        guard sound, round?.setup.input == .mouse, handoffPhase == nil else { return }
        NotePlayer.shared.play([midi], voice: .steel, length: 1.0)
    }

    /// One task per prompt: counts down the clock and the sprint, a second at a time.
    private func clock() async {
        guard handoffPhase == nil else { return }
        while !Task.isCancelled, let r = round, !r.complete {
            let t = now
            var left: Double
            if r.setup.length == 0, let begin = r.roundStart {
                left = begin + BoardSetup.sprintSeconds - t
                if left <= 0 { endSprint(); return }
            } else if let limit = r.limit, r.prompt != nil {
                left = r.start + limit - t
                if left <= 0 { timeUp(); return }
            } else { return }
            secondsLeft = Int(ceil(left))
            try? await Task.sleep(for: .seconds(max(0.02, left - Double(secondsLeft - 1))))
        }
    }

    private func timeUp() {
        guard var r = round, let prompt = r.prompt else { return }
        let answers = r.answers
        r.timeout(at: now)
        round = r
        let shown = BoardSpelling.name(prompt.target.midi, flat: prompt.flat, naming: naming)
        flash = Flash(text: r.setup.exercise == .name || r.setup.exercise == .staff ? "Time's up: it was \(shown)." : "Time's up. Here it is.", tone: .bad)
        settle(prompt, reveal: answers, delay: 1.5)
    }

    private func endSprint() {
        guard var r = round else { return }
        r.end()
        round = r
        finishRound()
    }

    private func endRound() {
        guard var r = round else { return }
        if r.setup.length == 0 && !r.result.attempts.isEmpty {
            r.end(); round = r; finishRound()
        } else {
            BoardVoice.shared.stop(); round = nil
        }
    }

    private func finishRound() {
        BoardVoice.shared.stop()
        flash = nil
        if let r = round, handoffPhase == nil, !r.result.attempts.isEmpty { save(r.result) }
    }

    private func save(_ result: BoardResult) {
        do {
            try result.save(in: session.dataFolder)
            history.removeAll { $0.id == result.id }
            history.insert(result, at: 0); saved = true; message = nil
        } catch { message = error.localizedDescription }
    }

    private func key(_ press: KeyPress) -> KeyPress.Result {
        guard let r = round, !r.complete else { return .ignored }
        if press.key == .space, r.prompt == nil { next(); return .handled }
        if r.setup.exercise == .ear, press.characters.lowercased() == "r", let p = r.prompt {
            playPhrase(r.phrase.isEmpty ? [p.target] : r.phrase); return .handled
        }
        guard r.setup.exercise == .name, r.prompt != nil, let ch = press.characters.lowercased().first,
              let i = ["c", "d", "e", "f", "g", "a", "b"].firstIndex(of: String(ch)) else { return .ignored }
        var pc = Theory.naturals[i]
        if press.modifiers.contains(.shift) { pc = (pc + 1) % 12 }
        respond(at: nil) { $0.respond(pitchClass: pc, at: now) }
        return .handled
    }

    // MARK: Instrument

    private func setRange() {
        session.tuner.trainerLowestFrequency = tuning.frequencies(a4: session.tuner.a4).min()
    }
    private func listen() {
        listening = true; setRange()
        session.tuner.readingTap = { f, time in
            if Date() < muteUntil { _ = gate.ingest(nil, a4: session.tuner.a4, at: time); return }
            let note = f.flatMap { NoteMapper.reading(frequency: $0, a4: session.tuner.a4) }.flatMap { abs($0.cents) <= 40 ? $0.midi : nil }
            if note != heard { heard = note }
            guard round?.prompt != nil, round?.setup.input == .instrument,
                  let midi = gate.ingest(f, a4: session.tuner.a4, at: time) else { return }
            respond(at: nil) { $0.respond(midi: midi, at: time) }
        }
        session.acquireInput("fretboard")
        // The first start after an install can stall while macOS rechecks the microphone; ask once more.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            if listening, !session.tuner.isRunning, session.tuner.errorMessage == nil { session.acquireInput("fretboard") }
        }
    }
    private func stop() {
        guard listening else { return }
        listening = false
        session.tuner.readingTap = nil
        session.tuner.trainerLowestFrequency = nil
        heard = nil
        session.releaseInput("fretboard")
    }

    // MARK: Previews for docs

    // The handoff renderer uses the same view and model with an isolated, unsaved round.
    private func stageHandoff(_ phase: String) {
        guard phase != "prepare" else { return }
        let t = Tuning.defaultTuning(for: .guitar6)
        let byPhase: [String: BoardExercise] = ["play": .intervals, "name": .name, "every": .every, "tab": .tab, "staff": .staff, "ear": .ear]
        var s = BoardSetup(exercise: byPhase[phase] ?? .notes,
                           zone: BoardZone(rows: Set(0..<6), lo: 0, hi: 7, naturalsOnly: true), length: 10)
        s.limit = 8
        s.earNotes = 4
        var sample = BoardRound(tuning: t, setup: s, boxes: [:], flats: false, seed: 7)
        for i in 0..<(phase == "review" ? 10 : 4) {
            sample.next(at: Double(i * 10))
            if i % 4 == 3, let wrong = sample.setup.zone.allPositions(t).first(where: { !sample.answers.contains($0) }) {
                _ = sample.respond(position: wrong, at: Double(i * 10) + 1)
            }
            if s.exercise == .every { for a in sample.answers.dropLast() { _ = sample.respond(position: a, at: 1) } ; continue }
            if let a = sample.answers.first { _ = sample.respond(position: a, at: Double(i * 10) + 2 + Double(i % 3)) }
        }
        if s.exercise == .every {
            if let a = sample.answers.first { _ = sample.respond(position: a, at: now - 1) }
            return round = sample
        }
        if !sample.complete { sample.next(at: now - 2); secondsLeft = 6 }
        saved = sample.complete
        history = sample.complete ? [sample.result] : []
        round = sample
    }
}

// Used by sh-preview to capture the three real screens in both appearances.
public struct FretboardHandoffScreen: View {
    private let phase: String
    public init(phase: String) { self.phase = phase }
    public var body: some View { FretboardTrainer(handoffPhase: phase) }
}
