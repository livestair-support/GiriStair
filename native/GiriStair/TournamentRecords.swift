import Foundation

// MARK: - 0.38 大会全体の記録（組み合わせの点・結果）・通過の条件・ルールの段階の ID
// 設計：docs/architecture/04_competition_rules.md §3・§4・§6-4・§9。
// 新しい項目はすべて任意のキーで、値がある時だけ書く。状態は保存済みの列挙型に値を足さず、文字で持つ。

/// 組み合わせの出場者の結果（保存は文字。知らない値は未入力として扱う）。
enum GiriBoardEntryResult: String, CaseIterable, Identifiable {
    case advanced, eliminated, repechage, bye, absent
    var id: String { rawValue }
    var title: String {
        switch self {
        case .advanced: return "通過"
        case .eliminated: return "敗退"
        case .repechage: return "敗者復活へ"
        case .bye: return "シード・不戦勝"
        case .absent: return "欠場"
        }
    }
    /// 次の段階に進むか（組み合わせの勝ち上がり）。
    var isWinner: Bool { self == .advanced || self == .bye }
}

/// 通過した理由（組の上位・全体の上位・点のライン・シード・主催の発表）。
enum GiriAdvanceReason: String, CaseIterable, Identifiable {
    case block, overall, threshold, seed, organizer
    var id: String { rawValue }
    var title: String {
        switch self {
        case .block: return "組の上位"
        case .overall: return "全体の上位"
        case .threshold: return "点のライン"
        case .seed: return "シード"
        case .organizer: return "主催の発表"
        }
    }
}

/// 組み合わせの 1 人（チーム戦は 1 チーム）の点・順位・結果。
struct GiriBoardEntry: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    /// 人の名前、またはチーム名（組のメンバーの名前と同じ）。
    var name: String = ""
    /// チームの時のメンバー（任意）。
    var members: [String] = []
    /// お題ごとの点（全お題で 1 回の投票の時は 1 つ）。分からないお題は nil。
    var points: [Double?] = []
    /// 合計を手で入れた時だけ。空ならお題ごとの点から出す。
    var total: Double? = nil
    /// 組の中の順位（公式に分かる時だけ）。
    var placement: Int? = nil
    /// GiriBoardEntryResult の値（空は未入力）。
    var result: String = ""
    /// GiriAdvanceReason の値（空は未入力）。
    var advanceReason: String = ""
    var memo: String = ""
}

extension GiriBoardEntry {
    private enum CodingKeys: String, CodingKey { case id, name, members, points, total, placement, result, advanceReason, memo }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        members = try c.decodeIfPresent([String].self, forKey: .members) ?? []
        points = (try c.decodeIfPresent([Double?].self, forKey: .points) ?? []).map { value in value.flatMap { $0.isFinite ? $0 : nil } }
        total = (try c.decodeIfPresent(Double.self, forKey: .total)).flatMap { $0.isFinite ? $0 : nil }
        placement = (try c.decodeIfPresent(Int.self, forKey: .placement)).flatMap { $0 >= 1 ? $0 : nil }
        result = try c.decodeIfPresent(String.self, forKey: .result) ?? ""
        advanceReason = try c.decodeIfPresent(String.self, forKey: .advanceReason) ?? ""
        memo = try c.decodeIfPresent(String.self, forKey: .memo) ?? ""
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        if !members.isEmpty { try c.encode(members, forKey: .members) }
        if points.contains(where: { $0 != nil }) { try c.encode(points, forKey: .points) }
        try c.encodeIfPresent(total, forKey: .total)
        try c.encodeIfPresent(placement, forKey: .placement)
        if !result.isEmpty { try c.encode(result, forKey: .result) }
        if !advanceReason.isEmpty { try c.encode(advanceReason, forKey: .advanceReason) }
        if !memo.isEmpty { try c.encode(memo, forKey: .memo) }
    }

    var entryResult: GiriBoardEntryResult? { GiriBoardEntryResult(rawValue: result) }
    var reason: GiriAdvanceReason? { GiriAdvanceReason(rawValue: advanceReason) }
    /// お題ごとの点の合計（全部のお題の点がある時だけ）。
    var pointsTotal: Double? {
        guard !points.isEmpty, points.allSatisfy({ $0 != nil }) else { return nil }
        return points.compactMap { $0 }.reduce(0, +)
    }
    /// 合計（手で入れた合計 → お題ごとの点の合計）。分からない時は nil。
    var effectiveTotal: Double? { total ?? pointsTotal }
    /// 点・順位・結果・メモのどれかが入っているか（何もない記録は保存しない）。
    var hasRecord: Bool {
        points.contains { $0 != nil } || total != nil || placement != nil || !result.isEmpty || !advanceReason.isEmpty ||
            !memo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !members.isEmpty
    }
}

/// 組み合わせの点の欄の数（お題ごとの投票の時はお題の数、それ以外は 1）。周の記録の点と同じ数にする。
func giriBoardPointSlots(_ stage: ResultStage) -> Int {
    stage.votesPerPrompt ? max(1, stage.promptCount ?? 1) : 1
}

