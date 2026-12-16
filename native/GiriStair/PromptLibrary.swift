import Foundation

// MARK: - 0.37 お題の作成・提供・使用（docs/architecture/05_prompts_answers.md）
//
// お題は ThoughtNote 1件が正本。使用予定・使用履歴（GiriPromptUse）と提供（GiriPromptProvision）は
// お題の子の記録として持つ。状態は列挙型の値ではなく文字で保存する（知らない値でも古い版が文書を読めるように）。

/// お題の完成状態。保存は ThoughtNote.draftState の文字（空は未設定）。
enum GiriPromptDraftState: String, CaseIterable, Identifiable {
    case draft, complete, hold, rejected
    var id: String { rawValue }
    var title: String {
        switch self {
        case .draft: return "下書き"
        case .complete: return "完成"
        case .hold: return "保留"
        case .rejected: return "没"
        }
    }
    /// 通常の一覧から外す（絞り込みで出す）状態。
    var isShelved: Bool { self == .hold || self == .rejected }
}

/// 使用予定・使用履歴の状態。保存は GiriPromptUse.state の文字。
enum GiriPromptUseState: String, CaseIterable, Identifiable {
    case planned, used, dropped
    var id: String { rawValue }
    var title: String {
        switch self {
        case .planned: return "使用予定"
        case .used: return "使った"
        case .dropped: return "使わなかった"
        }
    }
}

/// 提供したお題が採用されたか。
enum GiriPromptAdoption: String, CaseIterable, Identifiable {
    case unknown, adopted, rejected
    var id: String { rawValue }
    var title: String {
        switch self {
        case .unknown: return "未確認"
        case .adopted: return "採用"
        case .rejected: return "不採用"
        }
    }
}

/// 提供したお題が実際に使われたか。
enum GiriPromptProvisionUsage: String, CaseIterable, Identifiable {
    case unknown, used, unused
    var id: String { rawValue }
    var title: String {
        switch self {
        case .unknown: return "不明"
        case .used: return "使われた"
        case .unused: return "使われなかった"
        }
    }
}

/// 出題した後の振り返り（使用ごと）。どれも任意。
struct GiriPromptReview: Codable, Equatable {
    /// 簡単な評価（1〜3）。
    var rating: Int? = nil
    /// また使いたいか。
    var reuse: Bool? = nil
    /// 想定していた方向と実際の回答の違い。
    var gapNote: String = ""
    /// 改題したい点。
    var revisionNote: String = ""
    /// 印象的だった回答（このお題の回答記録の ID）。
    var notableAnswerIDs: [String] = []
    /// 印象的だった回答者。
    var notablePlayers: [String] = []
    var memo: String = ""

    var isEmpty: Bool {
        rating == nil && reuse == nil && gapNote.isEmpty && revisionNote.isEmpty && notableAnswerIDs.isEmpty && notablePlayers.isEmpty && memo.isEmpty
    }
}

extension GiriPromptReview {
    private enum CodingKeys: String, CodingKey { case rating, reuse, gapNote, revisionNote, notableAnswerIDs, notablePlayers, memo }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rating = try c.decodeIfPresent(Int.self, forKey: .rating)
        reuse = try c.decodeIfPresent(Bool.self, forKey: .reuse)
        gapNote = try c.decodeIfPresent(String.self, forKey: .gapNote) ?? ""
        revisionNote = try c.decodeIfPresent(String.self, forKey: .revisionNote) ?? ""
        notableAnswerIDs = try c.decodeIfPresent([String].self, forKey: .notableAnswerIDs) ?? []
        notablePlayers = try c.decodeIfPresent([String].self, forKey: .notablePlayers) ?? []
        memo = try c.decodeIfPresent(String.self, forKey: .memo) ?? ""
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(rating, forKey: .rating)
        try c.encodeIfPresent(reuse, forKey: .reuse)
        if !gapNote.isEmpty { try c.encode(gapNote, forKey: .gapNote) }
        if !revisionNote.isEmpty { try c.encode(revisionNote, forKey: .revisionNote) }
        if !notableAnswerIDs.isEmpty { try c.encode(notableAnswerIDs, forKey: .notableAnswerIDs) }
        if !notablePlayers.isEmpty { try c.encode(notablePlayers, forKey: .notablePlayers) }
        if !memo.isEmpty { try c.encode(memo, forKey: .memo) }
    }
}

