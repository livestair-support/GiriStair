import Foundation

/// Keep the old two-value kind in JSON while modelling the four distinct formats.
enum EventFormat: String, Codable, CaseIterable, Identifiable {
    case live, onlineLong, onlineShort, hybrid
    var id: String { rawValue }
    var title: String {
        switch self {
        case .live: return "生大喜利"
        case .onlineLong: return "ネット大喜利（長考）"
        case .onlineShort: return "ネット大喜利（短考）"
        case .hybrid: return "スプシ系"
        }
    }
    var label: String { title }
    var displayName: String { title }
    var shortTitle: String {
        switch self {
        case .live: return "生"
        case .onlineLong: return "長考"
        case .onlineShort: return "短考"
        case .hybrid: return "スプシ系"
        }
    }
    var isOnline: Bool { self == .onlineLong || self == .onlineShort }
    var hasOnlineRounds: Bool { self != .live }
    var hasLiveTiming: Bool { self != .onlineLong }
}

enum ParticipationState: String, Codable, CaseIterable, Identifiable {
    case upcoming, ongoing, completed, interested, canceled, unjoined
    var id: String { rawValue }
    var title: String {
        switch self {
        case .upcoming: return "参加予定"
        case .ongoing: return "参加中"
        case .completed: return "参加済"
        case .interested: return "興味あり"
        case .canceled: return "キャンセル"
        case .unjoined: return "未参加"
        }
    }
}

extension GiriEvent {
    var eventFormat: EventFormat {
        get { format ?? (kind == .live ? .live : .onlineLong) }
        set { format = newValue; kind = newValue == .live ? .live : .online }
    }
    var isActualParticipant: Bool { isParticipating && !isInterested && status != .canceled }

    /// Earliest known part of a record; periods may remain in progress between
    /// posting and voting. Unknown times never become a fictitious midnight end.
    var participationStartDate: Date? {
        var dates: [Date] = []
        if eventFormat.hasLiveTiming, let date = startsAt ?? eventDate { dates.append(date) }
        if eventFormat.hasOnlineRounds {
            for round in effectiveRounds {
                if let start = round.submissionStart ?? round.votingStart { dates.append(start) }
            }
        }
        return dates.min()
    }
    var participationEndDate: Date? {
        var dates: [Date] = []
        if eventFormat.hasLiveTiming {
            if let end = endsAt { dates.append(end) }
            else if let day = eventDate ?? startsAt,
                    let nextDay = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: day)) { dates.append(nextDay) }
        }
        if eventFormat.hasOnlineRounds {
            for round in effectiveRounds {
                if let end = round.votingEnd ?? round.submissionEnd { dates.append(end) }
            }
        }
        return dates.max()
    }
    func hasEnded(now: Date = Date()) -> Bool {
        if eventFormat.hasOnlineRounds, meetingType == .tournament, !hasFinalResult {
            let latest = effectiveRounds.max { ($0.votingEnd ?? $0.submissionEnd ?? .distantPast) < ($1.votingEnd ?? $1.submissionEnd ?? .distantPast) }
            if let latest {
                let stages = tournamentResult?.stages ?? []
                let result = stages.last { $0.roundId == latest.id } ?? stages.last { $0.roundId == nil && $0.stageId == latest.effectiveStageId }
                if result?.outcome == .advanced || tournamentResult?.outcome == .advanced { return false }
            }
        }
        if eventFormat.hasOnlineRounds {
            for round in effectiveRounds {
                // Do not mark an incompletely known future/ongoing period ended.
                if round.votingRequired && round.votingEnd == nil && (round.votingStart != nil || round.submissionStart != nil) { return false }
                if !round.votingRequired && round.submissionEnabled && round.submissionEnd == nil && round.submissionStart != nil { return false }
            }
        }
        if let end = participationEndDate { return now >= end }
        return status == .attended
    }
    func participationState(now: Date = Date()) -> ParticipationState {
        if status == .canceled { return .canceled }
        if isInterested { return .interested }
        if !isParticipating { return .unjoined }
        if hasEnded(now: now) { return .completed }
        if let start = participationStartDate, start <= now { return .ongoing }
        return .upcoming
    }
    func isCountableParticipation(now: Date = Date()) -> Bool {
        isActualParticipant && participationState(now: now) == .completed
    }
    var hasCycleResult: Bool {
        cyclePlacement != nil || !cycleResult.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || leagueMovement != .unchanged || siteQualification != .none || (!nextAffiliation.isEmpty && nextAffiliation != affiliation)
    }
    func hasRecordedResult(for round: EventRound) -> Bool {
        let stages = tournamentResult?.stages ?? []
        if stages.contains(where: { $0.roundId == round.id && $0.hasRecord }) { return true }
        // A stage-wide rank/outcome does not record each of its repeated rounds.
        // Retain the legacy fallback only when a stage has one known round.
        guard effectiveRounds.filter({ $0.effectiveStageId == round.effectiveStageId }).count == 1 else { return false }
        return stages.contains { $0.roundId == nil && $0.stageId == round.effectiveStageId && $0.hasRecord }
    }
}

/// 0.37：その回で自分が提出した回答が1つだけの時、その回答の位置（お題の位置と回答の位置）。
/// この時は「この回の結果（順位・得点・投票人数）」と「その回答の結果」は同じ事実なので、どちらに入れても両方に入れる。
func giriSingleSubmittedAnswer(in notes: [ThoughtNote], eventID: String, roundID: String) -> (note: Int, record: Int)? {
    var found: [(note: Int, record: Int)] = []
    for noteIndex in notes.indices where notes[noteIndex].eventId == eventID && notes[noteIndex].kind == .answers
        && (notes[noteIndex].roundId ?? "legacy") == roundID {
        for recordIndex in notes[noteIndex].answerRecords.indices
            where notes[noteIndex].answerRecords[recordIndex].isOwn && notes[noteIndex].answerRecords[recordIndex].isSubmitted {
            found.append((noteIndex, recordIndex))
        }
    }
    return found.count == 1 ? found[0] : nil
}

/// 0.37：その回で自分が提出した回答のうち、順位か得点を入れたもの（お題/回答で入れた結果）。
func giriRoundOwnAnswerResults(in notes: [ThoughtNote], eventID: String, roundID: String) -> [AnswerRecord] {
    notes.filter { $0.eventId == eventID && $0.kind == .answers && ($0.roundId ?? "legacy") == roundID }
        .flatMap(\.answerRecords)
        .filter { $0.isOwn && $0.isSubmitted && ($0.placement != nil || $0.points != nil) }
}

/// 通常サイトは会1件が1回。回の総合順位と回答ごとの結果を混ぜない。
struct GiriCycleAnswerProgress {
    let total: Int
    let recorded: Int
    var text: String { "回答の結果 \(recorded)/\(total)件" }

    init(eventID: String, notes: [ThoughtNote]) {
        let submitted = notes.filter { $0.kind == .answers && $0.eventId == eventID }.flatMap(\.submittedAnswers)
        total = submitted.count
        recorded = submitted.filter { $0.placement != nil || $0.points != nil }.count
    }
}

/// 0.31：結果画面の点の内訳（その点を入れた人数）。
struct GiriPointCount: Codable, Equatable {
    var points: Int
    var count: Int
}

/// 「4点×3人・3点×29人」
func giriPointCountsText(_ counts: [GiriPointCount]) -> String {
    counts.map { "\($0.points)点×\($0.count)人" }.joined(separator: "・")
}

struct AnswerRecord: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var text: String = ""
    var isSubmitted: Bool = false
    var placement: Int? = nil
    var points: Double? = nil
    var voterCount: Int? = nil
    var maxPointsPerVoter: Int = 1
    var memo: String = ""
    /// 空は自分の回答。名前があれば、その人の回答（ツボ）。
    var answerer: String = ""
    /// 0.13：回答案に付けた印（◎・〇・△・× や点数）。空は印なし。
    var mark: String = ""
    /// 0.28：チームで出した回答の原案の人。成績は原案の人に数える。
    /// 自分は giriSelfDrafter。チーム戦の回答（isTeamAnswer）で空なら、チームで生んだ回答として誰にも数えない。
    var drafter: String = ""
    /// 0.28：チーム戦のメンバーの回答（他人の回答のうち、同じチームの人が出したもの）。
    var isTeammate: Bool = false
    /// 0.28：チーム戦の大会で出した回答（原案が空ならチームの回答として誰の成績にもしない）。
    var isTeamAnswer: Bool = false
    /// 0.31：結果画面の点の内訳（「4点 3人・3点 29人」など）。ある時だけ書く。
    var pointCounts: [GiriPointCount] = []

    init(id: String = UUID().uuidString, text: String = "", isSubmitted: Bool = false, placement: Int? = nil, points: Double? = nil, voterCount: Int? = nil, maxPointsPerVoter: Int = 1, memo: String = "", answerer: String = "", mark: String = "") {
        self.id = id; self.text = text; self.isSubmitted = isSubmitted
        self.placement = placement; self.points = points; self.voterCount = voterCount
        self.maxPointsPerVoter = maxPointsPerVoter; self.memo = memo; self.answerer = answerer; self.mark = mark
    }

    private enum CodingKeys: String, CodingKey { case id, text, isSubmitted, placement, points, voterCount, maxPointsPerVoter, memo, answerer, mark, drafter, isTeammate, isTeamAnswer, pointCounts }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        isSubmitted = try c.decodeIfPresent(Bool.self, forKey: .isSubmitted) ?? false
        placement = try c.decodeIfPresent(Int.self, forKey: .placement)
        points = try c.decodeIfPresent(Double.self, forKey: .points)
        voterCount = try c.decodeIfPresent(Int.self, forKey: .voterCount)
        maxPointsPerVoter = try c.decodeIfPresent(Int.self, forKey: .maxPointsPerVoter) ?? 1
        memo = try c.decodeIfPresent(String.self, forKey: .memo) ?? ""
        answerer = try c.decodeIfPresent(String.self, forKey: .answerer) ?? ""
        mark = try c.decodeIfPresent(String.self, forKey: .mark) ?? ""
        drafter = try c.decodeIfPresent(String.self, forKey: .drafter) ?? ""
        isTeammate = try c.decodeIfPresent(Bool.self, forKey: .isTeammate) ?? false
        isTeamAnswer = try c.decodeIfPresent(Bool.self, forKey: .isTeamAnswer) ?? false
        pointCounts = try c.decodeIfPresent([GiriPointCount].self, forKey: .pointCounts) ?? []
        try validate()
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(text, forKey: .text)
        try c.encode(isSubmitted, forKey: .isSubmitted)
        try c.encodeIfPresent(placement, forKey: .placement)
        try c.encodeIfPresent(points, forKey: .points)
        try c.encodeIfPresent(voterCount, forKey: .voterCount)
        try c.encode(maxPointsPerVoter, forKey: .maxPointsPerVoter)
        try c.encode(memo, forKey: .memo)
        try c.encode(answerer, forKey: .answerer)
        try c.encode(mark, forKey: .mark)
        // 0.28：原案・チームメンバーの印は、ある時だけ書く。
        if !drafter.isEmpty { try c.encode(drafter, forKey: .drafter) }
        if isTeammate { try c.encode(true, forKey: .isTeammate) }
        if isTeamAnswer { try c.encode(true, forKey: .isTeamAnswer) }
        if !pointCounts.isEmpty { try c.encode(pointCounts, forKey: .pointCounts) }
    }
    private var trimmedDrafter: String { drafter.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// 0.28：自分の成績に数える回答。チーム戦の回答は、原案に自分を選んだ時だけ。
    var countsForSelf: Bool {
        guard isOwn else { return false }
        if trimmedDrafter == giriSelfDrafter { return true }
        return trimmedDrafter.isEmpty && !isTeamAnswer
    }
    /// 0.28：チームで生んだ回答（チーム戦で原案を選んでいない）。誰の成績にも数えない。
    var isTeamBorn: Bool { isOwn && isTeamAnswer && trimmedDrafter.isEmpty }
    /// 0.28：成績を数える人の名前（自分は空。チームで生んだ回答も空）。
    var creditedName: String {
        if !isOwn { return answerer.trimmingCharacters(in: .whitespacesAndNewlines) }
        return trimmedDrafter == giriSelfDrafter ? "" : trimmedDrafter
    }
    var isOwn: Bool { answerer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// 1人あたりの点（得点÷投票人数）。
    var pointsPerVoter: Double? {
        guard let points, points.isFinite, points >= 0, let voterCount, voterCount > 0 else { return nil }
        return points / Double(voterCount)
    }
    func validate() throws {
        guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (placement ?? 1) > 0, (voterCount ?? 0) >= 0, maxPointsPerVoter > 0,
              points.map({ $0.isFinite && $0 >= 0 }) ?? true else { throw GiriDataError.invalid("回答の順位・得点・投票人数が不正です。") }
    }
    var voteRate: Double? {
        guard let points, let voterCount, voterCount > 0, maxPointsPerVoter > 0 else { return nil }
        return points * 100 / (Double(voterCount) * Double(maxPointsPerVoter))
    }
    var hasResult: Bool { placement != nil || points != nil || voterCount != nil || !memo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

extension ThoughtNote {
    /// Bridges legacy strings without mutating the decoded document. Stable IDs
    /// are based on the note and original position until an editor saves records.
    /// 0.7以前の「他人の回答」メモ（1メモ1人）は、各回答にその回答者を付けて読む。
    var effectiveAnswerRecords: [AnswerRecord] {
        let base: [AnswerRecord]
        if usesAnswerRecords || !answerRecords.isEmpty { base = answerRecords }
        else {
            let legacy = answers.isEmpty && kind == .answers ? body.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } : answers
            base = legacy.enumerated().map { AnswerRecord(id: "\(id)::answer:\($0.offset)", text: $0.element) }
        }
        guard isOthersAnswer else { return base }
        let name = answerer.trimmingCharacters(in: .whitespacesAndNewlines)
        return base.map { record in
            var copy = record
            if copy.isOwn { copy.answerer = name.isEmpty ? "回答者不明" : name; copy.isSubmitted = false }
            return copy
        }
    }
    var ownAnswerRecords: [AnswerRecord] { effectiveAnswerRecords.filter(\.isOwn) }
    var otherAnswerRecords: [AnswerRecord] { effectiveAnswerRecords.filter { !$0.isOwn } }
    var submittedAnswers: [AnswerRecord] { ownAnswerRecords.filter(\.isSubmitted) }
    /// 作題者・回答者として出てくる名前（プレイヤー一覧・名前の変更に使う）。
    var referencedPeople: [String] {
        var names = (effectiveAnswerRecords.map(\.answerer) + effectiveAnswerRecords.map(\.drafter)).filter { !$0.isEmpty && $0 != "回答者不明" && $0 != giriSelfDrafter }
        if !promptAuthor.isEmpty { names.append(promptAuthor) }
        // 0.37：共同作題者・出題したい相手・実際に出題した相手もプレイヤー一覧に出す。
        names += coAuthors.filter { !$0.isEmpty }
        names += uses.flatMap { $0.intendedPlayers + $0.actualPlayers }.filter { !$0.isEmpty }
        return names
    }
    /// 紐付けた会の形式。会がない記録は保存した形式、旧データは長考／生とみなす。
    func effectiveFormat(event: GiriEvent?) -> EventFormat {
        event?.eventFormat ?? format ?? (answerCategory == "long" ? .onlineLong : .live)
    }
}

/// ネット大喜利の段階の競い方。点はいずれも1人あたりの点（得点÷投票人数）。
enum StageScoring: String, Codable, CaseIterable, Identifiable {
    case total, bestPerPrompt
    var id: String { rawValue }
    var title: String {
        switch self {
        case .total: return "回答の点の合計"
        case .bestPerPrompt: return "お題ごとに高い方の合計"
        }
    }
}

struct GiriStageScoreSummary: Equatable {
    var total: Double = 0
    var scoredPrompts: Int = 0
    var remainingPrompts: Int = 0
    /// 通過ラインまでに足りない点（通過ラインを入れた場合）
    var neededTotal: Double? = nil
    /// 残りのお題1題あたりに必要な点
    var neededPerPrompt: Double? = nil
}

/// 段階全体の記録に対して、その段階のお題で提出した自分の回答の点を合計し、
/// 通過ラインがあれば残りのお題で必要な点を逆算する。
func giriStageScoreSummary(event: GiriEvent, stage: ResultStage, notes: [ThoughtNote]) -> GiriStageScoreSummary? {
    guard stage.roundId == nil, let stageID = stage.stageId else { return nil }
    let rounds = event.effectiveRounds.filter { $0.effectiveStageId == stageID }
    guard !rounds.isEmpty else { return nil }
    let roundIDs = Set(rounds.map(\.id))
    var summary = GiriStageScoreSummary()
    var scoredRounds = Set<String>()
    let promptNotes = notes.filter { note in
        guard note.eventId == event.id, note.kind == .answers else { return false }
        return roundIDs.contains(note.roundId ?? "legacy")
    }
    // 0.40：得点の計算の手順（今の競い方はそのプリセット。Scoring.swift）。
    let scoring = stage.effectiveScoring
    var prompts: [[AnswerRecord]] = []
    for note in promptNotes {
        let submitted = note.submittedAnswers
        guard submitted.contains(where: { giriScoreValue($0, scoring.valueKind) != nil }) else { continue }
        prompts.append(submitted)
        scoredRounds.insert(note.roundId ?? "legacy")
    }
    let result = giriScore(prompts, scoring: scoring)
    summary.total = result.total ?? 0
    summary.scoredPrompts = result.scoredPrompts
    summary.remainingPrompts = rounds.filter { !scoredRounds.contains($0.id) }.count
    // 平均で決まる手順は、通過ラインまでの残りを出さない（残りのお題の点で平均がどう動くか決まらないため）。
    if scoring.addsUp, let border = stage.borderScore {
        let needed = max(0, border - summary.total)
        summary.neededTotal = needed
        if summary.remainingPrompts > 0 { summary.neededPerPrompt = needed / Double(summary.remainingPrompts) }
    }
    return summary
}

/// 1人あたりの点の表示（例：1.18）。
func giriScoreText(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(2))) }

/// 大会の最終結果の選択肢。保存は従来の outcome（優勝・準優勝・入賞・敗退…）と
/// 順位・ベスト○に分け、3位とベスト4を戦績で区別できるようにする。
enum GiriFinalResultChoice: String, CaseIterable, Identifiable {
    case unrecorded, champion, runnerUp, third, finalist, best4, best8, best16, placed, eliminated, other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .unrecorded: return "未記録"
        case .champion: return "優勝"
        case .runnerUp: return "準優勝"
        case .third: return "3位"
        case .finalist: return "決勝進出"
        case .best4: return "ベスト4"
        case .best8: return "ベスト8"
        case .best16: return "ベスト16"
        case .placed: return "入賞（順位を入力）"
        case .eliminated: return "敗退"
        case .other: return "その他"
        }
    }
    var bestOf: Int? {
        switch self {
        case .best4: return 4
        case .best8: return 8
        case .best16: return 16
        default: return nil
        }
    }
    static func current(outcome: TournamentOutcome, placement: Int?, bestOf: Int?, finalist: Bool = false) -> GiriFinalResultChoice {
        if finalist && outcome == .placed && bestOf == nil { return .finalist }
        switch outcome {
        case .unrecorded: return .unrecorded
        case .champion: return .champion
        case .runnerUp: return .runnerUp
        case .eliminated, .advanced: return .eliminated
        case .other: return .other
        case .placed:
            switch bestOf {
            case 4?: return .best4
            case 8?: return .best8
            case 16?: return .best16
            default: return placement == 3 ? .third : .placed
            }
        }
    }
    var outcome: TournamentOutcome {
        switch self {
        case .unrecorded: return .unrecorded
        case .champion: return .champion
        case .runnerUp: return .runnerUp
        case .third, .finalist, .best4, .best8, .best16, .placed: return .placed
        case .eliminated: return .eliminated
        case .other: return .other
        }
    }
}

/// 段階の結果の短い表示（例：予選1位通過／予選敗退（12人中5位）／決勝 優勝）。
func giriStageResultText(_ stage: ResultStage) -> String {
    let name = stage.name.trimmingCharacters(in: .whitespacesAndNewlines)
    let rank = stage.placement.map { "\($0)位" } ?? ""
    let rankDetail: String = {
        guard let placement = stage.placement else { return stage.entrantCount.map { "（\($0)人中）" } ?? "" }
        return stage.entrantCount.map { "（\($0)人中\(placement)位）" } ?? "（\(placement)位）"
    }()
    switch stage.outcome {
    case .advanced: return name + rank + "通過" + (stage.entrantCount.map { "（\($0)人中）" } ?? "")
    case .eliminated: return (name.hasSuffix("敗退") ? name : name + "敗退") + rankDetail
    case .unrecorded: return rank.isEmpty ? "" : name + " " + rank + (stage.entrantCount.map { "（\($0)人中）" } ?? "")
    default: return [name, stage.outcome.title, rank].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

extension GiriEvent {
    /// 段階全体の記録（生大喜利の段階・ネットの段階）。お題ごとの記録は含めない。
    var stageResults: [ResultStage] { (tournamentResult?.stages ?? []).filter { $0.roundId == nil } }
    /// 最後に敗退した段階の名前から「予選敗退」「本戦1回戦敗退」を作る。
    var eliminationTitle: String {
        let stages = tournamentResult?.stages ?? []
        let stage = stages.last { $0.roundId == nil && $0.outcome == .eliminated } ?? stages.last { $0.outcome == .eliminated }
        guard let name = stage?.name.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return "敗退" }
        return name.hasSuffix("敗退") ? name : name + "敗退"
    }
    /// 最終結果の表示（優勝・準優勝・3位・ベスト4・○○敗退など）。未記録は nil。
    var finalResultTitle: String? {
        guard let result = tournamentResult else { return effectivePlacement.map { "\($0)位" } }
        switch result.outcome {
        case .unrecorded: return effectivePlacement.map { "\($0)位" }
        case .champion: return "優勝"
        case .runnerUp: return "準優勝"
        case .placed:
            if let best = result.bestOf { return "ベスト\(best)" }
            if result.finalist {
                // 3位以上は順位で、それ以外は「決勝進出」（順位・人数は分かる時だけ添える）。
                switch placement {
                case 1?: return "優勝"
                case 2?: return "準優勝"
                case 3?: return "3位"
                default:
                    let detail = [result.finalEntrants.map { "\($0)人中" }, placement.map { "\($0)位" }].compactMap { $0 }.joined()
                    return detail.isEmpty ? "決勝進出" : "決勝進出（\(detail)）"
                }
            }
            return placement.map { "\($0)位" } ?? "入賞"
        case .eliminated: return eliminationTitle
        case .advanced: return "通過"
        case .other: return "その他"
        }
    }
    /// 一覧・戦績のカードに出す結果（例：予選1位通過・本戦1回戦敗退）。
    var resultProgressSummary: String {
        var parts = stageResults.map(giriStageResultText).filter { !$0.isEmpty }
        if let finalTitle = finalResultTitle, tournamentResult?.outcome != .eliminated || parts.isEmpty,
           !parts.contains(where: { $0.contains(finalTitle) }) {
            parts.append(finalTitle)
        }
        return parts.joined(separator: "・")
    }
    var isThirdPlace: Bool { tournamentResult?.bestOf == nil && effectivePlacement == 3 }
    func isBest(_ count: Int) -> Bool { tournamentResult?.outcome == .placed && tournamentResult?.bestOf == count }
}

extension EventRound {
    var resultPromptKey: String { "round:\(id)" }
}

extension GiriEvent {
    func endedRoundsNeedingResult(now: Date = Date()) -> [EventRound] {
        guard isActualParticipant, isSelfPlayer, eventFormat.hasOnlineRounds else { return [] }
        return effectiveRounds.filter { round in
            guard let end = round.votingEnd, end <= now else { return false }
            return !hasRecordedResult(for: round) && !promptedResultKeys.contains(round.resultPromptKey)
        }.sorted { ($0.votingEnd ?? .distantPast) < ($1.votingEnd ?? .distantPast) }
    }
}


/// 「#大喜利〇〇杯」「＃〇〇」「 〇〇 」を「大喜利〇〇杯」の形で保存する（空白は除く）。
func giriNormalizedHashtag(_ raw: String) -> String {
    var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    while let first = value.first, first == "#" || first == "＃" { value.removeFirst() }
    return value.components(separatedBy: .whitespacesAndNewlines).joined()
}

/// 参加費などの金額表示（例：¥1,500）。
func giriYenText(_ value: Int) -> String { "¥" + value.formatted(.number) }

extension AppPreferences {
    /// A partial/duplicated old preference still exposes all four categories.
    var effectiveFormatOrder: [EventFormat] {
        var seen = Set<EventFormat>()
        return (formatOrder + EventFormat.allCases).filter { seen.insert($0).inserted }
    }
    /// 一覧・戦績のタブと登録の選択肢に出す形式。すべて外れた古い値でも
    /// タブが空にならないよう、その場合は4形式を出す。
    var visibleFormatOrder: [EventFormat] {
        let hidden = Set(hiddenFormats)
        let visible = effectiveFormatOrder.filter { !hidden.contains($0) }
        return visible.isEmpty ? effectiveFormatOrder : visible
    }
    func isFormatVisible(_ format: EventFormat) -> Bool { visibleFormatOrder.contains(format) }
    /// 自分の名前と別名義の検索キー。
    var selfKeys: Set<String> {
        var keys = Set(([selfName] + selfAliases).map(playerSearchKey))
        keys.remove("")
        return keys
    }
    func isSelf(_ name: String) -> Bool { selfKeys.contains(playerSearchKey(name)) }
    /// 選択肢用。使わない形式でも、いま選ばれている（保存済みの記録の）形式は残す。
    func formatChoices(including current: EventFormat?) -> [EventFormat] {
        var choices = visibleFormatOrder
        if let current, !choices.contains(current) { choices.append(current) }
        return choices
    }
}

/// 優勝・準優勝・3位・ベスト4以外の入賞（ベスト8・4位以下・順位なしの入賞）。
func giriIsOtherPlacement(_ event: GiriEvent) -> Bool {
    let rank = event.effectivePlacement
    guard rank != 1, rank != 2, !event.isThirdPlace, !event.isBest(4) else { return false }
    // 決勝進出は「決勝進出」として別に数える。
    if event.tournamentResult?.finalist == true { return false }
    return (rank ?? 0) > 3 || event.tournamentResult?.outcome == .placed
}

/// 大会の参加形式（「個人戦」「チーム戦（3人）」）。登録の基本情報と同じ値を詳細・結果入力で使う。
func giriTournamentFormatText(_ event: GiriEvent) -> String {
    switch event.tournamentFormat {
    case .individual: return "個人戦"
    case .pair: return "タッグ戦（2人）"
    case .team:
        guard let size = event.teamSize else { return "チーム戦" }
        return "チーム戦（\(size)人）"
    }
}

extension GiriEvent {
    /// この会で入力済みの名前（参加者・チームのメンバー・上位成績）。結果入力の候補に先に出す。
    var enteredPlayerNames: [String] {
        var seen = Set<String>()
        return (participants + teams.flatMap(\.members) + standings.flatMap(\.playerNames))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert(playerSearchKey($0)).inserted }
    }
}

// MARK: - 0.10 段階の種類・結果のまとめ・トーナメント表

