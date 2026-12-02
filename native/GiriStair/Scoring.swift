import Foundation

// MARK: - 0.40 得点の計算の手順（docs/architecture/04_competition_rules.md §6-3）
// 回答の値（1人あたりの点・得点・得票率）→ お題ごとにまとめる（しない・最高・合計）→ 選ぶ（全部・上位n・下位nを除く）
// → まとめる（合計・平均・投票人数での加重平均）→ 加算、の順。今の「回答の点の合計」「お題ごとに高い方の合計」はこの手順の
// プリセットとして読み、保存は今の StageScoring のまま。新しい組み合わせを選んだ時だけ GiriScoring を書く。

/// 回答の値。
enum GiriScoreValue: String, CaseIterable, Identifiable {
    case perVoter = "", points, voteRate
    var id: String { rawValue }
    var title: String {
        switch self {
        case .perVoter: return "1人あたりの点"
        case .points: return "得点"
        case .voteRate: return "得票率"
        }
    }
}

/// お題ごとのまとめ方。
enum GiriScorePerPrompt: String, CaseIterable, Identifiable {
    case each = "", max, sum
    var id: String { rawValue }
    var title: String {
        switch self {
        case .each: return "回答ごと"
        case .max: return "お題ごとに最高の回答"
        case .sum: return "お題ごとに合計"
        }
    }
}

/// どれを数えるか。
enum GiriScoreSelect: String, CaseIterable, Identifiable {
    case all = "", top, dropLowest
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "全部"
        case .top: return "上位○つ"
        case .dropLowest: return "下位○つを除く"
        }
    }
}

/// まとめ方。
enum GiriScoreCombine: String, CaseIterable, Identifiable {
    case sum = "", mean, weightedMean
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sum: return "合計"
        case .mean: return "平均"
        case .weightedMean: return "投票人数で重み付けした平均"
        }
    }
}

/// 得点の計算の手順。値は文字で持ち、知らない値は空（既定）として扱う。
struct GiriScoring: Codable, Equatable {
    var value: String = ""
    var perPrompt: String = ""
    var select: String = ""
    var selectCount: Int? = nil
    var combine: String = ""
    /// 加算（投票ボーナスなど）。
    var bonus: Double? = nil
}

extension GiriScoring {
    private enum CodingKeys: String, CodingKey { case value, perPrompt, select, selectCount, combine, bonus }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        value = try c.decodeIfPresent(String.self, forKey: .value) ?? ""
        perPrompt = try c.decodeIfPresent(String.self, forKey: .perPrompt) ?? ""
        select = try c.decodeIfPresent(String.self, forKey: .select) ?? ""
        selectCount = (try c.decodeIfPresent(Int.self, forKey: .selectCount)).flatMap { $0 >= 1 ? $0 : nil }
        combine = try c.decodeIfPresent(String.self, forKey: .combine) ?? ""
        bonus = (try c.decodeIfPresent(Double.self, forKey: .bonus)).flatMap { $0.isFinite ? $0 : nil }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if !value.isEmpty { try c.encode(value, forKey: .value) }
        if !perPrompt.isEmpty { try c.encode(perPrompt, forKey: .perPrompt) }
        if !select.isEmpty { try c.encode(select, forKey: .select) }
        try c.encodeIfPresent(selectCount, forKey: .selectCount)
        if !combine.isEmpty { try c.encode(combine, forKey: .combine) }
        try c.encodeIfPresent(bonus, forKey: .bonus)
    }

    var valueKind: GiriScoreValue { GiriScoreValue(rawValue: value) ?? .perVoter }
    var perPromptKind: GiriScorePerPrompt { GiriScorePerPrompt(rawValue: perPrompt) ?? .each }
    var selectKind: GiriScoreSelect { GiriScoreSelect(rawValue: select) ?? .all }
    var combineKind: GiriScoreCombine { GiriScoreCombine(rawValue: combine) ?? .sum }

    /// 今の競い方（プリセット）。
    init(_ preset: StageScoring) {
        self.init()
        if preset == .bestPerPrompt { perPrompt = GiriScorePerPrompt.max.rawValue }
    }
    /// プリセットと同じ手順ならその競い方（保存は今の StageScoring にする）。
    var preset: StageScoring? {
        if self == GiriScoring(.total) { return .total }
        if self == GiriScoring(.bestPerPrompt) { return .bestPerPrompt }
        return nil
    }
    /// 合計で決まる（通過ラインまでの残りを出せる）か。
    var addsUp: Bool { combineKind == .sum }

    /// 短い説明（「1人あたりの点・お題ごとに最高の回答・上位3つの合計＋0.5」）。
    var text: String {
        var parts = [valueKind.title]
        if perPromptKind != .each { parts.append(perPromptKind.title) }
        let count = selectCount.map(String.init) ?? "○"
        switch selectKind {
        case .all: break
        case .top: parts.append("上位\(count)つ")
        case .dropLowest: parts.append("下位\(count)つを除く")
        }
        var result = parts.joined(separator: "・") + "の" + combineKind.title
        if let bonus, bonus != 0 { result += "＋" + bonus.formatted(.number.precision(.fractionLength(0...2))) }
        return result
    }
}