/// お題の使用予定・使用履歴（使うたびに1件。お題本体は複製しない）。
struct GiriPromptUse: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    /// GiriPromptUseState の値。
    var state: String = GiriPromptUseState.planned.rawValue
    /// 登録している会（主催・参加・観覧した会）。
    var eventID: String? = nil
    /// 登録していない会の名前（メモ）。
    var eventName: String = ""
    /// 段階（生大喜利は段階の記録の id、ネットは stageId）・回。
    var stageID: String? = nil
    var roundID: String? = nil
    /// 実際に出題した組。
    var block: String = ""
    /// 会がない時の日付（会がある時は会の日付を使う）。
    var date: Date? = nil
    /// 出題リストの中の順番。
    var order: Int? = nil
    /// 予備・延長戦用のお題。
    var isSpare: Bool = false
    /// 出題したい相手（意図）。実際の出題・回答とは別に持つ。
    var intendedPlayers: [String] = []
    var intendedTeams: [String] = []
    var intendedBlock: String = ""
    var intentNote: String = ""
    /// 実際に出題した相手（任意）。
    var actualPlayers: [String] = []
    var actualTeams: [String] = []
    var review: GiriPromptReview? = nil
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    var useState: GiriPromptUseState { GiriPromptUseState(rawValue: state) ?? .planned }
}

extension GiriPromptUse {
    private enum CodingKeys: String, CodingKey {
        case id, state, eventID, eventName, stageID, roundID, block, date, order, isSpare
        case intendedPlayers, intendedTeams, intendedBlock, intentNote, actualPlayers, actualTeams, review, createdAt, updatedAt
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        state = try c.decodeIfPresent(String.self, forKey: .state) ?? GiriPromptUseState.planned.rawValue
        eventID = try c.decodeIfPresent(String.self, forKey: .eventID)
        eventName = try c.decodeIfPresent(String.self, forKey: .eventName) ?? ""
        stageID = try c.decodeIfPresent(String.self, forKey: .stageID)
        roundID = try c.decodeIfPresent(String.self, forKey: .roundID)
        block = try c.decodeIfPresent(String.self, forKey: .block) ?? ""
        date = try c.giriDate(forKey: .date, required: false, calendarOnly: false)
        order = try c.decodeIfPresent(Int.self, forKey: .order)
        isSpare = try c.decodeIfPresent(Bool.self, forKey: .isSpare) ?? false
        intendedPlayers = try c.decodeIfPresent([String].self, forKey: .intendedPlayers) ?? []
        intendedTeams = try c.decodeIfPresent([String].self, forKey: .intendedTeams) ?? []
        intendedBlock = try c.decodeIfPresent(String.self, forKey: .intendedBlock) ?? ""
        intentNote = try c.decodeIfPresent(String.self, forKey: .intentNote) ?? ""
        actualPlayers = try c.decodeIfPresent([String].self, forKey: .actualPlayers) ?? []
        actualTeams = try c.decodeIfPresent([String].self, forKey: .actualTeams) ?? []
        review = try c.decodeIfPresent(GiriPromptReview.self, forKey: .review)
        createdAt = try c.giriDate(forKey: .createdAt, required: false, calendarOnly: false) ?? Date(timeIntervalSince1970: 0)
        updatedAt = try c.giriDate(forKey: .updatedAt, required: false, calendarOnly: false) ?? createdAt
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(state, forKey: .state)
        try c.encodeIfPresent(eventID, forKey: .eventID)
        if !eventName.isEmpty { try c.encode(eventName, forKey: .eventName) }
        try c.encodeIfPresent(stageID, forKey: .stageID)
        try c.encodeIfPresent(roundID, forKey: .roundID)
        if !block.isEmpty { try c.encode(block, forKey: .block) }
        try c.encodeIfPresent(date.map(GiriDates.timestamp), forKey: .date)
        try c.encodeIfPresent(order, forKey: .order)
        if isSpare { try c.encode(isSpare, forKey: .isSpare) }
        if !intendedPlayers.isEmpty { try c.encode(intendedPlayers, forKey: .intendedPlayers) }
        if !intendedTeams.isEmpty { try c.encode(intendedTeams, forKey: .intendedTeams) }
        if !intendedBlock.isEmpty { try c.encode(intendedBlock, forKey: .intendedBlock) }
        if !intentNote.isEmpty { try c.encode(intentNote, forKey: .intentNote) }
        if !actualPlayers.isEmpty { try c.encode(actualPlayers, forKey: .actualPlayers) }
        if !actualTeams.isEmpty { try c.encode(actualTeams, forKey: .actualTeams) }
        if let review, !review.isEmpty { try c.encode(review, forKey: .review) }
        try c.encode(GiriDates.timestamp(createdAt), forKey: .createdAt)
        try c.encode(GiriDates.timestamp(updatedAt), forKey: .updatedAt)
    }
}