/// 組のメンバーの記録（記録のない人は空の記録）。並びはメンバーの順。
func giriBoardEntries(_ block: GiriBoardBlock) -> [GiriBoardEntry] {
    block.members.map { member in
        let key = playerSearchKey(member)
        return block.entries.first { playerSearchKey($0.name) == key } ?? GiriBoardEntry(id: "member:" + key, name: member)
    }
}

/// メンバーの記録を入れ替える（空の記録は消す）。結果を入れた人がいれば勝ち上がりも合わせる。
func giriBoardSettingEntry(_ entry: GiriBoardEntry, in block: GiriBoardBlock) -> GiriBoardBlock {
    var value = block
    let key = playerSearchKey(entry.name)
    if let index = value.entries.firstIndex(where: { playerSearchKey($0.name) == key }) { value.entries[index] = entry } else { value.entries.append(entry) }
    return giriBoardSyncingWinners(giriBoardNormalizedEntries(value))
}

/// 記録をメンバーの順に並べ、組にいない人と空の記録を外す。
func giriBoardNormalizedEntries(_ block: GiriBoardBlock) -> GiriBoardBlock {
    var value = block
    var seen = Set<String>()
    value.entries = block.members.compactMap { member in
        let key = playerSearchKey(member)
        guard seen.insert(key).inserted, var entry = block.entries.first(where: { playerSearchKey($0.name) == key }), entry.hasRecord else { return nil }
        entry.name = member
        return entry
    }
    return value
}

/// 結果を入れた人は、勝ち上がり（winners）を結果に合わせる。結果のない人の勝ち上がりはそのまま残す。
/// 以前の版でも勝ち上がりが見えるよう、winners にも書く。
func giriBoardSyncingWinners(_ block: GiriBoardBlock) -> GiriBoardBlock {
    var value = block
    guard value.entries.contains(where: { $0.entryResult != nil }) else { return value }
    value.winners = value.members.filter { member in
        let key = playerSearchKey(member)
        if let result = value.entries.first(where: { playerSearchKey($0.name) == key })?.entryResult { return result.isWinner }
        return block.winners.contains { playerSearchKey($0) == key }
    }
    return value
}

/// 勝ち上がりを付け外しした後、結果を入れた人の結果を勝ち上がりに合わせる（通過 ⇔ 敗退）。
func giriBoardReconcilingResults(_ block: GiriBoardBlock) -> GiriBoardBlock {
    var value = block
    let winners = Set(value.winners.map(playerSearchKey))
    for index in value.entries.indices {
        guard let result = value.entries[index].entryResult else { continue }
        let won = winners.contains(playerSearchKey(value.entries[index].name))
        if won && !result.isWinner { value.entries[index].result = GiriBoardEntryResult.advanced.rawValue }
        if !won && result.isWinner { value.entries[index].result = GiriBoardEntryResult.eliminated.rawValue; value.entries[index].advanceReason = "" }
    }
    return value
}

// MARK: 順位（組の中・全体）

/// 組み合わせの 1 人の並び（公式の順位があればそれ、なければ点から出した順位）。
struct GiriBoardStanding: Equatable, Identifiable {
    var name: String
    var blockName: String = ""
    var total: Double?
    /// 公式の順位、なければ点から出した順位（点の分かる人の中での順位）。
    var rank: Int?
    /// rank が公式に分かっている順位か。
    var isOfficial: Bool = false
    var id: String { playerSearchKey(name) }
}

/// 順位の一覧と、全員の点（または公式の順位）がそろっているか。そろっていない時の順位は暫定。
struct GiriBoardRanking: Equatable {
    var standings: [GiriBoardStanding] = []
    var isComplete = false
    var isEmpty: Bool { !standings.contains { $0.total != nil || $0.rank != nil } }
}

/// 点の高い順の順位（同点は同じ順位、次は人数分とばす）。
private func giriCompetitionRanks(_ totals: [Double]) -> [Int] {
    totals.map { value in totals.filter { $0 > value }.count + 1 }
}

/// 組の中の順位。公式の順位を先に使い、なければ点から出す。点の分からない人は最後（順位なし）。
func giriBoardBlockRanking(_ block: GiriBoardBlock) -> GiriBoardRanking {
    let entries = giriBoardEntries(block)
    guard !entries.isEmpty else { return GiriBoardRanking() }
    let totals = entries.map(\.effectiveTotal)
    let known = totals.compactMap { $0 }
    let computed = giriCompetitionRanks(known)
    var computedIndex = 0
    var standings: [GiriBoardStanding] = []
    for (offset, entry) in entries.enumerated() {
        var rank: Int? = nil
        if totals[offset] != nil { rank = computed[computedIndex]; computedIndex += 1 }
        if let official = entry.placement { standings.append(GiriBoardStanding(name: entry.name, blockName: block.name, total: totals[offset], rank: official, isOfficial: true)) }
        else { standings.append(GiriBoardStanding(name: entry.name, blockName: block.name, total: totals[offset], rank: rank)) }
    }
    let allOfficial = entries.allSatisfy { $0.placement != nil }
    let allScored = totals.allSatisfy { $0 != nil }
    let ordered = standings.enumerated().sorted { first, second in
        switch (first.element.rank, second.element.rank) {
        case let (a?, b?) where a != b: return a < b
        case (_?, nil): return true
        case (nil, _?): return false
        default: return first.offset < second.offset
        }
    }.map(\.element)
    return GiriBoardRanking(standings: ordered, isComplete: allOfficial || allScored)
}

