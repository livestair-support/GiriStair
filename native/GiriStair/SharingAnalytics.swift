import Foundation

/// Sharing and statistics use the same date. An online record belongs to its
/// last known deadline rather than the time it was entered into the app.
func giriAnalyticsDate(_ event: GiriEvent) -> Date? {
    if event.eventFormat == .live { return event.eventDate ?? event.startsAt }
    return event.participationEndDate ?? event.eventDate ?? event.startsAt
}

struct GiriMonthCount: Identifiable, Equatable {
    let date: Date
    let format: EventFormat
    let count: Int
    var id: String { "\(date.timeIntervalSince1970):\(format.rawValue)" }
}

struct GiriMonthlySeries: Equatable {
    let months: [Date]
    let values: [GiriMonthCount]
    /// The maximum stacked monthly total, used for an integer count axis.
    let maximum: Int
    let start: Date
    /// Exclusive end: the first day of the year after the final displayed year.
    let end: Date
}

/// Callers supply their already-filtered records. Include empty months so a
/// single record keeps the same twelve-month scale as a populated year.
func giriMonthlySeries(
    events: [GiriEvent],
    year: Int? = nil,
    calendar: Calendar = .current,
    now: Date = Date()
) -> GiriMonthlySeries {
    let dated = events.compactMap { event -> (GiriEvent, Date)? in
        guard let date = giriAnalyticsDate(event) else { return nil }
        return (event, date)
    }
    let availableYears = dated.map { calendar.component(.year, from: $0.1) }
    let currentYear = calendar.component(.year, from: now)
    let selectedYear = year.flatMap { $0 > 0 ? $0 : nil }
    let firstYear = selectedYear ?? availableYears.min() ?? currentYear
    let lastYear = selectedYear ?? availableYears.max() ?? currentYear
    let start = calendar.date(from: DateComponents(year: firstYear, month: 1, day: 1))
        ?? calendar.dateInterval(of: .year, for: now)?.start
        ?? now
    let end = calendar.date(byAdding: .year, value: lastYear - firstYear + 1, to: start)
        ?? calendar.date(byAdding: .year, value: 1, to: start)
        ?? start

    var months: [Date] = []
    var cursor = start
    while cursor < end {
        months.append(cursor)
        guard let next = calendar.date(byAdding: .month, value: 1, to: cursor), next > cursor else { break }
        cursor = next
    }

    var counts: [Date: [EventFormat: Int]] = [:]
    for (event, date) in dated where date >= start && date < end {
        guard let month = calendar.dateInterval(of: .month, for: date)?.start else { continue }
        counts[month, default: [:]][event.eventFormat, default: 0] += 1
    }
    let values = months.flatMap { month in
        EventFormat.allCases.map { format in
            GiriMonthCount(date: month, format: format, count: counts[month]?[format] ?? 0)
        }
    }
    let maximum = months.map { month in counts[month]?.values.reduce(0, +) ?? 0 }.max() ?? 0
    return GiriMonthlySeries(months: months, values: values, maximum: maximum, start: start, end: end)
}

/// 会としての参加回数に数える記録（会ごとに1件）。会の中の大会（parentEventId）は、元の会と合わせて1件にする。
/// events は数える記録（参加済み・条件で絞ったもの）を渡す。同じ会の記録が複数ある時は、元の会があれば元の会、
/// なければ最初の記録を残す（会の種類で「大会」に絞った時など、元の会が入っていなくても会として1件に数える）。
/// 大会の成績（大会参加・優勝など）は大会ごとに数えるので、この関数を通さない。
func giriMeetingRecords(_ events: [GiriEvent]) -> [GiriEvent] {
    var positions: [String: Int] = [:]
    var meetings: [GiriEvent] = []
    for event in events {
        let root = event.parentEventId ?? event.id
        if let position = positions[root] {
            if event.id == root { meetings[position] = event }
        } else {
            positions[root] = meetings.count
            meetings.append(event)
        }
    }
    return meetings
}