/// お題を他の人の会・大会・サイトに提供した記録（提供・採用・使用を別の事実として持つ）。
struct GiriPromptProvision: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    /// 提供先の会・大会・サイトの名前。提供先の会は登録しなくてよい（参加回数には入らない）。
    var recipientName: String = ""
    /// 提供先の主催者・団体。
    var organizer: String = ""
    /// 登録している会に結ぶ時だけ。その会の参加状況は変えない。
    var eventID: String? = nil
    var providedAt: Date? = nil
    /// 提供した時の本文（その後に改題した時だけ残す）。
    var textSnapshot: String? = nil
    /// GiriPromptAdoption の値。
    var adoption: String = GiriPromptAdoption.unknown.rawValue
    /// GiriPromptProvisionUsage の値。
    var usage: String = GiriPromptProvisionUsage.unknown.rawValue
    var usedAt: Date? = nil
    /// 使われた段階・対戦などのメモ。
    var usedContext: String = ""
    var feedback: String = ""
    var url: String = ""
    var memo: String = ""
    /// まとめて提供した単位（同じ値の提供は一度に記録したもの）。
    var batchID: String? = nil
    var createdAt: Date = Date()

    var adoptionState: GiriPromptAdoption { GiriPromptAdoption(rawValue: adoption) ?? .unknown }
    var usageState: GiriPromptProvisionUsage { GiriPromptProvisionUsage(rawValue: usage) ?? .unknown }
}

extension GiriPromptProvision {
    private enum CodingKeys: String, CodingKey {
        case id, recipientName, organizer, eventID, providedAt, textSnapshot, adoption, usage, usedAt, usedContext, feedback, url, memo, batchID, createdAt
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        recipientName = try c.decodeIfPresent(String.self, forKey: .recipientName) ?? ""
        organizer = try c.decodeIfPresent(String.self, forKey: .organizer) ?? ""
        eventID = try c.decodeIfPresent(String.self, forKey: .eventID)
        providedAt = try c.giriDate(forKey: .providedAt, required: false, calendarOnly: false)
        textSnapshot = try c.decodeIfPresent(String.self, forKey: .textSnapshot)
        adoption = try c.decodeIfPresent(String.self, forKey: .adoption) ?? GiriPromptAdoption.unknown.rawValue
        usage = try c.decodeIfPresent(String.self, forKey: .usage) ?? GiriPromptProvisionUsage.unknown.rawValue
        usedAt = try c.giriDate(forKey: .usedAt, required: false, calendarOnly: false)
        usedContext = try c.decodeIfPresent(String.self, forKey: .usedContext) ?? ""
        feedback = try c.decodeIfPresent(String.self, forKey: .feedback) ?? ""
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        memo = try c.decodeIfPresent(String.self, forKey: .memo) ?? ""
        batchID = try c.decodeIfPresent(String.self, forKey: .batchID)
        createdAt = try c.giriDate(forKey: .createdAt, required: false, calendarOnly: false) ?? Date(timeIntervalSince1970: 0)
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        if !recipientName.isEmpty { try c.encode(recipientName, forKey: .recipientName) }
        if !organizer.isEmpty { try c.encode(organizer, forKey: .organizer) }
        try c.encodeIfPresent(eventID, forKey: .eventID)
        try c.encodeIfPresent(providedAt.map(GiriDates.timestamp), forKey: .providedAt)
        try c.encodeIfPresent(textSnapshot, forKey: .textSnapshot)
        try c.encode(adoption, forKey: .adoption)
        try c.encode(usage, forKey: .usage)
        try c.encodeIfPresent(usedAt.map(GiriDates.timestamp), forKey: .usedAt)
        if !usedContext.isEmpty { try c.encode(usedContext, forKey: .usedContext) }
        if !feedback.isEmpty { try c.encode(feedback, forKey: .feedback) }
        if !url.isEmpty { try c.encode(url, forKey: .url) }
        if !memo.isEmpty { try c.encode(memo, forKey: .memo) }
        try c.encodeIfPresent(batchID, forKey: .batchID)
        try c.encode(GiriDates.timestamp(createdAt), forKey: .createdAt)
    }
}