/// 段階全体の点の順位（周ごとの組がある段階は、段階全体の組だけ）。全員の点がそろっていない時は暫定。
func giriBoardOverallRanking(_ board: GiriStageBoard) -> GiriBoardRanking {
    let blocks = board.blocks.filter { $0.roundID == nil }
    let entries = blocks.flatMap { block in giriBoardEntries(block).map { (block: block.name, entry: $0) } }
    guard !entries.isEmpty else { return GiriBoardRanking() }
    let known = entries.compactMap(\.entry.effectiveTotal)
    let standings = entries.map { item in
        GiriBoardStanding(name: item.entry.name, blockName: item.block, total: item.entry.effectiveTotal,
                          rank: item.entry.effectiveTotal.map { value in known.filter { $0 > value }.count + 1 })
    }
    let ordered = standings.enumerated().sorted { first, second in
        switch (first.element.rank, second.element.rank) {
        case let (a?, b?) where a != b: return a < b
        case (_?, nil): return true
        case (nil, _?): return false
        default: return first.offset < second.offset
        }
    }.map(\.element)
    return GiriBoardRanking(standings: ordered, isComplete: known.count == entries.count)
}

// MARK: 通過の条件

/// 通過を決める範囲（組の中・段階全体・タイマンの対戦）。
enum GiriAdvanceScope: String, CaseIterable, Identifiable {
    case block, overall, match
    var id: String { rawValue }
    var title: String {
        switch self {
        case .block: return "各組"
        case .overall: return "全体"
        case .match: return "対戦"
        }
    }
}

/// 通過の決め方。
enum GiriAdvancePick: String, CaseIterable, Identifiable {
    case top, topFraction, atLeast, winner, manual
    var id: String { rawValue }
    var title: String {
        switch self {
        case .top: return "上位○人"
        case .topFraction: return "上位の割合"
        case .atLeast: return "○点以上"
        case .winner: return "勝った人"
        case .manual: return "主催の発表"
        }
    }
}

/// 割合の端数の扱い（空は切り上げ：11 人の上位半数は 6 人）。
enum GiriAdvanceRounding: String, CaseIterable, Identifiable {
    case ceil, floor, round
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ceil: return "切り上げ"
        case .floor: return "切り捨て"
        case .round: return "四捨五入"
        }
    }
}

/// 通過の条件の 1 つ。段階の条件は上から順に「または」でつなぐ。
struct GiriAdvanceClause: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    /// GiriAdvanceScope の値。
    var scope: String = GiriAdvanceScope.block.rawValue
    /// GiriAdvancePick の値。
    var pick: String = GiriAdvancePick.top.rawValue
    /// 上位 n 人。
    var count: Int? = nil
    /// 上位の割合（"1/2" など）。
    var fraction: String? = nil
    /// GiriAdvanceRounding の値（空は切り上げ）。
    var rounding: String = ""
    /// ○点以上。
    var threshold: Double? = nil
    /// ほかの条件で通過した人を除いて数える（「それ以外の全体の上位 2 人」）。
    var excludeAlreadyAdvanced: Bool = false
    /// 進む先（空は次の段階、"repechage" は敗者復活）。
    var destination: String = ""
    /// 同点の時の決め方（メモ）。
    var tieBreak: String = ""
}