// MARK: - 0.39 作題・提供・回答の集計（docs/architecture/06_analytics.md §4・§5-5・§5-6）

/// 集計の期間（年・月。0 はすべて）。日付の分からない記録は、全期間の時だけ数える。
struct GiriAnalyticsPeriod: Equatable {
    var year = 0
    var month = 0
    var isAll: Bool { year == 0 && month == 0 }
    func contains(_ date: Date?) -> Bool {
        if isAll { return true }
        guard let date else { return false }
        let calendar = Calendar.current
        if year != 0 && calendar.component(.year, from: date) != year { return false }
        if month != 0 && calendar.component(.month, from: date) != month { return false }
        return true
    }
}

/// 件数と、元になったお題/回答の ID（数値を押すとその一覧を開く）。使用・提供・回答は 1 つのお題で何件も数える。
struct GiriNoteCount: Equatable {
    var count = 0
    var noteIDs: [String] = []
    mutating func add(_ id: String, times: Int = 1) {
        guard times > 0 else { return }
        count += times
        if !noteIDs.contains(id) { noteIDs.append(id) }
    }
}

/// 名前ごとの件数（種類・タグ・提供先・出題した相手）。
struct GiriNamedNoteCount: Equatable, Identifiable {
    var name: String
    var value = GiriNoteCount()
    var id: String { name }
}

private func giriRanked(_ items: [String: GiriNoteCount]) -> [GiriNamedNoteCount] {
    items.map { GiriNamedNoteCount(name: $0.key, value: $0.value) }
        .sorted { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.name < $1.name }
}

/// 作題・提供の集計。作ったお題は作成日、使用は使った日、提供は提供日で期間に入れる。
struct GiriPromptActivity: Equatable {
    /// 期間内に作った自分のお題と、その今の状態。
    var created = GiriNoteCount()
    var completed = GiriNoteCount()
    var unsetState = GiriNoteCount()
    var starred = GiriNoteCount()
    var unused = GiriNoteCount()
    var planned = GiriNoteCount()
    /// 期間内に使ったお題（全期間の時は以前の「使用済み」の印だけのお題も）と、延べ使用回数。
    var usedPrompts = GiriNoteCount()
    var uses = GiriNoteCount()
    /// 回数の分からない以前の「使用済み」の印だけのお題（全期間の時だけ）。
    var legacyUsedOnly = GiriNoteCount()
    /// 日付の分からない使用（期間を選んだ時は数えない）。
    var undatedUses = 0
    var providedPrompts = GiriNoteCount()
    var provisions = GiriNoteCount()
    var adopted = GiriNoteCount()
    /// 採用か不採用が分かっている提供（採用率の分母。未確認は入れない）。
    var adoptionKnown = 0
    /// 提供先で使われたお題。
    var usedByRecipients = GiriNoteCount()
    /// 自分のお題に付けた想定回答。
    var expectedAnswers = GiriNoteCount()
    var styles: [GiriNamedNoteCount] = []
    var tags: [GiriNamedNoteCount] = []
    var recipients: [GiriNamedNoteCount] = []
    /// 実際に出題した相手（使用の actualPlayers）。
    var players: [GiriNamedNoteCount] = []
    /// 作ってから初めて使うまでの平均日数（使った日が分かるお題だけ）。
    var averageDaysToFirstUse: Double? = nil
    var adoptionRate: Double? { adoptionKnown > 0 ? Double(adopted.count) / Double(adoptionKnown) : nil }
}