/// 段階名から種類の初期値を決める（ユーザーが選んだ種類があればそちらを使う）。
/// 「予選決勝」は予選、「決勝トーナメント」「決勝リーグ」は本戦として扱う。
func giriInferredStageKind(_ name: String) -> StageKind {
    let value = name.replacingOccurrences(of: #"\s"#, with: "", options: .regularExpression)
    guard !value.isEmpty else { return .other }
    func has(_ words: [String]) -> Bool { words.contains { value.contains($0) } }
    if has(["敗者復活"]) { return .repechage }
    if has(["3位決定", "３位決定", "三位決定", "エキシビション"]) { return .other }
    if has(["予選"]) { return .qualifier }
    if has(["準々決勝", "クォーターファイナル"]) { return .quarterfinal }
    if has(["準決勝", "セミファイナル"]) { return .semifinal }
    if has(["決勝トーナメント", "決勝リーグ", "決勝ラウンド"]) { return .main }
    if has(["決勝", "ファイナル"]) { return .final }
    if has(["本戦", "本選", "回戦", "ラウンド"]) { return .main }
    return .other
}

extension ResultStage {
    var effectiveKind: StageKind { kind ?? giriInferredStageKind(name) }
    /// 段階を勝ち抜いたか（通過・優勝）。敗退・準優勝・入賞は勝ち抜いていない。未記録・その他は nil。
    var passed: Bool? {
        switch outcome {
        case .advanced, .champion: return true
        case .eliminated, .runnerUp, .placed: return false
        case .unrecorded, .other: return nil
        }
    }
    fileprivate var hasOutcomeRecord: Bool { outcome != .unrecorded || placement != nil }
}

extension GiriEvent {
    /// 決勝に出たか：優勝・準優勝・決勝進出、または決勝の段階に結果がある。
    var reachedFinal: Bool {
        if let result = tournamentResult {
            if result.finalist || result.outcome == .champion || result.outcome == .runnerUp { return true }
            if stageResults.contains(where: { $0.effectiveKind == .final && $0.hasOutcomeRecord }) { return true }
        }
        return effectivePlacement == 1 || effectivePlacement == 2
    }
    /// どこまで進んだか（予選＜本戦＜準々決勝＜準決勝＜決勝）。記録から分からなければ nil。
    /// 通過した段階は次の深さまで進んだとみなす（予選通過→本戦、準決勝通過→決勝）。
    var furthestStageKind: StageKind? {
        if reachedFinal { return .final }
        var depth = -1
        for stage in stageResults where stage.hasOutcomeRecord {
            guard var reached = stage.effectiveKind.depth else { continue }
            if stage.passed == true {
                switch stage.effectiveKind {
                case .qualifier, .quarterfinal, .semifinal: reached += 1
                default: break
                }
            }
            depth = max(depth, reached)
        }
        if let result = tournamentResult, result.outcome == .placed, let bestOf = result.bestOf {
            if bestOf <= 4 { depth = max(depth, StageKind.semifinal.depth ?? 0) }
            else if bestOf <= 8 { depth = max(depth, StageKind.quarterfinal.depth ?? 0) }
        }
        return StageKind.allCases.first { $0.depth == depth }
    }
    /// 予選（予選がない大会は最初の段階）を通過したか。分からなければ nil。
    var qualifierPassed: Bool? {
        let stages = stageResults
        let qualifiers = stages.filter { $0.effectiveKind == .qualifier }
        let target: [ResultStage]
        if !qualifiers.isEmpty { target = qualifiers }
        else if let first = stages.first, first.effectiveKind != .final { target = [first] }
        else if stages.isEmpty, let result = tournamentResult, result.outcome == .placed || reachedFinal { return true }
        else { return nil }
        if target.contains(where: { $0.outcome == .eliminated }) { return false }
        let targetIDs = Set(target.map(\.id))
        if reachedFinal || stages.contains(where: { !targetIDs.contains($0.id) && $0.hasOutcomeRecord }) { return true }
        if target.last?.passed == true { return true }
        if let result = tournamentResult, result.outcome == .placed { return true }
        return nil
    }
}

/// 戦績のまとめ（終了した参加済みの大会）。3位とベスト4は分けて数え、決勝進出は優勝・準優勝を含む。
struct GiriTournamentSummary: Equatable {
    var completed = 0
    var champions = 0
    var runnersUp = 0
    var thirds = 0
    var bestFours = 0
    var finalists = 0
    var qualifierPassed = 0
    var qualifierKnown = 0
    var individualChampions = 0
    var teamChampions = 0
    var individualCount = 0
    var teamCount = 0
    var furthest: [StageKind: Int] = [:]
    /// 0.39：最終結果が未入力の大会（優勝率・決勝進出率の分母には今までどおり入る。docs/architecture/10_open_questions.md Q17）。
    var unrecorded = 0
}

/// 戦績のまとめに入る大会（自分がプレイヤーとして出て、終わった大会）。
func giriIsSummaryTournament(_ event: GiriEvent, now: Date = Date()) -> Bool {
    event.meetingType == .tournament && event.isSelfPlayer && event.isCountableParticipation(now: now)
}

func giriTournamentSummary(_ events: [GiriEvent], now: Date = Date()) -> GiriTournamentSummary {
    var value = GiriTournamentSummary()
    for event in events where giriIsSummaryTournament(event, now: now) {
        let team = event.tournamentFormat != .individual
        value.completed += 1
        if team { value.teamCount += 1 } else { value.individualCount += 1 }
        if event.effectivePlacement == 1 {
            value.champions += 1
            if team { value.teamChampions += 1 } else { value.individualChampions += 1 }
        }
        if event.effectivePlacement == 2 { value.runnersUp += 1 }
        if event.isThirdPlace { value.thirds += 1 }
        if event.isBest(4) { value.bestFours += 1 }
        if event.reachedFinal { value.finalists += 1 }
        if let passed = event.qualifierPassed {
            value.qualifierKnown += 1
            if passed { value.qualifierPassed += 1 }
        }
        if let kind = event.furthestStageKind { value.furthest[kind, default: 0] += 1 }
        if !event.hasFinalResult { value.unrecorded += 1 }
    }
    return value
}

/// 戦績のまとめの数値の種類。数値を押した時に、その数に入った大会を開くために使う。
enum GiriSummaryMetric: Hashable {
    case completed, champions, runnersUp, thirds, bestFours, finalists, otherPlaced
    case qualifierPassed, qualifierKnown
    case furthest(StageKind)
    /// 0.39：最終結果が未入力の大会。
    case unrecorded
}

/// 戦績のまとめの1つの数値に入った大会。数え方は giriTournamentSummary と同じ（件数が一致する）。
func giriTournamentSummaryEvents(_ events: [GiriEvent], metric: GiriSummaryMetric, now: Date = Date()) -> [GiriEvent] {
    let counted = events.filter { giriIsSummaryTournament($0, now: now) }
    switch metric {
    case .completed: return counted
    case .champions: return counted.filter { $0.effectivePlacement == 1 }
    case .runnersUp: return counted.filter { $0.effectivePlacement == 2 }
    case .thirds: return counted.filter { $0.isThirdPlace }
    case .bestFours: return counted.filter { $0.isBest(4) }
    case .finalists: return counted.filter { $0.reachedFinal }
    case .otherPlaced: return counted.filter { giriIsOtherPlacement($0) }
    case .qualifierPassed: return counted.filter { $0.qualifierPassed == true }
    case .qualifierKnown: return counted.filter { $0.qualifierPassed != nil }
    case .furthest(let kind): return counted.filter { $0.furthestStageKind == kind }
    case .unrecorded: return counted.filter { !$0.hasFinalResult }
    }
}

/// 率の行（例：横並び5人 3/5）。
struct GiriRateRow: Identifiable, Equatable {
    var label: String
    var passed: Int
    var total: Int
    var id: String { label }
}

/// 割合の表示（例：60%）。分母が0なら「—」。
func giriRateText(_ passed: Int, _ total: Int) -> String {
    guard total > 0 else { return "—" }
    return "\(Int((Double(passed) * 100 / Double(total)).rounded()))%"
}

/// 段階の形式・審査方法などごとの勝ち抜き率（通過・優勝 ÷ 結果を入れた段階）。
/// key は大会と段階から分類名を返す（段階が空なら大会の審査方法・対戦形式を使うなど）。
func giriStagePassRates(_ events: [GiriEvent], now: Date = Date(), by key: (GiriEvent, ResultStage) -> String) -> [GiriRateRow] {
    var counts: [String: (label: String, passed: Int, total: Int)] = [:]
    for event in events where event.meetingType == .tournament && event.isSelfPlayer && event.isCountableParticipation(now: now) {
        for stage in event.stageResults {
            guard let passed = stage.passed else { continue }
            let label = key(event, stage).trimmingCharacters(in: .whitespacesAndNewlines)
            let id = playerSearchKey(label)
            guard !id.isEmpty else { continue }
            var row = counts[id] ?? (label, 0, 0)
            row.total += 1
            if passed { row.passed += 1 }
            counts[id] = row
        }
    }
    return counts.values.map { GiriRateRow(label: $0.label, passed: $0.passed, total: $0.total) }
        .sorted { $0.total == $1.total ? $0.label < $1.label : $0.total > $1.total }
}

/// 審査方法の選択肢（段階ごと）。0.14：印象審査は投票だけにして、拍手審査を分ける。
/// 0.40：ネット投票・勝敗のみを足した（docs/architecture/04_competition_rules.md §6-2）。
let giriJudgingChoices = giriJudgingMethods

/// 集計で使う審査方法の分類。以前の版の「挙手（1人1票）」などの投票は印象審査、拍手は拍手審査、
/// 「審査員の採点」などの分類できないものはその他にまとめる（保存した文字は変えない）。
func giriJudgingCategory(_ value: String) -> String {
    let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return "" }
    if text.contains("超加点") { return "超加点審査" }
    if text.contains("加点") { return "加点審査" }
    if text.contains("拍手") { return "拍手審査" }
    // 0.40：選択肢の「ネット投票」「勝敗のみ」は、印象審査と分ける（文章の中の「勝敗は挙手で」などは今までどおり）。
    if text.hasPrefix("ネット投票") { return "ネット投票" }
    if text.hasPrefix("勝敗のみ") { return "勝敗のみ" }
    if text.contains("印象") || text.contains("挙手") || text.contains("投票") { return "印象審査" }
    return "その他"
}

/// 主催ごとの出場・決勝進出・優勝。
struct GiriOrganizerRow: Identifiable, Equatable {
    var name: String
    var entries: Int
    var finals: Int
    var champions: Int
    var id: String { name }
}

func giriOrganizerResults(_ events: [GiriEvent], now: Date = Date()) -> [GiriOrganizerRow] {
    var rows: [String: GiriOrganizerRow] = [:]
    for event in events where event.meetingType == .tournament && event.isSelfPlayer && event.isCountableParticipation(now: now) {
        let name = event.organizer.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = playerSearchKey(name)
        guard !key.isEmpty else { continue }
        var row = rows[key] ?? GiriOrganizerRow(name: name, entries: 0, finals: 0, champions: 0)
        row.entries += 1
        if event.reachedFinal { row.finals += 1 }
        if event.effectivePlacement == 1 { row.champions += 1 }
        rows[key] = row
    }
    return rows.values.sorted { $0.entries == $1.entries ? $0.name < $1.name : $0.entries > $1.entries }
}

/// 段階の記録から最終結果の候補を出す（決勝の負けは、タイマンなら準優勝・横並びなら決勝進出）。
/// 0.14：予選・本戦の敗退は「敗退」（表示は「予選敗退」など段階の名前から）。
func giriSuggestedFinalChoice(_ stages: [ResultStage]) -> GiriFinalResultChoice? {
    // 0.32：段階全体の記録がない時は、回の記録（ネットの「予選3回戦」など）から決める。
    guard let last = stages.filter({ $0.roundId == nil }).last(where: { $0.outcome != .unrecorded })
            ?? stages.last(where: { $0.outcome != .unrecorded }) else { return nil }
    /// 準決勝・準々決勝の敗退は、出場人数が分かればその人数のベスト（準決勝に8人ならベスト8）。
    func best(_ fallback: GiriFinalResultChoice) -> GiriFinalResultChoice {
        guard let entrants = last.entrantCount, entrants > 0 else { return fallback }
        return entrants <= 4 ? .best4 : entrants <= 8 ? .best8 : entrants <= 16 ? .best16 : fallback
    }
    switch last.effectiveKind {
    case .qualifier, .main: return last.outcome == .eliminated ? .eliminated : nil
    case .final:
        switch last.outcome {
        case .champion, .advanced: return .champion
        case .runnerUp: return .runnerUp
        case .eliminated, .placed:
            if last.placement == 2 { return .runnerUp }
            if last.placement == 3 { return .third }
            let oneOnOne = last.lineup.contains("タイマン") || last.entrantCount == 2
            return oneOnOne ? .runnerUp : .finalist
        default: return nil
        }
    case .semifinal: return last.outcome == .eliminated ? best(.best4) : nil
    case .quarterfinal: return last.outcome == .eliminated ? best(.best8) : nil
    // 0.32：「1回戦」などの回の敗退も「〇回戦敗退」として敗退にする。
    case .other, .repechage: return last.outcome == .eliminated ? .eliminated : nil
    }
}

/// 「第3回〇〇杯」「〇〇杯 vol.2」などの回数を除いた大会名（前回の大会を探すため）。
func giriSeriesKey(_ title: String) -> String {
    var value = playerSearchKey(title)
    value = value.replacingOccurrences(of: #"第?[0-9一二三四五六七八九十百]+回"#, with: "", options: .regularExpression)
    value = value.replacingOccurrences(of: #"(?:vol|no|#)\.?\s*[0-9]+"#, with: "", options: [.regularExpression, .caseInsensitive])
    value = value.replacingOccurrences(of: #"[0-9]+"#, with: "", options: .regularExpression)
    return value.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
}

/// 同じ主催者、または回数を除いて同じ名前の、段階を入れた直近の大会。
func giriStageTemplateSource(for event: GiriEvent, in events: [GiriEvent]) -> GiriEvent? {
    let organizer = playerSearchKey(event.organizer)
    let series = event.seriesKey
    return events.filter { other in
        other.id != event.id && other.meetingType == .tournament && other.eventFormat == event.eventFormat && !other.stageResults.isEmpty &&
            ((!organizer.isEmpty && playerSearchKey(other.organizer) == organizer) || (!series.isEmpty && other.seriesKey == series))
    }.max { ($0.eventDate ?? $0.startsAt ?? $0.createdAt) < ($1.eventDate ?? $1.startsAt ?? $1.createdAt) }
}

/// 前回の段階構成（名前・種類・形式・審査方法・通過枠）。結果・順位・人数は引き継がない。
func giriStageTemplate(from source: GiriEvent) -> [ResultStage] {
    source.stageResults.map { old in
        var stage = ResultStage()
        stage.name = old.name
        stage.kind = old.kind
        stage.lineup = old.lineup
        stage.judging = old.judging
        stage.advanceCount = old.advanceCount
        return stage
    }
}

/// プレイヤーと同じ組・対戦になった段階（自分の記録）。新しい大会から。
struct GiriMeeting: Identifiable {
    var event: GiriEvent
    var stage: ResultStage
    var id: String { event.id + ":" + stage.id }
}

func giriOpponentMeetings(_ events: [GiriEvent], playerKey: String, now: Date = Date()) -> [GiriMeeting] {
    giriOpponentMeetings(events, playerKeys: [playerKey], now: now)
}

/// 別名義をまとめる時は、名前の照合キーのどれかで探す。
func giriOpponentMeetings(_ events: [GiriEvent], playerKeys: Set<String>, now: Date = Date()) -> [GiriMeeting] {
    let keys = playerKeys.filter { !$0.isEmpty }
    guard !keys.isEmpty else { return [] }
    return events.filter { $0.isCountableParticipation(now: now) }.flatMap { event in
        (event.tournamentResult?.stages ?? []).filter { stage in stage.opponents.contains { keys.contains(playerSearchKey($0)) } }
            .map { GiriMeeting(event: event, stage: $0) }
    }.sorted { ($0.event.eventDate ?? $0.event.startsAt ?? $0.event.createdAt) > ($1.event.eventDate ?? $1.event.startsAt ?? $1.event.createdAt) }
}

/// 文字認識の1行（位置は 0〜1、midY は上が 0）。
struct GiriOCRLine: Equatable {
    var text: String
    var midX: Double
    var midY: Double
    /// 文字の高さ（0〜1）。見出し・タイトルの大きさを比べるのに使う。分からない時は 0。
    var height: Double = 0
    /// 0.25：文字の左端（0〜1）。欄（列）を左端で分ける。分からない時は nil（中央で分ける）。
    var minX: Double? = nil
}

/// トーナメント表の名前らしくない行（回戦名・数字・得点など）を除く。
func giriBracketCleanName(_ raw: String) -> String {
    var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    name = name.replacingOccurrences(of: #"^(?:[0-9０-９]+[.．)）:：]\s*|[(（][0-9０-９]+[)）]\s*)"#, with: "", options: .regularExpression)
    name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty,
          name.range(of: #"^[0-9０-９\s\-ー－:：.．()（）]+$"#, options: .regularExpression) == nil,
          name.range(of: #"^(?:第?[0-9０-９一二三四五六七八九十]+回戦|準々決勝|準決勝|決勝|優勝|準優勝|[3３三]位決定戦|シード|不戦勝|bye|トーナメント表?|.?ブロック)$"#, options: [.regularExpression, .caseInsensitive]) == nil
    else { return "" }
    return name
}

/// 読み取ったトーナメント表を上から順の名前に並べる。左右に山がある表は左の山 → 右の山。
/// 勝ち上がりで同じ名前がもう一度書かれていても、最初の位置だけを使う。
func giriBracketOrder(_ lines: [GiriOCRLine]) -> [String] {
    let cleaned = lines.compactMap { line -> GiriOCRLine? in
        let text = giriBracketCleanName(line.text)
        return text.isEmpty ? nil : GiriOCRLine(text: text, midX: line.midX, midY: line.midY)
    }
    let twoSided = cleaned.filter { $0.midX < 0.4 }.count >= 2 && cleaned.filter { $0.midX > 0.6 }.count >= 2
    let sides = twoSided ? [cleaned.filter { $0.midX < 0.5 }, cleaned.filter { $0.midX >= 0.5 }] : [cleaned]
    var seen = Set<String>()
    return sides.flatMap { side in
        side.sorted { abs($0.midY - $1.midY) < 0.005 ? $0.midX < $1.midX : $0.midY < $1.midY }
    }.map(\.text).filter { seen.insert(playerSearchKey($0)).inserted }
}

/// トーナメントの回戦数（4人なら2、6人なら3）。
func giriBracketRoundCount(_ count: Int) -> Int {
    guard count >= 2 else { return 0 }
    var rounds = 0
    while (1 << rounds) < count && rounds < 16 { rounds += 1 }
    return rounds
}

/// 回戦の名前（最後から決勝・準決勝・準々決勝、それより前は「1回戦」など）。
func giriBracketStageNames(_ count: Int) -> [String] {
    let rounds = giriBracketRoundCount(count)
    return (0..<rounds).map { index in
        switch rounds - index {
        case 1: return "決勝"
        case 2: return "準決勝"
        case 3: return "準々決勝"
        default: return "\(index + 1)回戦"
        }
    }
}

/// トーナメント表で、自分が round 回戦（1始まり）で当たる可能性のある相手（隣の山）。
func giriBracketOpponents(_ bracket: [String], round: Int, isSelf: (String) -> Bool) -> [String] {
    guard round >= 1, round <= giriBracketRoundCount(bracket.count), let position = bracket.firstIndex(where: isSelf) else { return [] }
    let half = 1 << (round - 1)
    let start = ((position / half) ^ 1) * half
    guard start < bracket.count else { return [] }
    return Array(bracket[start..<min(bracket.count, start + half)])
}

extension GiriEvent {
    /// 参加者とチームのメンバー（読みで重複を除く）。チーム戦は参加者ではなくチームとして入力する。
    var everyone: [String] {
        var seen = Set<String>()
        return (participants + teams.flatMap(\.members))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert(playerSearchKey($0)).inserted }
    }
    /// まだどのチームにも入っていない参加者（即席チームのチーム分け前）。
    var unassignedParticipants: [String] {
        let assigned = Set(teams.flatMap(\.members).map(playerSearchKey))
        var seen = Set<String>()
        return participants.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !assigned.contains(playerSearchKey($0)) && seen.insert(playerSearchKey($0)).inserted }
    }
}

extension GiriEvent {
    /// 自分がプレイヤーとして出た（出る）会。戦績・結果の入力案内はこれだけを対象にする。
    var isSelfPlayer: Bool { selfRole == .player }
    /// 戦績に数える大会（参加して、プレイヤーとして出たもの）。
    var countsForResults: Bool { meetingType == .tournament && isActualParticipant && isSelfPlayer }
}

extension GiriEvent {
    /// 主催（個人）・共催・MC・審査員として名前がある人。
    var staffNames: [String] {
        var names: [String] = organizerIsGroup ? [] : [organizer]
        names += coOrganizers
        names += mcs
        names += judges
        return names
    }
    /// 主催者の表示（団体は「（団体）」を添える）。
    var organizerText: String {
        let name = organizer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return "" }
        return organizerIsGroup ? name + "（団体）" : name
    }
}

extension GiriEvent {
    /// 主催（個人）または共催としてこの人の名前がある。
    func isHosted(byKey key: String) -> Bool {
        guard !key.isEmpty else { return false }
        return (!organizerIsGroup && playerSearchKey(organizer) == key) || coOrganizers.contains { playerSearchKey($0) == key }
    }
    /// 0.33：参加費の集計に入れる額。自分が主催（個人）・共催の会は払わないので入れない（nil）。
    func countedEntryFee(isSelf: (String) -> Bool) -> Int? {
        guard let entryFee else { return nil }
        let hosts = (organizerIsGroup ? [] : [organizer]) + coOrganizers
        return hosts.contains(where: isSelf) ? nil : entryFee
    }
    /// MC・審査員としてこの人の名前がある。
    func isMCOrJudge(byKey key: String) -> Bool {
        guard !key.isEmpty else { return false }
        return (mcs + judges).contains { playerSearchKey($0) == key }
    }
    /// 別名義をまとめて数える時（名前の照合キーのどれか）。
    func isHosted(byKeys keys: Set<String>) -> Bool { keys.contains { isHosted(byKey: $0) } }
    func isMCOrJudge(byKeys keys: Set<String>) -> Bool { keys.contains { isMCOrJudge(byKey: $0) } }
    /// リザーバーの名前（「リザーバーあり」の時だけ）。0.19：大会以外の会でも入れられる。
    var reserveNames: [String] {
        guard hasReserves else { return [] }
        var seen = Set<String>()
        return reserves.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert(playerSearchKey($0)).inserted }
    }
    /// 生大喜利の自分の立場を、入力した内容から決める（選ぶ項目にはしない）。
    /// 観覧は参加状況で選ぶ。リザーバーにいれば リザーバー、参加者・チームにいれば プレイヤー、
    /// 主催・共催・MC・審査員だけにいれば 主催・MCなど、どれでもなければ プレイヤー。
    /// 0.28：自分が入っている欄から決まる立場（リザーバー・参加者・主催など。どこにもいなければ nil）。
    func listedSelfRole(isSelf: (String) -> Bool) -> GiriSelfRole? {
        if reserveNames.contains(where: isSelf) { return .reserve }
        if everyone.contains(where: isSelf) { return .player }
        if isKumiteEvent && kumiteMains.contains(where: isSelf) { return .player }
        if staffNames.contains(where: isSelf) { return .staff }
        return nil
    }
    /// 0.28：参加者・チーム・リザーバー・組手の主役のどれかに、名前が入っているか。
    /// 入っていない（名簿を残していない）会は、参加状況を今までどおり選ぶ。
    var hasEnteredRoster: Bool {
        !everyone.isEmpty || !reserveNames.isEmpty || (isKumiteEvent && kumiteMains.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
    }
    /// 0.28：欄から決まる参加状況の名前（参加・主催・運営・リザーバー）。
    func listedParticipationTitle(isSelf: (String) -> Bool) -> String? {
        guard let role = listedSelfRole(isSelf: isSelf) else { return nil }
        switch role {
        case .player: return "参加"
        case .reserve: return "リザーバー"
        case .spectator: return "観覧"
        case .staff:
            let hosts = (organizerIsGroup ? [] : [organizer]) + coOrganizers
            return hosts.contains(where: isSelf) ? "主催" : "運営"
        }
    }
    func derivedSelfRole(isSelf: (String) -> Bool) -> GiriSelfRole {
        guard eventFormat == .live else { return .player }
        if selfRole == .spectator && isParticipating && !isInterested && status != .canceled { return .spectator }
        if reserveNames.contains(where: isSelf) { return .reserve }
        if everyone.contains(where: isSelf) { return .player }
        if isKumiteEvent && kumiteMains.contains(where: isSelf) { return .player }
        if staffNames.contains(where: isSelf) { return .staff }
        return .player
    }
}

/// 地域（地方）と都道府県。プレイヤーの地域は地方で入れ、分かれば都道府県も入れる。
let giriRegions: [(name: String, prefectures: [String])] = [
    ("北海道", ["北海道"]),
    ("東北", ["青森県", "岩手県", "宮城県", "秋田県", "山形県", "福島県"]),
    ("関東", ["茨城県", "栃木県", "群馬県", "埼玉県", "千葉県", "東京都", "神奈川県"]),
    ("中部", ["新潟県", "富山県", "石川県", "福井県", "山梨県", "長野県", "岐阜県", "静岡県", "愛知県"]),
    ("近畿", ["三重県", "滋賀県", "京都府", "大阪府", "兵庫県", "奈良県", "和歌山県"]),
    ("中国", ["鳥取県", "島根県", "岡山県", "広島県", "山口県"]),
    ("四国", ["徳島県", "香川県", "愛媛県", "高知県"]),
    ("九州・沖縄", ["福岡県", "佐賀県", "長崎県", "熊本県", "大分県", "宮崎県", "鹿児島県", "沖縄県"]),
]

/// 都道府県の地方（「大阪」「大阪府」のどちらでも）。分からなければ nil。
func giriRegion(ofPrefecture value: String) -> String? {
    let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return nil }
    return giriRegions.first { region in
        region.prefectures.contains { $0 == text || $0.dropLast() == Substring(text) }
    }?.name
}

/// 都道府県の正式な名前（「大阪」→「大阪府」）。分からなければ nil。
func giriPrefectureName(_ value: String) -> String? {
    let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return nil }
    return giriRegions.flatMap { $0.prefectures }.first { $0 == text || $0.dropLast() == Substring(text) }
}

/// 地域の表示（「関東・東京都」）。以前の版の自由入力の地域はそのまま出す。
func giriRegionText(region: String, prefecture: String) -> String {
    [region, prefecture].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "・")
}

/// シリーズの表示名：会の名前から「#5」「第5回」「vol.2」と末尾の数字を除いたもの。
func giriSeriesTitle(_ title: String) -> String {
    var value = title.trimmingCharacters(in: .whitespacesAndNewlines)
    for pattern in [#"[#＃]\s*[0-9０-９]+"#, #"第\s*[0-9０-９一二三四五六七八九十百]+\s*回"#, #"(?i)vol\.?\s*[0-9０-９]+"#, #"\s*[0-9０-９]+\s*$"#] {
        value = value.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
    }
    return value.trimmingCharacters(in: .whitespacesAndNewlines)
}

extension GiriEvent {
    /// シリーズの表示名。シリーズ名が空なら会の名前から作る。
    var seriesTitle: String {
        let explicit = series.trimmingCharacters(in: .whitespacesAndNewlines)
        return explicit.isEmpty ? giriSeriesTitle(title) : explicit
    }
    /// 同じシリーズかどうかの照合キー（表記揺れ・回数を除く）。
    var seriesKey: String {
        let explicit = series.trimmingCharacters(in: .whitespacesAndNewlines)
        return giriSeriesKey(explicit.isEmpty ? title : explicit)
    }
}

/// 同じシリーズの会（生大喜利）。古い順。
func giriSeriesEvents(of event: GiriEvent, in events: [GiriEvent]) -> [GiriEvent] {
    let key = event.seriesKey
    guard !key.isEmpty else { return [] }
    return events.filter { $0.eventFormat == event.eventFormat && $0.seriesKey == key }
        .sorted { ($0.eventDate ?? $0.startsAt ?? $0.createdAt) < ($1.eventDate ?? $1.startsAt ?? $1.createdAt) }
}

/// 登録のシリーズ名の候補。名前が同じ・含む関係のシリーズを先に、ほかは新しい順。
func giriSeriesSuggestions(for title: String, in events: [GiriEvent]) -> [String] {
    let key = giriSeriesKey(title)
    var seen = Set<String>()
    var related: [String] = []
    var others: [String] = []
    for event in events.filter({ $0.eventFormat == .live }).sorted(by: { $0.createdAt > $1.createdAt }) {
        let name = event.seriesTitle
        let seriesKey = event.seriesKey
        guard !name.isEmpty, !seriesKey.isEmpty, seen.insert(seriesKey).inserted else { continue }
        let isRelated = !key.isEmpty && (seriesKey == key || (min(seriesKey.count, key.count) >= 3 && (key.contains(seriesKey) || seriesKey.contains(key))))
        if isRelated { related.append(name) } else { others.append(name) }
    }
    return related + others
}


// MARK: - 0.10 参加者一覧の読み取り（ツイプラ・note などの画面・文章）

/// 読み取った行がどの欄か。参加者だけを最初から選び、興味あり・不参加は選ばない。
enum GiriParticipantSection: String {
    /// 0.36：reserve はキャンセル待ち・補欠（リザーバーと同じ。生大喜利ではリザーバーに入れる）。
    case participants, interested, other, reserve
    var title: String {
        switch self {
        case .participants: return "参加者"
        case .interested: return "興味あり"
        case .other: return "不参加・キャンセル待ちなど"
        case .reserve: return "キャンセル待ち・補欠（リザーバー）"
        }
    }
}

struct GiriParticipantCandidate: Identifiable, Equatable {
    var id: Int
    /// 読み取った元の文字
    var source: String
    /// 追加する名前（登録済みのプレイヤーと合えばその名前）
    var name: String
    /// 照合できた登録済みのプレイヤー
    var registered: String?
    /// 名前が「…」で途中までしか読めなかった
    var truncated: Bool
    /// 先頭の1文字がアイコンの読み違いかもしれない（「Gしゆにく」の G など）
    var suspiciousPrefix: String?
    var section: GiriParticipantSection
    var included: Bool
    /// もう参加者に入っている（追加しても重ならないように、最初は選ばない）
    var alreadyAdded: Bool = false
    /// 0.36：ページ（ツイプラなど）のリンクから分かったXのID。分からない時は空。
    var handle: String = ""
}

/// 選んだ名前（同じ人は1回だけ）。
func giriSelectedParticipantNames(_ candidates: [GiriParticipantCandidate]) -> [String] {
    var seen = Set<String>()
    // 0.36：キャンセル待ち・補欠の欄はリザーバーに入れる（giriSelectedReserveNames）。
    return candidates.filter { $0.included && $0.section != .reserve }.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty && seen.insert(giriOCRNameKey($0)).inserted }
}

/// 0.36：キャンセル待ち・補欠の欄で選んだ人（ページの順＝繰り上がる順）。
func giriSelectedReserveNames(_ candidates: [GiriParticipantCandidate]) -> [String] {
    var seen = Set<String>()
    return candidates.filter { $0.included && $0.section == .reserve }.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty && seen.insert(giriOCRNameKey($0)).inserted }
}

/// 0.36：参加者の欄は今の参加者と、キャンセル待ち・補欠の欄は今の参加者・リザーバーと比べて「追加済み」にする。
func giriMarkingAlreadyAdded(_ candidates: [GiriParticipantCandidate], participants: [String], reserves: [String]) -> [GiriParticipantCandidate] {
    let inParticipants = giriMarkingAlreadyAdded(candidates, existing: participants)
    let inRoster = giriMarkingAlreadyAdded(candidates, existing: participants + reserves)
    return candidates.indices.map { candidates[$0].section == .reserve ? inRoster[$0] : inParticipants[$0] }
}

/// 今の参加者と同じ人（読み違いの吸収込み）を「追加済み」にして、最初は選ばない。
func giriMarkingAlreadyAdded(_ candidates: [GiriParticipantCandidate], existing: [String]) -> [GiriParticipantCandidate] {
    let keys = Set(existing.map(giriOCRNameKey).filter { !$0.isEmpty })
    guard !keys.isEmpty else { return candidates }
    return candidates.map { candidate in
        var value = candidate
        if keys.contains(giriOCRNameKey(candidate.name)) {
            value.alreadyAdded = true
            value.included = false
        }
        return value
    }
}

/// 照合用の名前：読み（ひらがな）・小書き文字・記号・空白の違いを吸収する。
func giriOCRNameKey(_ value: String) -> String {
    // 0.26：漢数字の「一」と伸ばし棒の「ー」は読み違えやすいので、同じ文字として比べる（金田一 ↔ 金田ー）。
    let small: [Character: Character] = ["ぁ": "あ", "ぃ": "い", "ぅ": "う", "ぇ": "え", "ぉ": "お", "っ": "つ",
                                         "ゃ": "や", "ゅ": "ゆ", "ょ": "よ", "ゎ": "わ", "ゕ": "か", "ゖ": "け",
                                         "一": "ー", "ｰ": "ー"]
    let ignored = Set("・･.。、,，-‐－―—~〜…‥()（）[]［］「」『』【】!！?？:：;；'\"’”*＊#＃@＠_")
    return String(playerSearchKey(value).compactMap { character -> Character? in
        if character.isWhitespace || ignored.contains(character) { return nil }
        return small[character] ?? character
    })
}

/// 0.29：名前の文字（ひらがな・カタカナ・漢字）か。
func giriIsNameLetter(_ character: Character) -> Bool {
    character.unicodeScalars.contains { scalar in
        (0x3041...0x30FF).contains(scalar.value) || (0x4E00...0x9FFF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value)
    }
}

/// 2つの名前の近さ（0〜1）。文字の置き換え・抜け・増えを1文字ずつ数える。
func giriNameSimilarity(_ first: String, _ second: String) -> Double {
    let a = Array(first), b = Array(second)
    guard !a.isEmpty, !b.isEmpty else { return 0 }
    var previous = Array(0...b.count)
    for i in 1...a.count {
        var current = [i] + Array(repeating: 0, count: b.count)
        for j in 1...b.count {
            current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
        }
        previous = current
    }
    return 1 - Double(previous[b.count]) / Double(max(a.count, b.count))
}