// MARK: - お題の状態（保存しない）

extension ThoughtNote {
    /// 自分で作ったお題（お題作成モードに出すお題）。
    var isOwnPrompt: Bool { kind == .prompts }
    var promptDraftState: GiriPromptDraftState? { GiriPromptDraftState(rawValue: draftState) }
    var isShelvedPrompt: Bool { promptDraftState?.isShelved ?? false }
    var usedPromptUses: [GiriPromptUse] { uses.filter { $0.useState == .used } }
    var plannedPromptUses: [GiriPromptUse] { uses.filter { $0.useState == .planned } }
    /// 使用済み：使った記録がある、または以前の版の「使用済み」の印。
    var isPromptUsed: Bool { used || !usedPromptUses.isEmpty }
    var isPromptPlanned: Bool { !plannedPromptUses.isEmpty }
    /// 回数の分からない以前の「使用済み」の印だけがある。
    var hasLegacyUseOnly: Bool { used && usedPromptUses.isEmpty }
    var isProvidedPrompt: Bool { !provisions.isEmpty }

    /// 使用状態の短い表示（使用済み 2回・使用予定・未使用）。
    var promptUsageText: String {
        let usedCount = usedPromptUses.count
        var parts: [String] = []
        if usedCount > 0 { parts.append("使用済み \(usedCount)回") } else if used { parts.append("使用済み") }
        if isPromptPlanned { parts.append("使用予定") }
        return parts.isEmpty ? "未使用" : parts.joined(separator: "・")
    }

    /// 提供状態の短い表示（空は提供していない）。採用・不採用・未確認の数を出す。
    var promptProvisionText: String {
        guard !provisions.isEmpty else { return "" }
        let adopted = provisions.filter { $0.adoptionState == .adopted }.count
        let rejected = provisions.filter { $0.adoptionState == .rejected }.count
        let unknown = provisions.count - adopted - rejected
        var parts = ["提供 \(provisions.count)回"]
        if adopted > 0 { parts.append("採用\(adopted)") }
        if rejected > 0 { parts.append("不採用\(rejected)") }
        if unknown > 0 { parts.append("未確認\(unknown)") }
        return parts.joined(separator: "・")
    }

    /// まだ使ったことも提供先で使われたこともない自分のお題（共有する時に確かめる）。
    var isUnpublishedOwnPrompt: Bool {
        isOwnPrompt && !isPromptUsed && !provisions.contains { $0.usageState == .used }
    }
}

/// 使用の日付：使用に入れた日付、なければ会の日付（会がなければ nil）。
func giriPromptUseDate(_ use: GiriPromptUse, events: [GiriEvent]) -> Date? {
    if let date = use.date { return date }
    guard let id = use.eventID, let event = events.first(where: { $0.id == id }) else { return nil }
    return giriAnalyticsDate(event)
}

/// 使用の場所の表示（会の名前・登録していない会の名前・段階や組）。
func giriPromptUsePlace(_ use: GiriPromptUse, events: [GiriEvent]) -> String {
    let event = use.eventID.flatMap { id in events.first { $0.id == id } }
    var parts: [String] = []
    if let event { parts.append(event.title) } else if !use.eventName.isEmpty { parts.append(use.eventName) } else if use.eventID != nil { parts.append("削除された会") }
    if let event {
        let place = giriPromptAssignment(use, event: event)
        if !place.isEmpty { parts.append(place) }
    } else {
        let block = use.useState == .used && !use.block.isEmpty ? use.block : use.intendedBlock
        if !block.isEmpty { parts.append(block) }
    }
    return parts.isEmpty ? "会を決めていない" : parts.joined(separator: "・")
}

func giriPromptAssignment(_ use: GiriPromptUse, event: GiriEvent) -> String {
    var parts: [String] = []
    if let id = use.roundID, let round = event.effectiveRounds.first(where: { $0.id == id }) {
        parts.append(round.name)
    } else if let id = use.stageID, let stage = (event.tournamentResult?.stages ?? []).first(where: { $0.id == id || $0.stageId == id }) {
        parts.append(stage.name)
    }
    if use.useState == .used {
        if !use.block.isEmpty { parts.append(use.block) }
    } else if !use.intendedBlock.isEmpty { parts.append(use.intendedBlock) }
    return parts.filter { !$0.isEmpty }.joined(separator: "・")
}