extension GiriAdvanceClause {
    private enum CodingKeys: String, CodingKey { case id, scope, pick, count, fraction, rounding, threshold, excludeAlreadyAdvanced, destination, tieBreak }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        scope = try c.decodeIfPresent(String.self, forKey: .scope) ?? GiriAdvanceScope.block.rawValue
        pick = try c.decodeIfPresent(String.self, forKey: .pick) ?? GiriAdvancePick.manual.rawValue
        count = try c.decodeIfPresent(Int.self, forKey: .count)
        fraction = try c.decodeIfPresent(String.self, forKey: .fraction)
        rounding = try c.decodeIfPresent(String.self, forKey: .rounding) ?? ""
        threshold = (try c.decodeIfPresent(Double.self, forKey: .threshold)).flatMap { $0.isFinite ? $0 : nil }
        excludeAlreadyAdvanced = try c.decodeIfPresent(Bool.self, forKey: .excludeAlreadyAdvanced) ?? false
        destination = try c.decodeIfPresent(String.self, forKey: .destination) ?? ""
        tieBreak = try c.decodeIfPresent(String.self, forKey: .tieBreak) ?? ""
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(scope, forKey: .scope)
        try c.encode(pick, forKey: .pick)
        try c.encodeIfPresent(count, forKey: .count)
        try c.encodeIfPresent(fraction, forKey: .fraction)
        if !rounding.isEmpty { try c.encode(rounding, forKey: .rounding) }
        try c.encodeIfPresent(threshold, forKey: .threshold)
        if excludeAlreadyAdvanced { try c.encode(true, forKey: .excludeAlreadyAdvanced) }
        if !destination.isEmpty { try c.encode(destination, forKey: .destination) }
        if !tieBreak.isEmpty { try c.encode(tieBreak, forKey: .tieBreak) }
    }

    /// 知らない値（新しい版の値）は、自動で決めない「主催の発表」として扱う。
    var scopeValue: GiriAdvanceScope { GiriAdvanceScope(rawValue: scope) ?? .block }
    var pickValue: GiriAdvancePick { GiriAdvancePick(rawValue: pick) ?? .manual }
    var roundingValue: GiriAdvanceRounding { GiriAdvanceRounding(rawValue: rounding) ?? .ceil }
    var toRepechage: Bool { destination == "repechage" }
    /// 0.40：進む先に選んだ段階（GiriRuleStage.id）。空・敗者復活の時は nil。
    var destinationStageID: String? { destination.isEmpty || toRepechage ? nil : destination }

    /// 割合から人数を出す（端数は決めた方法で。0 人にはしない）。
    func fractionCount(of total: Int) -> Int? {
        guard let value = giriFraction(fraction), total > 0 else { return nil }
        let exact = Double(total * value.numerator) / Double(value.denominator)
        let rounded: Double
        switch roundingValue {
        case .ceil: rounded = exact.rounded(.up)
        case .floor: rounded = exact.rounded(.down)
        case .round: rounded = exact.rounded(.toNearestOrAwayFromZero)
        }
        return max(1, Int(rounded))
    }

    /// 条件の短い説明（「各組の上位1人」「それ以外の全体の上位2人」「10点以上」）。
    var text: String {
        let area = scopeValue == .overall ? (excludeAlreadyAdvanced ? "それ以外の全体の" : "全体の") : (scopeValue == .block ? "各組の" : "")
        let body: String
        switch pickValue {
        case .top: body = area + "上位" + (count.map { "\($0)人" } ?? "○人")
        case .topFraction: body = area + "上位" + (giriAdvanceFractions.first { $0.value == fraction }?.title ?? fraction ?? "の割合")
        case .atLeast: body = (threshold.map(giriScoreText) ?? "○") + "点以上"
        case .winner: body = scopeValue == .block ? "各組の1位" : "対戦の勝者"
        case .manual: body = "主催の発表"
        }
        return toRepechage ? body + "（敗者復活へ）" : body
    }
}

/// 通過の条件をつないだ説明（「各組の上位1人＋それ以外の全体の上位2人」）。
/// 0.40：進む先に段階を選んだ条件は、その段階の名前を付ける（「各組の1位（決勝へ）」）。
func giriAdvanceClausesText(_ clauses: [GiriAdvanceClause], stageNames: [String: String] = [:]) -> String? {
    let texts = clauses.map { clause -> String in
        guard let id = clause.destinationStageID, let name = stageNames[id] else { return clause.text }
        return clause.text + "（" + name + "へ）"
    }
    return texts.isEmpty ? nil : texts.joined(separator: "＋")
}

/// 段階で使う通過の条件。ルールの詳しい条件があればそれ。なければ以前の「上位○人・上位の割合」を条件にするが、
/// 組が 2 つ以上ある時は組の中か全体か分からないので推測しない（タイマンの対戦だけの段階は勝った人）。
func giriEffectiveAdvanceClauses(_ ruleStage: GiriRuleStage?, stage: ResultStage, board: GiriStageBoard?) -> [GiriAdvanceClause] {
    if let ruleStage, !ruleStage.advanceClauses.isEmpty { return ruleStage.advanceClauses }
    // 0.40：周ごとの組がある段階（回の合計・平均で順位を決める段階）は、上位○人・割合を段階全体の条件にする。
    if (board?.blocks ?? []).contains(where: { $0.roundID != nil }) {
        if let count = ruleStage?.advanceCount ?? stage.advanceCount {
            return [GiriAdvanceClause(scope: GiriAdvanceScope.overall.rawValue, pick: GiriAdvancePick.top.rawValue, count: count)]
        }
        if let fraction = ruleStage?.advanceFraction, giriFraction(fraction) != nil {
            return [GiriAdvanceClause(scope: GiriAdvanceScope.overall.rawValue, pick: GiriAdvancePick.topFraction.rawValue, fraction: fraction)]
        }
        return []
    }
    let blocks = (board?.blocks ?? []).filter { $0.roundID == nil && !$0.members.isEmpty }
    if !blocks.isEmpty && blocks.allSatisfy({ $0.members.count == 2 }) && (ruleStage?.advanceCount ?? stage.advanceCount ?? 1) <= blocks.count {
        return [GiriAdvanceClause(scope: GiriAdvanceScope.match.rawValue, pick: GiriAdvancePick.winner.rawValue)]
    }
    guard blocks.count <= 1 else { return [] }
    if let count = ruleStage?.advanceCount ?? stage.advanceCount {
        return [GiriAdvanceClause(scope: GiriAdvanceScope.block.rawValue, pick: GiriAdvancePick.top.rawValue, count: count)]
    }
    if let fraction = ruleStage?.advanceFraction, giriFraction(fraction) != nil {
        return [GiriAdvanceClause(scope: GiriAdvanceScope.block.rawValue, pick: GiriAdvancePick.topFraction.rawValue, fraction: fraction)]
    }
    return []
}

