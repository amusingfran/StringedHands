import Charts
import StringHubDesign
import StringHubKit
import SwiftUI

/// Library › Statistics. Everything comes from the journal's practice lines (flat files are the
/// source of truth), so the page is rebuilt whenever the journal changes and costs nothing at rest.
struct StatisticsView: View {
    @Environment(SessionStore.self) private var s
    @State private var entries: [DatedEntry] = []
    @State private var range: StatsRange = .month
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if loaded && entries.isEmpty {
                    EmptyStats()
                } else {
                    let m = StatsModel(entries: entries, today: s.today, range: range)
                    KPIRow(m: m)
                    StatsCard(title: "Activity", subtitle: "Minutes per day, last 12 months", icon: "calendar", tint: StatsPalette.blue) {
                        Heatmap(cells: m.heatmap)
                    }
                    let daily = StatsCard(title: "Minutes per day", subtitle: range.caption, icon: "chart.bar", tint: StatsPalette.aqua) {
                        DailyBars(days: m.daily)
                    }
                    let parts = StatsCard(title: "Time of day", subtitle: "When you practise", icon: "sun.max", tint: StatsPalette.orange) {
                        DayParts(parts: m.dayParts)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 16) {
                            daily.frame(minWidth: 480, maxWidth: .infinity)
                            parts.frame(width: 300)
                        }
                        VStack(spacing: 16) { daily; parts }
                    }
                    StatsCard(title: "What you practised", subtitle: range.caption, icon: "list.bullet", tint: StatsPalette.violet) {
                        ResourceTable(rows: m.resources)
                    }
                    if !m.tempos.isEmpty {
                        StatsCard(title: "Tempo progress", subtitle: "Highest bpm logged per day", icon: "metronome", tint: StatsPalette.green) {
                            TempoGrid(tempos: m.tempos)
                        }
                    }
                }
                StatsCard(title: "Fretboard trainer", subtitle: "Rounds and accuracy", icon: "grid", tint: StatsPalette.magenta) {
                    FretboardStatistics(folder: s.dataFolder)
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
            .frame(maxWidth: 1180, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Tokens.surfaceCanvas.color)
        .environment(\.locale, Locale(identifier: "en_US"))
        .task(id: s.journalVersion) {
            entries = (try? s.journal.entries()) ?? []
            loaded = true
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Statistics").font(.hub(28, .semibold))
                Text("From your practice journal").font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
            }
            Spacer()
            HubSegmented(selection: $range, options: StatsRange.allCases.map { ($0, $0.title) }, height: 30)
                .frame(maxWidth: 340)
        }
    }
}

// MARK: - Model

enum StatsRange: CaseIterable, Hashable {
    case week, month, quarter, year, all
    var title: String {
        switch self { case .week: "7 days"; case .month: "30 days"; case .quarter: "90 days"; case .year: "Year"; case .all: "All" }
    }
    var caption: String {
        switch self { case .week: "Last 7 days"; case .month: "Last 30 days"; case .quarter: "Last 90 days"; case .year: "Last 12 months"; case .all: "All time" }
    }
    var days: Int? {
        switch self { case .week: 7; case .month: 30; case .quarter: 90; case .year: 365; case .all: nil }
    }
}

struct StatsModel {
    struct Day: Identifiable { let date: Date; let minutes: Int; var id: Date { date } }
    struct Cell: Identifiable { let date: Date; let minutes: Int; let week: Int; let weekday: Int; let future: Bool; var id: Date { date } }
    struct Part: Identifiable { let name: String; let minutes: Int; var id: String { name } }
    struct Resource: Identifiable { let name: String; let minutes: Int; let sessions: Int; let last: Date; let bestBPM: Int?; var id: String { name } }
    struct Tempo: Identifiable { let name: String; let points: [(Date, Int)]; var id: String { name }
        var first: Int { points.first?.1 ?? 0 }
        var last: Int { points.last?.1 ?? 0 }
    }