/// 登録済みのプレイヤーと照合する。完全一致 → 先頭のアイコンの読み違いを除いて一致 →
/// 「…」で切れた名前の前方一致 → 読み違い1〜2文字まで（3文字以上の名前だけ）。候補が1人に決まる時だけ返す。
func giriMatchRegisteredName(_ text: String, truncated: Bool = false, known: [String]) -> String? {
    let key = giriOCRNameKey(text)
    guard !key.isEmpty else { return nil }
    var seen = Set<String>()
    let index = known.compactMap { name -> (String, String)? in
        let normalized = giriOCRNameKey(name)
        guard !normalized.isEmpty, seen.insert(normalized).inserted else { return nil }
        return (name, normalized)
    }
    if let hit = index.first(where: { $0.1 == key }) { return hit.0 }
    // 0.26：名前の後ろに付けた「(〇〇)」「【〇〇】」などを外した名前が登録されていれば、その人にする。
    let base = giriNameWithoutTrailingNote(text)
    if base != text, let hit = index.first(where: { $0.1 == giriOCRNameKey(base) && !$0.1.isEmpty }) { return hit.0 }
    // 0.29：登録した名前がそのまま入っている時（名前の前後に絵文字・記号・「大喜利垢」などを付けた人）は、その人にする。
    // 1文字だけ多い（「はるかぜ」と「はるか」）時は別の人のことがあるので、余りが記号だけの時に限る。
    if let hit = index.filter({ $0.1.count >= 2 && $0.1 != key && key.contains($0.1) }).max(by: { $0.1.count < $1.1.count }),
       let range = key.range(of: hit.1) {
        var leftover = key
        leftover.removeSubrange(range)
        let letters = leftover.filter(giriIsNameLetter)
        if leftover.count >= 2 || letters.isEmpty { return hit.0 }
    }
    for drop in 1...2 where key.count - drop >= 2 {
        let rest = String(key.dropFirst(drop))
        if let hit = index.first(where: { $0.1 == rest }) { return hit.0 }
    }
    if truncated {
        // 「…」で切れた名前（ツイプラの長い名前など）：登録名の前方と比べる。先頭のアイコンの読み違いは2文字まで除く。
        // 候補が複数ある時は、先に並んだ名前（よく出る人）を選ぶ。
        for drop in 0...2 where key.count - drop >= 2 {
            let rest = String(key.dropFirst(drop))
            if let hit = index.first(where: { $0.1.count > rest.count && $0.1.hasPrefix(rest) }) { return hit.0 }
        }
        // 切れた部分にも読み違いがある時は、登録名の先頭の同じ長さと比べる（3文字以上）。
        if key.count >= 3 {
            var best: (name: String, score: Double)? = nil
            for entry in index where entry.1.count > key.count {
                let score = giriNameSimilarity(key, String(entry.1.prefix(key.count)))
                if score >= 0.75 && score > (best?.score ?? 0) { best = (entry.0, score) }
            }
            if let best { return best.name }
        }
    }
    guard key.count >= 3, !key.allSatisfy(\.isNumber) else { return nil }
    // 読み違い1〜2文字。同じくらい近い名前が複数ある時は、先に並んだ名前（よく出る人）。
    var best: (name: String, score: Double)? = nil
    for entry in index where entry.1.count >= 3 {
        let score = giriNameSimilarity(key, entry.1)
        if score >= 0.75 && score > (best?.score ?? 0) + 0.0001 { best = (entry.0, score) }
    }
    return best?.name
}