/// 自分の順位と出場人数だけで通過・敗退を決められる条件の人数（組の上位○人・割合・勝った人の 1 つだけの時）。
/// 全体の上位や点のライン、条件が 2 つ以上ある時は nil（組み合わせの点から決める）。
func giriSimpleAdvanceLimit(_ clauses: [GiriAdvanceClause], entrants: Int?) -> Int? {
    guard clauses.count == 1, let clause = clauses.first, !clause.toRepechage, clause.scopeValue != .overall else { return nil }
    switch clause.pickValue {
    case .top: return clause.count
    case .topFraction: return entrants.flatMap { clause.fractionCount(of: $0) }
    case .winner: return 1
    case .atLeast, .manual: return nil
    }
}

/// 通過の候補（1 人分）。
struct GiriAdvanceCandidate: Equatable, Identifiable {
    var name: String
    var result: GiriBoardEntryResult
    var reason: GiriAdvanceReason?
    var id: String { playerSearchKey(name) }
}

/// 通過の候補の計算結果。点が欠けている・同点・主催の発表で決まる時は、決められる人だけを出し isComplete を false にする。
struct GiriAdvanceEvaluation: Equatable {
    var candidates: [GiriAdvanceCandidate] = []
    var isComplete = false
    /// 決められなかった理由（短い文）。
    var notes: [String] = []
    func candidate(for name: String) -> GiriAdvanceCandidate? {
        let key = playerSearchKey(name)
        return candidates.first { $0.id == key }
    }
}