    let total: Int, previousTotal: Int?, daysPracticed: Int, rangeDays: Int
    let streak: Int, bestStreak: Int, sessions: Int
    let daily: [Day], heatmap: [Cell], dayParts: [Part], resources: [Resource], tempos: [Tempo]

    static let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.firstWeekday = 2; return c }()
    static let parse: DateFormatter = {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"; return f
    }()

    init(entries: [DatedEntry], today: String, range: StatsRange) {
        let cal = Self.cal
        let todayDate = Self.parse.date(from: today) ?? cal.startOfDay(for: Date())
        let dated = entries.compactMap { e in Self.parse.date(from: e.date).map { (cal.startOfDay(for: $0), e) } }
        var perDay: [Date: Int] = [:]
        for (d, e) in dated { perDay[d, default: 0] += Int(e.minutes) }

        let earliest = dated.map(\.0).min() ?? todayDate
        let span = range.days ?? max(1, (cal.dateComponents([.day], from: earliest, to: todayDate).day ?? 0) + 1)
        let start = cal.date(byAdding: .day, value: -(span - 1), to: todayDate)!
        let inRange = dated.filter { $0.0 >= start && $0.0 <= todayDate }

        rangeDays = span
        total = inRange.reduce(0) { $0 + Int($1.1.minutes) }
        if range.days != nil {
            let prevStart = cal.date(byAdding: .day, value: -span, to: start)!
            previousTotal = dated.filter { $0.0 >= prevStart && $0.0 < start }.reduce(0) { $0 + Int($1.1.minutes) }
        } else { previousTotal = nil }
        daysPracticed = Set(inRange.map(\.0)).count
        sessions = inRange.count

        // Streaks over the whole journal: the current one may end yesterday when today is still empty.
        var cur = 0
        var d = (perDay[todayDate] ?? 0) > 0 ? todayDate : cal.date(byAdding: .day, value: -1, to: todayDate)!
        while (perDay[d] ?? 0) > 0 { cur += 1; d = cal.date(byAdding: .day, value: -1, to: d)! }
        streak = cur
        var best = 0, run = 0, prev: Date?
        for day in perDay.filter({ $0.value > 0 }).keys.sorted() {
            if let p = prev, cal.date(byAdding: .day, value: 1, to: p) == day { run += 1 } else { run = 1 }
            best = max(best, run); prev = day
        }
        bestStreak = best

        // One bar per day; long ranges become weekly bars so they stay readable.
        if span <= 90 {
            daily = (0..<span).map { i in
                let day = cal.date(byAdding: .day, value: i, to: start)!
                return Day(date: day, minutes: perDay[day] ?? 0)
            }
        } else {
            var weeks: [Date: Int] = [:]
            for (day, m) in perDay where day >= start && day <= todayDate {
                let w = cal.dateInterval(of: .weekOfYear, for: day)!.start
                weeks[w, default: 0] += m
            }
            daily = weeks.keys.sorted().map { Day(date: $0, minutes: weeks[$0]!) }
        }

        // Heatmap: 53 full weeks ending with the current one, Monday on top.
        let thisWeek = cal.dateInterval(of: .weekOfYear, for: todayDate)!.start
        let first = cal.date(byAdding: .weekOfYear, value: -(Heatmap.weeks - 1), to: thisWeek)!
        heatmap = (0..<(Heatmap.weeks * 7)).map { i in
            let day = cal.date(byAdding: .day, value: i, to: first)!
            return Cell(date: day, minutes: perDay[day] ?? 0, week: i / 7, weekday: i % 7, future: day > todayDate)
        }

        var parts = ["Morning": 0, "Afternoon": 0, "Evening": 0, "Night": 0]
        for (_, e) in inRange {
            let h = Int(e.time.prefix(2)) ?? 12
            let name = (5..<12).contains(h) ? "Morning" : (12..<18).contains(h) ? "Afternoon" : (18..<23).contains(h) ? "Evening" : "Night"
            parts[name, default: 0] += Int(e.minutes)
        }
        dayParts = ["Morning", "Afternoon", "Evening", "Night"].map { Part(name: $0, minutes: parts[$0] ?? 0) }

        var byRes: [String: (m: Int, n: Int, last: Date, bpm: Int?)] = [:]
        for (day, e) in inRange {
            var r = byRes[e.resource] ?? (0, 0, day, nil)
            r.m += Int(e.minutes); r.n += 1; r.last = max(r.last, day)
            if let b = e.bpm { r.bpm = max(r.bpm ?? 0, Int(b)) }
            byRes[e.resource] = r
        }
        resources = byRes.map { Resource(name: $0.key, minutes: $0.value.m, sessions: $0.value.n, last: $0.value.last, bestBPM: $0.value.bpm) }
            .sorted { $0.minutes > $1.minutes }

        // Tempo: resources with bpm logged on at least two days, the most worked first.
        var bpmDays: [String: [Date: Int]] = [:]
        for (day, e) in dated { if let b = e.bpm { bpmDays[e.resource, default: [:]][day] = max(bpmDays[e.resource]?[day] ?? 0, Int(b)) } }
        tempos = bpmDays.filter { $0.value.count >= 2 }
            .map { kv in Tempo(name: kv.key, points: kv.value.keys.sorted().map { ($0, kv.value[$0]!) }) }
            .sorted { $0.points.count > $1.points.count }
            .prefix(4).map { $0 }
    }
}