/// 計算に使う 1 つの値の元（回答、またはシーズンの回の記録）。
struct GiriScoreInput: Equatable {
    var points: Double? = nil
    var voterCount: Int? = nil
    var pointsPerVoter: Double? = nil
    var voteRate: Double? = nil
    func value(_ kind: GiriScoreValue) -> Double? {
        let raw: Double?
        switch kind {
        case .perVoter: raw = pointsPerVoter
        case .points: raw = points
        case .voteRate: raw = voteRate
        }
        return raw.flatMap { $0.isFinite ? $0 : nil }
    }
}

extension AnswerRecord {
    var scoreInput: GiriScoreInput { GiriScoreInput(points: points, voterCount: voterCount, pointsPerVoter: pointsPerVoter, voteRate: voteRate) }
}

/// 回答の値（分からない時は nil）。
func giriScoreValue(_ answer: AnswerRecord, _ kind: GiriScoreValue) -> Double? {
    answer.scoreInput.value(kind)
}

/// 手順で計算した値と、値のあったお題の数。値のある回答が1つもなければ total は nil。
struct GiriScoreResult: Equatable {
    var total: Double?
    var scoredPrompts = 0
    /// 選んで数えた値の数。
    var countedValues = 0
}

/// お題ごとの提出回答（prompts）を手順で計算する。
func giriScore(_ prompts: [[AnswerRecord]], scoring: GiriScoring) -> GiriScoreResult {
    giriScore(inputs: prompts.map { $0.map(\.scoreInput) }, scoring: scoring)
}

/// お題（またはシーズンの回）ごとの値の元を手順で計算する。
func giriScore(inputs prompts: [[GiriScoreInput]], scoring: GiriScoring) -> GiriScoreResult {
    let kind = scoring.valueKind
    var items: [(value: Double, weight: Double)] = []
    var scored = 0
    for answers in prompts {
        let values = answers.compactMap { input -> (value: Double, weight: Double)? in
            input.value(kind).map { (value: $0, weight: Double(input.voterCount ?? 0)) }
        }
        guard !values.isEmpty else { continue }
        scored += 1
        switch scoring.perPromptKind {
        case .each:
            items += values
        case .max:
            if let best = values.max(by: { $0.value < $1.value }) { items.append(best) }
        case .sum:
            items.append((value: values.reduce(0) { $0 + $1.value }, weight: values.reduce(0) { $0 + $1.weight }))
        }
    }
    guard !items.isEmpty else { return GiriScoreResult(total: nil, scoredPrompts: scored) }
    let ordered = items.sorted { $0.value > $1.value }
    let n = scoring.selectCount ?? 0
    let chosen: [(value: Double, weight: Double)]
    switch scoring.selectKind {
    case .all: chosen = items
    case .top: chosen = n > 0 ? Array(ordered.prefix(n)) : items
    case .dropLowest: chosen = n > 0 && ordered.count > n ? Array(ordered.dropLast(n)) : ordered
    }
    let sum = chosen.reduce(0) { $0 + $1.value }
    var total: Double
    switch scoring.combineKind {
    case .sum:
        total = sum
    case .mean:
        total = sum / Double(chosen.count)
    case .weightedMean:
        let weight = chosen.reduce(0) { $0 + $1.weight }
        total = weight > 0 ? chosen.reduce(0) { $0 + $1.value * $1.weight } / weight : sum / Double(chosen.count)
    }
    if let bonus = scoring.bonus { total += bonus }
    return GiriScoreResult(total: total, scoredPrompts: scored, countedValues: chosen.count)
}

/// 計算した値の表示（得票率は「%」、それ以外は小数2桁）。
func giriScoringValueText(_ value: Double, _ scoring: GiriScoring) -> String {
    scoring.valueKind == .voteRate ? value.formatted(.number.precision(.fractionLength(0...1))) + "%" : giriScoreText(value)
}

// MARK: - 0.40 審査の分け方（§6-2：方式・単位・配点のメモ）

/// 審査の方式の選択肢（保存は文字。以前の版の文字はそのまま残す）。
let giriJudgingMethods = ["印象審査", "拍手審査", "加点審査", "超加点審査", "ネット投票", "勝敗のみ", "その他"]

extension ResultStage {
    /// 段階の得点の計算の手順（詳しく決めた手順、なければ今の競い方のプリセット）。
    var effectiveScoring: GiriScoring { scoringSteps ?? GiriScoring(scoring ?? .total) }
}