/// 組み合わせの点（または公式の順位）と通過の条件から、通過・敗退の候補を出す。
/// 条件は上から順に当てはめ、全部の条件を決められた時だけ、残りの人を敗退にする。
/// 0.40：周ごとの組がある段階は、周の合計（lapRanking が "average" の時は平均）で、段階全体を 1 つの組として決める。
func giriAdvanceCandidates(_ board: GiriStageBoard, clauses: [GiriAdvanceClause], lapRanking: String = "") -> GiriAdvanceEvaluation {
    var evaluation = GiriAdvanceEvaluation()
    let blocks = board.blocks.filter { !$0.members.isEmpty }
    guard !clauses.isEmpty, !blocks.isEmpty else { return evaluation }
    guard blocks.allSatisfy({ $0.roundID == nil }) else {
        var lapEvaluation = giriAdvanceCandidates(giriLapTotalBoard(board, average: lapRanking == "average"), clauses: clauses)
        let note = lapRanking == "average" ? "周の平均で決めています。" : "周の合計で決めています。"
        if !lapEvaluation.notes.contains(note) { lapEvaluation.notes.insert(note, at: 0) }
        return lapEvaluation
    }
    struct Entrant { var key: String; var name: String; var block: Int; var total: Double?; var placement: Int? }
    let entrants: [Entrant] = blocks.enumerated().flatMap { offset, block in
        giriBoardEntries(block).filter { $0.entryResult != .absent }.map { Entrant(key: playerSearchKey($0.name), name: $0.name, block: offset, total: $0.effectiveTotal, placement: $0.placement) }
    }
    var decided: [String: GiriAdvanceCandidate] = [:]
    var order: [String] = []
    var complete = true
    func decide(_ entrant: Entrant, _ clause: GiriAdvanceClause, _ reason: GiriAdvanceReason) {
        guard decided[entrant.key] == nil else { return }
        decided[entrant.key] = GiriAdvanceCandidate(name: entrant.name, result: clause.toRepechage ? .repechage : .advanced, reason: clause.toRepechage ? nil : reason)
        order.append(entrant.key)
    }
    func note(_ text: String) { if !evaluation.notes.contains(text) { evaluation.notes.append(text) } }
    /// pool の上位 n 人。順位（公式）がそろっていれば順位で、なければ点で並べる。境目が同点なら、その人たちは決めない。
    func top(_ pool: [Entrant], _ n: Int, _ clause: GiriAdvanceClause, _ reason: GiriAdvanceReason, byPlacement: Bool) {
        guard n > 0, !pool.isEmpty else { return }
        let ordered: [(entrant: Entrant, key: Double)]
        if byPlacement && pool.allSatisfy({ $0.placement != nil }) {
            ordered = pool.map { (entrant: $0, key: -Double($0.placement ?? 0)) }.sorted { $0.key > $1.key }
        } else if pool.allSatisfy({ $0.total != nil }) {
            ordered = pool.map { (entrant: $0, key: $0.total ?? 0) }.sorted { $0.key > $1.key }
        } else {
            complete = false
            note("点がそろっていない組があります。")
            return
        }
        guard n < ordered.count else { ordered.forEach { decide($0.entrant, clause, reason) }; return }
        let border = ordered[n - 1].key
        if ordered[n].key == border {
            // 境目の同点の人は決めない（同点の決め方は主催による）。
            ordered.filter { $0.key > border }.forEach { decide($0.entrant, clause, reason) }
            complete = false
            note("通過の境目に同点の人がいます。")
        } else {
            ordered.prefix(n).forEach { decide($0.entrant, clause, reason) }
        }
    }
    for clause in clauses {
        func pool(_ items: [Entrant]) -> [Entrant] { clause.excludeAlreadyAdvanced ? items.filter { decided[$0.key] == nil } : items }
        switch clause.pickValue {
        case .manual:
            complete = false
            note("主催の発表で決まる条件があります。")
        case .atLeast:
            guard let threshold = clause.threshold else { complete = false; continue }
            for entrant in pool(entrants) {
                guard let total = entrant.total else { complete = false; note("点がそろっていない組があります。"); continue }
                if total >= threshold { decide(entrant, clause, .threshold) }
            }
        case .top, .topFraction, .winner:
            if clause.scopeValue == .overall {
                let candidates = pool(entrants)
                let n = clause.pickValue == .winner ? 1 : clause.pickValue == .top ? (clause.count ?? 0) : (clause.fractionCount(of: entrants.count) ?? 0)
                guard n > 0 else { complete = false; continue }
                top(candidates, n, clause, .overall, byPlacement: false)
            } else {
                for index in blocks.indices {
                    let members = entrants.filter { $0.block == index }
                    let n = clause.pickValue == .winner ? 1 : clause.pickValue == .top ? (clause.count ?? 0) : (clause.fractionCount(of: members.count) ?? 0)
                    guard n > 0 else { complete = false; continue }
                    top(pool(members), n, clause, .block, byPlacement: true)
                }
            }
        }
    }
    evaluation.candidates = order.compactMap { decided[$0] }
    if complete {
        for entrant in entrants where decided[entrant.key] == nil {
            evaluation.candidates.append(GiriAdvanceCandidate(name: entrant.name, result: .eliminated, reason: nil))
        }
    }
    evaluation.isComplete = complete
    return evaluation
}

/// 0.40：周ごとの組の点を人ごとに合計（または平均）して、段階全体を 1 つの組にする。どれかの周の点が分からない人は合計なし。
func giriLapTotalBoard(_ board: GiriStageBoard, average: Bool) -> GiriStageBoard {
    var names: [String] = []
    var totals: [String: [Double?]] = [:]
    for block in board.blocks {
        for entry in giriBoardEntries(block) {
            let key = playerSearchKey(entry.name)
            if totals[key] == nil { names.append(entry.name) }
            totals[key, default: []].append(entry.effectiveTotal)
        }
    }
    let entries = names.compactMap { name -> GiriBoardEntry? in
        let values = totals[playerSearchKey(name)] ?? []
        guard !values.isEmpty, values.allSatisfy({ $0 != nil }) else { return nil }
        let sum = values.compactMap { $0 }.reduce(0, +)
        var entry = GiriBoardEntry(name: name)
        entry.total = average ? sum / Double(values.count) : sum
        return entry
    }
    return GiriStageBoard(id: board.id, blocks: [GiriBoardBlock(name: "全体", members: names, entries: entries)])
}

/// 候補を、結果をまだ入れていない人にだけ入れる（手で入れた結果は変えない）。勝ち上がりも合わせる。
func giriBoardApplyingCandidates(_ board: GiriStageBoard, _ evaluation: GiriAdvanceEvaluation) -> GiriStageBoard {
    var value = board
    for blockIndex in value.blocks.indices {
        var block = value.blocks[blockIndex]
        for entry in giriBoardEntries(block) where entry.result.isEmpty {
            guard let candidate = evaluation.candidate(for: entry.name) else { continue }
            var updated = entry
            updated.result = candidate.result.rawValue
            updated.advanceReason = candidate.reason?.rawValue ?? ""
            let key = playerSearchKey(entry.name)
            if let index = block.entries.firstIndex(where: { playerSearchKey($0.name) == key }) { block.entries[index] = updated } else { block.entries.append(updated) }
        }
        value.blocks[blockIndex] = giriBoardSyncingWinners(giriBoardNormalizedEntries(block))
    }
    return value
}