// MARK: - Palette (local until the v3 tokens land; values from a CVD-validated categorical set)

enum StatsPalette {
    static func dyn(_ light: UInt32, _ dark: UInt32, alpha: Double = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { app in
            let hex = app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                           blue: Double(hex & 0xFF) / 255, alpha: alpha)
        })
    }
    static let blue = dyn(0x257DE0, 0x338CED)
    static let orange = dyn(0xF47230, 0xE76624)
    static let aqua = dyn(0x00A383, 0x00A888)
    static let violet = dyn(0x6A4CE2, 0x9887EF)
    static let green = dyn(0x008A17, 0x0AAC23)
    static let magenta = dyn(0xD9407F, 0xE24D8B)
    /// Sequential blue for the heatmap, empty → most.
    static let ramp: [Color] = [
        dyn(0xE6EAF0, 0x1E232C),
        dyn(0xC4DCF7, 0x173A61),
        dyn(0x86B8EE, 0x1F5C9E),
        dyn(0x4A92E3, 0x2E7FD6),
        dyn(0x1C64B8, 0x6AB0F5),
    ]
}

// MARK: - Pieces

private func hm(_ minutes: Int) -> String {
    minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
}

struct StatsCard<Content: View>: View {
    let title: String
    let subtitle: String
    let icon: String
    let tint: Color
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                HubIcon(icon, size: 15)
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.hub(TypeScale.body, .semibold))
                    Text(subtitle).font(.hub(12)).foregroundStyle(Tokens.inkMuted.color)
                }
                Spacer()
            }
            content
        }
        .padding(16)
        .background(Tokens.surfaceFloating.color, in: RoundedRectangle(cornerRadius: Radius.lg))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg).strokeBorder(Tokens.borderHairline.color))
    }
}