func giriPromptLastUsedDate(_ note: ThoughtNote, events: [GiriEvent]) -> Date? {
    note.usedPromptUses.compactMap { giriPromptUseDate($0, events: events) }.max()
}

/// 次の使用予定の日（予定の日付の早い方）。
func giriPromptNextPlannedDate(_ note: ThoughtNote, events: [GiriEvent]) -> Date? {
    note.plannedPromptUses.compactMap { giriPromptUseDate($0, events: events) }.min()
}

// MARK: - お題作成モードの絞り込み・並び替え

/// よく使う切り替え（お題作成モードの上の分段）。
enum GiriPromptQuickFilter: String, CaseIterable, Identifiable {
    case all, starred, unused, planned, provided
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "すべて"
        case .starred: return "優先"
        case .unused: return "未使用"
        case .planned: return "予定"
        case .provided: return "提供"
        }
    }
}

/// 詳しい絞り込み。同じ分類の中は「または」、分類どうしは「かつ」。空の分類は絞らない。
struct GiriPromptFilter: Codable, Equatable {
    /// お題の種類（GiriPromptStyle の値）。
    var styles: [String] = []
    /// 完成状態（GiriPromptDraftState の値、空文字は未設定）。
    var draftStates: [String] = []
    /// 使用状態（unused・planned・used）。
    var usage: [String] = []
    /// 提供状態（none・provided・adopted・rejected・unknown）。
    var provision: [String] = []
    var tags: [String] = []
    /// 画像の有無・メモの有無（nil は絞らない）。
    var hasImage: Bool? = nil
    var hasMemo: Bool? = nil
    /// 作題者（共同作題者を含む。部分一致）。
    var author: String = ""
    /// 作成した期間。
    var createdFrom: Date? = nil
    var createdTo: Date? = nil
    /// 保留・没のお題も出す（完成状態で保留・没を選んだ時も出す）。
    var includesShelved: Bool = false

    var conditionTexts: [String] {
        var values = styles.compactMap { GiriPromptStyle(rawValue: $0)?.title }
        values += draftStates.map { GiriPromptDraftState(rawValue: $0)?.title ?? "未設定" }
        let usageNames = ["unused": "未使用", "planned": "使用予定", "used": "使用済み"]
        let provisionNames = ["none": "未提供", "provided": "提供済み", "adopted": "採用", "rejected": "不採用", "unknown": "採用未確認"]
        values += usage.compactMap { usageNames[$0] }
        values += provision.compactMap { provisionNames[$0] }
        values += tags.map { "#" + $0 }
        if let hasImage { values.append(hasImage ? "画像あり" : "画像なし") }
        if let hasMemo { values.append(hasMemo ? "メモあり" : "メモなし") }
        if !author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { values.append("作題者：" + author) }
        if let createdFrom { values.append(GiriDateText.day(createdFrom, compact: true) + "から") }
        if let createdTo { values.append(GiriDateText.day(createdTo, compact: true) + "まで") }
        if includesShelved { values.append("保留・没を含む") }
        return values
    }

    /// 条件の数（見出しに出す）。
    var activeCount: Int {
        [!styles.isEmpty, !draftStates.isEmpty, !usage.isEmpty, !provision.isEmpty, !tags.isEmpty, hasImage != nil, hasMemo != nil,
         !author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, createdFrom != nil || createdTo != nil, includesShelved].filter { $0 }.count
    }
}

/// 並び替え。
enum GiriPromptSort: String, CaseIterable, Identifiable {
    case created, updated, starred, nextPlanned, lastUsed, useCount, provisionCount
    var id: String { rawValue }
    var title: String {
        switch self {
        case .created: return "作った日が新しい順"
        case .updated: return "直した日が新しい順"
        case .starred: return "優先を上に"
        case .nextPlanned: return "使用予定の日が近い順"
        case .lastUsed: return "最後に使った日が新しい順"
        case .useCount: return "使った回数が多い順"
        case .provisionCount: return "提供した回数が多い順"
        }
    }
}

/// お題の使用状態の分類（絞り込みの値）。
func giriPromptUsageKeys(_ note: ThoughtNote) -> Set<String> {
    var keys = Set<String>()
    if note.isPromptUsed { keys.insert("used") }
    if note.isPromptPlanned { keys.insert("planned") }
    if !note.isPromptUsed && !note.isPromptPlanned { keys.insert("unused") }
    return keys
}