func giriPromptActivity(_ notes: [ThoughtNote], events: [GiriEvent], period: GiriAnalyticsPeriod) -> GiriPromptActivity {
    var value = GiriPromptActivity()
    var styles: [String: GiriNoteCount] = [:], tags: [String: GiriNoteCount] = [:]
    var recipients: [String: GiriNoteCount] = [:], players: [String: GiriNoteCount] = [:]
    var firstUseDays: [Double] = []
    for note in notes where note.isOwnPrompt {
        if period.contains(note.createdAt) {
            value.created.add(note.id)
            switch note.promptDraftState {
            case .complete?: value.completed.add(note.id)
            case nil: value.unsetState.add(note.id)
            default: break
            }
            if note.isStarred { value.starred.add(note.id) }
            if !note.isPromptUsed { value.unused.add(note.id) }
            if note.isPromptPlanned { value.planned.add(note.id) }
            styles[note.effectivePromptStyle.title, default: GiriNoteCount()].add(note.id)
            for tag in note.promptTags { tags[tag, default: GiriNoteCount()].add(note.id) }
            let expected = note.ownAnswerRecords.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
            value.expectedAnswers.add(note.id, times: expected)
            let dates = note.usedPromptUses.compactMap { giriPromptUseDate($0, events: events) }
            if let first = dates.min(), first >= note.createdAt { firstUseDays.append(first.timeIntervalSince(note.createdAt) / 86400) }
        }
        var usedInPeriod = 0
        for use in note.usedPromptUses {
            let date = giriPromptUseDate(use, events: events)
            if date == nil { value.undatedUses += 1 }
            guard period.contains(date) else { continue }
            usedInPeriod += 1
            for name in use.actualPlayers.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !name.isEmpty {
                players[name, default: GiriNoteCount()].add(note.id)
            }
        }
        value.uses.add(note.id, times: usedInPeriod)
        if usedInPeriod > 0 { value.usedPrompts.add(note.id) }
        if period.isAll && note.hasLegacyUseOnly {
            value.legacyUsedOnly.add(note.id)
            value.usedPrompts.add(note.id)
        }
        let provided = note.provisions.filter { period.contains($0.providedAt) }
        if !provided.isEmpty { value.providedPrompts.add(note.id) }
        value.provisions.add(note.id, times: provided.count)
        value.adopted.add(note.id, times: provided.filter { $0.adoptionState == .adopted }.count)
        value.adoptionKnown += provided.filter { $0.adoptionState != .unknown }.count
        if provided.contains(where: { $0.usageState == .used }) { value.usedByRecipients.add(note.id) }
        for provision in provided {
            let name = [provision.recipientName, provision.organizer].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? "提供先未設定"
            recipients[name, default: GiriNoteCount()].add(note.id)
        }
    }
    if !period.isAll { value.undatedUses = 0 }
    value.styles = giriRanked(styles)
    value.tags = giriRanked(tags)
    value.recipients = giriRanked(recipients)
    value.players = giriRanked(players)
    value.averageDaysToFirstUse = firstUseDays.isEmpty ? nil : firstUseDays.reduce(0, +) / Double(firstUseDays.count)
    return value
}

/// 回答の集計（会・サイトのお題への回答。自分の案・提出・チーム・他人の回答を分ける）。
/// 期間は、その回の締切（なければ会の日付、なければ作成日）で入れる。形式を選んだ時は、その形式の会の回答だけ。
struct GiriAnswerActivity: Equatable {
    /// 自分の回答（案を含む）があるお題。
    var thoughtPrompts = GiriNoteCount()
    var drafts = GiriNoteCount()
    var submitted = GiriNoteCount()
    /// 「×」の印を付けた案。
    var crossed = GiriNoteCount()
    /// 結果（順位・得点など）を入れた提出回答。
    var withResult = GiriNoteCount()
    /// チーム戦で出した回答と、その中で原案が自分の回答。
    var teamAnswers = GiriNoteCount()
    var selfDrafted = GiriNoteCount()
    /// 記録した他人の回答（ツボ・チームの人の回答）。
    var others = GiriNoteCount()
    var averageDrafts: Double? { thoughtPrompts.count > 0 ? Double(drafts.count) / Double(thoughtPrompts.count) : nil }
}