private struct KPIRow: View {
    let m: StatsModel
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: 12)], spacing: 12) {
            KPI(icon: "clock", tint: StatsPalette.blue, label: "Practice time", value: hm(m.total), detail: delta)
            KPI(icon: "calendar", tint: StatsPalette.green, label: "Days practised", value: "\(m.daysPracticed)",
                detail: "of \(m.rangeDays) days")
            KPI(icon: "flame", tint: StatsPalette.orange, label: "Current streak", value: "\(m.streak) \(m.streak == 1 ? "day" : "days")",
                detail: "Best: \(m.bestStreak)")
            KPI(icon: "gauge", tint: StatsPalette.violet, label: "Per practice day",
                value: m.daysPracticed > 0 ? hm(m.total / m.daysPracticed) : "—", detail: "On days you played")
            KPI(icon: "list.bullet", tint: StatsPalette.aqua, label: "Sessions", value: "\(m.sessions)",
                detail: m.sessions > 0 ? "\(hm(m.total / m.sessions)) on average" : "None yet")
        }
    }
    private var delta: String {
        guard let p = m.previousTotal else { return "All time" }
        if p == 0 { return m.total > 0 ? "Nothing in the period before" : "No practice yet" }
        let pct = Int((Double(m.total - p) / Double(p) * 100).rounded())
        return pct >= 0 ? "▲ \(pct) % vs. period before" : "▼ \(-pct) % vs. period before"
    }
}

private struct KPI: View {
    let icon: String, tint: Color, label: String, value: String, detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HubIcon(icon, size: 14).foregroundStyle(tint)
                    .frame(width: 26, height: 26)
                    .background(tint.opacity(0.14), in: Circle())
                Text(label).font(.hub(12, .medium)).foregroundStyle(Tokens.inkMuted.color)
            }
            Text(value).font(.hub(24, .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(detail).font(.hub(12)).foregroundStyle(Tokens.inkMuted.color).lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.surfaceFloating.color, in: RoundedRectangle(cornerRadius: Radius.lg))
        .overlay(alignment: .top) {
            UnevenRoundedRectangle(topLeadingRadius: Radius.lg, topTrailingRadius: Radius.lg).fill(tint).frame(height: 3)
        }
        .overlay(RoundedRectangle(cornerRadius: Radius.lg).strokeBorder(Tokens.borderHairline.color))
        .accessibilityElement(children: .combine)
    }
}