/// お題の提供状態の分類（絞り込みの値）。
func giriPromptProvisionKeys(_ note: ThoughtNote) -> Set<String> {
    guard !note.provisions.isEmpty else { return ["none"] }
    var keys: Set<String> = ["provided"]
    for provision in note.provisions {
        switch provision.adoptionState {
        case .adopted: keys.insert("adopted")
        case .rejected: keys.insert("rejected")
        case .unknown: keys.insert("unknown")
        }
    }
    return keys
}

/// よく使う切り替えに当てはまるか。
func giriPromptMatches(_ note: ThoughtNote, quick: GiriPromptQuickFilter) -> Bool {
    switch quick {
    case .all: return true
    case .starred: return note.isStarred
    case .unused: return giriPromptUsageKeys(note).contains("unused")
    case .planned: return note.isPromptPlanned
    case .provided: return note.isProvidedPrompt
    }
}

/// 詳しい絞り込みに当てはまるか。保留・没は、出す設定にした時か、完成状態で選んだ時だけ出す。
func giriPromptMatches(_ note: ThoughtNote, filter: GiriPromptFilter) -> Bool {
    let state = note.promptDraftState?.rawValue ?? ""
    if note.isShelvedPrompt && !filter.includesShelved && !filter.draftStates.contains(state) { return false }
    if !filter.styles.isEmpty && !filter.styles.contains(note.effectivePromptStyle.rawValue) { return false }
    if !filter.draftStates.isEmpty && !filter.draftStates.contains(state) { return false }
    if !filter.usage.isEmpty && giriPromptUsageKeys(note).isDisjoint(with: filter.usage) { return false }
    if !filter.provision.isEmpty && giriPromptProvisionKeys(note).isDisjoint(with: filter.provision) { return false }
    if !filter.tags.isEmpty && Set(note.promptTags).isDisjoint(with: filter.tags) { return false }
    if let hasImage = filter.hasImage, hasImage == note.imageDataBase64.isEmpty { return false }
    if let hasMemo = filter.hasMemo {
        let memo = !(note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && note.intent.isEmpty && note.answerDirection.isEmpty)
        if hasMemo != memo { return false }
    }
    let author = filter.author.trimmingCharacters(in: .whitespacesAndNewlines)
    if !author.isEmpty {
        let key = playerSearchKey(author)
        let names = [note.promptAuthor] + note.coAuthors
        if !names.contains(where: { playerSearchKey($0).contains(key) }) { return false }
    }
    let calendar = Calendar.current
    if let from = filter.createdFrom, note.createdAt < calendar.startOfDay(for: from) { return false }
    if let to = filter.createdTo, let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: to)), note.createdAt >= end { return false }
    return true
}

/// 自由検索（お題・メモ・意図・タグ・作題者・使った会・提供先）。
func giriPromptSearchMatches(_ note: ThoughtNote, query: String, events: [GiriEvent]) -> Bool {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return true }
    var texts = [note.prompt, note.title, note.body, note.intent, note.answerDirection, note.sourceNote, note.promptAuthor, note.memo]
    texts += note.promptTags + note.coAuthors
    texts += note.uses.map { giriPromptUsePlace($0, events: events) }
    for use in note.uses {
        texts += use.intendedPlayers + use.actualPlayers + [use.block, use.intendedBlock, use.intentNote, use.review?.memo ?? ""]
    }
    texts += note.provisions.flatMap { [$0.recipientName, $0.organizer, $0.memo, $0.feedback] }
    texts += note.answerRecords.flatMap { [$0.text, $0.answerer] }
    return texts.contains { $0.localizedCaseInsensitiveContains(trimmed) }
}