/// 回答の日付：その回の締切 → 会の集計の日付 → お題を作った日。
func giriAnswerAnalyticsDate(_ note: ThoughtNote, events: [GiriEvent]) -> Date {
    guard let event = note.eventId.flatMap({ id in events.first { $0.id == id } }) else { return note.createdAt }
    if let roundID = note.roundId, let round = event.effectiveRounds.first(where: { $0.id == roundID }),
       let deadline = round.votingEnd ?? round.submissionEnd ?? round.submissionStart {
        return deadline
    }
    return giriAnalyticsDate(event) ?? note.createdAt
}

func giriAnswerActivity(_ notes: [ThoughtNote], events: [GiriEvent], period: GiriAnalyticsPeriod, format: EventFormat? = nil) -> GiriAnswerActivity {
    var value = GiriAnswerActivity()
    for note in notes where note.kind == .answers {
        let event = note.eventId.flatMap { id in events.first { $0.id == id } }
        if let format, note.effectiveFormat(event: event) != format { continue }
        guard period.contains(giriAnswerAnalyticsDate(note, events: events)) else { continue }
        let own = note.ownAnswerRecords.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if !own.isEmpty { value.thoughtPrompts.add(note.id) }
        value.drafts.add(note.id, times: own.count)
        value.submitted.add(note.id, times: own.filter(\.isSubmitted).count)
        value.crossed.add(note.id, times: own.filter { $0.mark.contains("×") || $0.mark.contains("✕") }.count)
        value.withResult.add(note.id, times: own.filter { $0.isSubmitted && $0.hasResult }.count)
        value.teamAnswers.add(note.id, times: own.filter(\.isTeamAnswer).count)
        value.selfDrafted.add(note.id, times: own.filter { $0.isTeamAnswer && $0.countsForSelf }.count)
        value.others.add(note.id, times: note.otherAnswerRecords.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count)
    }
    return value
}

// MARK: - 0.40 集計の条件（主催者・サイト・個人／チーム）と前の期間との差（docs/architecture/06_analytics.md §7）

extension GiriAnalyticsPeriod {
    /// 比べる前の期間：年だけ → 前年、年と月 → 前月（1月は前年の12月）。全期間・月だけの時は比べない。
    var previous: GiriAnalyticsPeriod? {
        guard year != 0 else { return nil }
        if month == 0 { return GiriAnalyticsPeriod(year: year - 1, month: 0) }
        return month == 1 ? GiriAnalyticsPeriod(year: year - 1, month: 12) : GiriAnalyticsPeriod(year: year, month: month - 1)
    }
    /// 「前年」「前月」。
    var previousLabel: String { month == 0 ? "前年" : "前月" }
}

/// 差の表示（「+3」「−2」「±0」）。
func giriDeltaText(_ current: Int, _ previous: Int) -> String {
    let delta = current - previous
    if delta > 0 { return "+\(delta)" }
    if delta < 0 { return "−\(-delta)" }
    return "±0"
}

/// 集計の条件（主催者・サイト・個人／チーム）。空は絞らない。
struct GiriAnalyticsConditions: Equatable {
    /// 主催者の名前（共催を含む）。
    var organizer = ""
    /// 通常サイトの ID。
    var siteID = ""
    /// "individual"・"team"（大会の参加形式）。空はすべて。
    var entry = ""
    var isEmpty: Bool { organizer.isEmpty && siteID.isEmpty && entry.isEmpty }
    func matches(_ event: GiriEvent) -> Bool {
        if !organizer.isEmpty {
            let key = playerSearchKey(organizer)
            guard playerSearchKey(event.organizer) == key || event.coOrganizers.contains(where: { playerSearchKey($0) == key }) else { return false }
        }
        if !siteID.isEmpty && event.onlineSiteId != siteID { return false }
        if entry == "individual" && event.tournamentFormat != .individual { return false }
        if entry == "team" && event.tournamentFormat == .individual { return false }
        return true
    }
}