/// 欄の見出し（「参加者（15人／定員15人）」「興味あり（5人）」「不参加（0人）」など）。
/// 見出しは短く、語のすぐ後が人数・括弧・「一覧」などの時だけ（説明文の「キャンセル待ちはないので…」は見出しにしない）。
func giriParticipantHeader(_ text: String) -> GiriParticipantSection? {
    let value = text.replacingOccurrences(of: #"\s"#, with: "", options: .regularExpression)
    guard value.count <= 24, !value.contains("プロフィール") else { return nil }
    let tail = #"([（(［\[]|[0-9０-９]|一覧|リスト|[:：]|$)"#
    if value.range(of: #"^(参加者|参加予定者?|参加メンバー|エントリー者?|出場者)"# + tail, options: .regularExpression) != nil { return .participants }
    if value.range(of: #"^(興味あり|気になる)"# + tail, options: .regularExpression) != nil { return .interested }
    // 0.36：キャンセル待ち・補欠はリザーバーと同じ（生大喜利ではリザーバーに入れる）。
    if value.range(of: #"^(キャンセル待ち|補欠|リザーバー)"# + tail, options: .regularExpression) != nil { return .reserve }
    if value.range(of: #"^(不参加)"# + tail, options: .regularExpression) != nil { return .other }
    return nil
}

/// 0.25：ページに書いてある参加者の人数（「参加者（30人／定員30人）」「参加者 30人」）。
/// 見出しの人数が次の行に分かれた時（「参加者（30」「人／定員…」）も読む。
func giriListedParticipantCount(_ texts: [String]) -> Int? {
    for (index, raw) in texts.enumerated() where giriParticipantHeader(raw) == .participants {
        let value = giriHalfwidthDigits(raw)
        if let match = value.range(of: #"[0-9]+(?=\s*人)"#, options: .regularExpression) ?? value.range(of: #"[0-9]+"#, options: .regularExpression),
           let count = Int(value[match]) { return count }
        if index + 1 < texts.count {
            let next = giriHalfwidthDigits(texts[index + 1])
            if let match = next.range(of: #"^[（(]?\s*[0-9]+(?=\s*人)"#, options: .regularExpression) {
                let digits = next[match].filter(\.isNumber)
                if let count = Int(digits) { return count }
            }
        }
    }
    return nil
}

/// 一覧の終わり（ボタン・コメント欄など）。
func giriParticipantListEnds(_ text: String) -> Bool {
    let value = text.replacingOccurrences(of: #"\s"#, with: "", options: .regularExpression)
    let markers = ["参加者プロフィール", "名前をID表示", "コメント", "ログインしてコメント", "イベント詳細", "参加をやめる", "シェアする"]
    return markers.contains { value.contains($0) }
}

/// 名前ではない行（時刻・電波・URL・人数・案内文など）。
func giriIsParticipantNoise(_ text: String) -> Bool {
    let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if value.isEmpty { return true }
    if value.count == 1, let scalar = value.unicodeScalars.first, !CharacterSet.letters.contains(scalar) || scalar.isASCII { return true }
    // 名前としては長すぎる行（説明文・案内文）。
    if value.replacingOccurrences(of: #"\s"#, with: "", options: .regularExpression).count > 24 { return true }
    let patterns = [#"^[0-9０-９]{1,2}[:：][0-9０-９]{2}$"#, #"(?i)^(https?://|www\.)"#, #"(?i)[a-z0-9-]+\.(jp|com|net|me|org)(/|$)"#,
                    #"^[（(]?[0-9０-９]+\s*人[)）]?$"#, #"(?i)(^|\s)[345]G(\s|$)|LTE|Wi-?Fi"#,
                    #"ログイン|ツイート|フォロー|ありません|しますか|定員|参加する$"#,
                    // 日付・時刻の範囲・金額・人数（「2025/11/18」「18:00〜21:15」「500円」「15名」）
                    #"[0-9０-９]{4}\s*[年/／.]\s*[0-9０-９]{1,2}|[0-9０-９]{1,2}\s*月\s*[0-9０-９]{1,2}\s*日"#,
                    #"[0-9０-９]{1,2}[:：][0-9０-９]{2}\s*[〜~～\-－−ー]"#, #"[0-9０-９,，]+\s*円|[0-9０-９]+\s*名"#,
                    // 「《日時》」「【場所】」のような見出し、「場所：」のような項目名
                    #"^[《【\[［〈<].*[》】\]］〉>]$"#, #"^(日時|日程|場所|会場|定員|参加費|料金|持ち物|開場|開演|内容|概要|注意事項|ルール)\s*[:：]"#,
                    // 交通案内・案内文・広告・ページのボタン
                    #"徒歩\s*[0-9０-９]|駅\s*(から|より)?\s*徒歩|「[^」]+」駅"#, #"(します|しません|ください|ません|ました|でした|します。)$|。$"#,
                    #"(?i)インストール|キャンペーン|今すぐ|詳しくはこちら|カレンダー登録|で送る|でシェア|\bviews?\b"#,
                    // 0.36：一覧の下のリンク（「名簿印刷用ページを開く」など）。
                    #"(ページ|一覧|名簿)を(開く|見る)$"#]
    return patterns.contains { value.range(of: $0, options: .regularExpression) != nil }
}

/// 0.26：名前の後ろに付けた括弧書き（「しゅにく(大喜利)」「しゅにく【告知】」）を外した名前。括弧がなければそのまま。
func giriNameWithoutTrailingNote(_ text: String) -> String {
    let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let range = value.range(of: #"\s*[（(\[［【〔「『][^（(\[［【〔「『）)\]］】〕」』]*[）)\]］】〕」』]$"#, options: .regularExpression) else { return value }
    let base = String(value[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    return base.isEmpty ? value : base
}

/// 名前の前に付いたアイコンの読み違い（●・◆・①・「(」など）と、末尾の「…」を外す。
func giriCleanParticipantText(_ raw: String) -> (name: String, truncated: Bool) {
    var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    var truncated = false
    // 0.30：ツイプラの「…」「......」「．．．」など、点の並びで切れた名前（空白や点の種類が混ざっても）。
    if let range = value.range(of: #"[\s　]*(?:[…‥⋯]|[・･•·∙.．。]{2,}|[.．][\s　]+[.．])[…‥⋯・･•·∙.．。\s　]*$"#, options: .regularExpression) {
        value.removeSubrange(range)
        truncated = true
    }
    // 「?」のアイコン（運営が入れた人など）は名前の一部ではないので外す。
    value = value.replacingOccurrences(of: #"^[\s・･•●○◎◆◇■□▲△▼▽★☆※＊*\-－—―~〜～凸(（\[［「『【①-⓿❶-➓?？]+"#, with: "", options: .regularExpression)
    // アイコンが英数字1文字に読まれて、空白をはさんで名前が続く（「1 3104」「G しゅにく」）。
    if let range = value.range(of: #"^[A-Za-z0-9Ａ-Ｚａ-ｚ０-９]\s+(?=\S)"#, options: .regularExpression) { value.removeSubrange(range) }
    if !value.contains("(") && !value.contains("（") {
        value = value.replacingOccurrences(of: #"[)）]+$"#, with: "", options: .regularExpression)
    }
    // 0.26：Xの名前の後ろに付けた「@〇〇」（告知・所属など）は名前ではないので外す（「@」で始まる名前はそのまま）。
    if let range = value.range(of: #"\s*[@＠][^@＠]*$"#, options: .regularExpression) {
        let base = String(value[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        if !base.isEmpty { value = base }
    }
    return (value.trimmingCharacters(in: .whitespacesAndNewlines), truncated)
}

/// 欄ごとに分けた行から候補を作る（同じ人は最初の1回だけ）。
/// stripsIconLetter：画面の読み取りだけ、名前の前のアイコンが英数字1文字に読まれたものを外す（貼り付けた文章にはアイコンがない）。
func giriParticipantCandidates(entries: [(text: String, section: GiriParticipantSection)], known: [String], stripsIconLetter: Bool = false) -> [GiriParticipantCandidate] {
    var seen = Set<String>()
    var output: [GiriParticipantCandidate] = []
    for entry in entries {
        let source = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        // 見出し・一覧の終わりのボタン（「名前をID表示に」など）は名前にしない。
        guard !giriIsParticipantNoise(source), giriParticipantHeader(source) == nil, !giriParticipantListEnds(source) else { continue }
        let cleaned = giriCleanParticipantText(source)
        guard !cleaned.name.isEmpty, !giriIsParticipantNoise(cleaned.name) else { continue }
        var text = cleaned.name
        var registered = giriMatchRegisteredName(text, truncated: cleaned.truncated, known: known)
        // アイコンが英数字1文字に読まれた（「2守」「Gしゅにく」）時は、確認画面に出さずにここで外す。
        let scalars = Array(text.unicodeScalars)
        if stripsIconLetter, registered == nil, scalars.count >= 2, scalars[0].isASCII, CharacterSet.letters.union(.decimalDigits).contains(scalars[0]), !scalars[1].isASCII {
            text = String(text.dropFirst())
            registered = giriMatchRegisteredName(text, truncated: cleaned.truncated, known: known)
        }
        let name = registered ?? text
        let candidate = GiriParticipantCandidate(id: output.count, source: source, name: name, registered: registered,
                                                 truncated: cleaned.truncated && registered == nil, suspiciousPrefix: nil,
                                                 section: entry.section, included: entry.section == .participants || entry.section == .reserve)
        guard seen.insert(giriOCRNameKey(name)).inserted else {
            // 0.25.1：同じ人が「参加者」と「興味あり」などの両方にいる時（運営が参加者に入れた人が
            // 興味ありも押している時など）は、参加者として残す（画面の上にある欄を優先しない）。
            if entry.section == .participants,
               let index = output.firstIndex(where: { giriOCRNameKey($0.name) == giriOCRNameKey(name) && $0.section != .participants }) {
                output.remove(at: index)
                output.append(candidate)
            }
            continue
        }
        output.append(candidate)
    }
    // 入れ替えた後も、ID は並び順の番号にする。
    return output.enumerated().map { index, candidate in
        var value = candidate
        value.id = index
        return value
    }
}

/// 貼り付けた文章：見出しがあれば欄ごとに分け、なければ全部を参加者として読む。
func giriParticipantCandidates(text: String, known: [String]) -> [GiriParticipantCandidate] {
    let lines = text.components(separatedBy: .newlines).flatMap { line -> [String] in
        line.range(of: #"[、,，\t]"#, options: .regularExpression) == nil ? [line] : line.components(separatedBy: CharacterSet(charactersIn: "、,，\t"))
    }
    guard lines.contains(where: { giriParticipantHeader($0) != nil }) else {
        return giriParticipantCandidates(entries: lines.map { ($0, .participants) }, known: known)
    }
    var section: GiriParticipantSection? = nil
    var entries: [(text: String, section: GiriParticipantSection)] = []
    // 「参加者」の見出しがあれば、そこから読む（上の説明文・ボタンは使わない）。
    let start = lines.firstIndex { giriParticipantHeader($0) == .participants } ?? 0
    for line in lines[start...] {
        if let header = giriParticipantHeader(line) { section = header; continue }
        if giriParticipantListEnds(line) { section = nil; continue }
        if let section { entries.append((line, section)) }
    }
    return giriParticipantCandidates(entries: entries, known: known)
}

/// 画面の読み取り：見出しの位置から欄（列）を分け、見出しより下・一覧の終わりより上の行だけを使う。
/// 見出しがない画像は、上から順に全部を参加者として読む。
func giriParticipantCandidates(lines: [GiriOCRLine], known: [String]) -> [GiriParticipantCandidate] {
    let sorted = giriReadingOrder(lines)
    let allHeaders = sorted.compactMap { line in giriParticipantHeader(line.text).map { (line: line, section: $0) } }
    // 「参加者」の見出しから読む。それより上（説明文・「興味あり」「不参加」のボタンなど）は使わない。
    guard let firstHeader = allHeaders.first(where: { $0.section == .participants }) ?? allHeaders.first else {
        return giriParticipantCandidates(entries: sorted.map { ($0.text, .participants) }, known: known, stripsIconLetter: true)
    }
    let rowTolerance = max(0.006, firstHeader.line.height * 0.7)
    let headers = allHeaders.filter { $0.line.midY >= firstHeader.line.midY - rowTolerance }
    let end = sorted.first { $0.midY > firstHeader.line.midY && giriParticipantListEnds($0.text) }?.midY ?? .infinity
    var entries: [(text: String, section: GiriParticipantSection)] = []
    for line in sorted where line.midY > firstHeader.line.midY && line.midY < end && giriParticipantHeader(line.text) == nil {
        // 欄は位置で決める（アイコンの形では決めない）：同じ列にある見出しのうち、すぐ上のもの。
        // 同じ列に見出しがなければ、横の位置がいちばん近い見出し。
        let above = headers.filter { $0.line.midY < line.midY }
        // 0.25：左端が分かる時は、列の始まり（見出しの左端）で分ける。長い名前や「？」のアイコンで
        // 中央がずれても、その列の見出しより左に出ることはないので、隣の欄に入らない。
        if let left = line.minX, above.allSatisfy({ $0.line.minX != nil }) {
            let starts = above.filter { ($0.line.minX ?? 0) <= left + 0.04 }
            let rightmost = starts.map { $0.line.minX ?? 0 }.max()
            if let rightmost, let column = starts.filter({ abs(($0.line.minX ?? 0) - rightmost) < 0.02 }).max(by: { $0.line.midY < $1.line.midY }) {
                entries.append((line.text, column.section))
                continue
            }
        }
        guard let nearest = above.map({ abs($0.line.midX - line.midX) }).min() else { continue }
        let sameColumn = above.filter { abs($0.line.midX - line.midX) <= nearest + 0.08 }
        guard let column = sameColumn.max(by: { $0.line.midY < $1.line.midY }) else { continue }
        entries.append((line.text, column.section))
    }
    return giriParticipantCandidates(entries: entries, known: known, stripsIconLetter: true)
}

// MARK: - イベントページの読み取り（生大喜利）

/// 縦に分けて読み取った画面の行をまとめる：重なった部分で2回読んだ同じ行は1つにする。
func giriMergeTileLines(_ lines: [GiriOCRLine]) -> [GiriOCRLine] {
    let sorted = lines.sorted { abs($0.midY - $1.midY) < 0.002 ? $0.midX < $1.midX : $0.midY < $1.midY }
    var output: [GiriOCRLine] = []
    for line in sorted {
        let key = line.text.replacingOccurrences(of: #"\s"#, with: "", options: .regularExpression)
        guard !key.isEmpty else { continue }
        // 0.30：縦に長い画面では行の間が狭いので、同じ行かどうかは文字の高さで比べる。
        let tolerance = line.height > 0 ? line.height * 0.8 : 0.004
        let duplicate = output.contains { other in
            abs(other.midY - line.midY) < tolerance && abs(other.midX - line.midX) < 0.05
                && other.text.replacingOccurrences(of: #"\s"#, with: "", options: .regularExpression) == key
        }
        if !duplicate { output.append(line) }
    }
    return output
}

/// 時刻（日付なし）。会の日付と組み合わせて使う。
struct GiriClock: Equatable {
    var hour: Int
    var minute: Int
}

/// イベントページの画面から読み取った基本情報と参加者。反映する前に確認する。
struct GiriEventPageDraft: Equatable, Identifiable {
    var id = UUID().uuidString
    var title = ""
    var date: Date? = nil
    var opens: GiriClock? = nil
    var start: GiriClock? = nil
    var end: GiriClock? = nil
    var venue = ""
    var venueRoom = ""
    var organizer = ""
    /// 0.30：説明に書いてある共催。
    var coOrganizers: [String] = []
    var fee: Int? = nil
    var participants: [GiriParticipantCandidate] = []
    /// 0.25：ページに書いてある参加者の人数（読み取った人数と比べる）。
    var listedParticipantCount: Int? = nil
    /// 0.28：ページの書き方から推した会の種類（"tournament"・"kumite"・"project"・"show"。分からなければ nil）。
    var meetingKind: String? = nil
    /// 0.29：タッグ・チーム戦（大会の時）。分からなければ nil。
    var tournamentFormat: TournamentFormat? = nil
    /// 0.30：即席タッグ・チーム戦（当日にチームを分ける）。確認画面で選ぶ。
    var impromptuTeams = false
    /// 0.30.1：チームの人数（タッグは2人、「3人1組」などから）。分からなければ nil。
    var teamSize: Int? = nil
    /// 0.31：道具（ペン・スケッチブックなど）を持っていく必要があるか。分からなければ nil。
    var needsTools: Bool? = nil
    /// 0.29：説明やコメントに書いてあるチーム（タッグ）の名前とメンバー。
    var teams: [GiriEventPageTeam] = []
    /// 0.29：説明に書いてある大会のルール（段階など）。読めなければ nil。
    var rule: GiriRule? = nil
    var recognizedText = ""
    /// 0.36：URLから読んだ時のページのURL（画面の読み取りでは空）。
    var sourceURL = ""
    /// 0.36：会が終わるまで、会を開いた時にページの参加者の増減を確かめる（URLから読んだ時だけ）。
    var watchesParticipants = true
    /// 一覧から開いた時だけ、本人の参加状況を確認する。自動保存はしない。
    var scheduleStatus: GiriScheduleStatus? = nil
    var allowsScheduleReserve = true

    var hasBasicInfo: Bool {
        !title.isEmpty || date != nil || opens != nil || start != nil || end != nil || !venue.isEmpty || !organizer.isEmpty || fee != nil || !coOrganizers.isEmpty
    }
}

func giriClockDate(_ clock: GiriClock, on day: Date, calendar: Calendar = .current) -> Date? {
    calendar.date(bySettingHour: clock.hour, minute: clock.minute, second: 0, of: day)
}

/// 全角の数字・コロン・スラッシュを半角にする（ほかの文字は変えない）。
func giriHalfwidthDigits(_ text: String) -> String {
    String(text.map { character -> Character in
        guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first else { return character }
        switch scalar.value {
        case 0xFF10...0xFF19: return UnicodeScalar(scalar.value - 0xFEE0).map(Character.init) ?? character
        case 0xFF1A: return ":"
        case 0xFF0F: return "/"
        default: return character
        }
    })
}

func giriRegexGroups(_ pattern: String, in text: String) -> [[String]] {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
    let range = NSRange(text.startIndex..., in: text)
    return regex.matches(in: text, range: range).map { match in
        (0..<match.numberOfRanges).map { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }
}

/// 行の最初の日付。年がない時は、今日から見て近い年（60日以上前なら来年）にする。
func giriEventPageDate(_ raw: String, now: Date, calendar: Calendar = .current) -> Date? {
    let text = giriHalfwidthDigits(raw)
    if let groups = giriRegexGroups(#"(20[0-9]{2})\s*[年/.\-]\s*([0-9]{1,2})\s*[月/.\-]\s*([0-9]{1,2})"#, in: text).first,
       let year = Int(groups[1]), let month = Int(groups[2]), let day = Int(groups[3]) {
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }
    let monthDay = giriRegexGroups(#"([0-9]{1,2})\s*月\s*([0-9]{1,2})\s*日"#, in: text).first
        ?? giriRegexGroups(#"(?<![0-9/])([0-9]{1,2})/([0-9]{1,2})(?=\s*[(（\[［])"#, in: text).first
    guard let groups = monthDay, let month = Int(groups[1]), let day = Int(groups[2]), (1...12).contains(month), (1...31).contains(day) else { return nil }
    let year = calendar.component(.year, from: now)
    guard let candidate = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
    if candidate < now.addingTimeInterval(-60 * 86400) {
        return calendar.date(from: DateComponents(year: year + 1, month: month, day: day))
    }
    return candidate
}

private let giriClockPattern = #"([0-9]{1,2})\s*(?::\s*([0-9]{2})|時\s*(?:([0-9]{1,2})\s*分|(半))?)"#

private func giriClock(_ groups: [String], offset: Int) -> GiriClock? {
    guard let hour = Int(groups[offset]), (0...29).contains(hour) else { return nil }
    let minute: Int
    if let value = Int(groups[offset + 1]) { minute = value }
    else if let value = Int(groups[offset + 2]) { minute = value }
    else if !groups[offset + 3].isEmpty { minute = 30 }
    else { minute = 0 }
    guard (0...59).contains(minute) else { return nil }
    return GiriClock(hour: hour, minute: minute)
}

/// 1行の時刻の読み取り。「18:15開場」「開場 18:15」「18:45〜21:00」の形に対応する。
struct GiriEventPageTimes: Equatable {
    var opens: GiriClock? = nil
    var start: GiriClock? = nil
    var end: GiriClock? = nil
    var teardown: GiriClock? = nil
    var rangeStart: GiriClock? = nil
    var rangeEnd: GiriClock? = nil
    var lone: [GiriClock] = []
}

func giriEventPageTimes(_ raw: String) -> GiriEventPageTimes {
    var text = giriHalfwidthDigits(raw)
    var output = GiriEventPageTimes()
    let labels = #"(開場|開演|開始|終了|終演|撤収|(?i:\bopen\b|\bstart\b|\bend\b))"#
    func assign(_ label: String, _ clock: GiriClock) {
        switch label.lowercased() {
        case "開場", "open": if output.opens == nil { output.opens = clock }
        case "開演", "開始", "start": if output.start == nil { output.start = clock }
        case "終了", "終演", "end": if output.end == nil { output.end = clock }
        default: if output.teardown == nil { output.teardown = clock }
        }
    }
    // 項目名が先（「開場 18:00 開演 18:30」）か、時刻が先（「18:15開場 21:15撤収」）かを、行の最初で決める。
    let firstLabel = text.range(of: labels, options: .regularExpression)?.lowerBound
    let firstClock = text.range(of: giriClockPattern, options: .regularExpression)?.lowerBound
    let labelFirst = firstLabel.map { label in firstClock.map { label < $0 } ?? false } ?? false
    let labeled = labelFirst ? labels + #"\s*[:：/]?\s*"# + giriClockPattern : giriClockPattern + #"\s*"# + labels
    for groups in giriRegexGroups(labeled, in: text) {
        if labelFirst, let clock = giriClock(groups, offset: 2) { assign(groups[1], clock) }
        if !labelFirst, let clock = giriClock(groups, offset: 1) { assign(groups[5], clock) }
    }
    text = text.replacingOccurrences(of: labeled, with: " ", options: .regularExpression)
    let range = giriClockPattern + #"\s*[〜~～\-－−ー―]\s*"# + giriClockPattern
    if let groups = giriRegexGroups(range, in: text).first {
        output.rangeStart = giriClock(groups, offset: 1)
        output.rangeEnd = giriClock(groups, offset: 5)
        text = text.replacingOccurrences(of: range, with: " ", options: .regularExpression)
    }
    for groups in giriRegexGroups(giriClockPattern, in: text) {
        if let clock = giriClock(groups, offset: 1) { output.lone.append(clock) }
    }
    return output
}

/// 「福島区民センター 306」「豊中市庄内公民館205会議室2（…）」を、会場と部屋に分ける。
/// 登録済みの会場の名前で始まる時はその名前を会場にする。
func giriSplitVenueRoom(_ raw: String, venues: [String]) -> (venue: String, room: String) {
    var text = raw.replacingOccurrences(of: #"[（(][^）)]*[）)]?"#, with: " ", options: .regularExpression)
    text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return ("", "") }
    let compact = playerSearchKey(text)
    let registered = venues.filter { !$0.isEmpty && compact.hasPrefix(playerSearchKey($0)) }.max { $0.count < $1.count }
    if let registered {
        let rest = String(text.dropFirst(min(text.count, registered.count))).trimmingCharacters(in: .whitespacesAndNewlines)
        if playerSearchKey(String(text.prefix(registered.count))) == playerSearchKey(registered) { return (registered, rest) }
    }
    // 0.29：登録した会場の名前が途中にある時（前に施設の運営名などが付いた時）も、その会場にする。
    if let inside = venues.filter({ playerSearchKey($0).count >= 2 && compact.contains(playerSearchKey($0)) }).max(by: { $0.count < $1.count }),
       let range = text.range(of: inside) {
        return (inside, String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines))
    }
    // 施設名の終わり（センター・公民館・会館など）の後ろを部屋にする。部屋は空白の後か、
    // 番号・「室」「階」などで始まる・終わる時だけ（「カフェ＆バー」を分けない）。
    let facility = #"^(.*(センター|公民館|会館|市民館|区民館|コミュニティ|プラザ|ホール|会議所|ビル|カフェ|スタジオ|劇場|図書館|学習館|交流館))(\s*)(\S.*)?$"#
    if let groups = giriRegexGroups(facility, in: text).first, !groups[4].isEmpty {
        let room = groups[4].trimmingCharacters(in: .whitespaces)
        let roomLike = !groups[3].isEmpty || room.first?.isNumber == true
            || room.range(of: #"室|ルーム|階|ホール|スペース|ステージ|[0-9]F$"#, options: .regularExpression) != nil
        if roomLike { return (groups[1].trimmingCharacters(in: .whitespaces), room) }
    }
    // 「会場 306」のように、最後の語が部屋番号・部屋名。
    if let groups = giriRegexGroups(#"^(.+?)\s+([0-9]{2,4}[A-Za-z号]?室?|\S*(室|ルーム|ホール|階))$"#, in: text).first {
        return (groups[1], groups[2])
    }
    return (text, "")
}

/// 説明文の始まり（「詳細」「概要」の見出し、【】《》で囲んだ見出し）。会の名前はこれより前で探す。
func giriIsEventPageSectionStart(_ raw: String) -> Bool {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if ["詳細", "概要", "内容", "イベント詳細"].contains(text) { return true }
    return text.range(of: #"^[【《［\[〈<]"#, options: .regularExpression) != nil
}

/// 項目名（「場所：」「《場所》」「【参加費】」）。値が同じ行にあれば返す。
private func giriEventPageLabel(_ raw: String, names: String) -> (matched: Bool, value: String) {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    // 0.36：「◎場所」「■参加費」「・会場：」のように、項目名の前の記号も見出しの印として読む。
    let pattern = #"^[《【\[［〈<(（◎●○■□◆◇★☆▼▽▶►・]?\s*"# + names + #"\s*[》】\]］〉>)）]?\s*(?:[:：]\s*(.*)|\s+(.*)|$)"#
    guard let groups = giriRegexGroups(pattern, in: text).first else { return (false, "") }
    let value = (groups[2].isEmpty ? groups[3] : groups[2]).trimmingCharacters(in: .whitespacesAndNewlines)
    return (true, value)
}

private func giriIsEventPageNoise(_ text: String) -> Bool {
    let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if value.count < 2 { return true }
    // 0.33：ページのボタン・タグのような表示（道順・もっと見る・参加者プロフィールなど）も使わない。
    return value.range(of: #"(?i)\bviews?\b|シェア|で送る|カレンダー登録|ログイン|^https?://|\.(jp|com|net)\b|^[0-9:\s]+$|LTE|[345]G$|道順を調べる|もっと見る|参加者プロフィール|名前をID表示|参加しますか|^(広告|PR|AD)$"#, options: .regularExpression) != nil
}

/// 0.33：イベントページの下の、そのサイトのほかのイベントの一覧・案内（「近日開催のイベント」「みんなのイベント」・著作権表示など）。
/// ここから下はこの会の内容ではないので読まない（ほかの会の名前・日付・主催・「タッグ」などを読まないように）。
func giriIsEventPageFooter(_ raw: String) -> Bool {
    let value = raw.replacingOccurrences(of: #"\s"#, with: "", options: .regularExpression)
    guard !value.isEmpty, value.count <= 40 else { return false }
    let patterns = [#"^(近日開催|開催予定|新着|人気|注目|おすすめ|オススメ|関連|その他|他|ほか|最近)の?イベント(一覧)?$"#,
                    #"^(みんなのイベント|地図から探す|使い方ガイド|イベントを探す|イベントを作る|イベントを作成|利用規約|プライバシーポリシー|お問い合わせ)$"#,
                    #"^(©|\(c\)|Copyright)"#, #"(サービス|アプリ).*「[^」]+」について$"#]
    return patterns.contains { value.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
}

/// イベントページの画面（ツイプラなど）から、会の名前・日付・時刻・会場・主催・参加費・参加者を読む。
/// 特定のサイトの決まった位置ではなく、日付の近くの大きい文字・項目名・時刻の書き方から判断する。
func giriEventPageDraft(lines: [GiriOCRLine], known: [String], venues: [String], organizers: [String] = [],
                        venueRooms: [String: [String]] = [:], venueAddresses: [String: String] = [:],
                        now: Date = Date(), calendar: Calendar = .current) -> GiriEventPageDraft {
    let ordered = giriReadingOrder(lines)
    // 0.33：ページの下のほかのイベントの一覧・案内から下は読まない（参加者の見出しか日付より下にある時だけ）。
    let footerTop: Double = {
        let above = ordered.first { giriParticipantHeader($0.text) == .participants }?.midY
            ?? ordered.first { giriEventPageDate($0.text, now: now, calendar: calendar) != nil }?.midY ?? 0
        return ordered.first { $0.midY > above && giriIsEventPageFooter($0.text) }?.midY ?? .infinity
    }()
    let sorted = ordered.filter { $0.midY < footerTop }
    let lines = lines.filter { $0.midY < footerTop }
    var draft = GiriEventPageDraft()
    draft.recognizedText = sorted.map(\.text).joined(separator: "\n")
    // イベントページの参加者は「参加者」などの見出しの下だけ（見出しがなければ説明文を名前にしない）。
    let hasParticipantHeader = sorted.contains { giriParticipantHeader($0.text) != nil }
    draft.participants = hasParticipantHeader ? giriParticipantCandidates(lines: lines, known: known) : []
    draft.listedParticipantCount = giriListedParticipantCount(sorted.map(\.text))
    // 基本情報は参加者の欄より上だけから読む（下のコメント欄の時刻などを使わない）。
    let listTop = sorted.first { giriParticipantHeader($0.text) == .participants }?.midY ?? .infinity
    let info = sorted.filter { $0.midY < listTop }

    // 日付：最初に出てくる日付（ページの見出しの日付）。
    let dateIndex = info.firstIndex { giriEventPageDate($0.text, now: now, calendar: calendar) != nil }
    if let dateIndex { draft.date = giriEventPageDate(info[dateIndex].text, now: now, calendar: calendar) }

    // 会の名前：日付のすぐ後の行（タグ・ボタンより大きい文字）。説明文の見出し（【】《》・「詳細」）より前だけを見る。
    let titleIndex: Int? = {
        var window: [Int] = []
        let first = dateIndex.map { $0 + 1 } ?? 0
        for index in first..<min(info.count, first + 6) {
            if giriIsEventPageSectionStart(info[index].text) { break }
            window.append(index)
        }
        let candidates = window.filter { index in
            let text = info[index].text
            return !giriIsEventPageNoise(text) && giriEventPageDate(text, now: now, calendar: calendar) == nil
                && text.unicodeScalars.contains { !$0.isASCII } && giriParticipantHeader(text) == nil
        }
        // 日付と同じくらいの大きさの最初の行。分からなければ一番大きい行。
        if let dateIndex, info[dateIndex].height > 0,
           let near = candidates.first(where: { info[$0].height >= info[dateIndex].height * 0.75 }) { return near }
        guard let tallest = candidates.map({ info[$0].height }).max() else { return nil }
        return candidates.first { info[$0].height >= tallest * 0.9 }
    }()
    // 0.30：折り返したタイトル（同じ大きさで続く行）はまとめて1つの名前にする。
    var titleBlock: [Int] = titleIndex.map { [$0] } ?? []
    /// relaxed：後ろへ続く行は、文字の高さの読み違い（かな・カタカナだけの行は低く読まれる）と行間を広めに見る。
    func continuesTitle(_ first: GiriOCRLine, _ second: GiriOCRLine, relaxed: Bool = false) -> Bool {
        guard first.height > 0, second.height > 0 else { return false }
        let ratio = min(first.height, second.height) / max(first.height, second.height)
        let gap = abs(second.midY - first.midY)
        // 縦に長い画面では位置が画像全体に対する割合なので、同じ行かどうかも文字の高さで比べる。
        return ratio >= (relaxed ? 0.7 : 0.85) && gap > max(first.height, second.height) * 0.5
            && gap <= max(first.height, second.height) * (relaxed ? 2.6 : 1.9)
    }
    if let titleIndex {
        var before = titleIndex - 1
        while before > (dateIndex ?? -1), let head = titleBlock.first, continuesTitle(info[before], info[head]),
              !giriIsEventPageNoise(info[before].text), !giriIsEventPageSectionStart(info[before].text) {
            titleBlock.insert(before, at: 0)
            before -= 1
        }
        var after = titleIndex + 1
        while after < info.count, let last = titleBlock.last, continuesTitle(info[last], info[after], relaxed: true),
              !giriIsEventPageNoise(info[after].text), !giriIsEventPageSectionStart(info[after].text),
              giriParticipantHeader(info[after].text) == nil {
            titleBlock.append(after)
            after += 1
        }
        let joined = titleBlock.map { info[$0].text.trimmingCharacters(in: .whitespacesAndNewlines) }.joined()
        draft.title = giriTrimmedEventPageTitle(joined)
    }
    let titleEnd = titleBlock.last
    let titleHeight = titleBlock.map { info[$0].height }.max() ?? 0

    // 項目名のある行（同じ行か次の行の値）。
    func labeledValue(_ names: String) -> String? {
        for (index, line) in info.enumerated() {
            let label = giriEventPageLabel(line.text, names: names)
            guard label.matched else { continue }
            if !label.value.isEmpty { return label.value }
            if let next = info[(index + 1)...].first(where: { !giriIsEventPageNoise($0.text) }) { return next.text }
        }
        return nil
    }
    if let place = labeledValue(#"(場所|会場|開催場所|会場名)"#) {
        let split = giriSplitVenueRoom(place, venues: venues)
        draft.venue = split.venue; draft.venueRoom = split.room
    }
    if let fee = labeledValue(#"(参加費|料金|入場料|参加料|エントリー費)"#) {
        let text = giriHalfwidthDigits(fee)
        if let groups = giriRegexGroups(#"([0-9][0-9,]*)\s*円"#, in: text).first { draft.fee = Int(groups[1].replacingOccurrences(of: ",", with: "")) }
        else if text.contains("無料") { draft.fee = 0 }
    }
    // 0.30：主催は、会の名前のすぐ下の短い名前（ツイプラなどのページを作った人）を優先し、
    // なければ「主催」の項目名の値にする。
    var owner: String?
    if let titleEnd {
        let nearby = info[(titleEnd + 1)...].prefix(4).prefix { !giriIsEventPageSectionStart($0.text) }
        // 0.30.1：ページを作った人の名前はタイトルより小さい字。タイトルと同じ大きさの行（タイトルの続き）は主催にしない。
        let following = nearby.first { line in
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return !giriIsEventPageNoise(text) && text.count <= 16 && giriEventPageDate(text, now: now, calendar: calendar) == nil
                && !giriIsParticipantNoise(text) && text.range(of: #"[。、：:]"#, options: .regularExpression) == nil
                && (titleHeight == 0 || line.height == 0 || line.height < titleHeight * 0.8)
        }
        if let following {
            let cleaned = giriCleanParticipantText(following.text).name
            if !cleaned.isEmpty { owner = giriMatchRegisteredName(cleaned, known: organizers) ?? cleaned }
            // タイトルと同じ大きさで主催の名前より上にある行は、タイトルの続き（行間が広くて続きと見なせなかった行）。
            if titleHeight > 0 {
                let rest = nearby.prefix { $0 != following }.filter { $0.height >= titleHeight * 0.8 && !giriIsEventPageNoise($0.text) }
                if !rest.isEmpty {
                    let joined = (titleBlock.map { info[$0].text } + rest.map(\.text)).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.joined()
                    draft.title = giriTrimmedEventPageTitle(joined)
                }
            }
        }
    }
    if let owner {
        draft.organizer = owner
    } else if let host = labeledValue(#"(主催|主催者|運営)"#) {
        draft.organizer = giriMatchRegisteredName(host, known: organizers) ?? host
    }
    // 0.30：説明に書いてある共催（「共催：A・B」「Aさんとの共催」など）。
    draft.coOrganizers = giriEventPageCoOrganizers(info.map(\.text), known: organizers + known)
        .filter { playerSearchKey($0) != playerSearchKey(draft.organizer) }

    // 時刻：項目名つき → 「18:45〜21:00」の範囲 → 日付の行の時刻。撤収は終了が分からない時だけ。
    var times: [GiriEventPageTimes] = []
    for line in info { times.append(giriEventPageTimes(line.text)) }
    draft.opens = times.compactMap(\.opens).first
    draft.start = times.compactMap(\.start).first ?? times.compactMap(\.rangeStart).first
        ?? dateIndex.flatMap { times[$0].lone.first }
    draft.end = times.compactMap(\.end).first ?? times.compactMap(\.rangeEnd).first ?? times.compactMap(\.teardown).first
    // 0.29：会の種類は、会の名前とページの上の方（タイトルのまわり）の書き方から推す。
    // 0.33：タイトルのまわりだけにする（上のボタン・タグや広告の文で会の種類・タッグを決めない）。
    let head: String = {
        guard let first = titleBlock.first, let last = titleEnd else {
            return info.prefix(10).map(\.text).filter { !giriIsEventPageNoise($0) }.joined(separator: " ")
        }
        let upper = min(info.count, last + 4)
        return info[first..<max(first, upper)].map(\.text).filter { !giriIsEventPageNoise($0) && !giriIsEventPageSectionStart($0) }.joined(separator: " ")
    }()
    draft.meetingKind = giriInferredMeetingKind(title: draft.title + " " + head, text: info.map(\.text).joined(separator: "\n"))
    // 0.31：持ち物（道具がいるか）。
    draft.needsTools = giriEventPageNeedsTools(info.map(\.text))
    // 0.29：会場は1つなので、登録した会場の名前（なければ住所）がページのどこかにあれば、それを使う。
    if let venue = giriRegisteredVenue(in: info.map(\.text), venues: venues, addresses: venueAddresses) {
        if playerSearchKey(venue) != playerSearchKey(draft.venue) {
            draft.venue = venue
            draft.venueRoom = ""
        }
        if let room = giriRegisteredRoom(in: info.map(\.text), rooms: venueRooms[venue] ?? []) { draft.venueRoom = room }
    }
    // 0.30：タイトルの先頭に会場名が入っているページ（ツイプラの件名など）は、会場名を外す。
    if !draft.venue.isEmpty, draft.title.hasPrefix(draft.venue) {
        let rest = String(draft.title.dropFirst(draft.venue.count)).trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "　")))
        if rest.count >= 2 { draft.title = rest }
    }
    let allText = sorted.map(\.text)
    // 0.33：タイトルのまわりに「タッグ」「チーム」とある時だけ大会にする。説明の中の「チーム戦」などは参加形式の候補だけにする
    // （通常の会の説明やコメントの「タッグ」で大会にしない）。
    let titleFormat = giriInferredTournamentFormat(title: draft.title + " " + head, lines: [])
    draft.tournamentFormat = titleFormat ?? giriInferredTournamentFormat(title: "", lines: allText)
    if titleFormat != nil && draft.meetingKind == nil { draft.meetingKind = "tournament" }
    // チーム（タッグ）の名前とメンバーは、説明とコメント欄（ページ全体）から読む。
    // 0.30：メンバーはページの参加者の名前にも合わせる。
    // 0.30.1：タッグ・〇人チームの人数に合わせて読む。
    let roster = draft.participants.filter { $0.section == .participants && $0.included }.map(\.name)
    if draft.tournamentFormat == .pair { draft.teamSize = 2 }
    else if draft.tournamentFormat == .team { draft.teamSize = giriInferredTeamSize(title: draft.title + " " + head, body: allText.joined(separator: "\n")) }
    draft.teams = giriEventPageTeams(allText, known: known, roster: roster, teamSize: draft.teamSize)
    if !draft.teams.isEmpty && draft.tournamentFormat == nil {
        draft.tournamentFormat = draft.teams.allSatisfy { $0.members.count == 2 } ? .pair : .team
        if draft.tournamentFormat == .pair { draft.teamSize = 2 }
    }
    // 0.30.1：即席でないタッグ・チーム戦は、ページの参加者（代表）1人ごとに1チーム。チームの一覧にいない参加者も、
    // その人のチームとして足す（チームの数＝参加者の数）。
    if !draft.teams.isEmpty {
        for name in roster where !draft.teams.contains(where: { team in team.members.contains { giriOCRNameKey($0) == giriOCRNameKey(name) } }) {
            draft.teams.append(GiriEventPageTeam(name: "", members: [name]))
        }
    }
    // ルール：番号付きの段階や「ルール」の見出しがある説明から読む。
    let ruleLines = giriEventPageRuleLines(info.map(\.text))
    if !ruleLines.isEmpty {
        var base = GiriRule(kind: .live, scope: .tournament)
        base.name = draft.title.isEmpty ? "読み取ったルール" : draft.title
        if let format = draft.tournamentFormat { base.tournamentFormat = format }
        let read = giriRuleReadingText(ruleLines.joined(separator: "\n"), into: base)
        if !read.rule.stages.isEmpty || read.rule.knockout { draft.rule = read.rule }
    }
    return draft
}

/// 0.30：折り返したタイトルの先頭の日時（「8/30(日) 午後13時〜」など）を外す。
func giriTrimmedEventPageTitle(_ raw: String) -> String {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let pattern = #"^(?:[0-9０-９]{2,4}[年/／.])?[0-9０-９]{1,2}[月/／.][0-9０-９]{1,2}日?\s*(?:[(（\[［][^)）\]］]{1,3}[)）\]］])?\s*(?:(?:午前|午後|夜|昼)?\s*[0-9０-９]{1,2}(?:[:：][0-9０-９]{2}|時(?:半|[0-9０-９]{1,2}分)?)\s*(?:[〜~～\-ー]\s*(?:[0-9０-９]{1,2}(?:[:：][0-9０-９]{2}|時(?:半|[0-9０-９]{1,2}分)?))?)?)?[\s　]*"#
    let trimmed = text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "　")))
    return trimmed.count >= 2 ? trimmed : text
}

/// 0.30：説明の共催。「共催：A・B」「共催 A、B」と、「Aさんとの共催」「A共催」の書き方を読む。
func giriEventPageCoOrganizers(_ lines: [String], known: [String]) -> [String] {
    var names: [String] = []
    /// sentence：文の中の書き方。登録した名前か、助詞を含まない短い名前だけにする。
    func add(_ raw: String, sentence: Bool) {
        let parts = raw.components(separatedBy: giriTeamMemberSeparators).flatMap { $0.components(separatedBy: " と ") }
        for part in parts {
            var name = giriCleanParticipantText(part).name.trimmingCharacters(in: .whitespacesAndNewlines)
            name = name.replacingOccurrences(of: #"(さん|様|氏)$"#, with: "", options: .regularExpression)
            name = name.trimmingCharacters(in: CharacterSet(charactersIn: "「」『』【】()（）!！。. 　"))
            guard name.count >= 2, name.count <= 20, name.range(of: #"[。、:：]"#, options: .regularExpression) == nil else { continue }
            let registered = giriMatchRegisteredName(name, known: known)
            if sentence && registered == nil && name.range(of: #"[はがをでにも]"#, options: .regularExpression) != nil { continue }
            let resolved = registered ?? name
            if !names.contains(where: { playerSearchKey($0) == playerSearchKey(resolved) }) { names.append(resolved) }
        }
    }
    for line in lines {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if let groups = giriRegexGroups(#"^[《【\[［〈<(（]?\s*(?:共催|共同主催)\s*[》】\]］〉>)）]?\s*[:：]?\s*(.+)$"#, in: text).first {
            add(groups[1], sentence: false)
        } else if let groups = giriRegexGroups(#"(?:^|[\s、。！!？?「」：:])([^\s、。！!？?「」：:]{2,20}?)(?:さん|様|氏)?(?:との|と)?(?:共催|共同主催)"#, in: text).first {
            add(groups[1], sentence: true)
        }
    }
    return names
}

/// 0.29：チーム（タッグ）の名前とメンバー。
struct GiriEventPageTeam: Equatable, Identifiable {
    var id = UUID().uuidString
    var name = ""
    var members: [String] = []
}

/// 0.29：タイトルのまわりに「タッグ」「チーム戦」などとあれば、その参加形式。
func giriInferredTournamentFormat(title: String, lines: [String]) -> TournamentFormat? {
    if title.contains("タッグ") || title.contains("コンビ") || title.contains("ペア") { return .pair }
    if title.contains("チーム") || title.contains("団体") { return .team }
    if lines.contains(where: { $0.contains("チーム戦") || $0.contains("団体戦") }) { return .team }
    if lines.contains(where: { $0.contains("タッグ戦") || $0.contains("タッグで参加") || $0.contains("タッグを組") }) { return .pair }
    return nil
}

/// 0.29：説明のうちルールの部分（「ルール」の見出しから、または番号付きの段階のあたり）。
func giriEventPageRuleLines(_ lines: [String]) -> [String] {
    if let start = lines.firstIndex(where: { $0.contains("ルール") && $0.count <= 20 }) {
        return Array(lines[start...])
    }
    let circled = "①②③④⑤⑥⑦⑧⑨⑩"
    if lines.filter({ $0.first.map { circled.contains($0) } ?? false }).count >= 2 { return lines }
    return []
}

/// 名前の区切り（「A・B」「A&B」「A×B」など）。
private let giriTeamMemberSeparators = CharacterSet(charactersIn: "・&＆×/／、,，+＋")

/// 「A・B」をメンバーの名前に分ける（登録済みの名前に合わせる）。2人以上の時だけ。
private func giriTeamMembers(_ text: String, known: [String]) -> [String] {
    let parts = text.components(separatedBy: giriTeamMemberSeparators)
        .flatMap { $0.components(separatedBy: " と ") }
        .map { giriCleanParticipantText($0).name.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty && $0.count <= 20 }
    // 「8人2ブロック 3名×16」のような人数・時間の書き方は名前にしない。
    let looksLikeCount = parts.contains { $0.range(of: #"^[0-9０-９]+$|[0-9０-９]+\s*(?:人|名|組|ブロック|分|秒|点|票|円)"#, options: .regularExpression) != nil }
    guard parts.count >= 2, !looksLikeCount else { return [] }
    var seen = Set<String>()
    return parts.map { giriMatchRegisteredName($0, known: known) ?? $0 }.filter { seen.insert(playerSearchKey($0)).inserted }
}

/// 0.29：説明・コメントに書いてあるチーム（タッグ）。
/// 「チーム名：〇〇」（同じ行か次の行にメンバー）、「【〇〇】A・B」、「〇〇（A・B）」の書き方を読む。
/// 0.30：番号付きの一覧（出場者の一覧）の「1. A、B（チーム名）」もチームにする（チーム名がなければ名前なし）。
/// メンバーは登録した名前と、ページの参加者（roster）の名前に合わせる（「落合」→ 参加者の「落合博美」など、1人に決まる時だけ）。
/// 0.30.1：チームは説明（上の方）の一覧を先に使い、コメント欄のチームは、説明にチームがない時か、
/// まだどのチームにも入っていない参加者がいる時だけ足す。teamSize が分かる時は、多すぎるチームを人数ごとに分ける。
func giriEventPageTeams(_ rawLines: [String], known: [String], roster: [String] = [], teamSize: Int? = nil) -> [GiriEventPageTeam] {
    let lines = rawLines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    var teams: [GiriEventPageTeam] = []
    // ツイプラなどの「コメント」の見出しから下はコメント欄。
    let commentStart = lines.firstIndex { $0.count <= 12 && $0.range(of: #"^コメント"#, options: .regularExpression) != nil } ?? lines.count
    var fromComments = false
    var hasListedTeams = false
    let rosterNames = roster.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    func resolve(_ raw: String) -> String {
        let name = giriMatchRegisteredName(raw, known: known + rosterNames) ?? raw
        let key = giriOCRNameKey(name)
        guard key.count >= 2, !rosterNames.contains(where: { giriOCRNameKey($0) == key }) else { return name }
        let longer = rosterNames.filter { giriOCRNameKey($0).hasPrefix(key) }
        return longer.count == 1 ? longer[0] : name
    }
    func sameMember(_ first: String, _ second: String) -> Bool {
        let a = giriOCRNameKey(first), b = giriOCRNameKey(second)
        guard !a.isEmpty, !b.isEmpty else { return false }
        return a == b || (min(a.count, b.count) >= 2 && (a.hasPrefix(b) || b.hasPrefix(a)))
    }
    func addTeam(_ name: String, _ rawMembers: [String], requiresName: Bool) {
        let title = name.trimmingCharacters(in: CharacterSet(charactersIn: " 　「」『』【】[]：:"))
        if requiresName {
            guard !title.isEmpty, title.count <= 24, title.range(of: #"^[①-⑳0-9０-９]"#, options: .regularExpression) == nil else { return }
        }
        var members: [String] = []
        for member in rawMembers.map(resolve) where !members.contains(where: { sameMember($0, member) }) { members.append(member) }
        guard !members.isEmpty else { return }
        // 説明にチームの一覧がある時のコメント欄のチームは、足りない所を埋めるだけにする。
        let supplementary = fromComments && hasListedTeams
        // 同じチーム名、または同じメンバーのチームは1つにまとめる（説明の一覧とコメントの両方に書いてある時）。
        if !title.isEmpty, let index = teams.firstIndex(where: { playerSearchKey($0.name) == playerSearchKey(title) }) {
            for member in members where !teams[index].members.contains(where: { sameMember($0, member) }) {
                if supplementary, let teamSize, teams[index].members.count >= teamSize { break }
                teams[index].members.append(member)
            }
            return
        }
        if let index = teams.firstIndex(where: { team in team.members.count == members.count && members.allSatisfy { member in team.members.contains { sameMember($0, member) } } }) {
            if teams[index].name.isEmpty { teams[index].name = title }
            return
        }
        if supplementary {
            let placed = teams.flatMap(\.members)
            let newcomer = members.contains { member in rosterNames.contains { sameMember($0, member) } && !placed.contains { sameMember($0, member) } }
            guard newcomer else { return }
        }
        teams.append(GiriEventPageTeam(name: title, members: members))
    }
    func add(_ name: String, _ members: [String]) { addTeam(name, members, requiresName: true) }
    // 出場者の一覧（番号付き）。段階の説明（予選・決勝・上位○名など）の一覧は使わない。
    let entryRuns = giriNumberedRuns(lines).filter(giriIsEntryRun)
    let entryLines = Set(entryRuns.flatMap { $0.flatMap(\.allLines) })
    for item in entryRuns.flatMap({ $0 }) {
        if let team = giriEntryTeam(item.body) { addTeam(team.name, team.members, requiresName: false) }
    }
    hasListedTeams = !teams.isEmpty
    for (index, line) in lines.enumerated() where !entryLines.contains(index) {
        fromComments = index >= commentStart
        // 「チーム名：〇〇」「タッグ名「〇〇」」
        if let groups = giriRegexGroups(#"(?:チーム名|タッグ名|コンビ名|ユニット名)\s*[:：]?\s*[「『【]?([^」』】\s（(]+)[」』】]?(.*)$"#, in: line).first {
            var rest = groups[2]
            if let memberPart = giriRegexGroups(#"メンバー\s*[:：]?\s*(.+)$"#, in: rest).first { rest = memberPart[1] }
            rest = rest.trimmingCharacters(in: CharacterSet(charactersIn: " 　（()）"))
            var members = giriTeamMembers(rest, known: known)
            if members.isEmpty, index + 1 < lines.count {
                var next = lines[index + 1]
                if let memberPart = giriRegexGroups(#"メンバー\s*[:：]?\s*(.+)$"#, in: next).first { next = memberPart[1] }
                members = giriTeamMembers(next, known: known)
            }
            add(groups[1], members)
            continue
        }
        // 「【〇〇】A・B」
        if let groups = giriRegexGroups(#"^[【「『]([^】」』]{1,20})[】」』]\s*(.+)$"#, in: line).first {
            let members = giriTeamMembers(groups[2], known: known)
            if !members.isEmpty { add(groups[1], members); continue }
        }
        // 「〇〇（A・B）」
        if let groups = giriRegexGroups(#"^([^（(]{1,20})[（(]([^）)]+)[）)]\s*$"#, in: line).first {
            let members = giriTeamMembers(groups[2], known: known)
            if !members.isEmpty { add(groups[1], members) }
        }
    }
    return giriFittingTeamSize(teams, teamSize: teamSize, roster: rosterNames)
}

/// 0.30.1：チームのメンバーを整える。同じチームで別の名前の書き始めだけの名前（「粉」と「粉骨」）を外し、
/// 人数が決まっている時は多すぎるチームを人数ごとに分ける。余った1人が参加者でなく、チーム名がない時はチーム名にする
/// （「A、B、チーム名」のように括弧なしで書いた時）。
func giriFittingTeamSize(_ teams: [GiriEventPageTeam], teamSize: Int?, roster: [String]) -> [GiriEventPageTeam] {
    var output: [GiriEventPageTeam] = []
    for team in teams {
        let keys = team.members.map(giriOCRNameKey)
        let members = team.members.enumerated().filter { index, _ in
            let key = keys[index]
            // 書き始めだけの名前は2文字までで、参加者にいない時だけ外す（別の人の短い名前を消さない）。
            let isFragment = key.count <= 2 && !roster.contains { giriOCRNameKey($0) == key }
                && keys.enumerated().contains { other, longer in other != index && longer.count > key.count && longer.hasPrefix(key) }
            return !key.isEmpty && !isFragment
        }.map(\.element)
        guard let size = teamSize, size >= 2, members.count > size else {
            output.append(GiriEventPageTeam(id: team.id, name: team.name, members: members))
            continue
        }
        var chunks = stride(from: 0, to: members.count, by: size).map { Array(members[$0..<min($0 + size, members.count)]) }
        var name = team.name
        if let last = chunks.last, last.count == 1, chunks.count > 1, name.isEmpty,
           !roster.contains(where: { giriOCRNameKey($0) == giriOCRNameKey(last[0]) }) {
            name = last[0]
            chunks.removeLast()
        }
        for (index, chunk) in chunks.enumerated() {
            output.append(GiriEventPageTeam(id: index == 0 ? team.id : UUID().uuidString, name: index == 0 ? name : "", members: chunk))
        }
    }
    return output
}

/// 0.30：番号付きの項目（①・「1.」・「(1)」）。番号が戻ったら別の一覧にする。lineIndex は渡した行の位置。
struct GiriNumberedItem: Equatable {
    var number: Int
    var body: String
    var lineIndex: Int
    /// 0.30.1：折り返して次の行に続いた部分の行（「1. A、B（チーム」「名）」など）。
    var continuation: [Int] = []
    var allLines: [Int] { [lineIndex] + continuation }
}

func giriNumberedRuns(_ lines: [String]) -> [[GiriNumberedItem]] {
    let circled = Array("①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮⑯⑰⑱⑲⑳")
    var runs: [[GiriNumberedItem]] = []
    for (index, raw) in lines.enumerated() {
        let line = giriHalfwidthDigits(raw).trimmingCharacters(in: .whitespaces)
        var found: GiriNumberedItem?
        if let first = line.first, let position = circled.firstIndex(of: first) {
            found = GiriNumberedItem(number: position + 1, body: String(line.dropFirst()).trimmingCharacters(in: .whitespaces), lineIndex: index)
        } else if let groups = giriRegexGroups(#"^(?:([0-9]{1,2})\s*[.．)）]|[（(]([0-9]{1,2})[）)])\s*(.+)$"#, in: line).first,
                  let number = Int(groups[1].isEmpty ? groups[2] : groups[1]) {
            found = GiriNumberedItem(number: number, body: groups[3], lineIndex: index)
        }
        guard let item = found else { continue }
        if let last = runs.last?.last, item.number > last.number { runs[runs.count - 1].append(item) } else { runs.append([item]) }
    }
    // 0.30.1：折り返した項目は次の行（次の番号より前）とつなぐ。括弧が閉じていない・区切りで終わる時と、
    // 括弧のない項目の次の短い行が「〜（チーム名）」で終わる時（名前の途中で折り返した時）だけ。
    let numbered = Set(runs.flatMap { $0.map(\.lineIndex) })
    for runIndex in runs.indices {
        for itemIndex in runs[runIndex].indices {
            var item = runs[runIndex][itemIndex]
            var next = item.lineIndex + 1
            while item.continuation.count < 2, next < lines.count, !numbered.contains(next) {
                let line = giriHalfwidthDigits(lines[next]).trimmingCharacters(in: .whitespaces)
                if line.isEmpty || giriIsEventPageSectionStart(line) { break }
                let opens = item.body.filter { "（(".contains($0) }.count, closes = item.body.filter { "）)".contains($0) }.count
                let endsWithSeparator = item.body.range(of: #"[、・,，/／&＆]\s*$"#, options: .regularExpression) != nil
                // 人数（「参加者 (3人)」など）の括弧は名前の続きではない。
                let finishesName = opens == 0 && line.count <= 24 && giriParticipantHeader(line) == nil
                    && line.range(of: #"[0-9０-９]"#, options: .regularExpression) == nil
                    && line.range(of: #"^[^（(]{1,8}[（(][^）)]{1,24}[）)]\s*$"#, options: .regularExpression) != nil
                guard opens > closes || endsWithSeparator || finishesName else { break }
                item.body += line
                item.continuation.append(next)
                next += 1
            }
            runs[runIndex][itemIndex] = item
        }
    }
    return runs
}

/// 0.30.1：チームの人数。タッグ・コンビ・ペアは2人、「3人1組」「4人チーム」はその人数。分からなければ nil。
/// title はタイトルとページの上の方、body は説明全体（説明では「〇人チーム」の書き方だけを見る）。
func giriInferredTeamSize(title: String, body: String) -> Int? {
    let head = giriHalfwidthDigits(title)
    if let groups = giriRegexGroups(#"([2-9])\s*(?:人|名)\s*(?:1|一)?\s*(?:チーム|組|ユニット)"#, in: head).first, let size = Int(groups[1]) { return size }
    if head.contains("タッグ") || head.contains("コンビ") || head.contains("ペア") { return 2 }
    if let groups = giriRegexGroups(#"([2-9])\s*(?:人|名)\s*チーム"#, in: giriHalfwidthDigits(body)).first, let size = Int(groups[1]) { return size }
    return nil
}

/// 0.30：出場者の一覧の項目（「キツル、若村情無（滋賀大学）」「刺客・モモス」）。段階の名前・説明らしい時は nil。
func giriEntryTeam(_ body: String) -> GiriEventPageTeam? {
    let value = body.trimmingCharacters(in: .whitespaces)
    let stageWords = #"予選|決勝|準決|回戦|ブロック|ラウンド|ステージ|本選|本戦|一次|二次|リーグ|トーナメント|お題|審査|通過|上位|[0-9０-９]+\s*(?:位|分|秒|名|人|組|問|題|票|点|円)"#
    guard !value.isEmpty, value.range(of: stageWords, options: .regularExpression) == nil else { return nil }
    var text = value
    var name = ""
    if let groups = giriRegexGroups(#"^(.+?)\s*[（(【\[]([^）)】\]]{1,24})[）)】\]]\s*$"#, in: value).first {
        text = groups[1]
        name = groups[2].trimmingCharacters(in: .whitespaces)
    }
    let parts = text.components(separatedBy: giriTeamMemberSeparators).flatMap { $0.components(separatedBy: " と ") }
        .map { giriCleanParticipantText($0).name.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
    guard !parts.isEmpty, parts.allSatisfy({ $0.count <= 14 && $0.range(of: #"[。：:！!？?]"#, options: .regularExpression) == nil }) else { return nil }
    return GiriEventPageTeam(name: name, members: parts)
}

/// 0.30：出場者の一覧か（2人以上の項目が2つ以上あり、半分以上がそういう項目）。
func giriIsEntryRun(_ run: [GiriNumberedItem]) -> Bool {
    let teams = run.compactMap { giriEntryTeam($0.body) }
    let pairs = teams.filter { $0.members.count >= 2 }.count
    return pairs >= 2 && pairs * 2 >= run.count
}

/// 0.28：会の種類の表示名。
func giriMeetingKindTitle(_ kind: String) -> String {
    switch kind {
    case "tournament": return "大会"
    case "kumite": return "組手"
    case "project": return "企画"
    case "show": return "ライブ"
    default: return "通常"
    }
}

/// 0.28：会の名前と説明の書き方から、会の種類を推す（特定の会の名前ではなく、よくある言い方で決める）。
/// 組手はタイトルに「組手」、大会は「杯」「カップ」「グランプリ」や決勝・前回優勝など、
/// ライブはチケット・前売・客席などお客さんを入れる書き方、企画は「企画」やコンセプト・テーマの説明が多い時。
/// 分からない時は nil（今の選択を変えない）。
func giriInferredMeetingKind(title: String, text: String) -> String? {
    let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
    let body = text
    func count(_ words: [String], in value: String) -> Int { words.filter { value.localizedCaseInsensitiveContains($0) }.count }
    if name.contains("組手") { return "kumite" }
    let titleCup = ["杯", "カップ", "CUP", "グランプリ", "GP", "選手権", "王決定戦", "トーナメント", "大会", "チャンピオンシップ"]
    if count(titleCup, in: name) > 0 { return "tournament" }
    let liveTitle = ["ライブ", "LIVE", "公演", "ショー", "SHOW"]
    let ticket = ["チケット", "前売", "当日券", "客席", "ご来場", "観覧料", "入場料", "公演", "出演者", "出演：", "出演:", "配信チケット", "ドリンク代"]
    if count(liveTitle, in: name) > 0 && count(ticket, in: body) >= 1 { return "show" }
    if count(ticket, in: body) >= 3 { return "show" }
    let tournament = ["決勝", "準決勝", "予選", "前回優勝", "優勝者", "優勝賞", "賞金", "トーナメント", "勝ち抜け", "初代王者", "王者"]
    if count(tournament, in: body) >= 2 { return "tournament" }
    if name.contains("企画") { return "project" }
    let project = ["企画", "コンセプト", "テーマ", "縛り", "限定", "特別ルール", "今回のルール", "お題は", "形式で", "ルール説明"]
    if count(project, in: body) >= 3 { return "project" }
    return nil
}

// MARK: - 長考の段階・回（0.13）

/// 同じ段階に並列のお題がある（1回目で「全N回」を選んだ、または同じ段階に2回以上ある）。
func giriRoundIsParallel(_ round: EventRound, in rounds: [EventRound]) -> Bool {
    let siblings = rounds.filter { $0.effectiveStageId == round.effectiveStageId }
    if siblings.count > 1 || round.promptNumber > 1 { return true }
    return (siblings.compactMap(\.promptCount).max() ?? round.promptCount ?? 0) > 1
}

/// 「1回目」などの表示。並列のお題がない段階は出さない（「--」）。
func giriRoundNumberText(_ round: EventRound, in rounds: [EventRound]) -> String? {
    giriRoundIsParallel(round, in: rounds) ? "\(round.promptNumber)回目" : nil
}

/// 次に入れるのが同じ段階の次の回（並列）か。1回目で選んだ「全N回」に足りない時だけ並列、それ以外は次の段階。
func giriNextRoundIsParallel(_ rounds: [EventRound]) -> Bool {
    guard let last = rounds.last else { return false }
    let siblings = rounds.filter { $0.effectiveStageId == last.effectiveStageId }
    let total = siblings.compactMap(\.promptCount).max() ?? 0
    return total > siblings.count
}

// MARK: - お題の種類・穴埋め・回答案のメモ（0.13）

enum GiriPromptStyle: String, CaseIterable, Identifiable {
    /// 0.37：セリフお題・なりきりお題を足した（保存は文字のままなので、以前の版では通常お題として出る）。
    case plain, image, fill, line, roleplay
    var id: String { rawValue }
    var title: String {
        switch self {
        case .plain: return "通常お題"
        case .image: return "画像お題"
        case .fill: return "穴埋めお題"
        case .line: return "セリフお題"
        case .roleplay: return "なりきりお題"
        }
    }
}

extension ThoughtNote {
    /// お題の種類。以前の版の記録は画像があれば画像お題、なければ通常お題（穴埋めにはしない）。
    var effectivePromptStyle: GiriPromptStyle {
        if let style = GiriPromptStyle(rawValue: promptStyle) { return style }
        return imageDataBase64.isEmpty ? .plain : .image
    }
}

/// 穴埋めの部分（〇〇・△△・××・＿＿。個数は問わない）。
let giriPromptBlankPattern = #"[〇○◯]{2,}|△{2,}|[×✕]{2,}|＿{2,}|_{2,}"#

func giriPromptBlankCount(_ prompt: String) -> Int {
    guard let regex = try? NSRegularExpression(pattern: giriPromptBlankPattern) else { return 0 }
    return regex.numberOfMatches(in: prompt, range: NSRange(prompt.startIndex..., in: prompt))
}

/// 穴埋めのお題を回答で埋めた表示。お題の文と、回答で埋めた部分（isFill）に分ける。
/// 2か所以上の時は、回答を「／」で分けて順に入れる（足りない所は〇〇のまま）。
func giriFilledPromptSegments(prompt: String, answer: String) -> [(text: String, isFill: Bool)] {
    guard let regex = try? NSRegularExpression(pattern: giriPromptBlankPattern) else { return [(answer, true)] }
    let matches = regex.matches(in: prompt, range: NSRange(prompt.startIndex..., in: prompt))
    guard !matches.isEmpty else { return [(answer, true)] }
    let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
    let parts = matches.count > 1
        ? trimmed.components(separatedBy: CharacterSet(charactersIn: "／/｜|")).map { $0.trimmingCharacters(in: .whitespaces) }
        : [trimmed]
    var segments: [(text: String, isFill: Bool)] = []
    var cursor = prompt.startIndex
    for (index, match) in matches.enumerated() {
        guard let range = Range(match.range, in: prompt) else { continue }
        if cursor < range.lowerBound { segments.append((String(prompt[cursor..<range.lowerBound]), false)) }
        if index < parts.count && !parts[index].isEmpty { segments.append((parts[index], true)) }
        else { segments.append((String(prompt[range]), false)) }
        cursor = range.upperBound
    }
    if cursor < prompt.endIndex { segments.append((String(prompt[cursor...]), false)) }
    return segments
}

/// 穴埋めの回答を、お題に入れた1つの文にする（共有・一覧の表示用）。
func giriFilledPromptText(prompt: String, answer: String) -> String {
    giriFilledPromptSegments(prompt: prompt, answer: answer).map { $0.text }.joined()
}

/// メモのように1行に1つ書いた回答案。先頭の「・」と、印（◎〇△×☆ や「3・」の点数）を分ける。
struct GiriAnswerLine: Equatable {
    var mark: String
    var text: String
}

func giriAnswerLines(_ text: String) -> [GiriAnswerLine] {
    text.components(separatedBy: .newlines).compactMap { raw in
        var line = raw.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return nil }
        var mark = ""
        if let range = line.range(of: #"^([◎〇○◯△▲×✕☆★]|[0-9０-９]{1,2}(?=\s*[・･•:：]))"#, options: .regularExpression) {
            mark = String(line[range])
            line.removeSubrange(range)
        }
        line = line.replacingOccurrences(of: #"^\s*[・･•\-－]\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return nil }
        let normalized: String
        switch mark {
        case "○", "◯": normalized = "〇"
        case "✕": normalized = "×"
        case "▲": normalized = "△"
        default: normalized = giriHalfwidthDigits(mark)
        }
        return GiriAnswerLine(mark: normalized, text: line)
    }
}

/// メモを書き直した時に、前の回答案（採用・結果）をできるだけ残す：同じ文の案、次に同じ位置の案を引き継ぐ。
func giriReconcileAnswers(_ lines: [GiriAnswerLine], previous: [AnswerRecord]) -> [AnswerRecord] {
    var unused = previous
    var output: [AnswerRecord] = []
    for (index, line) in lines.enumerated() {
        if let match = unused.firstIndex(where: { $0.text == line.text }) {
            var record = unused.remove(at: match)
            record.mark = line.mark
            output.append(record)
        } else if previous.indices.contains(index), let match = unused.firstIndex(where: { $0.id == previous[index].id }),
                  !lines.contains(where: { $0.text == previous[index].text }) {
            var record = unused.remove(at: match)
            record.text = line.text
            record.mark = line.mark
            output.append(record)
        } else {
            output.append(AnswerRecord(text: line.text, mark: line.mark))
        }
    }
    return output
}

/// 回答案をメモの形に戻す（印があれば「△・」、なければ「・」）。
func giriAnswerMemo(_ records: [AnswerRecord]) -> String {
    records.map { $0.mark + "・" + $0.text }.joined(separator: "\n")
}

// MARK: - 企画・応募（0.13.1）

extension EventFormat {
    /// 「企画」を選べる形式（生大喜利・スプシ系）。
    var allowsProject: Bool { self == .live || self == .hybrid }
}

extension GiriEvent {
    /// 企画として扱う（生大喜利・スプシ系の通常の会で「企画」を選んだ時）。
    var isProjectEvent: Bool { isProject && meetingType == .casual && eventFormat.allowsProject }
    /// 会の種類の表示（通常・大会・企画）。
    var meetingTitle: String { isKumiteEvent ? "組手" : isProjectEvent ? "企画" : isLiveShowEvent ? "ライブ" : meetingType.title }
    /// 一覧の絞り込み・共有で使う会の種類の値（"casual"・"tournament"・"project"）。
    var meetingFilterKey: String { isKumiteEvent ? "kumite" : isProjectEvent ? "project" : isLiveShowEvent ? "show" : meetingType.rawValue }
    /// 0.19：組手（生大喜利・スプシ系の通常の会に印を付ける）。
    var isKumiteEvent: Bool { isKumite && meetingType == .casual && eventFormat.allowsProject }
    /// 0.28：ライブ（お客さんを入れて見せる会。生大喜利の通常の会に印を付ける）。
    var isLiveShowEvent: Bool { isLiveShow && meetingType == .casual && eventFormat == .live && !isKumite && !isProject }
}


// MARK: - 0.14 お題/回答の画面から回答を足す

/// お題/回答の画面から、移動せずに自分の回答（案）を足す。1行に1つで、先頭の印（◎・〇・△・× や点数）も読む。
/// 足す回答がなければ nil。今までの回答・印・提出の記録はそのまま残す。
func giriNoteAddingAnswers(_ note: ThoughtNote, text: String, now: Date = Date()) -> ThoughtNote? {
    let lines = giriAnswerLines(text)
    guard !lines.isEmpty else { return nil }
    var updated = note
    var answers = updated.effectiveAnswerRecords
    for line in lines { answers.append(AnswerRecord(text: line.text, mark: line.mark)) }
    updated.answerRecords = answers
    updated.usesAnswerRecords = true
    updated.isOthersAnswer = false
    updated.answerer = ""
    updated.answers = answers.map(\.text)
    updated.updatedAt = now
    return updated
}

/// お題/回答の日程を畳んだ時に出す締切：投稿中は投稿の締切、それ以外は投票の締切。
func giriThoughtCurrentDeadline(_ round: EventRound, now: Date = Date()) -> Date? {
    if round.isSubmissionOpen(now) { return round.submissionEnd }
    if let end = round.votingEnd, round.votingRequired { return end }
    return round.submissionEnd
}

// MARK: - 0.14 大会の段階（周ごとの結果・自動の結果・次の段階）

/// 次の段階の名前。予選の後は本戦、本戦の後は生大喜利なら決勝・ネット大喜利なら準々決勝。
func giriEditorNextStage(_ name: String, live: Bool = true) -> String {
    if let range = name.range(of: #"[0-9]+(?=回戦$)"#, options: .regularExpression), let number = Int(name[range]) {
        return name.replacingCharacters(in: range, with: String(number + 1))
    }
    if name.contains("準々決勝") { return "準決勝" }
    if name.contains("準決勝") { return "決勝" }
    if name.contains("決勝") { return "追加日程" }
    if name.contains("予選") { return "本戦" }
    if name.contains("本戦") || name.contains("本選") { return live ? "決勝" : "準々決勝" }
    return "予選"
}

/// 段階の結果の選び方：決勝は優勝・準優勝など、それ以外は通過・敗退。
func giriStageOutcomeChoices(_ kind: StageKind) -> [TournamentOutcome] {
    kind == .final ? [.unrecorded, .champion, .runnerUp, .placed, .other] : [.unrecorded, .advanced, .eliminated, .other]
}

/// 全角の英数字だけ半角にする（カタカナは半角にしない。「ブロック」「タイマン」をそのまま比べるため）。
func giriHalfwidthAlphanumerics(_ text: String) -> String {
    String(text.unicodeScalars.map { scalar -> Character in
        let value = scalar.value
        let isWide = (0xFF10...0xFF19).contains(value) || (0xFF21...0xFF3A).contains(value) || (0xFF41...0xFF5A).contains(value)
        guard isWide, let narrow = Unicode.Scalar(value - 0xFEE0) else { return Character(scalar) }
        return Character(narrow)
    })
}

/// 「横並び5人」なら対戦相手は4人、タイマンは1人。分からなければ nil。
func giriOpponentSlotCount(_ lineup: String) -> Int? {
    if lineup.contains("タイマン") { return 1 }
    let value = giriHalfwidthAlphanumerics(lineup)
    if value.contains("横並び"), let range = value.range(of: #"[0-9]+"#, options: .regularExpression), let count = Int(value[range]), count >= 2 {
        return count - 1
    }
    return nil
}

/// 対戦相手の候補：その会に来ている人（参加者・チーム）だけ。自分と、入力済みの人は除く。
func giriOpponentCandidates(attendees: [String], chosen: [String], isSelf: (String) -> Bool) -> [String] {
    let taken = Set(chosen.map(playerSearchKey))
    var seen = Set<String>()
    return attendees.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty && !isSelf($0) && !taken.contains(playerSearchKey($0)) && seen.insert(playerSearchKey($0)).inserted }
}

/// 1周分の点の合計（お題ごとの点を足す）。何も入っていなければ nil。
func giriLapTotal(_ lap: StageLap) -> Double? {
    let values = lap.points.compactMap { $0 }
    return values.isEmpty ? nil : values.reduce(0, +)
}

/// その周のブロックの中の順位：ほかの人の点が入っていれば、自分より点の高い人の数 + 1。
func giriLapPlacement(_ lap: StageLap) -> Int? {
    guard let total = giriLapTotal(lap) else { return lap.placement }
    let scored = lap.others.compactMap(\.points)
    guard !scored.isEmpty else { return lap.placement }
    return scored.filter { $0 > total }.count + 1
}

/// 段階の点の合計（周ごとの合計を足す）。周の記録がない以前の版は段階の得点。
func giriStageTotal(_ stage: ResultStage) -> Double? {
    guard !stage.laps.isEmpty else { return stage.points }
    let totals = stage.laps.compactMap(giriLapTotal)
    return totals.isEmpty ? nil : totals.reduce(0, +)
}

/// 周の記録をそろえる：周の数・お題の数（お題ごとの投票の時）に合わせて欄を足し、余りは空のものだけ消す。
func giriNormalizedLaps(_ stage: ResultStage, lapCount: Int) -> [StageLap] {
    var laps = stage.laps
    if laps.isEmpty {
        // 以前の版の1周分（組・対戦相手・得点）を1周目にする。
        var first = StageLap()
        first.group = stage.group
        first.opponents = stage.opponents
        if let points = stage.points { first.points = [points] }
        first.voterCount = stage.voterCount
        first.placement = stage.placement
        laps = [first]
    }
    let count = max(1, lapCount)
    while laps.count < count { laps.append(StageLap()) }
    while laps.count > count, let last = laps.last, last.group.isEmpty && last.opponents.isEmpty && last.points.allSatisfy({ $0 == nil }) && last.others.isEmpty {
        laps.removeLast()
    }
    let slots = stage.votesPerPrompt ? max(1, stage.promptCount ?? 1) : 1
    for index in laps.indices {
        while laps[index].points.count < slots { laps[index].points.append(nil) }
        if laps[index].points.count > slots {
            // 全お題で1回の投票にした時は、入っている点を1つにまとめる。
            let total = giriLapTotal(laps[index])
            laps[index].points = slots == 1 ? [total] : Array(laps[index].points.prefix(slots))
        }
    }
    return laps
}

/// 周の記録から段階の組・対戦相手・得点を合わせる（プレイヤー詳細の「同じ組になった」・以前の版の表示用）。
func giriStageSyncedFromLaps(_ stage: ResultStage) -> ResultStage {
    guard !stage.laps.isEmpty else { return stage }
    var value = stage
    var seen = Set<String>()
    value.opponents = stage.laps.flatMap(\.opponents).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty && seen.insert(playerSearchKey($0)).inserted }
    let groups = stage.laps.map { $0.group.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    value.group = groups.joined(separator: "・")
    value.points = giriStageTotal(stage)
    if stage.laps.count == 1 {
        value.voterCount = stage.laps[0].voterCount
        if let placement = giriLapPlacement(stage.laps[0]) { value.placement = placement }
    }
    return value
}

/// 自動で入れる段階の結果：決勝以外で通過ラインがあり、全部の周の点が入っていれば通過・敗退。
func giriSuggestedStageOutcome(_ stage: ResultStage) -> TournamentOutcome? {
    guard stage.roundId == nil, stage.effectiveKind != .final, let border = stage.borderScore, !stage.laps.isEmpty,
          stage.laps.allSatisfy({ giriLapTotal($0) != nil }), let total = giriStageTotal(stage) else { return nil }
    return total >= border ? .advanced : .eliminated
}

/// トーナメント表に沿って、通過した回戦の次の回戦を足す（まだない時だけ）。相手は1人に決まる時だけ入れる。
func giriNextBracketStage(_ stages: [ResultStage], bracket: [String], isSelf: (String) -> Bool) -> ResultStage? {
    let names = giriBracketStageNames(bracket.count)
    let wide = stages.filter { $0.roundId == nil }
    guard let last = wide.last, last.passed == true, let index = names.firstIndex(of: last.name), index + 1 < names.count,
          !wide.contains(where: { $0.name == names[index + 1] }) else { return nil }
    var next = ResultStage()
    next.name = names[index + 1]
    next.lineup = last.lineup.isEmpty ? "タイマン" : last.lineup
    next.judging = last.judging
    next.promptCount = last.promptCount
    let candidates = giriBracketOpponents(bracket, round: index + 2, isSelf: isSelf)
    if candidates.count == 1 { next.opponents = candidates }
    return next
}

/// ブロック表の1つのブロック。
struct GiriBlockEntry: Equatable {
    var name: String
    var members: [String]
}

/// ブロック表の見出し（「Aブロック」「1組」「第2組」「ブロックB」など）。
func giriBlockHeading(_ text: String) -> String? {
    let value = giriHalfwidthAlphanumerics(text).trimmingCharacters(in: .whitespacesAndNewlines)
    let patterns = [#"^第?[A-Za-z0-9一二三四五六七八九十]{1,3}\s*(?:ブロック|組|グループ|卓)$"#, #"^(?:ブロック|グループ|組)\s*[A-Za-z0-9]{1,3}$"#]
    return patterns.contains { value.range(of: $0, options: .regularExpression) != nil } ? value : nil
}

/// 読み取ったブロック表を、見出しごとの名前に分ける。名前はその見出しの下（近い列）の行。
func giriBlockTable(_ lines: [GiriOCRLine]) -> [GiriBlockEntry] {
    let headings = lines.filter { giriBlockHeading($0.text) != nil }
    guard !headings.isEmpty else { return [] }
    var blocks = headings.map { GiriBlockEntry(name: giriBlockHeading($0.text) ?? $0.text, members: []) }
    for line in lines.sorted(by: { $0.midY < $1.midY }) where giriBlockHeading(line.text) == nil {
        let name = giriBracketCleanName(line.text)
        guard !name.isEmpty else { continue }
        // 上にある見出しのうち、列が近いもの（横に並んだ表）→ いちばん近い上の見出し。
        let above = headings.enumerated().filter { $0.element.midY < line.midY }
        guard let owner = above.min(by: { first, second in
            let a = abs(first.element.midX - line.midX) * 3 + (line.midY - first.element.midY)
            let b = abs(second.element.midX - line.midX) * 3 + (line.midY - second.element.midY)
            return a < b
        }) else { continue }
        if !blocks[owner.offset].members.contains(where: { playerSearchKey($0) == playerSearchKey(name) }) {
            blocks[owner.offset].members.append(name)
        }
    }
    return blocks.filter { !$0.members.isEmpty }
}

/// 名前のフリガナの候補（ひらがな）。漢字の読みは端末の辞書によるので、確認して直せるようにする。
/// 日本語の文字がない名前（英字だけなど）は空にする。
func giriFuriganaCandidate(_ name: String) -> String {
    let text = giriHalfwidthAlphanumerics(name.trimmingCharacters(in: .whitespacesAndNewlines))
    guard !text.isEmpty else { return "" }
    // 文字の種類ごとに区切って読む：漢字は端末の辞書、かなはそのまま（「ー」も残す）、
    // 英字はローマ字読み、数字は日本語の数の読み。
    var output = ""
    var run = ""
    var runKind = 0
    func flush() {
        guard !run.isEmpty else { return }
        switch runKind {
        case 1: output += giriKanjiReading(run)
        case 2: output += giriKatakanaToHiragana(run)
        case 3: output += run.lowercased().applyingTransform(.latinToHiragana, reverse: false) ?? run
        case 4: output += Int(run).map(giriNumberReading) ?? run
        default: break
        }
        run = ""
    }
    for character in text {
        let kind: Int
        let value = String(character)
        if value.range(of: #"\p{Han}|々"#, options: .regularExpression) != nil { kind = 1 }
        else if value.range(of: #"[\p{Hiragana}\p{Katakana}ー]"#, options: .regularExpression) != nil { kind = 2 }
        else if value.range(of: #"[A-Za-z]"#, options: .regularExpression) != nil { kind = 3 }
        else if value.range(of: #"[0-9]"#, options: .regularExpression) != nil { kind = 4 }
        else { kind = 0 }
        if kind != runKind { flush(); runKind = kind }
        if kind != 0 { run.append(character) }
    }
    flush()
    return output
}

/// カタカナをひらがなにする（文字の番号で置き換えるので「ー」は「ー」のまま。端末の変換は「ー」を母音にしてしまう）。
func giriKatakanaToHiragana(_ text: String) -> String {
    String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
        (0x30A1...0x30F6).contains(scalar.value) ? Unicode.Scalar(scalar.value - 0x60) ?? scalar : scalar
    }))
}

/// 漢字だけの部分の読み（端末の辞書のローマ字読みをひらがなにする）。
private func giriKanjiReading(_ text: String) -> String {
    var output = ""
    let range = CFRange(location: 0, length: (text as NSString).length)
    let tokenizer = CFStringTokenizerCreate(nil, text as CFString, range, kCFStringTokenizerUnitWordBoundary, Locale(identifier: "ja_JP") as CFLocale)
    var type = CFStringTokenizerAdvanceToNextToken(tokenizer)
    while !type.isEmpty {
        let tokenRange = CFStringTokenizerGetCurrentTokenRange(tokenizer)
        let token = (text as NSString).substring(with: NSRange(location: tokenRange.location, length: tokenRange.length))
        if let latin = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String {
            output += latin.applyingTransform(.latinToHiragana, reverse: false) ?? token
        } else {
            output += token
        }
        type = CFStringTokenizerAdvanceToNextToken(tokenizer)
    }
    return output.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
}

/// 数の読み（0〜9999万まで。「3」→さん、「100」→ひゃく、「300」→さんびゃく）。
func giriNumberReading(_ number: Int) -> String {
    let digits = ["", "いち", "に", "さん", "よん", "ご", "ろく", "なな", "はち", "きゅう"]
    if number == 0 { return "ぜろ" }
    if number >= 10000 { return giriNumberReading(number / 10000) + "まん" + (number % 10000 == 0 ? "" : giriNumberReading(number % 10000)) }
    var output = ""
    let thousands = number / 1000, hundreds = (number / 100) % 10, tens = (number / 10) % 10, ones = number % 10
    switch thousands {
    case 0: break
    case 1: output += "せん"
    case 3: output += "さんぜん"
    case 8: output += "はっせん"
    default: output += digits[thousands] + "せん"
    }
    switch hundreds {
    case 0: break
    case 1: output += "ひゃく"
    case 3: output += "さんびゃく"
    case 6: output += "ろっぴゃく"
    case 8: output += "はっぴゃく"
    default: output += digits[hundreds] + "ひゃく"
    }
    switch tens {
    case 0: break
    case 1: output += "じゅう"
    default: output += digits[tens] + "じゅう"
    }
    output += digits[ones]
    return output
}

// MARK: - 0.15 回答案の投稿・印・並び

/// 投稿フォームのように、回答案を1つ足す（改行は回答の中の改行として残す）。先頭の印（◎・〇・△・× や点数）も読む。
func giriNoteAddingAnswer(_ note: ThoughtNote, text: String, now: Date = Date()) -> ThoughtNote? {
    var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !body.isEmpty else { return nil }
    var mark = ""
    let firstLine = body.components(separatedBy: .newlines).first ?? body
    if let parsed = giriAnswerLines(firstLine).first, !parsed.mark.isEmpty, firstLine.count > parsed.text.count {
        mark = parsed.mark
        let rest = body.components(separatedBy: .newlines).dropFirst()
        body = ([parsed.text] + rest).joined(separator: "\n")
    }
    return giriNoteUpdatingAnswers(note, now: now) { answers in answers.append(AnswerRecord(text: body, mark: mark)) }
}

/// 回答案の文・印を変える、または消す。
func giriNoteEditingAnswer(_ note: ThoughtNote, id: String, text: String? = nil, answerer: String? = nil, mark: String? = nil, delete: Bool = false, now: Date = Date()) -> ThoughtNote {
    giriNoteUpdatingAnswers(note, now: now) { answers in
        guard let index = answers.firstIndex(where: { $0.id == id }) else { return }
        if delete { answers.remove(at: index); return }
        if let text {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { answers[index].text = value }
        }
        // 0.20：他人の回答は、回答者も同じ入力欄で直せる（空にはしない）。
        if let answerer, !answers[index].isOwn {
            let value = answerer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { answers[index].answerer = value }
        }
        if let mark { answers[index].mark = mark }
    }
}

private func giriNoteUpdatingAnswers(_ note: ThoughtNote, now: Date, _ change: (inout [AnswerRecord]) -> Void) -> ThoughtNote {
    var updated = note
    var answers = updated.effectiveAnswerRecords
    change(&answers)
    updated.answerRecords = answers
    updated.usesAnswerRecords = true
    updated.isOthersAnswer = false
    updated.answerer = ""
    updated.answers = answers.map(\.text)
    updated.updatedAt = now
    return updated
}

/// 表示だけを並べ替える。記録は古い順に追加し、編集や提出で位置を変えない。
enum GiriAnswerOrder: String, CaseIterable, Identifiable {
    case added, newest, mark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .added: return "追加順"
        case .newest: return "新しい順"
        case .mark: return "印の順"
        }
    }
}

func giriSortedAnswers(_ records: [AnswerRecord], order: GiriAnswerOrder) -> [AnswerRecord] {
    switch order {
    case .added: return records
    case .newest: return Array(records.reversed())
    case .mark: break
    }
    func key(_ mark: String) -> (Int, Double) {
        let value = giriHalfwidthAlphanumerics(mark)
        if value == "◎" { return (0, 0) }
        if let number = Double(value) { return (1, -number) }
        switch value {
        case "〇", "○", "◯": return (2, 0)
        case "△", "▲": return (3, 0)
        case "": return (4, 0)
        case "×", "✕": return (5, 0)
        default: return (4, 0)
        }
    }
    return records.enumerated().sorted { first, second in
        let a = key(first.element.mark), b = key(second.element.mark)
        if a.0 != b.0 { return a.0 < b.0 }
        if a.1 != b.1 { return a.1 < b.1 }
        return first.offset < second.offset
    }.map(\.element)
}

// MARK: - 0.15 ネット大喜利の結果のスクリーンショット

struct GiriAnswerResultReading: Equatable {
    var placement: Int? = nil
    var points: Double? = nil
}

func giriResultKey(_ text: String) -> String {
    giriHalfwidthAlphanumerics(text).replacingOccurrences(of: #"[\s　、。,.・!！?？「」『』（）()]"#, with: "", options: .regularExpression)
}

/// 結果のページで、その回答の行（回答の文の初めが一致する行）を探し、近くにある「◯位」「◯点」を読む。
/// サイトごとの決まった並びは使わず、行の位置の近さで決める。見つからなければ nil。
func giriAnswerResultReading(lines: [GiriOCRLine], answer: String) -> GiriAnswerResultReading? {
    let target = giriResultKey(answer)
    guard target.count >= 4 else { return nil }
    let head = String(target.prefix(10))
    guard let anchor = lines.first(where: { line in
        let key = giriResultKey(line.text)
        return key.count >= 4 && (key.contains(head) || head.hasPrefix(String(key.prefix(min(key.count, 10)))) && key.count >= min(6, head.count))
    }) else { return nil }
    let window = max(0.05, anchor.height * 4)
    let nearby = lines.filter { abs($0.midY - anchor.midY) <= window }
        .sorted { abs($0.midY - anchor.midY) < abs($1.midY - anchor.midY) }
    var reading = GiriAnswerResultReading()
    for line in nearby {
        let text = giriHalfwidthAlphanumerics(line.text)
        if reading.placement == nil, let range = text.range(of: #"([0-9]+)\s*位"#, options: .regularExpression) {
            reading.placement = Int(text[range].filter(\.isNumber))
        }
        if reading.points == nil, let range = text.range(of: #"[0-9]+(?:\.[0-9]+)?\s*(?:点|pt|票)"#, options: .regularExpression) {
            reading.points = Double(String(text[range]).replacingOccurrences(of: #"[^0-9.]"#, with: "", options: .regularExpression))
        }
    }
    return reading.placement == nil && reading.points == nil ? nil : reading
}

/// ページ全体から投票人数（「投票者数：25人」「25人が投票」など）を読む。
func giriVoterCountReading(lines: [GiriOCRLine]) -> Int? {
    for line in lines {
        let text = giriHalfwidthAlphanumerics(line.text).replacingOccurrences(of: #"\s"#, with: "", options: .regularExpression)
        if let range = text.range(of: #"投票(?:者数|人数|者|数)?[:：]?([0-9]+)人"#, options: .regularExpression)
            ?? text.range(of: #"([0-9]+)人(?:が|の)?投票"#, options: .regularExpression) {
            return Int(text[range].filter(\.isNumber))
        }
    }
    return nil
}

// MARK: - 0.15 大会の仕組みの読み取り（骨組み）

/// イベントページの「予選：5人1組の横並び・お題3問」「決勝：上位4名でタイマン」のような説明から、
/// 段階の骨組み（名前・形式・お題数・審査方法・通過枠）を作る。結果は入れない。
func giriTournamentSkeleton(lines: [GiriOCRLine]) -> [ResultStage] {
    let sorted = giriReadingOrder(lines)
    let names = ["予選", "本戦", "準々決勝", "準決勝", "3位決定戦", "敗者復活戦", "決勝"]
    var stages: [ResultStage] = []
    var current: Int? = nil
    for line in sorted {
        let text = giriHalfwidthAlphanumerics(line.text).replacingOccurrences(of: #"\s"#, with: "", options: .regularExpression)
        guard !text.isEmpty, text.count <= 80 else { continue }
        // 段階名で始まる行（「予選：」「【決勝】」「1回戦」）から新しい段階にする。
        let stripped = text.replacingOccurrences(of: #"^[【\[［《〈<・■●◆▼★☆\-－]+"#, with: "", options: .regularExpression)
        var stageName: String? = nil
        if let range = stripped.range(of: #"^(?:予選|本戦|本選|準々決勝|準決勝|3位決定戦|敗者復活戦?|決勝|[0-9]+回戦)"#, options: .regularExpression) {
            let candidate = String(stripped[range])
            // 「決勝進出」「予選通過」のような結果の文は段階の始まりにしない。
            let rest = stripped[range.upperBound...]
            if !rest.hasPrefix("進出") && !rest.hasPrefix("通過") && !rest.hasPrefix("敗退") { stageName = candidate == "本選" ? "本戦" : candidate }
        }
        if let stageName {
            if let index = stages.firstIndex(where: { $0.name == stageName }) { current = index }
            else {
                var stage = ResultStage()
                stage.name = stageName
                stages.append(stage)
                current = stages.count - 1
            }
        }
        guard let index = current else { continue }
        var stage = stages[index]
        if stage.lineup.isEmpty {
            if text.range(of: #"タイマン|1対1|1vs1|1VS1|一騎打ち"#, options: .regularExpression) != nil { stage.lineup = "タイマン" }
            else if let range = text.range(of: #"[0-9]+(?=人(?:1組|ずつ|一組|で横並び))|(?<=横並び)[0-9]+(?=人)"#, options: .regularExpression),
                    let count = Int(text[range]), count >= 2 {
                stage.lineup = "横並び\(count)人"
            }
        }
        if stage.promptCount == nil, let range = text.range(of: #"(?<=お題)[0-9]+(?=問|題|つ)|(?<=お題は)[0-9]+|[0-9]+(?=問|題)"#, options: .regularExpression) {
            stage.promptCount = Int(text[range])
        }
        if stage.judging.isEmpty {
            let judged = ["審査", "拍手", "投票", "加点", "挙手"].contains { text.contains($0) }
            let category = giriJudgingCategory(judged ? text : "")
            if !category.isEmpty && category != "その他" { stage.judging = category }
        }
        if stage.advanceCount == nil, let range = text.range(of: #"(?<=上位)[0-9]+(?=名|人)|[0-9]+(?=(?:名|人)が?(?:通過|勝ち抜け|進出))"#, options: .regularExpression) {
            stage.advanceCount = Int(text[range])
        }
        stages[index] = stage
    }
    // 名前の並びを大会の順にする（読み取った順が崩れても 予選 → … → 決勝）。
    func order(_ name: String) -> Int {
        if let range = name.range(of: #"^[0-9]+"#, options: .regularExpression), let number = Int(name[range]) { return 10 + number }
        return [0: "予選", 1: "本戦", 50: "準々決勝", 60: "準決勝", 70: "3位決定戦", 40: "敗者復活戦", 80: "決勝"].first { $0.value == name }?.key ?? (names.contains(name) ? 45 : 90)
    }
    return stages.enumerated().sorted { order($0.element.name) == order($1.element.name) ? $0.offset < $1.offset : order($0.element.name) < order($1.element.name) }.map(\.element)
}

// MARK: - 0.16 お題の参加・回答のモード・まとめて入れる

extension ThoughtNote {
    /// このお題に参加したか（以前の版のお題は参加）。
    var isParticipatingPrompt: Bool { participates ?? true }
}

/// 新しいお題の「このお題に参加」の初めの状態：関連する会があり、自分がその会に参加していれば参加。
func giriDefaultPromptParticipation(event: GiriEvent?) -> Bool {
    event?.isActualParticipant == true
}

/// 一覧の並び：参加したお題を上、参加していないお題を下（それぞれの中は元の順）。
func giriParticipationOrdered(_ notes: [ThoughtNote]) -> [ThoughtNote] {
    notes.filter(\.isParticipatingPrompt) + notes.filter { !$0.isParticipatingPrompt }
}

/// 回の一覧・詳細・結果で、同じお題を同じ順で扱う。参加していないお題も開ける。
func giriAnswerPrompts(in notes: [ThoughtNote], eventID: String, roundID: String? = nil) -> [ThoughtNote] {
    let matches = notes.filter { note in
        note.kind == .answers && note.eventId == eventID && (roundID == nil || (note.roundId ?? "legacy") == roundID)
    }
    return giriParticipationOrdered(matches.sorted {
        $0.createdAt == $1.createdAt ? $0.id < $1.id : $0.createdAt > $1.createdAt
    })
}

/// 他人の回答（ツボ）を1つ足す。回答者がなければ足さない。
func giriNoteAddingOtherAnswer(_ note: ThoughtNote, answerer: String, text: String, now: Date = Date()) -> ThoughtNote? {
    let name = answerer.trimmingCharacters(in: .whitespacesAndNewlines)
    let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, !body.isEmpty else { return nil }
    var updated = note
    var answers = updated.effectiveAnswerRecords
    answers.append(AnswerRecord(text: body, answerer: name))
    updated.answerRecords = answers
    updated.usesAnswerRecords = true
    updated.isOthersAnswer = false
    updated.answerer = ""
    updated.answers = answers.map(\.text)
    updated.updatedAt = now
    return updated
}

/// 会のお題をまとめて入れる：1行に1つのお題。「〇〇」などの穴埋めがあれば穴埋めお題、それ以外は通常お題。
func giriBulkPromptNotes(text: String, eventID: String?, roundID: String? = nil, resultStageID: String? = nil,
                         format: EventFormat?, participates: Bool, now: Date = Date()) -> [ThoughtNote] {
    let lines = text.components(separatedBy: .newlines)
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .map { $0.replacingOccurrences(of: #"^(?:[0-9０-９]{1,2}[.．)）:：、]\s*|[・･•\-－]\s*)"#, with: "", options: .regularExpression) }
        .filter { !$0.isEmpty }
    return lines.enumerated().map { offset, line in
        var note = ThoughtNote()
        note.kind = .answers
        note.title = line
        note.prompt = line
        note.eventId = eventID
        note.roundId = roundID
        note.resultStageId = resultStageID
        note.format = format
        note.answerCategory = format == .onlineLong ? "long" : "other"
        note.promptStyle = giriPromptBlankCount(line) > 0 ? GiriPromptStyle.fill.rawValue : GiriPromptStyle.plain.rawValue
        note.participates = participates
        note.usesAnswerRecords = true
        // 並びが入れた順になるように、作った時刻を少しずつずらす。
        note.createdAt = now.addingTimeInterval(Double(offset) * 0.001)
        note.updatedAt = note.createdAt
        return note
    }
}

extension ThoughtNote {
    /// 折り返し用の空白を入れる前の全文。旧版でお題がタイトルだけの時も扱う。
    var promptCopyText: String? {
        guard kind != .free else { return nil }
        if !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return prompt }
        // 画像の仮タイトルや、回答だけの記録で先頭の回答をコピーしない。
        guard imageDataBase64.isEmpty, !(kind == .answers && usesAnswerRecords),
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return title
    }
}

/// 0.17：文の区切り（文節）ではなく、文字の量で折り返す（投票の画面と同じ見え方）。
/// 文字のあいだに幅のない空白を入れて、どこでも折り返せるようにする。
func giriCharacterWrapped(_ text: String) -> String {
    text.components(separatedBy: "\n").map { line in line.map(String.init).joined(separator: "\u{200B}") }.joined(separator: "\n")
}

// MARK: - 0.19 組手

enum KumiteOutcome: String, CaseIterable, Identifiable {
    case win, lose, draw
    var id: String { rawValue }
    var title: String {
        switch self {
        case .win: return "勝ち"
        case .lose: return "負け"
        case .draw: return "引き分け"
        }
    }
}

/// 主役から見た通算の成績（〇勝〇敗〇分）。
struct KumiteRecord: Equatable {
    var wins = 0
    var losses = 0
    var draws = 0
    var text: String { "\(wins)勝\(losses)敗" + (draws > 0 ? "\(draws)分" : "") }
}

func giriKumiteRecord(_ bouts: [KumiteBout]) -> KumiteRecord {
    var record = KumiteRecord()
    for bout in bouts {
        switch KumiteOutcome(rawValue: bout.outcome) {
        case .win?: record.wins += 1
        case .lose?: record.losses += 1
        case .draw?: record.draws += 1
        case nil: break
        }
    }
    return record
}

extension GiriEvent {
    /// その対戦の主役側（空なら主役全員）。
    func kumiteMains(of bout: KumiteBout) -> [String] { bout.mains.isEmpty ? kumiteMains : bout.mains }
    /// 自分が出た対戦か（主役側・相手側のどちらでも）。
    func kumiteIncludesSelf(_ bout: KumiteBout, isSelf: (String) -> Bool) -> Bool {
        kumiteMains(of: bout).contains(where: isSelf) || bout.opponents.contains(where: isSelf)
    }
}

// MARK: - 0.24 組手の出順

extension GiriEvent {
    /// 0.24：組手の1戦に出る相手の人数（主役の人数に合わせる。主役が未設定なら1人）。
    var kumiteBoutSize: Int { max(1, kumiteMains.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count) }

    /// 0.24：組手の対戦相手（参加者から主役を除いた人）。
    var kumiteOpponents: [String] {
        let mains = Set(kumiteMains.map(playerSearchKey))
        var seen = Set<String>()
        return participants.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !mains.contains(playerSearchKey($0)) && seen.insert(playerSearchKey($0)).inserted }
    }

    /// 0.24：組手の出順。記録した対戦の順を先に、まだ対戦にいない参加者を後ろに並べる。
    var kumiteOpponentOrder: [String] {
        let opponents = kumiteOpponents
        let known = Set(opponents.map(playerSearchKey))
        var seen = Set<String>()
        var order: [String] = []
        for name in kumiteBouts.flatMap(\.opponents) {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = playerSearchKey(trimmed)
            guard !trimmed.isEmpty, known.contains(key), seen.insert(key).inserted else { continue }
            order.append(trimmed)
        }
        for name in opponents where seen.insert(playerSearchKey(name)).inserted { order.append(name) }
        return order
    }
}

/// 0.24：出順から、主役の人数ずつで1戦にした対戦を作る。勝敗は各戦の最初の相手の名前で持つ。
/// 以前の対戦のID・メモ・主役側は、最初の相手が同じ対戦から引き継ぐ。
func giriKumiteBouts(order: [String], size: Int, outcomes: [String: String], previous: [KumiteBout]) -> [KumiteBout] {
    let step = max(1, size)
    var bouts: [KumiteBout] = []
    var index = 0
    while index < order.count {
        let chunk = Array(order[index..<min(order.count, index + step)])
        let key = playerSearchKey(chunk[0])
        var bout = previous.first { $0.opponents.first.map(playerSearchKey) == key } ?? KumiteBout()
        bout.opponents = chunk
        bout.outcome = outcomes[key] ?? ""
        bouts.append(bout)
        index += step
    }
    return bouts
}

// MARK: - 0.23 お題/回答の履歴の並び

/// 履歴の並び（新しい順・古い順・順位が高い順・得票率が高い順）。
enum GiriThoughtHistoryOrder: String, CaseIterable, Identifiable {
    case newest, oldest, rank, voteRate
    var id: String { rawValue }
    var title: String {
        switch self {
        case .newest: return "新しい順"
        case .oldest: return "古い順"
        case .rank: return "順位が高い順"
        case .voteRate: return "得票率が高い順"
        }
    }
}

extension ThoughtNote {
    /// 自分の回答のいちばん良い順位（提出した回答を優先。なければ記録のある回答）。
    var bestOwnPlacement: Int? {
        // 0.28：原案が他のメンバーのチーム回答は、自分の成績に入れない。
        let own = ownAnswerRecords.filter(\.countsForSelf)
        let submitted = own.filter(\.isSubmitted).compactMap(\.placement)
        return (submitted.isEmpty ? own.compactMap(\.placement) : submitted).filter { $0 > 0 }.min()
    }
    /// 自分の回答のいちばん高い得票率。
    var bestOwnVoteRate: Double? {
        let own = ownAnswerRecords.filter(\.countsForSelf)
        let submitted = own.filter(\.isSubmitted).compactMap(\.voteRate)
        return (submitted.isEmpty ? own.compactMap(\.voteRate) : submitted).filter(\.isFinite).max()
    }
}

/// 履歴を並べる。順位・得票率のないお題は、その並びでは後ろへ（その中は新しい順）。
func giriSortedThoughtHistory(_ notes: [ThoughtNote], order: GiriThoughtHistoryOrder, date: (ThoughtNote) -> Date) -> [ThoughtNote] {
    let dated = notes.map { (note: $0, date: date($0)) }
    func newer(_ a: (note: ThoughtNote, date: Date), _ b: (note: ThoughtNote, date: Date)) -> Bool {
        a.date == b.date ? a.note.id < b.note.id : a.date > b.date
    }
    let sorted: [(note: ThoughtNote, date: Date)]
    switch order {
    case .newest:
        sorted = dated.sorted(by: newer)
    case .oldest:
        sorted = dated.sorted { $0.date == $1.date ? $0.note.id < $1.note.id : $0.date < $1.date }
    case .rank:
        sorted = dated.sorted { a, b in
            switch (a.note.bestOwnPlacement, b.note.bestOwnPlacement) {
            case let (x?, y?): return x == y ? newer(a, b) : x < y
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return newer(a, b)
            }
        }
    case .voteRate:
        sorted = dated.sorted { a, b in
            switch (a.note.bestOwnVoteRate, b.note.bestOwnVoteRate) {
            case let (x?, y?): return x == y ? newer(a, b) : x > y
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return newer(a, b)
            }
        }
    }
    return sorted.map(\.note)
}

// MARK: - 0.25 組み合わせ（ブロック・トーナメント）

/// 1組の人数：形式（「横並び5人」「タイマン」）から。トーナメント（1対1）は2人。分からなければ4人。
func giriBoardBlockSize(_ stage: ResultStage, knockout: Bool) -> Int {
    if let opponents = giriOpponentSlotCount(stage.lineup) { return max(2, opponents + 1) }
    return knockout ? 2 : 4
}

/// 組の名前：2人ずつ（対戦）は「第1試合」、それ以外は「Aブロック」から。
func giriBoardBlockName(_ index: Int, size: Int) -> String {
    if size == 2 { return "第\(index + 1)試合" }
    let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
    return index < letters.count ? "\(letters[index])ブロック" : "ブロック\(index + 1)"
}

/// 名前を並びのまま、size 人ずつの組に分ける（同じ人は1回だけ）。
func giriBoardBlocks(members: [String], size: Int) -> [GiriBoardBlock] {
    let step = max(1, size)
    var seen = Set<String>()
    let names = members.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty && seen.insert(playerSearchKey($0)).inserted }
    var blocks: [GiriBoardBlock] = []
    var index = 0
    while index < names.count {
        blocks.append(GiriBoardBlock(name: giriBoardBlockName(blocks.count, size: step), members: Array(names[index..<min(names.count, index + step)])))
        index += step
    }
    return blocks
}

/// 勝ち上がった人（組の順・組の中の並び順）。
func giriBoardWinners(_ board: GiriStageBoard) -> [String] {
    board.blocks.flatMap { block in block.members.filter { member in block.winners.contains { playerSearchKey($0) == playerSearchKey(member) } } }
}

/// 組み合わせの1行（組の見出し、または人）。≡で並べ替える一覧に使う。
enum GiriBoardRow: Equatable, Identifiable {
    case header(String)
    case member(String)
    var id: String {
        switch self {
        case .header(let id): return "header:" + id
        case .member(let name): return "member:" + playerSearchKey(name)
        }
    }
}

func giriBoardRows(_ blocks: [GiriBoardBlock]) -> [GiriBoardRow] {
    blocks.flatMap { block in [GiriBoardRow.header(block.id)] + block.members.map { GiriBoardRow.member($0) } }
}

/// 並べ替えた行から組を作り直す。人は直前の見出しの組に入る（最初の見出しより上は最初の組）。
/// 勝ち上がりは、その人がまだ同じ組にいる時だけ残す。
func giriBoardBlocks(rows: [GiriBoardRow], previous: [GiriBoardBlock]) -> [GiriBoardBlock] {
    var blocks: [GiriBoardBlock] = []
    var leading: [String] = []
    for row in rows {
        switch row {
        case .header(let id):
            var block = previous.first { $0.id == id } ?? GiriBoardBlock(id: id)
            block.members = []
            blocks.append(block)
        case .member(let name):
            if blocks.isEmpty { leading.append(name) } else { blocks[blocks.count - 1].members.append(name) }
        }
    }
    if !leading.isEmpty {
        if blocks.isEmpty { blocks.append(GiriBoardBlock(name: giriBoardBlockName(0, size: max(2, leading.count)))) }
        blocks[0].members.insert(contentsOf: leading, at: 0)
    }
    let rebuilt = blocks.map { block in
        var value = block
        let keys = Set(block.members.map(playerSearchKey))
        value.winners = (previous.first { $0.id == block.id }?.winners ?? []).filter { keys.contains(playerSearchKey($0)) }
        return value
    }
    // 0.38：点・結果（entries）も人について動かす。
    return giriBoardMovingEntries(rebuilt, previous: previous).map(giriBoardSyncingWinners)
}

/// 勝ち上がりを付け外しする。2人の組（対戦）は勝った1人だけにする。
/// 0.38：結果を入れた人は、結果も勝ち上がりに合わせる（通過 ⇔ 敗退）。
func giriBoardTogglingWinner(_ block: GiriBoardBlock, name: String) -> GiriBoardBlock {
    var value = block
    let key = playerSearchKey(name)
    if value.winners.contains(where: { playerSearchKey($0) == key }) {
        value.winners.removeAll { playerSearchKey($0) == key }
    } else if value.members.count == 2 {
        value.winners = [name]
    } else {
        value.winners.append(name)
    }
    return giriBoardReconcilingResults(value)
}

/// 組の見出し（「Aブロック」「ブロックB」「1組」「グループC」「第2試合」など）。名前を返す。
func giriBoardHeader(_ text: String) -> String? {
    let value = giriHalfwidthAlphanumerics(text).replacingOccurrences(of: #"\s"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"[:：]$"#, with: "", options: .regularExpression)
    guard !value.isEmpty, value.count <= 12 else { return nil }
    let patterns = [#"^[A-Za-z0-9]{1,2}(ブロック|組|グループ|卓|班)$"#, #"^[一二三四五六七八九十]{1,3}(ブロック|組|グループ|卓|班)$"#,
                    #"^(ブロック|グループ|卓|班)[A-Za-z0-9]{1,2}$"#, #"^第?[0-9]{1,2}試合$"#]
    guard patterns.contains(where: { value.range(of: $0, options: .regularExpression) != nil }) else { return nil }
    return value
}

/// 組み合わせの画像から組を読む。見出しの下の名前を、同じ列のすぐ上の見出しの組に入れる。
/// 見出しがない時は、上から順（左右に山がある表は左 → 右）の名前を size 人ずつに分ける。
func giriBoardBlocks(lines: [GiriOCRLine], known: [String], size: Int) -> [GiriBoardBlock] {
    // 0.40：名前の横の点（「たろう 23pt」「はるか 5+0+4=9票」）も読み、組み合わせの点・結果に入れる。
    var scoredNames: [String: GiriLiveResultEntry] = [:]
    func plainClean(_ text: String) -> String? {
        let value = giriCleanParticipantText(text).name
        guard !value.isEmpty, !giriIsParticipantNoise(value), giriBoardHeader(value) == nil else { return nil }
        return giriMatchRegisteredName(value, truncated: false, known: known) ?? value
    }
    func clean(_ text: String) -> String? {
        guard let scored = giriBoardScoredLine(text) else { return plainClean(text) }
        guard let name = plainClean(scored.name) else { return nil }
        scoredNames[playerSearchKey(name)] = GiriLiveResultEntry(name: name, scores: scored.scores, total: scored.total)
        return name
    }
    func withScores(_ blocks: [GiriBoardBlock]) -> [GiriBoardBlock] {
        guard !scoredNames.isEmpty else { return blocks }
        return blocks.map { block -> GiriBoardBlock in
            var value = block
            value.entries = block.members.compactMap { scoredNames[playerSearchKey($0)] }.compactMap(giriBoardEntry(from:))
            return value
        }
    }
    let sorted = giriReadingOrder(lines)
    let headers = sorted.compactMap { line in giriBoardHeader(line.text).map { (line: line, name: $0) } }
    guard !headers.isEmpty else {
        let names = giriBracketOrder(lines).compactMap(clean)
        return withScores(giriBoardBlocks(members: names, size: size))
    }
    var blocks = headers.map { GiriBoardBlock(name: $0.name) }
    var seen = Set<String>()
    for line in sorted where giriBoardHeader(line.text) == nil {
        let above = headers.enumerated().filter { $0.element.line.midY < line.midY }
        guard !above.isEmpty, let name = clean(line.text), seen.insert(playerSearchKey(name)).inserted else { continue }
        let chosen: Int?
        if let left = line.minX, above.allSatisfy({ $0.element.line.minX != nil }) {
            let starts = above.filter { ($0.element.line.minX ?? 0) <= left + 0.04 }
            let rightmost = starts.map { $0.element.line.minX ?? 0 }.max()
            chosen = rightmost.flatMap { edge in starts.filter { abs(($0.element.line.minX ?? 0) - edge) < 0.02 }.max { $0.element.line.midY < $1.element.line.midY }?.offset }
        } else {
            let nearest = above.map { abs($0.element.line.midX - line.midX) }.min() ?? 0
            chosen = above.filter { abs($0.element.line.midX - line.midX) <= nearest + 0.08 }.max { $0.element.line.midY < $1.element.line.midY }?.offset
        }
        if let chosen { blocks[chosen].members.append(name) }
    }
    return withScores(blocks.filter { !$0.members.isEmpty })
}

/// 0.40：組み合わせ表の 1 行の名前と点（「たろう 23pt」「はるか 5+0+4=9票」）。点の単位か「＝」の式がある時だけ（名前の数字と間違えないため）。
func giriBoardScoredLine(_ text: String) -> (name: String, scores: [Double], total: Double)? {
    let value = giriHalfwidthAlphanumerics(text).trimmingCharacters(in: .whitespacesAndNewlines)
    guard let groups = giriRegexGroups(#"^(.*?\S)\s*((?:[0-9]+(?:\.[0-9]+)?\s*\+\s*)+[0-9]+(?:\.[0-9]+)?\s*=\s*)?([0-9]+(?:\.[0-9]+)?)\s*(?:pt|PT|Pt|票|点|ポイント|P)$"#, in: value).first,
          let total = Double(groups[3]) else { return nil }
    let name = groups[1].trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, name.range(of: #"^[0-9\s.+=]+$"#, options: .regularExpression) == nil else { return nil }
    let scores = groups[2].components(separatedBy: CharacterSet(charactersIn: "+=")).compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
    return (name, scores, total)
}

/// 組み合わせから、自分の記録（組・相手・通過／敗退）を入れる。自分がいない組み合わせは何もしない。
/// 通過／敗退は、組の勝ち上がりが決まっていて、自分の結果が未記録か組み合わせから入れた結果の時だけ変える。
/// 0.38：組の点・順位・結果（entries）と周ごとの組（roundID）も使う（TournamentRecords.swift）。
func giriApplyingBoard(_ board: GiriStageBoard, to stage: ResultStage, isSelf: (String) -> Bool) -> ResultStage {
    giriApplyingBoardRecords(board, to: stage, isSelf: isSelf)
}


// MARK: - 0.26 プレイヤーの統合

/// 統合した人のプロフィール：統合先の項目を残し、空の項目だけ candidate から足す。メモは両方を残し、別名義はまとめる。
func giriMergedPlayer(_ target: GiriPlayer, with candidate: GiriPlayer, oldName: String) -> GiriPlayer {
    var merged = target
    func fill(_ value: inout String, _ other: String) {
        if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { value = other.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
    fill(&merged.furigana, candidate.furigana)
    fill(&merged.region, candidate.region)
    fill(&merged.prefecture, candidate.prefecture)
    fill(&merged.iconDataBase64, candidate.iconDataBase64)
    fill(&merged.twitterUrl, candidate.twitterUrl)
    fill(&merged.twitterName, candidate.twitterName)
    let memo = candidate.memo.trimmingCharacters(in: .whitespacesAndNewlines)
    if !memo.isEmpty && !merged.memo.contains(memo) {
        merged.memo = merged.memo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? memo : merged.memo + "\n" + memo
    }
    var seen: Set<String> = [playerSearchKey(merged.name), playerSearchKey(oldName)]
    merged.aliases = (target.aliases + candidate.aliases).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty && seen.insert(playerSearchKey($0)).inserted }
    // 0.29：Xのアカウントも両方残す（同じIDは1つ）。
    var handles = Set(target.xAccounts.map { playerSearchKey($0.cleanHandle + "|" + $0.displayName) })
    merged.xAccounts = target.xAccounts + candidate.xAccounts.filter { handles.insert(playerSearchKey($0.cleanHandle + "|" + $0.displayName)).inserted }
    return merged
}


// MARK: - 0.27 同じ会の複数の大会

/// 大会名に番号を付ける。元の大会（大会）の名前が「大会名1」なら「大会名2」…、
/// 通常会の中の大会は「会名 大会1」…。
func giriNumberedTournamentTitle(rootTitle: String, rootIsTournament: Bool, groupCount: Int, number: Int) -> String {
    let title = rootTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    guard rootIsTournament else { return title + " 大会\(number)" }
    // 元の大会をもう「大会名1」にしてあれば、その「1」を外した名前に番号を付ける。
    let base = groupCount >= 2 && title.hasSuffix("1") ? String(title.dropLast()) : title
    return base + "\(number)"
}

/// 同じ会の大会の名前が「大会名1」「大会名2」…と番号だけ違う時の「大会名」。そうでなければ nil。
func giriTournamentGroupBase(_ titles: [String]) -> String? {
    let trimmed = titles.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    guard trimmed.count >= 2, let first = trimmed.first, first.hasSuffix("1") else { return nil }
    let base = String(first.dropLast())
    guard !base.isEmpty else { return nil }
    for (offset, title) in trimmed.enumerated() where title != base + "\(offset + 1)" {
        // 作った順と番号がずれていても、番号だけ違う名前ならよい。
        guard title.hasPrefix(base), Int(title.dropFirst(base.count)) != nil else { return nil }
    }
    return base
}

// MARK: - 0.27 ルールの読み取り（ルールのページの画像の文字から）

/// 読み取ったルールの文から、日程・回数・リーグ・規定数・プレーオフ・大会の段階などを入れる。
/// 読めた所だけを変え、ほかの値はそのまま残す。返り値の found は読めた項目の名前（画面に出す）。
func giriRuleReadingText(_ raw: String, into base: GiriRule) -> (rule: GiriRule, found: [String]) {
    var rule = base
    var found: [String] = []
    let text = giriHalfwidthDigits(raw)
        .replacingOccurrences(of: "～", with: "〜").replacingOccurrences(of: "~", with: "〜")
    let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    func number(_ value: String) -> Int? { Int(value) }
    func firstInt(_ pattern: String, in line: String) -> Int? {
        giriRegexGroups(pattern, in: line).first.flatMap { $0.count > 1 ? number($0[1]) : nil }
    }
    /// 「2分の1」「1/2」を「1/2」にする。
    func fraction(in line: String) -> String? {
        if let groups = giriRegexGroups(#"([0-9]+)\s*分の\s*([0-9]+)"#, in: line).first, let d = number(groups[1]), let n = number(groups[2]), n > 0, n <= d { return "\(n)/\(d)" }
        if let groups = giriRegexGroups(#"([0-9]+)\s*/\s*([0-9]+)"#, in: line).first, let n = number(groups[1]), let d = number(groups[2]), n > 0, n <= d { return "\(n)/\(d)" }
        if line.contains("半数") || line.contains("半分") { return "1/2" }
        return nil
    }
    func leagueNames(in line: String) -> [String] {
        giriRegexGroups(#"([0-9]+)\s*部"#, in: line).compactMap { $0.count > 1 ? "\($0[1])部" : nil }
    }

    // 日程
    if let days = lines.lazy.compactMap({ firstInt(#"投稿(?:期間|期限)?\s*[:は]?\s*([0-9]+)\s*日"#, in: $0) }).first, (1...365).contains(days) {
        rule.submissionDays = days; found.append("投稿\(days)日")
    }
    if let days = lines.lazy.compactMap({ firstInt(#"投票(?:期間|期限)?\s*[:は]?\s*([0-9]+)\s*日"#, in: $0) }).first, (1...365).contains(days) {
        rule.votingDays = days; found.append("投票\(days)日")
    }
    if let bonus = lines.lazy.compactMap({ firstInt(#"投票ボーナス\s*[:は]?\s*([0-9]+)\s*点"#, in: $0) }).first {
        rule.voteBonusPoints = bonus; found.append("投票ボーナス\(bonus)点")
    }

    if rule.effectiveScope == .regular {
        // 1シーズンの回数
        let cyclePatterns = [#"全\s*([0-9]+)\s*回"#, #"([0-9]+)\s*回で\s*1\s*シーズン"#, #"1\s*シーズン\s*[:はに]?\s*([0-9]+)\s*回"#]
        if let count = lines.lazy.compactMap({ line in cyclePatterns.lazy.compactMap { firstInt($0, in: line) }.first }).first, (1...200).contains(count) {
            rule.regularCycleCount = count; found.append("全\(count)回")
        }
        // リーグ（2つ以上の「○部」がある時）
        var names: [String] = []
        for line in lines { for name in leagueNames(in: line) where !names.contains(name) { names.append(name) } }
        names.sort { (Int($0.dropLast()) ?? 0) < (Int($1.dropLast()) ?? 0) }
        if names.count >= 2 {
            if rule.leagues != names { rule.setLeagues(names) }
            found.append("リーグ（" + names.joined(separator: "・") + "）")
        }
        // 0.28：タッグのページ（「〜タッグが残留」「タッグを組んでいない」など）は、タッグ部門の決まりとして読む。
        let isTagPage = lines.contains { line in
            line.range(of: #"[0-9]+\s*タッグ"#, options: .regularExpression) != nil || line.contains("タッグを組") || line.contains("2人のH得票率")
        }
        if isTagPage && rule.tagDivision == nil {
            rule.tagDivision = GiriRuleTagDivision(leagueDetails: rule.leagues.map { GiriRuleLeague(name: $0) })
            found.append("タッグ部門")
        }
        // 決まりを持っていないリーグ（0.26以前のルール）も直せるように、名前と同じ順にそろえる。
        if rule.leagueDetails.map(\.name) != rule.leagues || (rule.tagDivision.map { $0.leagueDetails.map(\.name) != rule.leagues } ?? false) {
            rule.setLeagues(rule.leagues)
        }
        /// シングルのリーグの決まりを直す（お題の選び方・日程など、シングルとタッグで同じもの）。
        func updateSingle(_ name: String, _ change: (inout GiriRuleLeague) -> Void) {
            guard let index = rule.leagueDetails.firstIndex(where: { $0.name == name }) else { return }
            change(&rule.leagueDetails[index])
        }
        /// 順位の決まり（入れ替え・残留・規定数など）。タッグのページはタッグ部門に入れる。
        func update(_ name: String, _ change: (inout GiriRuleLeague) -> Void) {
            guard isTagPage else { updateSingle(name, change); return }
            guard let index = rule.tagDivision?.leagueDetails.firstIndex(where: { $0.name == name }) else { return }
            if var detail = rule.tagDivision?.leagueDetails[index] {
                change(&detail)
                rule.tagDivision?.leagueDetails[index] = detail
            }
        }
        for line in lines {
            let special = line.contains("プレーオフ") || line.contains("エキシビション")
            // 規定数（「1部：結果お題数の2分の1以上」など）
            if line.contains("以上"), !special {
                // リーグごとに書いてある時（「1部：結果お題数の1/2以上、2部：1/8以上」）は、それぞれに入れる。
                var assigned = false
                for groups in giriRegexGroups(#"([0-9]+)\s*部[^0-9]{0,15}?([0-9]+)\s*(?:分の\s*([0-9]+)|/\s*([0-9]+))"#, in: line) {
                    let pair = groups[3].isEmpty ? (number(groups[2]), number(groups[4])) : (number(groups[3]), number(groups[2]))
                    guard let n = pair.0, let d = pair.1, n > 0, n <= d else { continue }
                    update("\(groups[1])部") { $0.requiredFraction = "\(n)/\(d)" }
                    assigned = true
                }
                if !assigned, let value = fraction(in: line) {
                    let leagues = leagueNames(in: line)
                    for name in leagues { update(name) { $0.requiredFraction = value } }
                    assigned = !leagues.isEmpty
                }
                if assigned { found.append("規定数") }
            }
            // 「4題から1題」
            for groups in giriRegexGroups(#"([0-9]+)\s*部[^0-9]{0,12}?([0-9]+)\s*題から\s*1\s*題"#, in: line) {
                if let choices = number(groups[2]) { updateSingle("\(groups[1])部") { $0.promptChoices = choices } }
            }
            // 0.28：「1部は1題につき2投稿」
            for groups in giriRegexGroups(#"([0-9]+)\s*部[はでの]?\s*1\s*題につき\s*([0-9]+)\s*(?:投稿|回答)"#, in: line) {
                if let answers = number(groups[2]) { updateSingle("\(groups[1])部") { $0.answersPerPrompt = answers } }
            }
            // 0.28：「1部は上から8ボケ、2部は上から4ボケ」
            for groups in giriRegexGroups(#"([0-9]+)\s*部[はでの]?\s*上から\s*の?\s*([0-9]+)\s*(?:ボケ|回答)"#, in: line) {
                if let top = number(groups[2]) { update("\(groups[1])部") { $0.topAnswerCount = top } }
            }
            // 入れ替え（「1部下位15名と2部上位15名」）
            if !special && (line.contains("入れ替え") || line.contains("入替") || line.contains("昇格") || line.contains("降格")) {
                for groups in giriRegexGroups(#"([0-9]+)\s*部\s*[のはで]?\s*(上位|下位)\s*([0-9]+)\s*(?:名|人|タッグ|組)"#, in: line) {
                    guard let count = number(groups[3]) else { continue }
                    update("\(groups[1])部") { league in
                        if groups[2] == "上位" { league.promotionCount = count } else { league.relegationCount = count }
                    }
                }
                found.append("入れ替え")
            }
            if line.contains("最下位") && (line.contains("対象外") || line.contains("規定") || line.contains("満たない") || line.contains("組んでいない")) {
                for name in leagueNames(in: line).prefix(1) { update(name) { $0.unqualifiedRanksLast = true } }
            } else if line.contains("集計対象外") && (line.contains("満たない") || line.contains("組んでいない")) {
                for name in leagueNames(in: line).prefix(1) { update(name) { $0.unqualifiedExcluded = true } }
            }
            if isTagPage {
                if line.contains("合計") && line.contains("得票率") && line.contains("人") { rule.tagDivision?.teamScoring = "sum"; found.append("タッグの成績") }
                if line.contains("満たない") && line.range(of: #"0\s*と?し?て?扱"#, options: .regularExpression) != nil { rule.tagDivision?.memberShortfallZero = true }
                if line.contains("同率") { rule.tagDivision?.tieBreak = line }
                if line.contains("タッグの結成") || line.contains("解消") {
                    let note = rule.tagDivision?.formationNote ?? ""
                    rule.tagDivision?.formationNote = note.isEmpty ? line : note + line
                }
                if line.contains("プレーオフ"), let entrants = firstInt(#"上位\s*([0-9]+)\s*(?:タッグ|組)"#, in: line) {
                    rule.tagDivision?.playoffEntrants = entrants
                }
            }
            if !isTagPage && (line.contains("同率") || line.contains("同点")) { rule.tieBreak = line; found.append("同率の扱い") }
            // プレーオフ・エキシビション
            for (word, kind) in [("プレーオフ", SitePeriodKind.playoff), ("エキシビション", SitePeriodKind.exhibition)] where line.contains(word) && !(isTagPage && kind == .playoff) {
                var plan = rule.specialPlans.first { $0.kind == kind } ?? GiriRuleSpecialPlan(kind: kind, title: word, submissionDays: rule.submissionDays, votingDays: rule.votingDays)
                if let entrants = firstInt(#"上位\s*([0-9]+)\s*[名人]"#, in: line) { plan.entrantCount = entrants }
                if let league = leagueNames(in: line).first { plan.entrantLeague = league }
                if line.contains("合計") { plan.ranking = GiriRuleScoring.total.rawValue }
                if line.contains("含めない") || line.contains("含まない") || line.contains("含みません") { plan.countsInSeason = false }
                if let index = rule.specialPlans.firstIndex(where: { $0.kind == kind }) { rule.specialPlans[index] = plan } else { rule.specialPlans.append(plan); found.append(word) }
            }
        }
        // 0.28：リーグの見出し（「1部 NIGHT」など）の下に書いてある、そのリーグの決まりと日程を読む。
        var current: String? = nil
        for line in lines {
            let names = leagueNames(in: line)
            let compact = line.replacingOccurrences(of: " ", with: "")
            if let first = names.first, names.count == 1, compact.hasPrefix(first) {
                // 「1部 NIGHT」「1部は、…」のように、行の頭のリーグを、続く行のリーグにする。
                current = first
                let rest = compact.dropFirst(first.count).trimmingCharacters(in: .whitespaces)
                if !isTagPage, rest.range(of: #"^[A-Za-z]{2,12}"#, options: .regularExpression) != nil,
                   let word = giriRegexGroups(#"^([A-Za-z]{2,12})"#, in: rest).first?[1] {
                    updateSingle(first) { $0.subtitle = word.uppercased() }
                }
                continue
            }
            // 見出しのない段落（プレーオフ・エントリーについて・その他）に入ったら、リーグの続きとして読まない。
            if line.contains("プレーオフ") || line.contains("について") || line.contains("その他") || line.contains("エキシビション") { current = nil; continue }
            guard names.isEmpty, let league = current else { continue }
            if let top = firstInt(#"上から\s*の?\s*([0-9]+)\s*(?:ボケ|回答)"#, in: line) { update(league) { $0.topAnswerCount = top } }
            if let stay = firstInt(#"上位\s*([0-9]+)\s*(?:名|人|タッグ|組)\s*が?\s*残留"#, in: line) { update(league) { $0.stayCount = stay } }
            if let up = firstInt(#"上位\s*([0-9]+)\s*(?:名|人|タッグ|組)\s*が?\s*昇格"#, in: line) { update(league) { $0.promotionCount = up } }
            if let down = firstInt(#"下位\s*([0-9]+)\s*(?:名|人|タッグ|組)\s*が?\s*降格"#, in: line) { update(league) { $0.relegationCount = down } }
            if let choices = firstInt(#"([0-9]+)\s*題から\s*1\s*題"#, in: line) { updateSingle(league) { $0.promptChoices = choices } }
            if let days = firstInt(#"エントリー\s*([0-9]+)\s*日"#, in: line) { updateSingle(league) { $0.entryDays = days }; found.append("エントリー") }
            if let days = firstInt(#"^\s*投稿\s*([0-9]+)\s*日"#, in: line) { updateSingle(league) { $0.submissionDays = days } }
            if let days = firstInt(#"^\s*投票\s*([0-9]+)\s*日"#, in: line) { updateSingle(league) { $0.votingDays = days } }
        }
        // リーグごとの日数がルール全体と同じなら、リーグには持たない。
        for index in rule.leagueDetails.indices {
            if rule.leagueDetails[index].submissionDays == rule.submissionDays { rule.leagueDetails[index].submissionDays = nil }
            if rule.leagueDetails[index].votingDays == rule.votingDays { rule.leagueDetails[index].votingDays = nil }
        }
        if rule.leagueDetails.contains(where: { $0.topAnswerCount != nil }) || (rule.tagDivision?.leagueDetails.contains { $0.topAnswerCount != nil } ?? false) {
            found.append("上位の回答の平均")
        }
        if lines.contains(where: { $0.contains("エントリー") && ($0.contains("先着") || $0.contains("定員")) }) && rule.entryNote.isEmpty {
            rule.entryNote = lines.filter { $0.contains("エントリー") && ($0.contains("先着") || $0.contains("定員") || $0.contains("取り下げ")) }.joined()
        }
    } else {
        // 大会の段階（出てきた順。「1〜4回戦」は1回戦から4回戦に分ける）
        var stages: [GiriRuleStage] = []
        /// 段階を足す（もうある時は、形式・勝ち抜けの分かった所だけ入れる）。line はその段階が書かれた文の区切り。
        func add(_ name: String, _ kind: StageKind, line: String) {
            var stage = stages.first { $0.name == name } ?? GiriRuleStage(name: name, kind: kind.rawValue)
            if line.contains("タイマン") || line.contains("1対1") || line.range(of: #"1\s*vs\s*1"#, options: [.regularExpression, .caseInsensitive]) != nil { stage.lineup = "タイマン（1対1）" }
            else if line.contains("グループ") { stage.lineup = "グループ対戦" }
            else if line.contains("お題毎") || line.contains("お題ごと") { stage.lineup = "お題ごとに勝ち抜け" }
            if let count = firstInt(#"上位\s*([0-9]+)\s*[名人]"#, in: line) { stage.advanceCount = count; stage.advanceFraction = nil }
            else if line.contains("勝ち抜け") || line.contains("通過") || line.contains("勝ち上がり"), let value = fraction(in: line) { stage.advanceFraction = value; stage.advanceCount = nil }
            if let index = stages.firstIndex(where: { $0.name == name }) { stages[index] = stage } else { stages.append(stage) }
        }
        // 0.29：「①予選（8人2ブロック）」「2. 本戦」のように番号を付けて並べた段階を先に読む。
        // 段階の下の行（次の番号まで）にある審査方法・上位○名・お題の数も、その段階に入れる。
        let numbered = giriNumberedRuleStages(lines)
        if numbered.count >= 2 {
            stages = numbered
        }
        // 「1〜4回戦、準決勝、決勝。準決勝だけタイマン」のように、文の区切りごとに段階と形式を読む。
        let segments = numbered.count >= 2 ? [] : lines.flatMap { $0.components(separatedBy: CharacterSet(charactersIn: "、。,，・→⇒>＞")) }
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for line in segments {
            for groups in giriRegexGroups(#"([0-9]+)\s*〜\s*([0-9]+)\s*回戦"#, in: line) {
                if let from = number(groups[1]), let to = number(groups[2]), from <= to, to - from < 20 {
                    for value in from...to { add("\(value)回戦", .other, line: line) }
                }
            }
            for groups in giriRegexGroups(#"(?<![0-9〜])([0-9]+)\s*回戦"#, in: line) { add("\(groups[1])回戦", .other, line: line) }
            let named: [(String, StageKind)] = [("予選リーグ", .qualifier), ("予選", .qualifier), ("本戦", .main), ("敗者復活戦", .repechage), ("敗者復活", .repechage),
                                                ("準々決勝", .quarterfinal), ("準決勝", .semifinal), ("決勝リーグ", .main), ("決勝戦", .final), ("決勝", .final)]
            var rest = line
            for (word, kind) in named where rest.contains(word) {
                // 長い名前を先に取る（「予選リーグ」と「予選」を両方足さない）。
                add(word, kind, line: line)
                rest = rest.replacingOccurrences(of: word, with: "")
            }
        }
        // 「お題毎に上位半数勝ち抜け」のように全体で決まっている時は、決勝以外の段階に入れる。
        if let line = lines.first(where: { ($0.contains("勝ち抜け") || $0.contains("通過")) && fraction(in: $0) != nil }), let value = fraction(in: line) {
            for index in stages.indices where stages[index].stageKind != .final && stages[index].advanceCount == nil && stages[index].advanceFraction == nil {
                stages[index].advanceFraction = value
            }
            if stages.isEmpty { rule.advanceFraction = value }
        }
        if stages.count >= 2 {
            rule.stages = stages
            found.append("大会の流れ（" + stages.map(\.name).joined(separator: "→") + "）")
        }
        if lines.contains(where: { $0.contains("チーム戦") || $0.contains("団体戦") }) { rule.tournamentFormat = .team; found.append("チーム戦") }
        else if lines.contains(where: { $0.contains("タッグ") }) { rule.tournamentFormat = .pair; found.append("タッグ戦") }
        // 0.29：「タイマントーナメント」など1対1の勝ち抜き（生大喜利）。
        if rule.kind == .live, lines.contains(where: { $0.contains("タイマン") && $0.contains("トーナメント") }) { rule.knockout = true; found.append("トーナメント") }
        // 0.29：大会全体の審査方法（段階ごとに書いていない時）。
        if rule.judging.isEmpty, let judging = lines.lazy.compactMap({ giriRuleJudgingText($0) }).first {
            rule.judging = judging
            found.append("審査方法")
        }
    }
    var seen = Set<String>()
    return (rule, found.filter { seen.insert($0).inserted })
}


// MARK: - 0.28 チーム戦の回答

extension GiriEvent {
    /// 自分のチームのメンバー（自分を除く）。チーム戦の大会だけ。
    func teammates(isSelf: (String) -> Bool) -> [String] {
        guard meetingType == .tournament, tournamentFormat != .individual else { return [] }
        let team = teams.first { $0.id == myTeamId || $0.isMine }
        var seen = Set<String>()
        return ((team?.members ?? []) + (tournamentResult?.members ?? []))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !isSelf($0) && seen.insert(playerSearchKey($0)).inserted }
    }
}

extension AnswerRecord {
    /// 0.28：チーム戦の回答として、その人の成績に数える回答か（メンバーの回答か、その人が原案のチーム回答）。
    var isTeamCredit: Bool { isTeammate || (isOwn && !creditedName.isEmpty) }
}

/// 0.28：原案が自分の時の値（自分の名前を変えても変わらないように、名前ではなく印で持つ）。
let giriSelfDrafter = "@self"

extension GiriEvent {
    /// 0.28：その段階に出たチームのメンバー（自分を除く）。途中でメンバーが変わる大会は段階ごとのメンバー、
    /// 欠員になったメンバーは除く。段階が分からない時はチームのメンバー。
    func teammates(isSelf: (String) -> Bool, stageID: String?) -> [String] {
        let base = teammates(isSelf: isSelf)
        let stages = tournamentResult?.stages ?? []
        guard hasMemberChanges, let stageID,
              var stage = stages.first(where: { $0.id == stageID || ($0.roundId != nil && $0.roundId == stageID) }) else { return base }
        // 回（お題）の記録は、メンバーを入れた段階全体の記録に合わせる。
        if stage.members.isEmpty && stage.absentMembers.isEmpty, stage.roundId != nil,
           let wide = stages.first(where: { $0.roundId == nil && $0.stageId != nil && $0.stageId == stage.stageId }) { stage = wide }
        let absent = Set(stage.absentMembers.map(playerSearchKey))
        var seen = Set<String>()
        let names = (stage.members.isEmpty ? base : stage.members)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !isSelf($0) && !absent.contains(playerSearchKey($0)) && seen.insert(playerSearchKey($0)).inserted }
        return names
    }
    /// 0.28：チーム戦の大会か（回答をチームの回答として扱う）。
    var isTeamTournament: Bool { meetingType == .tournament && tournamentFormat != .individual }
}

/// 0.28：チーム戦の大会のお題の回答に「チーム戦の回答」の印を付ける（保存する時）。
func giriMarkingTeamAnswers(_ note: ThoughtNote, event: GiriEvent?) -> ThoughtNote {
    guard let event, event.isTeamTournament else { return note }
    var copy = note
    let records = note.effectiveAnswerRecords
    guard records.contains(where: { $0.isOwn && !$0.isTeamAnswer }) else { return note }
    copy.answerRecords = records.map { record in
        var value = record
        if value.isOwn { value.isTeamAnswer = true }
        return value
    }
    copy.usesAnswerRecords = true
    return copy
}

/// 0.28：サイトのシーズンに組んだタッグの相手（回ごとの相手。多い順。回に相手がなければサイトの相手）。
func giriSeasonTagPartners(site: OnlineSite, seasonID: String?, events: [GiriEvent]) -> [(name: String, cycles: Int)] {
    var counts: [String: (name: String, cycles: Int)] = [:]
    var order: [String] = []
    for event in events where event.onlineSiteId == site.id && event.isActualParticipant && event.siteSeasonID == seasonID {
        let name = event.tagPartner.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { continue }
        let key = playerSearchKey(name)
        if counts[key] == nil { order.append(key); counts[key] = (name, 0) }
        counts[key]?.cycles += 1
    }
    let partners = order.compactMap { counts[$0] }.sorted { $0.cycles > $1.cycles }
    if partners.isEmpty, site.division == "tag", !site.tagPartner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return [(site.tagPartner.trimmingCharacters(in: .whitespacesAndNewlines), 0)]
    }
    return partners
}

/// 0.28：次の回にタッグで出る時の相手の候補（このサイトで最後に組んだ相手。なければサイトの相手）。
func giriLastTagPartner(site: OnlineSite, events: [GiriEvent]) -> String {
    let latest = events.filter { $0.onlineSiteId == site.id && !$0.tagPartner.isEmpty }
        .max { ($0.effectiveRounds.compactMap(\.submissionStart).min() ?? $0.createdAt) < ($1.effectiveRounds.compactMap(\.submissionStart).min() ?? $1.createdAt) }
    return latest?.tagPartner ?? site.tagPartner
}


// MARK: - 0.29 番号付きの段階・審査方法の読み取り

/// 段階ではない番号付きの項目（進行の説明など）。
private let giriNonStageWords = ["祝福", "撤収", "休憩", "受付", "開場", "乾杯", "表彰", "閉会", "開会", "挨拶", "注意", "募集", "参加費", "会場", "日時", "定員", "懇親", "集合", "解散", "説明", "抽選"]

/// 審査方法の書き方（「印象審査（3票振り分け）」など）。なければ nil。
func giriRuleJudgingText(_ line: String) -> String? {
    let text = giriHalfwidthDigits(line)
    guard let groups = giriRegexGroups(#"(印象審査|拍手審査|挙手審査|加点審査|超加点審査|超加点|審査員審査|投票審査|拍手|挙手)\s*(?:[（(]([^）)]{1,20})[）)])?"#, in: text).first else { return nil }
    return groups[2].isEmpty ? groups[1] : groups[1] + "（" + groups[2] + "）"
}

/// 「①ウォーミングアップ（8人4ブロック 3分）」「2. 予選」のように番号を付けて並べた段階。
/// 番号の後ろの名前を段階の名前、括弧の中を形式にし、次の番号までの行の審査方法・上位○名・お題の数を入れる。
func giriNumberedRuleStages(_ rawLines: [String]) -> [GiriRuleStage] {
    let lines = rawLines.map { giriHalfwidthDigits($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    let circled = "①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮⑯⑰⑱⑲⑳"
    // 0.30：出場者の一覧（「1. A、B（チーム名）」）は段階にしない。
    let entryLines = Set(giriNumberedRuns(lines).filter(giriIsEntryRun).flatMap { $0.flatMap(\.allLines) })
    var stages: [GiriRuleStage] = []
    var current: Int? = nil
    for (index, line) in lines.enumerated() {
        if entryLines.contains(index) { current = nil; continue }
        var header: (name: String, detail: String)? = nil
        if let first = line.first, circled.contains(first) {
            let rest = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
            header = giriSplitStageHeader(rest)
        } else if let groups = giriRegexGroups(#"^(?:[0-9]{1,2}\s*[.．)）]|[（(][0-9]{1,2}[）)])\s*(.+)$"#, in: line).first {
            header = giriSplitStageHeader(groups[1])
        }
        if let header {
            let name = header.name
            if name.isEmpty || name.count > 16 || giriNonStageWords.contains(where: { name.contains($0) }) {
                current = nil
                continue
            }
            var stage = GiriRuleStage(name: name, kind: giriInferredStageKind(name).rawValue)
            stage.lineup = header.detail
            giriFillStageDetails(&stage, from: header.detail)
            stages.append(stage)
            current = stages.count - 1
            continue
        }
        guard let index = current else { continue }
        giriFillStageDetails(&stages[index], from: line)
    }
    return stages
}

/// 「予選（8人2ブロック）」を名前と括弧の中に分ける。
private func giriSplitStageHeader(_ text: String) -> (name: String, detail: String) {
    let value = text.trimmingCharacters(in: .whitespaces)
    if let groups = giriRegexGroups(#"^([^（(【\[]+?)\s*[（(【\[]([^）)】\]]*)[）)】\]]"#, in: value).first {
        return (groups[1].trimmingCharacters(in: .whitespaces), groups[2].trimmingCharacters(in: .whitespaces))
    }
    // 括弧がない時は、最初の区切り（空白・読点・コロン）までを名前にする。
    let name = value.split(whereSeparator: { " 　、。:：".contains($0) }).first.map(String.init) ?? value
    return (name, "")
}

/// 段階の説明の行から、審査方法・勝ち抜け・お題の数を入れる（まだ入れていない所だけ）。
private func giriFillStageDetails(_ stage: inout GiriRuleStage, from line: String) {
    if stage.judging.isEmpty, let judging = giriRuleJudgingText(line) { stage.judging = judging }
    if stage.advanceCount == nil, let groups = giriRegexGroups(#"(各組|各ブロック|ブロック|組)?\s*上位\s*([0-9]+)\s*(?:名|人|組|チーム)"#, in: line).first,
       let count = Int(groups[2]) {
        stage.advanceCount = count
        if !groups[1].isEmpty && stage.advanceNote.isEmpty { stage.advanceNote = "各組上位\(count)" }
    }
    if stage.promptCount == nil, let groups = giriRegexGroups(#"お題\s*([0-9]+)\s*(?:問|題)"#, in: line).first, let count = Int(groups[1]) {
        stage.promptCount = count
    }
    if stage.lineup.isEmpty || !stage.lineup.contains("タイマン") {
        if line.contains("タイマン") || line.contains("1対1") { stage.lineup = stage.lineup.isEmpty ? "タイマン（1対1）" : stage.lineup + "・タイマン" }
    }
}


/// 0.30：読み取った行を上から順に並べる（同じ行は左から）。同じ行かどうかは文字の高さの半分で決める。
/// 縦に長い画面（ツイプラなど）では位置が画像全体に対する割合で、行の間が 0.004 より狭くなるため、
/// 決まった幅で比べると別の行を同じ行として左右の順に並べてしまう。高さが分からない時だけ fallback を使う。
func giriReadingOrder(_ lines: [GiriOCRLine], fallback: Double = 0.004) -> [GiriOCRLine] {
    let byY = lines.enumerated().sorted { $0.element.midY == $1.element.midY ? $0.offset < $1.offset : $0.element.midY < $1.element.midY }.map(\.element)
    var rows: [[GiriOCRLine]] = []
    for line in byY {
        if let anchor = rows.last?.first {
            let height = max(anchor.height, line.height)
            let tolerance = height > 0 ? height * 0.5 : fallback
            if abs(line.midY - anchor.midY) < tolerance {
                rows[rows.count - 1].append(line)
                continue
            }
        }
        rows.append([line])
    }
    return rows.flatMap { row in row.enumerated().sorted { $0.element.midX == $1.element.midX ? $0.offset < $1.offset : $0.element.midX < $1.element.midX }.map(\.element) }
}

/// 0.29：読み取った行を上から順に1つの文にする（同じ高さの行は左から）。
func giriOCRText(_ lines: [GiriOCRLine]) -> String {
    giriReadingOrder(lines).map(\.text).joined(separator: "\n")
}


// MARK: - 0.29 登録した会場・部屋の照合

/// 住所の照合に使う部分（都道府県を外し、番地の数字より前の「〇〇区〇〇町」まで）。短すぎる時は nil。
func giriAddressKey(_ address: String) -> String? {
    var value = playerSearchKey(giriHalfwidthDigits(address))
    if let range = value.range(of: #"^(東京都|北海道|(京都|大阪)府|.{2,3}県)"#, options: .regularExpression) { value.removeSubrange(range) }
    if let digit = value.firstIndex(where: { $0.isNumber }) { value = String(value[..<digit]) }
    value = value.trimmingCharacters(in: CharacterSet(charactersIn: "丁目番地号-"))
    return value.count >= 4 ? value : nil
}

/// ページの文に、登録した会場の名前（長い方を優先）か住所があれば、その会場。
func giriRegisteredVenue(in lines: [String], venues: [String], addresses: [String: String] = [:]) -> String? {
    let text = playerSearchKey(giriHalfwidthDigits(lines.joined(separator: " ")))
    if let hit = venues.filter({ playerSearchKey($0).count >= 2 && text.contains(playerSearchKey($0)) }).max(by: { playerSearchKey($0).count < playerSearchKey($1).count }) {
        return hit
    }
    // 少し違う名前で書いてある時は、住所で照合する（1つに決まる時だけ）。
    let byAddress = addresses.compactMap { name, address -> String? in
        guard let key = giriAddressKey(address), text.contains(key) else { return nil }
        return name
    }
    return byAddress.count == 1 ? byAddress[0] : nil
}

/// ページの文に、その会場に登録した部屋（長い方を優先）があれば、その部屋。
func giriRegisteredRoom(in lines: [String], rooms: [String]) -> String? {
    let text = playerSearchKey(giriHalfwidthDigits(lines.joined(separator: " ")))
    return rooms.filter { playerSearchKey(giriHalfwidthDigits($0)).count >= 2 && text.contains(playerSearchKey(giriHalfwidthDigits($0))) }
        .max { $0.count < $1.count }
}

// MARK: - 0.31 結果の読み取り（ネットの結果画面・生大喜利の結果の記事）

/// ネットの結果画面の1つの回答（順位・得点・作者・回答・点の内訳）。
struct GiriNetResultEntry: Equatable, Identifiable {
    var id = UUID().uuidString
    var placement: Int?
    var points: Double?
    var author: String
    var text: String
    var pointCounts: [GiriPointCount] = []
}

struct GiriNetResultPage: Equatable {
    var prompt = ""
    var submissionCount: Int?
    var voterCount: Int?
    var entries: [GiriNetResultEntry] = []
}

/// 「〇〇さんの作品」の行（作者）。前に付いた「[No.0]」「4点1 3点3」などは外す。
private func giriNetResultAuthor(_ raw: String) -> String? {
    let text = giriHalfwidthAlphanumerics(raw)
    guard let range = text.range(of: #"さんの(?:作品|回答)"#, options: .regularExpression) else { return nil }
    var name = String(text[..<range.lowerBound])
    name = name.replacingOccurrences(of: #"\[?\s*No\.?\s*[0-9]+\s*\]?"#, with: " ", options: [.regularExpression, .caseInsensitive])
    name = name.replacingOccurrences(of: #"[0-9]+\s*点\s*[0-9]+"#, with: " ", options: .regularExpression)
    name = name.replacingOccurrences(of: #"^[0-9]+\s*位"#, with: " ", options: .regularExpression)
    name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    return name.isEmpty ? nil : name
}

/// 点の内訳（「4点 3」「3点29」）。合計の「169点 (1.28)」は内訳にしない。
private func giriNetPointCounts(_ raw: String) -> [GiriPointCount] {
    let text = giriHalfwidthAlphanumerics(raw)
    var counts: [GiriPointCount] = []
    for groups in giriRegexGroups(#"(?<![0-9.])([1-9])\s*点\s*([0-9]{1,4})(?![0-9.]*\))"#, in: text) {
        guard let points = Int(groups[1]), let count = Int(groups[2]) else { continue }
        counts.append(GiriPointCount(points: points, count: count))
    }
    return counts
}

/// 0.35：結果の行から、順位・得点・1人あたり・点の内訳・No.・人数を除いた残り。空なら数字だけの行（回答ではない）。
func giriNetResultResidue(_ raw: String) -> String {
    var text = giriHalfwidthAlphanumerics(raw)
    let patterns = [#"\[?\s*No\.?\s*[0-9]+\s*\]?"#,
                    #"[(（]\s*[0-9]+(?:\.[0-9]+)?\s*[)）]"#,
                    #"(?<![0-9.])[1-9]\s*点\s*[0-9]{1,4}(?![0-9])"#,
                    #"[0-9]+(?:\.[0-9]+)?\s*(?:点|位|名|人|票|pts?)"#,
                    #"[0-9]+(?:\.[0-9]+)?"#,
                    #"[\s·・,，、/／|｜:：\-－点]+"#]
    for pattern in patterns {
        text = text.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
    }
    return text
}

/// 0.35：結果の画面の下の案内（プライバシーポリシー・利用規約・お問い合わせ・コピーライト）。
func giriIsResultPageFooter(_ raw: String) -> Bool {
    if giriIsEventPageFooter(raw) { return true }
    let value = raw.replacingOccurrences(of: #"\s"#, with: "", options: .regularExpression)
    return value.range(of: #"(プライバシーポリシー|利用規約|お問い?合わせ|©|Copyright|AllRightsReserved)"#, options: [.regularExpression, .caseInsensitive]) != nil
}

/// ネットの結果画面（回答ごとに「〇〇さんの作品」と順位・得点が並ぶ画面）を読む。
/// サイトごとの決まった位置は使わず、作者の行を区切りにして、その前後の順位・得点・回答・内訳を集める。
func giriNetResultPage(lines: [GiriOCRLine]) -> GiriNetResultPage {
    let sorted = giriReadingOrder(lines)
    var page = GiriNetResultPage()
    for line in sorted {
        let text = giriHalfwidthAlphanumerics(line.text).replacingOccurrences(of: #"\s"#, with: "", options: .regularExpression)
        if page.submissionCount == nil, let groups = giriRegexGroups(#"投稿(?:数|件数)[:：]?([0-9]+)"#, in: text).first { page.submissionCount = Int(groups[1]) }
        if page.voterCount == nil, let groups = giriRegexGroups(#"投票(?:者数|人数|数)[:：]?([0-9]+)"#, in: text).first { page.voterCount = Int(groups[1]) }
    }
    if page.voterCount == nil { page.voterCount = giriVoterCountReading(lines: lines) }
    let anchors = sorted.indices.filter { giriNetResultAuthor(sorted[$0].text) != nil }
    // お題：「お題」の見出しの下から、最初の回答の前まで。
    if let header = sorted.firstIndex(where: { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) == "お題" }) {
        let end = anchors.first ?? sorted.count
        let body = sorted[(header + 1)..<max(header + 1, end)].map(\.text).filter { line in
            let value = giriHalfwidthAlphanumerics(line).trimmingCharacters(in: .whitespacesAndNewlines)
            return !value.isEmpty && value.range(of: #"^(順位|得点|投票|作品|[0-9]+\s*位|[0-9]+)$"#, options: .regularExpression) == nil
        }
        page.prompt = body.joined()
    }
    // 0.35：ページの下の案内（プライバシーポリシー・お問い合わせ・コピーライトなど）から下は読まない。
    // 最後の回答は、回答と回答の間の幅（中央値）までにして、下の広告などを回答に入れない。
    let firstAnchorY = anchors.first.map { sorted[$0].midY } ?? 0
    let footerY = sorted.first { $0.midY > firstAnchorY && giriIsResultPageFooter($0.text) }?.midY ?? .infinity
    let gaps = zip(anchors, anchors.dropFirst()).map { sorted[$1].midY - sorted[$0].midY }.sorted()
    let span = gaps.isEmpty ? Double.infinity : gaps[gaps.count / 2]
    for (order, index) in anchors.enumerated() {
        let anchor = sorted[index]
        guard let author = giriNetResultAuthor(anchor.text) else { continue }
        let lift = max(anchor.height * 1.5, 0.004)
        let top = anchor.midY - lift
        let bottom = order + 1 < anchors.count ? sorted[anchors[order + 1]].midY - max(sorted[anchors[order + 1]].height * 1.5, 0.004)
            : min(footerY, anchor.midY + span - lift)
        let region = sorted.enumerated().filter { $0.element.midY >= top && $0.element.midY < bottom && $0.element.midY < footerY }
        var entry = GiriNetResultEntry(placement: nil, points: nil, author: author, text: "")
        entry.pointCounts = giriNetPointCounts(anchor.text)
        var numbers: [(x: Double, value: Int)] = []
        var sameRow: [(x: Double, text: String)] = []
        var answer: [String] = []
        let rowTolerance = max(anchor.height * 0.5, 0.002)
        for (position, line) in region {
            let value = giriHalfwidthAlphanumerics(line.text).trimmingCharacters(in: .whitespacesAndNewlines)
            let compact = value.replacingOccurrences(of: #"\s"#, with: "", options: .regularExpression)
            if position == index || compact.isEmpty { continue }
            if let number = Int(compact) { numbers.append((line.midX, number)); continue }
            // 0.35：順位・得点・1人あたり・点の内訳・No.・人数だけの行は、回答にしない（内訳は1行に1つずつでも集める）。
            if giriNetResultResidue(value).isEmpty {
                if entry.placement == nil, let groups = giriRegexGroups(#"^([0-9]+)位"#, in: compact).first { entry.placement = Int(groups[1]) }
                if entry.points == nil, let groups = giriRegexGroups(#"^([0-9]+(?:\.[0-9]+)?)点?(?:[(（][0-9.]+[)）])$"#, in: compact).first ?? giriRegexGroups(#"(?:^|[^0-9.])([0-9]+(?:\.[0-9]+)?)点(?:[(（]|$)"#, in: compact).first {
                    entry.points = Double(groups[1])
                }
                for count in giriNetPointCounts(value) where !entry.pointCounts.contains(where: { $0.points == count.points }) {
                    entry.pointCounts.append(count)
                }
                continue
            }
            if abs(line.midY - anchor.midY) < rowTolerance {
                // 表の形の結果は、作者と同じ行に回答が並ぶ。
                sameRow.append((line.midX, value))
            } else if line.midY > anchor.midY {
                // 回答は作者の行より下の行。左右の位置は問わない（作者の名前だけが右にある画面もある）。
                answer.append(value)
            }
        }
        // 順位・得点が数字だけの欄（表の形の結果）は、左から順位・得点。
        let ordered = numbers.sorted { $0.x < $1.x }
        if entry.placement == nil, let first = ordered.first { entry.placement = first.value }
        if entry.points == nil, ordered.count >= 2 { entry.points = Double(ordered[1].value) }
        if entry.points == nil, !entry.pointCounts.isEmpty { entry.points = Double(entry.pointCounts.reduce(0) { $0 + $1.points * $1.count }) }
        entry.pointCounts.sort { $0.points > $1.points }
        entry.text = (sameRow.sorted { $0.x < $1.x }.map { $0.text } + answer).joined()
        page.entries.append(entry)
    }
    return page
}

/// 自分の回答（出した回答の文か、作者が自分）の位置。見つからなければ nil。
func giriNetResultOwnEntry(_ page: GiriNetResultPage, answers: [String], isSelf: (String) -> Bool) -> Int? {
    let keys = answers.map(giriResultKey).filter { $0.count >= 4 }
    if let index = page.entries.firstIndex(where: { entry in
        let key = giriResultKey(entry.text)
        guard key.count >= 4 else { return false }
        return keys.contains { own in
            own == key || (min(own.count, key.count) >= 8 && (own.hasPrefix(String(key.prefix(8))) || key.hasPrefix(String(own.prefix(8)))))
                || giriNameSimilarity(own, key) >= 0.85
        }
    }) { return index }
    return page.entries.firstIndex { isSelf($0.author) }
}

/// 生大喜利の結果の記事の1組（チーム・タッグは名前とメンバー）と点。
struct GiriLiveResultEntry: Equatable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var members: [String] = []
    /// お題ごとの点（「5+0+4=9票」の 5・0・4）。合計だけの時は空。
    var scores: [Double] = []
    var total: Double?
    var allNames: [String] { [name] + members }
}

struct GiriLivePrompt: Equatable, Identifiable {
    var id = UUID().uuidString
    var text: String
    var author: String = ""
}

struct GiriLiveResultBlock: Equatable, Identifiable {
    var id = UUID().uuidString
    var stage: String
    var block: String
    var prompts: [GiriLivePrompt] = []
    var entries: [GiriLiveResultEntry] = []
    var title: String { [stage, block].filter { !$0.isEmpty }.joined(separator: " ") }
}

struct GiriLiveStanding: Equatable {
    var placement: Int
    var name: String
    var members: [String] = []
}

struct GiriLiveResultReading: Equatable {
    var blocks: [GiriLiveResultBlock] = []
    var standings: [GiriLiveStanding] = []
    /// 0.31：段階ごとの「ルール」の行（書いてある順）。
    var stageRules: [(stage: String, lines: [String])] = []

    static func == (lhs: GiriLiveResultReading, rhs: GiriLiveResultReading) -> Bool {
        lhs.blocks == rhs.blocks && lhs.standings == rhs.standings
            && lhs.stageRules.map(\.stage) == rhs.stageRules.map(\.stage) && lhs.stageRules.map(\.lines) == rhs.stageRules.map(\.lines)
    }
}

/// 「女帝（ポニーテール）（金庫番、三十六度倶楽部）」→ 名前「女帝（ポニーテール）」、メンバー「金庫番」「三十六度倶楽部」。
/// メンバーは「、」「→」で分ける（「虫・電気」のような名前の中の「・」では分けない）。
func giriLiveResultName(_ raw: String) -> (name: String, members: [String]) {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "　：:")))
    guard let groups = giriRegexGroups(#"^(.+?)\s*[（(]([^（）()]+)[）)]\s*$"#, in: text).first,
          groups[2].contains("、") || groups[2].contains("→") || groups[2].contains(",") else {
        // 「平田（いいねスクールバス）」のような1人（チーム名）はそのまま名前にする。
        return (text, [])
    }
    // いちばん後ろの括弧がメンバー。それより前は名前（「女帝（ポニーテール）」）。
    let whole = text
    guard let open = whole.range(of: #"[（(][^（）()]+[）)]\s*$"#, options: .regularExpression) else { return (text, []) }
    let name = String(whole[..<open.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    let inner = String(whole[open]).trimmingCharacters(in: CharacterSet(charactersIn: "（）() 　"))
    let members = inner.components(separatedBy: CharacterSet(charactersIn: "、,，→")).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    return (name.isEmpty ? text : name, members)
}

private func giriParenBalance(_ text: String) -> Int {
    text.filter { "（(".contains($0) }.count - text.filter { "）)".contains($0) }.count
}

/// 生大喜利の結果の記事（note など）の文から、段階・ブロックごとのお題・点と、優勝などを読む。
/// 書き方は人それぞれなので、段階・ブロックの見出し、「1+7+9=17pt」「9票」のような点の行、
/// お題の提供・作成の書き方、「優勝：〇〇」だけを手がかりにする。
func giriLiveResultReading(text: String) -> GiriLiveResultReading {
    let lines = text.components(separatedBy: .newlines)
        .map { giriHalfwidthAlphanumerics($0).trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "　"))) }
        .filter { !$0.isEmpty }
    var reading = GiriLiveResultReading()
    var stage = ""
    var current: Int? = nil
    var buffer: [String] = []
    var pendingNames: [String] = []
    var resultsStarted = false
    var finished = false
    /// 0.31：「・ルール」の見出しの後、ルールらしい行が続く間。
    var readingRules = false
    let stageWords = #"(予選|本戦|本選|決勝|準決勝|準々決勝|敗者復活戦?|敗者復活|エキシビション|3位決定戦|[0-9]+回戦)"#
    let blockWords = #"([A-Za-zα-ωΑ-Ω0-9]{1,2})\s*(ブロック|組)"#

    func flush() {
        guard let index = current else { buffer = []; pendingNames = []; return }
        if !resultsStarted {
            // 点のない組（決勝で拍手審査だけの時など）：後ろの「チーム名（メンバー、メンバー）」の行。
            var names: [String] = []
            while let last = buffer.last {
                var line = last
                var used = 1
                if giriParenBalance(line) < 0, buffer.count >= 2 { line = buffer[buffer.count - 2] + line; used = 2 }
                guard giriLiveResultName(line).members.count >= 2 else { break }
                names.insert(line, at: 0)
                buffer.removeLast(used)
            }
            for name in names {
                let parsed = giriLiveResultName(name)
                reading.blocks[index].entries.append(GiriLiveResultEntry(name: parsed.name, members: parsed.members))
            }
            reading.blocks[index].prompts.append(contentsOf: giriLivePrompts(buffer))
        }
        buffer = []
        pendingNames = []
    }
    func startBlock(_ stageName: String, _ blockName: String) {
        flush()
        resultsStarted = false
        if let index = reading.blocks.firstIndex(where: { $0.stage == stageName && $0.block == blockName && $0.entries.isEmpty }) {
            // 目次などで先に出た同じ見出しは、中身を入れ直す。
            reading.blocks[index].prompts = []
            current = index
        } else {
            reading.blocks.append(GiriLiveResultBlock(stage: stageName, block: blockName))
            current = reading.blocks.count - 1
        }
    }
    func takeName() -> String? {
        if !pendingNames.isEmpty { return pendingNames.removeFirst() }
        guard var name = buffer.popLast() else { return nil }
        while giriParenBalance(name) < 0, let previous = buffer.popLast() { name = previous + name }
        return name
    }

    var index = 0
    while index < lines.count {
        let line = lines[index]
        let compact = line.replacingOccurrences(of: #"\s"#, with: "", options: .regularExpression)
        index += 1
        // 優勝・準優勝など（値が次の行の時もある）。
        if let groups = giriRegexGroups(#"^(優勝|準優勝|第?([0-9]+)位)\s*(?:[:：]\s*(.*)|)$"#, in: line).first {
            var value = groups[3].trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty, index < lines.count { value = lines[index].trimmingCharacters(in: CharacterSet(charactersIn: "：: 　")); index += 1 }
            while giriParenBalance(value) > 0, index < lines.count { value += lines[index]; index += 1 }
            let placement = groups[1] == "優勝" ? 1 : groups[1] == "準優勝" ? 2 : Int(groups[2]) ?? 0
            let parsed = giriLiveResultName(value)
            if placement > 0, !parsed.name.isEmpty, parsed.name.count <= 40,
               !reading.standings.contains(where: { playerSearchKey($0.name) == playerSearchKey(parsed.name) && $0.placement == placement }) {
                reading.standings.append(GiriLiveStanding(placement: placement, name: parsed.name, members: parsed.members))
            }
            flush()
            finished = true
            continue
        }
        if finished { continue }
        // 0.31：段階のルール（「・ルール」の見出しの下のルールらしい行）。お題などルールでない行が来たら終わる。
        if compact.range(of: #"^[・■●◆▼【\[]*ルール[】\]]*[:：]?$"#, options: .regularExpression) != nil {
            readingRules = true
            continue
        }
        // 段階の見出し（「予選」「予選Aブロック」「決勝」）。ルールの文の中の「決勝進出」などは見出しにしない。
        if compact.count <= 16, let groups = giriRegexGroups("^[・■●◆▼【\\[]*" + stageWords + "(?:" + blockWords + ")?[】\\]]*$", in: compact).first {
            readingRules = false
            stage = groups[1]
            startBlock(stage, groups[2].isEmpty ? "" : groups[2] + groups[3])
            continue
        }
        if compact.count <= 12, let groups = giriRegexGroups("^[・■●◆▼【\\[]*" + blockWords + "[】\\]]*$", in: compact).first {
            readingRules = false
            startBlock(stage, groups[1] + groups[2])
            continue
        }
        if readingRules {
            // ルールの行か、前のルールの行の折り返し（短い続き）。
            let previous = reading.stageRules.first { $0.stage == stage }?.lines.last ?? ""
            // 折り返しの続きは、前の行が長い（行の端で折り返した）時だけ。短いお題を続きにしない。
            let continues = previous.count >= 14 && compact.count <= 10 && previous.range(of: #"[。）)]$"#, options: .regularExpression) == nil
            if giriIsRuleLine(line) || continues {
                if let index = reading.stageRules.firstIndex(where: { $0.stage == stage }) { reading.stageRules[index].lines.append(line) }
                else { reading.stageRules.append((stage, [line])) }
                continue
            }
            readingRules = false
        }
        guard let block = current else { continue }
        // 点の行（「5+0+4=9票」「ソトノトス 10+2+11=23pt」「ぐるぐる 9pt」）。
        if let groups = giriRegexGroups(#"^(.*?)\s*((?:[0-9]+(?:\.[0-9]+)?\s*\+\s*)+[0-9]+(?:\.[0-9]+)?\s*=\s*)?([0-9]+(?:\.[0-9]+)?)\s*(?:pt|PT|Pt|票|点|ポイント|P)$"#, in: line).first,
           let total = Double(groups[3]) {
            var name = groups[1].trimmingCharacters(in: .whitespacesAndNewlines)
            if !resultsStarted {
                // 名前がこの行にない時は、前の行が名前。それより前はお題。
                // 名前のない点の行が続く時（2列の表で名前が先に並ぶ）は、その数だけ前の行を名前にする。
                if name.isEmpty {
                    var following = 0
                    while index + following < lines.count,
                          lines[index + following].range(of: #"^((?:[0-9]+(?:\.[0-9]+)?\s*\+\s*)+[0-9]+(?:\.[0-9]+)?\s*=\s*)?[0-9]+(?:\.[0-9]+)?\s*(?:pt|PT|Pt|票|点|ポイント|P)$"#, options: .regularExpression) != nil {
                        following += 1
                    }
                    var names: [String] = []
                    for _ in 0...following {
                        guard let taken = takeName() else { break }
                        names.insert(taken, at: 0)
                    }
                    pendingNames = names
                    if !pendingNames.isEmpty { name = pendingNames.removeFirst() }
                }
                reading.blocks[block].prompts.append(contentsOf: giriLivePrompts(buffer))
                buffer = []
                resultsStarted = true
            } else if name.isEmpty, let taken = takeName() {
                name = taken
            }
            guard !name.isEmpty else { continue }
            let scores = groups[2].components(separatedBy: CharacterSet(charactersIn: "+=")).compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            let parsed = giriLiveResultName(name)
            reading.blocks[block].entries.append(GiriLiveResultEntry(name: parsed.name, members: parsed.members, scores: scores, total: total))
            continue
        }
        // 写真・リンク・☆などは使わない。
        if compact.range(of: #"^(参考画像|画像|[☆★]+|pic\.twitter.*|https?://.*|—.*|#.*)$"#, options: .regularExpression) != nil { continue }
        if resultsStarted {
            // 点より前に名前だけが並ぶ書き方（2列の表など）：順に名前として持っておく。
            if let last = pendingNames.last, giriParenBalance(last) > 0 { pendingNames[pendingNames.count - 1] = last + line }
            else { pendingNames.append(line) }
        } else {
            buffer.append(line)
        }
    }
    flush()
    reading.blocks = reading.blocks.filter { !$0.entries.isEmpty || !$0.prompts.isEmpty }
    // 目次やルールだけの段階（組も点もない）は使わない。
    reading.blocks = reading.blocks.filter { !$0.entries.isEmpty }
    return reading
}

/// 点の行より前の行から、お題を分ける。「（お題提供：〇〇）」「（お題作成：〇〇）」はその前のお題の作者、
/// 「画像提供：〇〇」は次のお題の始まり、「（３）」のような短い印で終わる行はそのお題の終わり。ルールの文は使わない。
func giriLivePrompts(_ lines: [String]) -> [GiriLivePrompt] {
    var prompts: [GiriLivePrompt] = []
    var segment: [String] = []
    func close(author: String = "") {
        var body = segment
        segment = []
        // 先頭のルールの行（「・ルール」「3タッグ」「3分2題（…）」など）は外す。
        while let first = body.first, giriIsRuleLine(first) { body.removeFirst() }
        let text = body.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 4, !giriIsRuleLine(text) || text.count > 60 else { return }
        prompts.append(GiriLivePrompt(text: text, author: author))
    }
    for line in lines {
        let compact = line.replacingOccurrences(of: #"\s"#, with: "", options: .regularExpression)
        if let groups = giriRegexGroups(#"^[（(]?(?:お題提供|お題作成|作題|出題)[:：](.+?)[）)]?$"#, in: compact).first {
            let author = groups[1].replacingOccurrences(of: #"[（(].*$"#, with: "", options: .regularExpression)
            close(author: author)
            continue
        }
        if compact.range(of: #"^画像提供[:：]"#, options: .regularExpression) != nil { close(); continue }
        segment.append(line)
        if compact.range(of: #"[（(][^（）()]{1,2}[）)]$"#, options: .regularExpression) != nil, compact.count > 4 {
            segment[segment.count - 1] = line.replacingOccurrences(of: #"\s*[（(][^（）()]{1,2}[）)]\s*$"#, with: "", options: .regularExpression)
            close()
        }
    }
    close()
    return prompts
}

/// 0.31：記事の段階ごとのルールから、段階の形式・お題の数・審査方法・通過枠を読む（分からない所は空）。
/// 「3タッグ×3ブロック」「3分2題」「拍手投票」「上位2名」「最も高かったタッグが本戦進出」などの書き方を使う。
func giriLiveStageRules(_ reading: GiriLiveResultReading) -> [GiriRuleStage] {
    var order: [String] = []
    for item in reading.stageRules where !order.contains(item.stage) && !item.stage.isEmpty { order.append(item.stage) }
    for block in reading.blocks where !order.contains(block.stage) { order.append(block.stage) }
    return order.filter { !$0.contains("エキシビション") }.compactMap { name in
        let lines = reading.stageRules.first { $0.stage == name }?.lines ?? []
        guard !lines.isEmpty else { return nil }
        var stage = GiriRuleStage(name: name, kind: giriInferredStageKind(name).rawValue)
        for line in lines {
            let text = giriHalfwidthDigits(line).trimmingCharacters(in: CharacterSet(charactersIn: "・ 　"))
            if stage.lineup.isEmpty, text.range(of: #"^[(（]?[0-9]+\s*(?:タッグ|人|組|チーム)|[×x✕]\s*[0-9]+\s*ブロック"#, options: .regularExpression) != nil {
                stage.lineup = text
            }
            if stage.promptCount == nil, let groups = giriRegexGroups(#"[0-9]+\s*分\s*[×x✕]?\s*([0-9]+)\s*(?:題|問)"#, in: text).first ?? giriRegexGroups(#"(?:お題)?\s*([0-9]+)\s*(?:題|問)"#, in: text).first,
               let count = Int(groups[1]) {
                stage.promptCount = count
            }
            if stage.advanceCount == nil, text.range(of: #"(最も|いちばん|一番)(高かった|多かった|多い|高い).*(進出|通過|勝ち抜け)"#, options: .regularExpression) != nil {
                stage.advanceCount = 1
                if text.contains("ブロック") || lines.contains(where: { $0.contains("ブロック") }) { stage.advanceNote = "各組上位1" }
            }
            if stage.judging.isEmpty, text.contains("振り分け") { stage.judging = "票の振り分け" + (text.contains("審査員") ? "（審査員）" : "") }
            giriFillStageDetails(&stage, from: text)
        }
        let hasDetails = !stage.lineup.isEmpty || !stage.judging.isEmpty || stage.promptCount != nil || stage.advanceCount != nil
        return hasDetails ? stage : nil
    }
}

/// 0.31：記事のルールから作る大会のルール（段階ごとの形式など）。読めなければ nil。
func giriLiveResultRule(_ reading: GiriLiveResultReading, name: String) -> GiriRule? {
    let stages = giriLiveStageRules(reading)
    guard !stages.isEmpty else { return nil }
    var rule = GiriRule(kind: .live, scope: .tournament)
    rule.name = name.isEmpty ? "読み取ったルール" : name
    rule.stages = stages
    rule.judging = stages.first { !$0.judging.isEmpty }?.judging ?? ""
    return rule
}

/// ルールの説明らしい行（お題にしない）。
private func giriIsRuleLine(_ raw: String) -> Bool {
    let text = raw.replacingOccurrences(of: #"\s"#, with: "", options: .regularExpression)
    if text.count <= 3 || text.hasPrefix("・") || text.hasPrefix("※") { return true }
    if text.range(of: #"^[(（]?[0-9]+(タッグ|人|組|チーム)|[×x✕][0-9]+ブロック"#, options: .regularExpression) != nil { return true }
    return text.range(of: #"ルール|審査|進出|振り分け|題（残り|題\(残り|敗退|ストレート|[0-9]+分[×x✕][0-9]|[0-9]+分[0-9]+題|題終了|おじゃま枠|表記|満票|獲得点数|ブロック分け|勝敗なし"#, options: .regularExpression) != nil
}

/// 自分の出た組の結果（段階・ブロック、組の中の順位、点、通過など）。
struct GiriLiveSelfResult: Equatable, Identifiable {
    var id: String { blockID }
    var blockID: String
    var stage: String
    var block: String
    var placement: Int?
    var total: Double?
    var scores: [Double]
    var outcome: TournamentOutcome
    var opponents: [String]
    var others: [(name: String, total: Double?)]
    var prompts: [GiriLivePrompt]

    static func == (lhs: GiriLiveSelfResult, rhs: GiriLiveSelfResult) -> Bool {
        lhs.blockID == rhs.blockID && lhs.placement == rhs.placement && lhs.total == rhs.total && lhs.outcome == rhs.outcome
    }
}

private func giriLiveEntryMatches(_ entry: GiriLiveResultEntry, _ isSelf: (String) -> Bool) -> Bool {
    entry.allNames.contains(where: isSelf)
}

/// 自分（自分のチーム）の出た組ごとの結果。通過は「あとの段階にも出ているか」で決め、
/// 決勝は優勝・準優勝の書き方から決める。エキシビションは数えない。
func giriLiveSelfResults(_ reading: GiriLiveResultReading, isSelf: (String) -> Bool) -> [GiriLiveSelfResult] {
    let blocks = reading.blocks.filter { !$0.stage.contains("エキシビション") }
    var stageOrder: [String] = []
    for block in blocks where !stageOrder.contains(block.stage) { stageOrder.append(block.stage) }
    var output: [GiriLiveSelfResult] = []
    for block in blocks {
        guard let mine = block.entries.first(where: { giriLiveEntryMatches($0, isSelf) }) else { continue }
        let placement = mine.total.map { total in 1 + block.entries.filter { ($0.total ?? -1) > total }.count }
        let stagePosition = stageOrder.firstIndex(of: block.stage) ?? 0
        let later = stageOrder.dropFirst(stagePosition + 1)
        let nextAppearance = later.first { stage in blocks.contains { $0.stage == stage && $0.entries.contains { giriLiveEntryMatches($0, isSelf) } } }
        var outcome: TournamentOutcome = .unrecorded
        if giriInferredStageKind(block.stage) == .final {
            if reading.standings.contains(where: { $0.placement == 1 && ([$0.name] + $0.members).contains(where: isSelf) }) { outcome = .champion }
            else if reading.standings.contains(where: { $0.placement == 2 && ([$0.name] + $0.members).contains(where: isSelf) }) { outcome = .runnerUp }
        } else if let nextAppearance {
            outcome = giriInferredStageKind(nextAppearance) == .repechage && giriInferredStageKind(block.stage) != .repechage ? .eliminated : .advanced
        } else if !later.isEmpty {
            outcome = .eliminated
        }
        output.append(GiriLiveSelfResult(blockID: block.id, stage: block.stage, block: block.block, placement: placement, total: mine.total,
                                         scores: mine.scores, outcome: outcome,
                                         opponents: block.entries.filter { $0.id != mine.id }.map(\.name),
                                         others: block.entries.filter { $0.id != mine.id }.map { ($0.name, $0.total) },
                                         prompts: block.prompts))
    }
    return output
}

/// 段階ごとの組み合わせ（ブロックごとの組と、あとの段階にも出た勝ち上がり）。
func giriLiveResultBoards(_ reading: GiriLiveResultReading) -> [(stage: String, blocks: [GiriBoardBlock])] {
    let blocks = reading.blocks.filter { !$0.stage.contains("エキシビション") }
    var stageOrder: [String] = []
    for block in blocks where !stageOrder.contains(block.stage) { stageOrder.append(block.stage) }
    return stageOrder.enumerated().map { position, stage in
        let laterNames = Set(blocks.filter { stageOrder.dropFirst(position + 1).contains($0.stage) }.flatMap { $0.entries.map { playerSearchKey($0.name) } })
        let winnersFromStandings = Set(reading.standings.filter { $0.placement == 1 }.map { playerSearchKey($0.name) })
        let boardBlocks = blocks.filter { $0.stage == stage }.map { block -> GiriBoardBlock in
            var value = GiriBoardBlock(name: block.block.isEmpty ? stage : block.block, members: block.entries.map(\.name),
                                       winners: block.entries.map(\.name).filter { laterNames.contains(playerSearchKey($0)) || winnersFromStandings.contains(playerSearchKey($0)) })
            // 0.40：読んだ点（お題ごとの点・合計）も組み合わせの記録に入れる（組の順位・通過の候補に使う）。
            value.entries = block.entries.compactMap(giriBoardEntry(from:))
            return value
        }
        return (stage, boardBlocks)
    }
}

/// 0.31：イベントページの持ち物（道具がいるか）。分からなければ nil。
func giriEventPageNeedsTools(_ lines: [String]) -> Bool? {
    let text = lines.joined(separator: "\n")
    if text.range(of: #"(持ち物|道具|持参物)\s*[:：]?\s*(なし|不要|特になし|ありません)"#, options: .regularExpression) != nil { return false }
    if text.range(of: #"(ペン|マーカー|スケッチブック|スケブ|フリップ|ボード|筆記用具|道具|紙)[^\n]{0,20}(持参|お持ち|持ってき|ご用意|必要|必須|持ち込)"#, options: .regularExpression) != nil { return true }
    if text.range(of: #"(持ち物|持参物)\s*[:：]\s*\S+"#, options: .regularExpression) != nil { return true }
    return nil
}

/// LiveStair の TabDoubleTapTracker と同じく、同じタブの2回だけに反応する。
struct GiriTabTaps {
    private var last: (index: Int, time: TimeInterval)?

    mutating func record(_ index: Int, at time: TimeInterval) -> Bool {
        guard (0...3).contains(index), time.isFinite else { last = nil; return false }
        if let previous = last, previous.index == index, time >= previous.time, time - previous.time <= 0.55 {
            last = nil
            return true
        }
        last = (index, time)
        return false
    }
}


/// LiveStair の一覧と同じく、各欄の候補にはその欄以外の条件を適用する。
/// 参加者は複数を同時に選ぶので、選択中の全員が参加した会から次の人を探す。
struct GiriEventListMatches {
    var events: [GiriEvent] = []
    var years = Set<String>()
    var venues = Set<String>()
    var hosts = Set<String>()
    var players = Set<String>()
    var stages = Set<String>()
}

func giriEventListMatches(in events: [GiriEvent], year: String?, venue: String?, hostKeys: Set<String>,
                          playerKeys: [Set<String>], stage: String?, collectChoices: Bool,
                          date: (GiriEvent) -> Date?) -> GiriEventListMatches {
    let calendar = Calendar(identifier: .gregorian)
    var result = GiriEventListMatches()
    for event in events {
        let people = (collectChoices || !playerKeys.isEmpty) ? event.participants + event.teams.flatMap(\.members) : []
        if !playerKeys.isEmpty {
            let keys = Set(people.map(playerSearchKey))
            guard playerKeys.allSatisfy({ !$0.isDisjoint(with: keys) }) else { continue }
        }
        let eventYear = (collectChoices || year != nil) ? date(event).map { String(calendar.component(.year, from: $0)) } : nil
        let hosts = [event.organizer] + event.coOrganizers
        let stages = (collectChoices || stage != nil) && event.eventFormat.hasOnlineRounds ? event.effectiveRounds.map(\.name) : []
        let yearMatches = year == nil || year == eventYear
        let venueMatches = venue == nil || venue == event.venue
        let hostMatches = hostKeys.isEmpty || hosts.contains { hostKeys.contains(playerSearchKey($0)) }
        let stageMatches = stage.map { stages.contains($0) } ?? true
        if yearMatches && venueMatches && hostMatches && stageMatches {
            result.events.append(event)
            if collectChoices { result.players.formUnion(people) }
        }
        guard collectChoices else { continue }
        if venueMatches && hostMatches && stageMatches, let eventYear { result.years.insert(eventYear) }
        if yearMatches && hostMatches && stageMatches && !event.venue.isEmpty { result.venues.insert(event.venue) }
        if yearMatches && venueMatches && stageMatches { result.hosts.formUnion(hosts.filter { !$0.isEmpty }) }
        if yearMatches && venueMatches && hostMatches { result.stages.formUnion(stages.filter { !$0.isEmpty }) }
    }
    return result
}