/// 並び替え（同じ時は作った日が新しい順）。
func giriSortedPrompts(_ notes: [ThoughtNote], sort: GiriPromptSort, events: [GiriEvent]) -> [ThoughtNote] {
    func newer(_ first: ThoughtNote, _ second: ThoughtNote) -> Bool { first.createdAt == second.createdAt ? first.id < second.id : first.createdAt > second.createdAt }
    switch sort {
    case .created:
        return notes.sorted(by: newer)
    case .updated:
        return notes.sorted { $0.updatedAt == $1.updatedAt ? newer($0, $1) : $0.updatedAt > $1.updatedAt }
    case .starred:
        return notes.sorted { $0.isStarred == $1.isStarred ? newer($0, $1) : $0.isStarred }
    case .nextPlanned:
        let dates = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, giriPromptNextPlannedDate($0, events: events)) })
        return notes.sorted { first, second in
            switch (dates[first.id] ?? nil, dates[second.id] ?? nil) {
            case let (a?, b?): return a == b ? newer(first, second) : a < b
            case (.some, .none): return true
            case (.none, .some): return false
            case (.none, .none): return newer(first, second)
            }
        }
    case .lastUsed:
        let dates = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, giriPromptLastUsedDate($0, events: events)) })
        return notes.sorted { first, second in
            switch (dates[first.id] ?? nil, dates[second.id] ?? nil) {
            case let (a?, b?): return a == b ? newer(first, second) : a > b
            case (.some, .none): return true
            case (.none, .some): return false
            case (.none, .none): return newer(first, second)
            }
        }
    case .useCount:
        return notes.sorted { $0.usedPromptUses.count == $1.usedPromptUses.count ? newer($0, $1) : $0.usedPromptUses.count > $1.usedPromptUses.count }
    case .provisionCount:
        return notes.sorted { $0.provisions.count == $1.provisions.count ? newer($0, $1) : $0.provisions.count > $1.provisions.count }
    }
}

/// 自分のお題に使っているタグ（多い順）。
func giriPromptTags(_ notes: [ThoughtNote]) -> [String] {
    var counts: [String: Int] = [:]
    for note in notes where note.isOwnPrompt {
        for tag in Set(note.promptTags) where !tag.isEmpty { counts[tag, default: 0] += 1 }
    }
    return counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map(\.key)
}

/// タグの入力を整える（「#」と前後の空白を外し、空と重複を除く）。
func giriNormalizedPromptTags(_ tags: [String]) -> [String] {
    var seen = Set<String>()
    return tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#＃")).trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty && seen.insert($0).inserted }
}

// MARK: - 出題リスト（会ごとの使用予定・使用履歴）

/// 会の出題リストの1行（お題と、そのお題のその会での使用）。
struct GiriPromptSetEntry: Identifiable, Equatable {
    let noteID: String
    let use: GiriPromptUse
    var id: String { noteID + ":" + use.id }
}

/// 会の出題リスト：その会を使用先に持つお題の使用を、順番（なければ作った順）に並べる。予備は後ろ。
func giriPromptSet(eventID: String, notes: [ThoughtNote]) -> [GiriPromptSetEntry] {
    let entries = notes.flatMap { note in
        note.uses.filter { $0.eventID == eventID }.map { GiriPromptSetEntry(noteID: note.id, use: $0) }
    }
    return entries.sorted { first, second in
        if first.use.isSpare != second.use.isSpare { return !first.use.isSpare }
        switch (first.use.order, second.use.order) {
        case let (a?, b?) where a != b: return a < b
        case (.some, .none): return true
        case (.none, .some): return false
        default: return first.use.createdAt == second.use.createdAt ? first.id < second.id : first.use.createdAt < second.use.createdAt
        }
    }
}

/// 削除で欠番があっても、次のお題は末尾に追加する。
func giriNextPromptOrder(eventID: String, notes: [ThoughtNote]) -> Int {
    let highest = giriPromptSet(eventID: eventID, notes: notes).compactMap(\.use.order).max() ?? -1
    return highest == Int.max ? Int.max : highest + 1
}

/// 並べ替え時は最新の本文・相手・履歴を維持する。同じお題を複数回使う場合も使用IDで区別する。
func giriReorderedPrompts(_ entries: [GiriPromptSetEntry], eventID: String, notes: [ThoughtNote]) throws -> [ThoughtNote] {
    let current = giriPromptSet(eventID: eventID, notes: notes)
    guard current.count == entries.count, Set(entries.map(\.id)).count == entries.count,
          Set(current.map(\.id)) == Set(entries.map(\.id)) else {
        throw GiriDataError.invalid("出題リストが変わりました。もう一度開いてください。")
    }
    let positions = Dictionary(uniqueKeysWithValues: entries.enumerated().map { ($1.id, $0) })
    return notes.compactMap { note in
        var updated = note
        for index in note.uses.indices where note.uses[index].eventID == eventID {
            let key = GiriPromptSetEntry(noteID: note.id, use: note.uses[index]).id
            updated.uses[index].order = positions[key]
        }
        return note.uses == updated.uses ? nil : updated
    }
}