struct Heatmap: View {
    static let weeks = 53
    let cells: [StatsModel.Cell]
    @State private var width: CGFloat = 0
    @State private var hover: StatsModel.Cell?
    private static let fmt: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "EEE d MMM"; return f }()
    private static let month: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "MMM"; return f }()

    var body: some View {
        let maxM = max(1, cells.map(\.minutes).max() ?? 1)
        VStack(alignment: .leading, spacing: 8) {
            let gap: CGFloat = 3
            let side = max(6, min(20, (width - 34 - gap * CGFloat(Self.weeks - 1)) / CGFloat(Self.weeks)))
            Group {
                HStack(alignment: .top, spacing: 6) {
                    VStack(alignment: .trailing, spacing: gap) {
                        Color.clear.frame(height: 14)
                        ForEach(0..<7, id: \.self) { d in
                            Text(["Mon", "", "Wed", "", "Fri", "", "Sun"][d]).font(.hub(10)).foregroundStyle(Tokens.inkMuted.color)
                                .frame(width: 28, height: side, alignment: .trailing)
                        }
                    }
                    VStack(alignment: .leading, spacing: gap) {
                        HStack(spacing: gap) {
                            ForEach(0..<Self.weeks, id: \.self) { w in
                                let c = cells[w * 7]
                                let showMonth = w == 0 || StatsModel.cal.component(.month, from: c.date) != StatsModel.cal.component(.month, from: cells[(w - 1) * 7].date)
                                Text(showMonth ? Self.month.string(from: c.date) : "").font(.hub(10)).foregroundStyle(Tokens.inkMuted.color)
                                    .fixedSize().frame(width: side, height: 14, alignment: .leading)
                            }
                        }
                        HStack(spacing: gap) {
                            ForEach(0..<Self.weeks, id: \.self) { w in
                                VStack(spacing: gap) {
                                    ForEach(0..<7, id: \.self) { d in
                                        let c = cells[w * 7 + d]
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(c.future ? Color.clear : StatsPalette.ramp[level(c.minutes, maxM)])
                                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(hover?.id == c.id ? Tokens.inkPrimary.color : .clear, lineWidth: 1.5))
                                            .frame(width: side, height: side)
                                            .onHover { hover = $0 ? c : (hover?.id == c.id ? nil : hover) }
                                            .accessibilityLabel("\(Self.fmt.string(from: c.date)): \(c.minutes) minutes")
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            HStack(spacing: 6) {
                Text(hover.map { "\(Self.fmt.string(from: $0.date)) · \(hm($0.minutes))" } ?? "Hover a day for its minutes")
                    .font(.hub(12)).foregroundStyle(Tokens.inkMuted.color).monospacedDigit()
                Spacer()
                Text("Less").font(.hub(11)).foregroundStyle(Tokens.inkMuted.color)
                ForEach(0..<5, id: \.self) { i in RoundedRectangle(cornerRadius: 3).fill(StatsPalette.ramp[i]).frame(width: 12, height: 12) }
                Text("More").font(.hub(11)).foregroundStyle(Tokens.inkMuted.color)
            }
        }
    }

    private func level(_ m: Int, _ maxM: Int) -> Int {
        guard m > 0 else { return 0 }
        return min(4, 1 + Int(Double(m) / Double(maxM) * 3.999))
    }
}

private struct DailyBars: View {
    let days: [StatsModel.Day]
    @State private var selected: Date?
    private static let fmt: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "EEE d MMM"; return f }()

    var body: some View {
        let unit: Calendar.Component = days.count > 1 && StatsModel.cal.dateComponents([.day], from: days[0].date, to: days[1].date).day == 7 ? .weekOfYear : .day
        Chart {
            ForEach(days) { d in
                BarMark(x: .value("Date", d.date, unit: unit), y: .value("Minutes", d.minutes))
                    .foregroundStyle(StatsPalette.aqua.opacity(selected == nil || matches(d.date, unit) ? 1 : 0.45))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3))
            }
            if let sel = selected, let d = days.first(where: { matches($0.date, unit, sel) }) {
                RuleMark(x: .value("Date", d.date, unit: unit)).foregroundStyle(.clear)
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(unit == .weekOfYear ? "Week of \(Self.fmt.string(from: d.date))" : Self.fmt.string(from: d.date))
                                .font(.hub(11)).foregroundStyle(Tokens.inkMuted.color)
                            Text(hm(d.minutes)).font(.hub(13, .semibold)).monospacedDigit()
                        }
                        .padding(8)
                        .background(Tokens.surfaceFloating.color, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Tokens.borderFloating.color))
                    }
            }
        }
        .chartXSelection(value: $selected)
        .chartYAxis { AxisMarks(position: .leading) { _ in AxisGridLine().foregroundStyle(Tokens.borderHairline.color); AxisValueLabel() } }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated).locale(Locale(identifier: "en_US"))) } }
        .frame(height: 190)
    }

    private func matches(_ date: Date, _ unit: Calendar.Component, _ other: Date? = nil) -> Bool {
        guard let s = other ?? selected else { return false }
        return StatsModel.cal.isDate(date, equalTo: s, toGranularity: unit)
    }
}

private struct DayParts: View {
    let parts: [StatsModel.Part]
    var body: some View {
        let total = max(1, parts.reduce(0) { $0 + $1.minutes })
        VStack(spacing: 12) {
            ForEach(parts) { p in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(p.name).font(.hub(13, .medium))
                        Spacer()
                        Text(hm(p.minutes)).font(.hub(12)).monospacedDigit().foregroundStyle(Tokens.inkMuted.color)
                    }
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Tokens.surfaceSubtle.color)
                            Capsule().fill(StatsPalette.orange).frame(width: max(p.minutes > 0 ? 6 : 0, g.size.width * Double(p.minutes) / Double(total)))
                        }
                    }
                    .frame(height: 8)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.top, 4)
    }
}