/// 主催者の候補（参加回数の多い順。共催を含む）。
func giriAnalyticsOrganizers(_ events: [GiriEvent]) -> [String] {
    var counts: [String: (name: String, count: Int)] = [:]
    for event in events {
        for name in [event.organizer] + event.coOrganizers {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = playerSearchKey(trimmed)
            guard !key.isEmpty else { continue }
            counts[key] = (counts[key]?.name ?? trimmed, (counts[key]?.count ?? 0) + 1)
        }
    }
    return counts.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }.map(\.name)
}

// MARK: - 0.40 お題・回答の月別（docs/architecture/06_analytics.md §7 グラフ）

/// 種類ごとの月別の件数（作ったお題・使用・提出など）。年を選んだ時はその年の12か月、全期間は記録のある年すべて。
struct GiriMonthlyDateSeries: Equatable {
    struct Value: Equatable, Identifiable {
        let date: Date
        let name: String
        let count: Int
        var id: String { name + ":" + String(date.timeIntervalSince1970) }
    }
    let months: [Date]
    let values: [Value]
    /// 月・種類ごとの最大（棒を並べるので積み上げない）。
    let maximum: Int
    let start: Date
    let end: Date
    var isEmpty: Bool { maximum == 0 }
}

func giriMonthlyDateSeries(_ groups: [(name: String, dates: [Date])], year: Int? = nil, calendar: Calendar = .current, now: Date = Date()) -> GiriMonthlyDateSeries {
    let allDates = groups.flatMap { $0.dates }
    let years = allDates.map { calendar.component(.year, from: $0) }
    let currentYear = calendar.component(.year, from: now)
    let selectedYear = year.flatMap { $0 > 0 ? $0 : nil }
    let firstYear = selectedYear ?? years.min() ?? currentYear
    let lastYear = selectedYear ?? years.max() ?? currentYear
    let start = calendar.date(from: DateComponents(year: firstYear, month: 1, day: 1)) ?? now
    let end = calendar.date(byAdding: .year, value: lastYear - firstYear + 1, to: start) ?? start
    var months: [Date] = []
    var cursor = start
    while cursor < end {
        months.append(cursor)
        guard let next = calendar.date(byAdding: .month, value: 1, to: cursor), next > cursor else { break }
        cursor = next
    }
    var values: [GiriMonthlyDateSeries.Value] = []
    var maximum = 0
    for group in groups {
        var counts: [Date: Int] = [:]
        for date in group.dates where date >= start && date < end {
            guard let month = calendar.dateInterval(of: .month, for: date)?.start else { continue }
            counts[month, default: 0] += 1
        }
        maximum = max(maximum, counts.values.max() ?? 0)
        values += months.map { GiriMonthlyDateSeries.Value(date: $0, name: group.name, count: counts[$0] ?? 0) }
    }
    return GiriMonthlyDateSeries(months: months, values: values, maximum: maximum, start: start, end: end)
}

/// お題・回答の月別に使う日付：作ったお題（作成日）・使用（使った日）・提出（回の締切。形式を選んだ時はその形式だけ）。
func giriPromptAnswerMonthlyGroups(_ notes: [ThoughtNote], events: [GiriEvent], format: EventFormat?) -> [(name: String, dates: [Date])] {
    let created = notes.filter(\.isOwnPrompt).map(\.createdAt)
    let uses = notes.filter(\.isOwnPrompt).flatMap { note in note.usedPromptUses.compactMap { giriPromptUseDate($0, events: events) } }
    var submitted: [Date] = []
    for note in notes where note.kind == .answers {
        let event = note.eventId.flatMap { id in events.first { $0.id == id } }
        if let format, note.effectiveFormat(event: event) != format { continue }
        let count = note.ownAnswerRecords.filter { $0.isSubmitted && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        guard count > 0 else { continue }
        let date = giriAnswerAnalyticsDate(note, events: events)
        submitted += Array(repeating: date, count: count)
    }
    return [("作ったお題", created), ("使用", uses), ("提出", submitted)]
}