/// お題に使用を足す（同じ会の使用予定がもうある時は足さない）。order は出題リストの最後。
func giriNoteAddingUse(_ note: ThoughtNote, eventID: String?, eventName: String = "", state: GiriPromptUseState = .planned,
                       order: Int? = nil, now: Date = Date()) -> ThoughtNote {
    var updated = note
    if let eventID, updated.uses.contains(where: { $0.eventID == eventID && $0.useState == state }) { return updated }
    var use = GiriPromptUse()
    use.state = state.rawValue
    use.eventID = eventID
    use.eventName = eventName
    use.order = order
    use.createdAt = now
    use.updatedAt = now
    updated.uses.append(use)
    updated.updatedAt = now
    return updated
}

// MARK: - 作題・提供の集計（docs/architecture/06_analytics.md §5-5）

struct GiriPromptStatistics: Equatable {
    /// 作ったお題の数（何度使っても1）。
    var created = 0
    var completed = 0
    var starred = 0
    var unused = 0
    var planned = 0
    /// 使われたお題の数（以前の「使用済み」の印を含む）。
    var usedPrompts = 0
    /// 延べ使用回数（使った記録の数。回数の分からない以前の印は含めない）。
    var useCount = 0
    /// 回数の分からない以前の「使用済み」の印だけのお題。
    var legacyUsedOnly = 0
    var providedPrompts = 0
    var provisionCount = 0
    var adopted = 0
    /// 採用か不採用が分かっている提供（採用率の分母。未確認は入れない）。
    var adoptionKnown = 0
}

func giriPromptStatistics(_ notes: [ThoughtNote]) -> GiriPromptStatistics {
    var value = GiriPromptStatistics()
    for note in notes where note.isOwnPrompt {
        value.created += 1
        if note.promptDraftState == .complete { value.completed += 1 }
        if note.isStarred { value.starred += 1 }
        if !note.isPromptUsed { value.unused += 1 }
        if note.isPromptPlanned { value.planned += 1 }
        if note.isPromptUsed { value.usedPrompts += 1 }
        value.useCount += note.usedPromptUses.count
        if note.hasLegacyUseOnly { value.legacyUsedOnly += 1 }
        if !note.provisions.isEmpty { value.providedPrompts += 1 }
        value.provisionCount += note.provisions.count
        value.adopted += note.provisions.filter { $0.adoptionState == .adopted }.count
        value.adoptionKnown += note.provisions.filter { $0.adoptionState != .unknown }.count
    }
    return value
}

/// 削除の確認に足す一文（使用・提供の記録も消える時）。
func giriPromptRecordsDeleteNote(_ note: ThoughtNote) -> String {
    let count = note.uses.count + note.provisions.count
    return count == 0 ? "" : "使用・提供の記録（\(count)件）も消えます。"
}

// MARK: - 0.40 保存した絞り込みの条件

/// 保存した絞り込みの条件。お題/回答の保存データには入れず、端末の設定（@AppStorage）に JSON で持つ。
struct GiriSavedPromptFilter: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var name: String
    var filter: GiriPromptFilter
}

/// 保存した条件を読む（読めない時は空。端末の設定なので、読めなくてもお題のデータには関係しない）。
func giriSavedPromptFilters(_ text: String) -> [GiriSavedPromptFilter] {
    guard !text.isEmpty, let data = text.data(using: .utf8) else { return [] }
    return (try? JSONDecoder().decode([GiriSavedPromptFilter].self, from: data)) ?? []
}

func giriSavedPromptFiltersText(_ items: [GiriSavedPromptFilter]) -> String {
    guard !items.isEmpty, let data = try? JSONEncoder().encode(items) else { return "" }
    return String(decoding: data, as: UTF8.self)
}

/// 条件を名前を付けて保存する（同じ名前は置き換える。空の名前は「条件」＋番号）。
func giriSavingPromptFilter(_ filter: GiriPromptFilter, name: String, into items: [GiriSavedPromptFilter]) -> [GiriSavedPromptFilter] {
    var value = items
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let title = trimmed.isEmpty ? "条件\(items.count + 1)" : trimmed
    if let index = value.firstIndex(where: { $0.name == title }) { value[index].filter = filter }
    else { value.append(GiriSavedPromptFilter(name: title, filter: filter)) }
    return value
}