// MARK: 自分の記録と組み合わせ

/// 自分のいる組（周の記録 lapID の組。1 周目は段階全体の組も）。
func giriBoardSelfBlock(_ board: GiriStageBoard, lapID: String?, firstLap: Bool, isSelf: (String) -> Bool) -> GiriBoardBlock? {
    let mine = board.blocks.filter { $0.members.contains(where: isSelf) }
    if let lapID, let block = mine.first(where: { $0.roundID == lapID }) { return block }
    return firstLap ? mine.first { $0.roundID == nil } : nil
}

/// 自分の組の記録から、周（または段階）の点・ほかの人の点・順位を空欄にだけ入れる。
private func giriFillingLap(_ lap: StageLap, from block: GiriBoardBlock, isSelf: (String) -> Bool) -> StageLap {
    var value = lap
    let entries = giriBoardEntries(block)
    guard let own = entries.first(where: { isSelf($0.name) }) else { return value }
    if value.points.allSatisfy({ $0 == nil }) {
        if own.points.contains(where: { $0 != nil }) && (value.points.isEmpty || own.points.count == value.points.count) { value.points = own.points }
        else if let total = own.effectiveTotal, value.points.count <= 1 { value.points = [total] }
    }
    if value.others.isEmpty {
        value.others = entries.filter { !isSelf($0.name) && $0.effectiveTotal != nil }.map { StageOtherScore(name: $0.name, points: $0.effectiveTotal) }
    }
    if value.placement == nil {
        let ranking = giriBoardBlockRanking(block)
        if let mine = ranking.standings.first(where: { isSelf($0.name) }), mine.isOfficial || ranking.isComplete { value.placement = mine.rank }
    }
    return value
}

/// 組み合わせから、自分の記録（組・相手・点・順位・通過／敗退）を入れる。自分がいない組み合わせは何もしない。
/// 組・相手はいつも組み合わせに合わせ、点・順位は空欄にだけ入れる。通過／敗退は、組の勝ち上がりが決まっていて、
/// 自分の結果が未記録か組み合わせから入れた結果の時だけ変える。周ごとの組は、その周の記録に入れる。
func giriApplyingBoardRecords(_ board: GiriStageBoard, to stage: ResultStage, isSelf: (String) -> Bool) -> ResultStage {
    guard let first = giriBoardSelfBlock(board, lapID: stage.laps.first?.id, firstLap: true, isSelf: isSelf) else { return stage }
    var value = stage
    if value.laps.isEmpty {
        value.group = first.name
        value.opponents = first.members.filter { !isSelf($0) }
        let filled = giriFillingLap(StageLap(points: [value.points], placement: value.placement), from: first, isSelf: isSelf)
        if value.points == nil, let total = filled.points.first ?? nil { value.points = total }
        if value.placement == nil { value.placement = filled.placement }
    } else {
        for index in value.laps.indices {
            guard let block = giriBoardSelfBlock(board, lapID: value.laps[index].id, firstLap: index == 0, isSelf: isSelf) else { continue }
            value.laps[index].group = block.name
            value.laps[index].opponents = block.members.filter { !isSelf($0) }
            value.laps[index] = giriFillingLap(value.laps[index], from: block, isSelf: isSelf)
        }
    }
    guard !first.winners.isEmpty || giriBoardEntries(first).contains(where: { isSelf($0.name) && $0.entryResult != nil }) else { return value }
    let ownResult = giriBoardEntries(first).first { isSelf($0.name) }?.entryResult
    let won = ownResult.map(\.isWinner) ?? first.winners.contains(where: isSelf)
    let derived: Set<TournamentOutcome> = [.unrecorded, .advanced, .eliminated, .champion, .runnerUp]
    guard derived.contains(value.outcome), ownResult != .absent else { return value }
    if value.effectiveKind == .final {
        value.outcome = won ? .champion : (first.members.count == 2 ? .runnerUp : .unrecorded)
    } else {
        value.outcome = won ? .advanced : .eliminated
    }
    return value
}

/// 組み合わせの自分の点・順位・結果と、自分の記録が違う項目（「点」「順位」「通過・敗退」）。
func giriBoardSelfMismatches(_ board: GiriStageBoard, stage: ResultStage, isSelf: (String) -> Bool) -> [String] {
    guard let block = giriBoardSelfBlock(board, lapID: stage.laps.first?.id, firstLap: true, isSelf: isSelf),
          let own = giriBoardEntries(block).first(where: { isSelf($0.name) }) else { return [] }
    var items: [String] = []
    let recordedTotal = stage.laps.first.flatMap(giriLapTotal) ?? (stage.laps.isEmpty ? stage.points : nil)
    if let total = own.effectiveTotal, let recordedTotal, abs(total - recordedTotal) > 0.0001 { items.append("点") }
    let ranking = giriBoardBlockRanking(block)
    let recordedPlacement = stage.laps.first?.placement ?? (stage.laps.isEmpty ? stage.placement : nil)
    if let mine = ranking.standings.first(where: { isSelf($0.name) }), mine.isOfficial || ranking.isComplete,
       let rank = mine.rank, let recordedPlacement, rank != recordedPlacement { items.append("順位") }
    if let result = own.entryResult, result != .absent {
        let recordedWin: Bool? = [.advanced, .champion].contains(stage.outcome) ? true : [.eliminated, .runnerUp].contains(stage.outcome) ? false : nil
        if let recordedWin, recordedWin != result.isWinner { items.append("通過・敗退") }
    }
    return items
}

