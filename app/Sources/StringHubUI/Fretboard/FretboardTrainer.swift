import AudioCore
import StringHubDesign
import SwiftUI

struct FretboardTrainer: View {
    var handoffPhase: String? = nil
    @Environment(SessionStore.self) private var session
    @State private var instrument = Instrument.guitar6
    @State private var tuning = Tuning.defaultTuning(for: .guitar6)
    @State private var exercise = BoardExercise.notes
    @State private var input = BoardInput.mouse
    @State private var manualStage = 0
    @State private var hideBoard = false
    @State private var round: BoardRound?
    @State private var history: [BoardResult] = []
    @State private var message: String?
    @State private var listening = false
    @State private var saved = false
    @State private var gate = BoardPitchGate()
    @State private var secondsLeft = 0
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private var stage: Int {
        manualStage == 0 ? BoardResult.guidedStage(history: history, tuning: tuning, input: input, exercise: exercise) : manualStage
    }
    private var level: BoardLevel { BoardLevel(strings: tuning.strings.count, stage: stage) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    HubIcon("guitar", size: 26).foregroundStyle(Tokens.accentSignal.color)
                    Text("Fretboard trainer").font(.display(28))
                    Spacer()
                    Text(round == nil ? "Preparation" : round?.complete == true ? "Round review" : "In practice")
                        .font(.hub(14, .semibold)).padding(.horizontal, 12).padding(.vertical, 5)
                        .background(Tokens.accentWash.color, in: Capsule())
                }
                if let round {
                    Text("\(exercise.rawValue)   /   \(tuning.name)   /   \(round.level.label)   /   \(input.rawValue)").font(.hub(15, .medium))
                    Hairline()
                    if let target = round.target {
                        HStack {
                            VStack(alignment: .leading) {
                                if let interval = round.interval {
                                    Text(interval.title).font(.display(32))
                                    Text("Above \(note(target.midi - interval.rawValue))")
                                } else { Text(note(target.midi)).font(.display(46, .medium)) }
                                Text("String \(tuning.strings.count - target.row)")
                            }
                            Spacer()
                            VStack(alignment: .trailing) {
                                Text("\(secondsLeft) s left").font(.display(22))
                                Text("\(round.result.attempts.count + 1) of 10 · \(round.result.score) pts")
                            }
                        }
                        FretboardClock(start: round.start, duration: round.level.seconds, secondsLeft: secondsLeft, still: handoffPhase != nil)
                            .frame(height: 5).accessibilityHidden(true)
                    } else if let last = round.result.attempts.last {
                        HStack(spacing: 8) {
                            FretboardCue(symbol: feedbackSymbol(last.outcome))
                                .frame(width: 20, height: 20).clipped().accessibilityHidden(true)
                            Text(feedback(last)).font(.hub(TypeScale.heading, .medium))
                        }
                        Text("\(note(last.midi)) · string \(last.string) · fret \(last.fret)")
                    }
                    if input == .mouse || !hideBoard || round.target == nil {
                        FretboardNeck(tuning: tuning, level: round.level, naming: session.tuner.naming,
                                      requestedRow: round.target?.row,
                                      solution: round.target == nil ? round.result.attempts.last : nil,
                                      pick: input == .mouse && round.target != nil ? { row, fret in
                            guard let target = round.target else { return }
                            finish(target.row == row && target.fret == fret, at: now)
                        } : nil)
                    }
                    RoundTrail(attempts: round.result.attempts)
                    if round.complete {
                        Text("Round complete · \(round.result.hits)/10 correct · \(round.result.score) pts").font(.headline)
                        BoardReview(result: round.result, history: history, naming: session.tuner.naming)
                        if saved {
                            Text("Guided level for your next round: \(BoardResult.guidedStage(history: history, tuning: tuning, input: input, exercise: exercise))")
                            Button("Practice again") { self.round = nil }
                        } else { Button("Save result") { save(round.result) } }
                    } else {
                        HStack {
                            if round.target == nil { PrimaryButton(title: "Next note") { next() } }
                            Button("End round") { stop(); self.round = nil }
                        }
                    }
                } else {
                    setup
                }
                if let message { Text(message).foregroundStyle(Tokens.statusDanger.color) }
            }
            .padding(24)
            .frame(maxWidth: 1040, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .task(id: session.dataFolder) {
            if let handoffPhase { stageHandoff(handoffPhase); return }
            stop(); round = nil
            do { history = try BoardResult.history(in: session.dataFolder); message = nil }
            catch { history = []; message = error.localizedDescription }
        }
        .task(id: round?.target != nil) {
            guard handoffPhase == nil else { return }
            while let round, round.target != nil, !Task.isCancelled {
                let left = round.start + round.level.seconds - now
                if left <= 0 { finish(false, at: now); return }
                secondsLeft = Int(ceil(left))
                do { try await Task.sleep(for: .seconds(max(0.01, left - Double(secondsLeft - 1)))) } catch { return }
            }
        }
        .onChange(of: session.tuner.isRunning) { _, running in
            if listening && !running && round?.complete == false {
                round = nil
                message = "Input stopped. Check the device in Settings › Audio and start again."
                stop()
            }
        }
        .onDisappear { stop() }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 14) {
            FretboardNeck(tuning: tuning, level: level, naming: session.tuner.naming, studying: true)
            Text("Study the colored positions before recall. Fret 0 is the open string.")
                .font(.hub(14)).foregroundStyle(Tokens.inkMuted.color)
            Hairline()
            HStack {
                HubIcon("target", size: 18).foregroundStyle(Tokens.accentSignal.color)
                Picker("Exercise", selection: $exercise) {
                    ForEach(BoardExercise.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
            }
            Text(exercise == .notes ? "Find the named pitch on the requested string." :
                    "Build a third or fifth above the given root. Find that pitch on the requested string.")
            HStack {
                Picker("Instrument", selection: $instrument) {
                    ForEach(Instrument.allCases, id: \.self) { i in
                        Text("\(i.rawValue.hasPrefix("bass") ? "Bass" : "Guitar") · \(i.stringCount) strings").tag(i)
                    }
                }.onChange(of: instrument) { _, value in
                    tuning = Tuning.defaultTuning(for: value); manualStage = 0
                }
                Picker("Tuning", selection: $tuning) {
                    ForEach(session.tuner.tunings.filter { $0.instrument == instrument && $0.strings.count == instrument.stringCount && $0.strings.allSatisfy { (0...115).contains($0) } }) {
                        Text($0.name).tag($0)
                    }
                }
            }
            Picker("Difficulty", selection: $manualStage) {
                Text("Guided progression").tag(0)
                ForEach(1...(instrument.stringCount + 1), id: \.self) { index in
                    Text(BoardLevel(strings: instrument.stringCount, stage: index).label).tag(index)
                }
            }
            Picker("Answer with", selection: $input) {
                ForEach(BoardInput.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            if input == .instrument {
                Text("Play one note on the requested string. Audio checks pitch and octave. Mute the strings before each prompt.")
                Toggle("Hide the diagram during recall", isOn: $hideBoard)
                if !listening {
                    Button("Enable instrument input") { listen() }
                } else if session.tuner.isRunning {
                    Text(session.tuner.devices.activeInput?.name ?? "System input")
                } else {
                    Text(session.tuner.errorMessage ?? (session.tuner.permission == .denied ? "Allow microphone access in System Settings, or choose Mouse." : "Waiting for audio input…"))
                    Button("Retry input") { stop(); listen() }
                }
            }
            Hairline()
            Text("\(level.label) · frets 0–\(level.lastFret) · \(Int(level.seconds)) seconds per note")
            Text("Find 10 notes. Get 8 correct to advance in guided practice.")
                .foregroundStyle(Tokens.inkMuted.color)
            PrimaryButton(title: "Start round") {
                saved = false; message = nil
                round = BoardRound(tuning: tuning, stage: stage, input: input, exercise: exercise)
                next()
            }.disabled(input == .instrument && (!listening || !session.tuner.isRunning))
        }
        .onChange(of: input) { _, value in if value == .mouse { stop() } }
        .onChange(of: tuning) { _, _ in if listening { setRange() } }
    }

    // The handoff renderer uses the same view and model with an isolated, unsaved round.
    private func stageHandoff(_ phase: String) {
        manualStage = 3
        guard phase != "prepare" else { return }
        var sample = BoardRound(tuning: tuning, stage: 3, input: .mouse)
        for index in 0..<(phase == "review" ? 10 : 3) {
            sample.next(at: 0)
            sample.answer(correct: index % 4 != 0, at: index == 4 ? 8 : 2)
        }
        if !sample.complete { sample.next(at: now - 2); secondsLeft = 6 }
        saved = sample.complete
        history = sample.complete ? [sample.result] : []
        round = sample
    }

    private func note(_ midi: Int) -> String {
        NoteMapper.name(noteIndex: midi % 12, naming: session.tuner.naming) + String(Int(floor(Double(midi) / 12)) - 1)
    }
    private func next() {
        gate = BoardPitchGate()
        round?.next(at: now)
        secondsLeft = Int(round?.level.seconds ?? 0)
    }
    private func finish(_ correct: Bool, at time: Double) {
        guard round?.target != nil else { return }
        round?.answer(correct: correct, at: time)
        if let round, round.complete { stop(); save(round.result) }
    }
    private func save(_ result: BoardResult) {
        do {
            try result.save(in: session.dataFolder)
            history.insert(result, at: 0); saved = true; message = nil
        } catch { message = error.localizedDescription }
    }
    private func feedbackSymbol(_ outcome: BoardAttempt.Outcome) -> FretboardCue.Symbol {
        switch outcome {
        case .correct: .hit
        case .wrong: .position
        case .timeout: .timeout
        }
    }
    private func feedback(_ last: BoardAttempt) -> String {
        switch last.outcome {
        case .correct: "Correct · +\(last.points) pts"
        case .wrong: "Try this position"
        case .timeout: "Time is up"
        }
    }
    private func setRange() {
        session.tuner.trainerLowestFrequency = tuning.frequencies(a4: session.tuner.a4).min()
    }
    private func listen() {
        listening = true; setRange()
        session.tuner.readingTap = { f, time in
            guard let target = round?.target,
                  let midi = gate.ingest(f, a4: session.tuner.a4, at: time) else { return }
            finish(midi == target.midi, at: time)
        }
        session.acquireInput("fretboard")
    }
    private func stop() {
        guard listening else { return }
        listening = false
        session.tuner.readingTap = nil
        session.tuner.trainerLowestFrequency = nil
        session.releaseInput("fretboard")
    }
}


// Used by sh-preview to capture the three real screens in both appearances.
public struct FretboardHandoffScreen: View {
    private let phase: String
    public init(phase: String) { self.phase = phase }
    public var body: some View { FretboardTrainer(handoffPhase: phase) }
}