private struct ResourceTable: View {
    let rows: [StatsModel.Resource]
    @State private var showAll = false
    private static let fmt: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "d MMM"; return f }()

    var body: some View {
        let top = rows.first?.minutes ?? 1
        let shown = showAll ? rows : Array(rows.prefix(8))
        VStack(spacing: 0) {
            HStack {
                Text("Resource").frame(maxWidth: .infinity, alignment: .leading)
                Text("Time").frame(width: 200, alignment: .leading)
                Text("Sessions").frame(width: 70, alignment: .trailing)
                Text("Best bpm").frame(width: 80, alignment: .trailing)
                Text("Last").frame(width: 70, alignment: .trailing)
            }
            .font(.hub(11, .medium)).foregroundStyle(Tokens.inkMuted.color)
            .padding(.bottom, 6)
            if rows.isEmpty {
                Text("Nothing logged in this period.").font(.hub(13)).foregroundStyle(Tokens.inkMuted.color)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
            }
            ForEach(shown) { r in
                Divider().overlay(Tokens.borderHairline.color)
                HStack {
                    Text(r.name).font(.hub(13, .medium)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 8) {
                        GeometryReader { g in
                            Capsule().fill(StatsPalette.violet.opacity(0.85))
                                .frame(width: max(4, g.size.width * Double(r.minutes) / Double(max(1, top))))
                        }
                        .frame(width: 120, height: 8)
                        Text(hm(r.minutes)).font(.hub(12)).monospacedDigit()
                    }
                    .frame(width: 200, alignment: .leading)
                    Text("\(r.sessions)").font(.hub(12)).monospacedDigit().frame(width: 70, alignment: .trailing)
                    Text(r.bestBPM.map(String.init) ?? "—").font(.hub(12)).monospacedDigit().frame(width: 80, alignment: .trailing)
                    Text(Self.fmt.string(from: r.last)).font(.hub(12)).foregroundStyle(Tokens.inkMuted.color).frame(width: 70, alignment: .trailing)
                }
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)
            }
            if rows.count > 8 {
                Button(showAll ? "Show fewer" : "Show all \(rows.count)") { showAll.toggle() }
                    .buttonStyle(.plain).font(.hub(12, .medium)).foregroundStyle(Tokens.accentSignal.color)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
            }
        }
    }
}

private struct TempoGrid: View {
    let tempos: [StatsModel.Tempo]
    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 16) {
            ForEach(tempos) { t in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(t.name).font(.hub(13, .medium)).lineLimit(1)
                        Spacer()
                        Text("\(t.first) → \(t.last) bpm").font(.hub(12, .semibold)).monospacedDigit()
                            .foregroundStyle(t.last >= t.first ? Tokens.statusOK.color : Tokens.inkMuted.color)
                    }
                    Chart {
                        ForEach(Array(t.points.enumerated()), id: \.offset) { _, p in
                            LineMark(x: .value("Date", p.0), y: .value("bpm", p.1))
                                .foregroundStyle(StatsPalette.green).lineStyle(StrokeStyle(lineWidth: 2))
                            PointMark(x: .value("Date", p.0), y: .value("bpm", p.1))
                                .foregroundStyle(StatsPalette.green).symbolSize(30)
                        }
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated).locale(Locale(identifier: "en_US"))) } }
                    .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in AxisGridLine().foregroundStyle(Tokens.borderHairline.color); AxisValueLabel() } }
                    .frame(height: 110)
                }
                .padding(12)
                .background(Tokens.surfaceCanvas.color, in: RoundedRectangle(cornerRadius: Radius.md))
            }
        }
    }
}

private struct EmptyStats: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("No practice logged yet").font(.hub(TypeScale.heading, .semibold))
            Text("Each block you finish adds a line to the journal, and this page fills in from there: time, streaks, what you played and how your tempo grows.")
                .font(.hub(13)).foregroundStyle(Tokens.inkMuted.color).frame(maxWidth: 560, alignment: .leading)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.surfaceFloating.color, in: RoundedRectangle(cornerRadius: Radius.lg))
    }
}