// MARK: ルールの段階を ID で結ぶ

/// 結果の段階に当たるルールの段階。ID（ruleStageID）で結んだ段階を先に、なければ名前で探す（以前の版の記録）。
func giriRuleStage(for stage: ResultStage, in rule: GiriRule) -> GiriRuleStage? {
    if let id = stage.ruleStageID, let found = rule.stages.first(where: { $0.id == id }) { return found }
    return giriRuleStage(for: stage.name, in: rule)
}

/// ルールの段階と結んでいない結果の段階を、名前でルールの段階に結ぶ（ネットの回ごとの記録は結ばない）。
/// 結んだ ID がルールにない段階（ルールを選び直した時）も、名前で結び直す。
func giriLinkingRuleStages(_ stages: [ResultStage], rule: GiriRule) -> [ResultStage] {
    stages.map { stage in
        guard stage.roundId == nil else { return stage }
        if let id = stage.ruleStageID, rule.stages.contains(where: { $0.id == id }) { return stage }
        var value = stage
        value.ruleStageID = giriRuleStage(for: stage.name, in: rule)?.id
        return value
    }
}

/// 組み合わせの点の表示（「12点」「8.5点」）。
func giriBoardPointText(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...2))) + "点"
}

/// 組の中で動かした人の記録：点は人について動かし、組が変わった人の組の中の順位・結果は外す。
func giriBoardMovingEntries(_ blocks: [GiriBoardBlock], previous: [GiriBoardBlock]) -> [GiriBoardBlock] {
    blocks.map { block in
        var value = block
        value.entries = block.members.compactMap { member -> GiriBoardEntry? in
            let key = playerSearchKey(member)
            if let same = previous.first(where: { $0.id == block.id })?.entries.first(where: { playerSearchKey($0.name) == key }) { return same }
            guard var moved = previous.flatMap({ $0.entries }).first(where: { playerSearchKey($0.name) == key }) else { return nil }
            moved.placement = nil
            moved.result = ""
            moved.advanceReason = ""
            return moved.hasRecord ? moved : nil
        }
        return value
    }
}

// MARK: - 0.40 読み取った点を組み合わせに入れる

/// 記事から読んだ 1 人（1 チーム）の点を、組み合わせの記録にする。点がなければ nil。
/// お題ごとの点を入れ、合計がお題ごとの点の和と違う時（ボーナスなど）だけ合計も入れる。
func giriBoardEntry(from read: GiriLiveResultEntry) -> GiriBoardEntry? {
    guard !read.scores.isEmpty || read.total != nil else { return nil }
    var entry = GiriBoardEntry(name: read.name, members: read.members)
    entry.points = read.scores.map { Optional($0) }
    if let total = read.total, read.scores.isEmpty || abs(read.scores.reduce(0, +) - total) > 0.0001 { entry.total = total }
    return entry
}

/// 読み取った組み合わせの点を、今の組み合わせの空欄にだけ入れる（同じ名前の組、なければ同じ人のいる組）。
/// 記録のある人・組にいない人は変えない。勝ち上がりも変えない。
func giriBoardFillingEntries(_ blocks: [GiriBoardBlock], from read: [GiriBoardBlock]) -> [GiriBoardBlock] {
    blocks.map { block in
        let key = playerSearchKey(block.name)
        let memberKeys = Set(block.members.map(playerSearchKey))
        guard let source = read.first(where: { !key.isEmpty && playerSearchKey($0.name) == key })
                ?? read.first(where: { other in other.members.contains { memberKeys.contains(playerSearchKey($0)) } }) else { return block }
        var value = block
        for member in block.members {
            let memberKey = playerSearchKey(member)
            guard !value.entries.contains(where: { playerSearchKey($0.name) == memberKey && $0.hasRecord }),
                  var entry = source.entries.first(where: { playerSearchKey($0.name) == memberKey }) else { continue }
            entry.name = member
            value.entries.removeAll { playerSearchKey($0.name) == memberKey }
            value.entries.append(entry)
        }
        return giriBoardNormalizedEntries(value)
    }
}

/// 0.40：進む先に選べる段階（ルールの段階の ID と名前）。
struct GiriStageChoice: Identifiable, Hashable {
    var id: String
    var name: String
}
