import SwiftUI

// MARK: - 0.37 お題の管理の画面（docs/architecture/05_prompts_answers.md）

/// 会を選ぶ候補（通常サイトの回は出さない）。新しい会を上に。
@MainActor
func giriPromptEventChoices(_ store: GiriStore) -> [GiriEvent] {
    store.events.filter { $0.cycleKey == nil }
        .sorted { (GiriEventPresentation.date($0) ?? $0.createdAt) > (GiriEventPresentation.date($1) ?? $1.createdAt) }
}

/// 会の候補の表示（日付と名前）。
func giriPromptEventTitle(_ event: GiriEvent) -> String {
    if let date = GiriEventPresentation.date(event) { return GiriDateText.day(date, compact: true) + " " + event.title }
    return event.title
}

/// 一覧のカードに出す、自分のお題の状態（優先・完成状態・使用・提供・タグ）。
struct GiriPromptStatusLine: View {
    let note: ThoughtNote
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if note.isStarred {
                    Image(systemName: "star.fill").font(.caption).foregroundStyle(AppSectionAccent.ticket).accessibilityLabel("優先")
                }
                if let state = note.promptDraftState {
                    GiriListBadge(text: state.title, color: state.isShelved ? Color.secondary : AppSectionAccent.memo)
                }
                GiriListBadge(text: note.promptUsageText, color: note.isPromptUsed ? AppSectionAccent.artist : note.isPromptPlanned ? AppSectionAccent.live : Color.secondary)
                if note.effectivePromptStyle != .plain && note.effectivePromptStyle != .image {
                    GiriListBadge(text: note.effectivePromptStyle.title, color: AppSectionAccent.song)
                }
            }
            let provision = note.promptProvisionText
            if !provision.isEmpty { Text(provision).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            if !note.promptTags.isEmpty {
                Text(note.promptTags.map { "#" + $0 }.joined(separator: " ")).font(.caption).foregroundStyle(AppSectionAccent.memo).lineLimit(1)
            }
        }
    }
}

// MARK: - 自分のお題の画面の欄

/// 自分のお題の画面：状態・意図・使用予定と使用履歴・提供・改題。
@MainActor
struct GiriPromptManagementSections: View {
    @EnvironmentObject private var store: GiriStore
    @EnvironmentObject private var navigation: GiriNavigation
    let noteID: String
    @State private var editingUse: GiriPromptUseDraft?
    @State private var editingProvision: GiriPromptProvisionDraft?
    @State private var editingDetails = false
    private var note: ThoughtNote? { store.notes.first { $0.id == noteID } }

    var body: some View {
        if let note {
            statusSection(note)
            usesSection(note)
            provisionsSection(note)
                .sheet(item: $editingUse) { draft in
                    NavigationStack { GiriPromptUseEditor(noteID: noteID, use: draft.use, isNew: draft.isNew) }
                }
                .sheet(item: $editingProvision) { draft in
                    NavigationStack { GiriPromptProvisionEditor(noteIDs: [noteID], provision: draft.provision, isNew: draft.isNew) }
                }
                .sheet(isPresented: $editingDetails) {
                    NavigationStack { GiriPromptDetailsEditor(noteID: noteID) }
                }
        }
    }

    private func save(_ change: (inout ThoughtNote) -> Void) {
        guard var value = note else { return }
        change(&value)
        value.updatedAt = Date()
        store.run { try store.saveNote(value) }
    }

    // 状態・意図

    private func statusSection(_ note: ThoughtNote) -> some View {
        Section {
            HStack {
                AppCardSectionTitle(title: "お題の状態", systemImage: "slider.horizontal.3", accentColor: AppSectionAccent.memo,
                                    infoTitle: "お題の状態について",
                                    infoMessage: "完成状態・優先・使用・提供はそれぞれ別に持ちます。保留・没のお題は、お題作成の一覧では絞り込みで出します。")
                Spacer(minLength: 8)
                Button("編集") { editingDetails = true }.buttonStyle(.borderless).font(.subheadline).tint(accentActionColor)
            }
            .listRowSeparator(.hidden)
            Picker(selection: Binding(get: { note.draftState }, set: { value in save { $0.draftState = value } })) {
                Text("未設定").tag("")
                ForEach(GiriPromptDraftState.allCases) { Text($0.title).tag($0.rawValue) }
            } label: { GiriEditorLabel("完成状態") }
            .pickerStyle(.menu).tint(.primary)
            Toggle(isOn: Binding(get: { note.isStarred }, set: { value in save { $0.isStarred = value } })) {
                GiriEditorLabel("優先（使いたいお題）")
            }.tint(AppSectionAccent.ticket)
            if !note.promptTags.isEmpty { valueRow("タグ", note.promptTags.map { "#" + $0 }.joined(separator: " ")) }
            if !note.coAuthors.isEmpty { valueRow("共同作題者", note.coAuthors.joined(separator: "・")) }
            if !note.intent.isEmpty { textBlock("出題の意図", note.intent) }
            if !note.answerDirection.isEmpty { textBlock("想定している回答の方向", note.answerDirection) }
            if !note.sourceNote.isEmpty { textBlock("出典・元のお題", note.sourceNote) }
            if let sourceID = note.derivedFromID {
                Button { navigation.openThought(noteID: sourceID) } label: {
                    Label(store.notes.contains { $0.id == sourceID } ? "改題の元のお題を開く" : "改題の元のお題（削除済み）", systemImage: "arrow.uturn.left")
                }
                .disabled(!store.notes.contains { $0.id == sourceID })
                .tint(accentActionColor)
            }
            Button("このお題を改題する", systemImage: "square.on.square") { revise(note) }.tint(accentActionColor)
        }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
    }

    /// 改題：本文・画像・種類を引き継いだ新しいお題を作り、元のお題と使用履歴はそのまま残す。
    private func revise(_ note: ThoughtNote) {
        var copy = ThoughtNote(title: note.title, kind: .prompts)
        copy.prompt = note.prompt
        copy.imageDataBase64 = note.imageDataBase64
        copy.promptStyle = note.promptStyle
        copy.promptAuthor = note.promptAuthor
        copy.coAuthors = note.coAuthors
        copy.promptTags = note.promptTags
        copy.intent = note.intent
        copy.answerDirection = note.answerDirection
        copy.format = note.format
        copy.derivedFromID = note.id
        copy.draftState = GiriPromptDraftState.draft.rawValue
        store.run {
            try store.saveNote(copy)
            playLiveStairSaveFeedback()
            navigation.openThought(noteID: copy.id)
        }
    }

    // 使用予定・使用履歴

    private func usesSection(_ note: ThoughtNote) -> some View {
        Section {
            AppCardSectionTitle(title: "使用予定・使用履歴", systemImage: "calendar.badge.clock", accentColor: AppSectionAccent.live,
                                infoTitle: "使用について",
                                infoMessage: "同じお題を何度でも使えます。使うたびに1件ずつ残します。出題したい相手は、実際に出題した相手とは別に残します。")
                .listRowSeparator(.hidden)
            valueRow("使用状況", note.promptUsageText)
            if note.hasLegacyUseOnly {
                HStack(spacing: 4) {
                    Text("以前の使用済みの印").font(.subheadline).foregroundStyle(.secondary)
                    AppInfoButton(title: "以前の使用済みの印", message: "場所・日付の分からない使用済みの記録です。使った回数には入りません。", tintColor: AppSectionAccent.live)
                    Spacer(minLength: 8)
                    Button("外す") { save { $0.used = false } }.buttonStyle(.borderless).font(.subheadline).tint(accentActionColor)
                }
            }
            let ordered = note.uses.sorted { first, second in
                let a = giriPromptUseDate(first, events: store.events) ?? first.createdAt
                let b = giriPromptUseDate(second, events: store.events) ?? second.createdAt
                return a > b
            }
            ForEach(ordered) { use in
                Button { editingUse = GiriPromptUseDraft(use: use, isNew: false) } label: { useRow(use) }
                    .buttonStyle(.plain)
            }
            HStack(spacing: 16) {
                Button("使用予定を追加", systemImage: "plus.circle") { editingUse = GiriPromptUseDraft(use: GiriPromptUse(), isNew: true) }
                Button("使った記録を追加", systemImage: "checkmark.circle") {
                    var use = GiriPromptUse(); use.state = GiriPromptUseState.used.rawValue
                    editingUse = GiriPromptUseDraft(use: use, isNew: true)
                }
            }
            .buttonStyle(.borderless).font(.subheadline).tint(accentActionColor)
        }.appSectionCardStyle(accentColor: AppSectionAccent.live)
    }

    private func useRow(_ use: GiriPromptUse) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                GiriListBadge(text: use.useState.title, color: use.useState == .used ? AppSectionAccent.artist : use.useState == .planned ? AppSectionAccent.live : Color.secondary)
                if use.isSpare { GiriListBadge(text: "予備", color: Color.secondary) }
                Text(GiriDateText.day(giriPromptUseDate(use, events: store.events))).font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if let rating = use.review?.rating { Text(String(repeating: "★", count: rating)).font(.caption).foregroundStyle(AppSectionAccent.ticket) }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            Text(giriPromptUsePlace(use, events: store.events)).font(.subheadline).foregroundStyle(.primary).lineLimit(2)
            if !use.intendedPlayers.isEmpty {
                Text("出題したい相手：" + use.intendedPlayers.joined(separator: "・")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if !use.actualPlayers.isEmpty {
                Text("出題した相手：" + use.actualPlayers.joined(separator: "・")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    // 提供

    private func provisionsSection(_ note: ThoughtNote) -> some View {
        Section {
            AppCardSectionTitle(title: "提供", systemImage: "paperplane", accentColor: AppSectionAccent.artist,
                                infoTitle: "提供について",
                                infoMessage: "他の人の会・大会にお題を提供した記録です。提供した・採用された・実際に使われた、を分けて残します。提供先の会は参加回数に入りません。")
                .listRowSeparator(.hidden)
            if note.provisions.isEmpty {
                valueRow("提供", "なし")
            }
            ForEach(note.provisions.sorted { ($0.providedAt ?? $0.createdAt) > ($1.providedAt ?? $1.createdAt) }) { provision in
                Button { editingProvision = GiriPromptProvisionDraft(provision: provision, isNew: false) } label: { provisionRow(provision, note: note) }
                    .buttonStyle(.plain)
            }
            Button("提供を記録", systemImage: "plus.circle") {
                var provision = GiriPromptProvision(); provision.providedAt = Date()
                editingProvision = GiriPromptProvisionDraft(provision: provision, isNew: true)
            }
            .buttonStyle(.borderless).font(.subheadline).tint(accentActionColor)
        }.appSectionCardStyle(accentColor: AppSectionAccent.artist)
    }

    private func provisionRow(_ provision: GiriPromptProvision, note: ThoughtNote) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                GiriListBadge(text: provision.adoptionState.title, color: provision.adoptionState == .adopted ? AppSectionAccent.artist : Color.secondary)
                if provision.usageState != .unknown { GiriListBadge(text: provision.usageState.title, color: AppSectionAccent.live) }
                Text(GiriDateText.day(provision.providedAt)).font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            Text(provision.recipientName.isEmpty ? "提供先を入れていません" : provision.recipientName).font(.subheadline).foregroundStyle(.primary).lineLimit(2)
            if !provision.organizer.isEmpty { Text("主催：" + provision.organizer).font(.caption).foregroundStyle(.secondary) }
            if let snapshot = provision.textSnapshot, !snapshot.isEmpty, snapshot != note.prompt {
                Text("提供した時の本文：" + snapshot).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private func valueRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).font(.subheadline.weight(.semibold)).multilineTextAlignment(.trailing)
        }
    }

    private func textBlock(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline).textSelection(.enabled)
        }
    }
}

/// 使用の編集を開くための値（新しく作るかどうかを持つ）。
struct GiriPromptUseDraft: Identifiable {
    let use: GiriPromptUse
    let isNew: Bool
    var id: String { use.id }
}

/// 提供の編集を開くための値。
struct GiriPromptProvisionDraft: Identifiable {
    let provision: GiriPromptProvision
    let isNew: Bool
    var id: String { provision.id }
}

// MARK: - お題の詳しい情報（タグ・共同作題者・意図）

@MainActor
struct GiriPromptDetailsEditor: View {
    @EnvironmentObject private var store: GiriStore
    @Environment(\.dismiss) private var dismiss
    let noteID: String
    @State private var tags: [String] = []
    @State private var newTag = ""
    @State private var coAuthors: [String] = []
    @State private var intent = ""
    @State private var answerDirection = ""
    @State private var sourceNote = ""
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                AppCardSectionTitle(title: "タグ", systemImage: "number", accentColor: AppSectionAccent.memo).listRowSeparator(.hidden)
                ForEach(tags, id: \.self) { tag in
                    HStack {
                        Text("#" + tag)
                        Spacer()
                        Button(role: .destructive) { tags.removeAll { $0 == tag } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).accessibilityLabel("タグを外す")
                    }
                }
                HStack(spacing: 8) {
                    TextField("タグを追加", text: $newTag).onSubmit(addTag)
                    Button("追加", action: addTag).buttonStyle(.borderless).tint(accentActionColor)
                        .disabled(newTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                let known = giriPromptTags(store.notes).filter { !tags.contains($0) }
                if !known.isEmpty {
                    Menu {
                        ForEach(known.prefix(30), id: \.self) { tag in Button("#" + tag) { tags = giriNormalizedPromptTags(tags + [tag]) } }
                    } label: { Label("使ったことのあるタグから選ぶ", systemImage: "tag") }
                    .tint(accentActionColor)
                }
            }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
            Section {
                AppCardSectionTitle(title: "共同作題者", systemImage: "person.2", accentColor: AppSectionAccent.artist).listRowSeparator(.hidden)
                GiriNamesField(title: "", names: $coAuthors)
            }.appSectionCardStyle(accentColor: AppSectionAccent.artist)
            Section {
                AppCardSectionTitle(title: "意図・メモ", systemImage: "text.alignleft", accentColor: AppSectionAccent.live).listRowSeparator(.hidden)
                TextField("出題の意図", text: $intent, axis: .vertical).lineLimit(1...6)
                TextField("想定している回答の方向", text: $answerDirection, axis: .vertical).lineLimit(1...6)
                TextField("出典・元のお題", text: $sourceNote, axis: .vertical).lineLimit(1...4)
            }.appSectionCardStyle(accentColor: AppSectionAccent.live)
        }
        .appEditorFormStyle()
        .giriNavigationBarStyle()
        .navigationTitle("お題の情報")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).fontWeight(.bold) }
        }
        .onAppear(perform: load)
    }

    private func load() {
        guard !loaded, let note = store.notes.first(where: { $0.id == noteID }) else { return }
        loaded = true
        tags = note.promptTags
        coAuthors = note.coAuthors
        intent = note.intent
        answerDirection = note.answerDirection
        sourceNote = note.sourceNote
    }

    private func addTag() {
        tags = giriNormalizedPromptTags(tags + [newTag])
        newTag = ""
    }

    private func save() {
        guard var note = store.notes.first(where: { $0.id == noteID }) else { dismiss(); return }
        note.promptTags = giriNormalizedPromptTags(tags + [newTag])
        note.coAuthors = coAuthors.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        note.intent = intent.trimmingCharacters(in: .whitespacesAndNewlines)
        note.answerDirection = answerDirection.trimmingCharacters(in: .whitespacesAndNewlines)
        note.sourceNote = sourceNote.trimmingCharacters(in: .whitespacesAndNewlines)
        note.updatedAt = Date()
        store.run {
            try store.saveNote(note)
            playLiveStairSaveFeedback()
            dismiss()
        }
    }
}

// MARK: - 使用予定・使用履歴の編集

@MainActor
struct GiriPromptUseEditor: View {
    @EnvironmentObject private var store: GiriStore
    @Environment(\.dismiss) private var dismiss
    let noteID: String
    let isNew: Bool
    @State private var draft: GiriPromptUse
    @State private var deleting = false

    init(noteID: String, use: GiriPromptUse, isNew: Bool) {
        self.noteID = noteID
        self.isNew = isNew
        _draft = State(initialValue: use)
    }

    private var event: GiriEvent? { draft.eventID.flatMap { id in store.events.first { $0.id == id } } }
    private var people: [String] {
        guard let event else { return [] }
        return event.participants + event.teams.flatMap(\.members)
    }

    var body: some View {
        Form {
            Section {
                AppCardSectionTitle(title: "使用", systemImage: "calendar.badge.clock", accentColor: AppSectionAccent.live).listRowSeparator(.hidden)
                Picker("状態", selection: $draft.state) {
                    ForEach(GiriPromptUseState.allCases) { Text($0.title).tag($0.rawValue) }
                }.pickerStyle(.segmented)
                Picker(selection: Binding(get: { draft.eventID ?? "" }, set: { draft.eventID = $0.isEmpty ? nil : $0; draft.stageID = nil; draft.roundID = nil })) {
                    Text("登録していない会・決めていない").tag("")
                    ForEach(giriPromptEventChoices(store)) { event in Text(giriPromptEventTitle(event)).tag(event.id) }
                } label: { GiriEditorLabel("会") }
                .pickerStyle(.menu).tint(.primary)
                if let event {
                    placePicker(event)
                } else {
                    TextField("会の名前（任意）", text: $draft.eventName)
                }
                OptionalDateRow(title: event == nil ? "日付" : "日付（会と違う時）", selection: $draft.date, components: .date)
                TextField("出題した組（任意）", text: $draft.block)
                Toggle(isOn: $draft.isSpare) { GiriEditorLabel("予備・延長戦用") }.tint(AppSectionAccent.live)
            }.appSectionCardStyle(accentColor: AppSectionAccent.live)

            Section {
                AppCardSectionTitle(title: "出題したい相手", systemImage: "person.crop.circle.badge.questionmark", accentColor: AppSectionAccent.memo,
                                    infoTitle: "出題したい相手について",
                                    infoMessage: "出題したい相手は意図のメモです。実際に出題した相手・回答した人としては数えません。")
                    .listRowSeparator(.hidden)
                GiriNamesField(title: "", names: $draft.intendedPlayers, priorityNames: people)
                TextField("出題したい組（任意）", text: $draft.intendedBlock)
                TextField("出題したい理由・意図（任意）", text: $draft.intentNote, axis: .vertical).lineLimit(1...4)
            }.appSectionCardStyle(accentColor: AppSectionAccent.memo)

            if draft.useState == .used {
                Section {
                    AppCardSectionTitle(title: "実際に出題した相手", systemImage: "person.2", accentColor: AppSectionAccent.artist).listRowSeparator(.hidden)
                    GiriNamesField(title: "", names: $draft.actualPlayers, priorityNames: people)
                }.appSectionCardStyle(accentColor: AppSectionAccent.artist)
                reviewSection
            }

            if !isNew {
                Section {
                    Button("この使用の記録を削除", role: .destructive) { deleting = true }
                }.appSectionCardStyle(accentColor: AppSectionAccent.live)
            }
        }
        .appEditorFormStyle()
        .giriNavigationBarStyle()
        .navigationTitle(isNew ? "使用を追加" : "使用を編集")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).fontWeight(.bold) }
        }
        .giriDeleteAlert("使用の記録を削除しますか？", isPresented: $deleting, message: "お題そのものは残ります。") {
            update { note in note.uses.removeAll { $0.id == draft.id } }
        }
    }

    @ViewBuilder private func placePicker(_ event: GiriEvent) -> some View {
        if event.eventFormat.hasOnlineRounds && !event.effectiveRounds.isEmpty {
            Picker(selection: Binding(get: { draft.roundID ?? "" }, set: { draft.roundID = $0.isEmpty ? nil : $0 })) {
                Text("決めていない").tag("")
                ForEach(event.effectiveRounds) { round in Text(round.name).tag(round.id) }
            } label: { GiriEditorLabel("回") }
            .pickerStyle(.menu).tint(.primary)
        } else if !(event.tournamentResult?.stages ?? []).isEmpty {
            Picker(selection: Binding(get: { draft.stageID ?? "" }, set: { draft.stageID = $0.isEmpty ? nil : $0 })) {
                Text("決めていない").tag("")
                ForEach(event.tournamentResult?.stages ?? []) { stage in Text(stage.name.isEmpty ? "段階" : stage.name).tag(stage.id) }
            } label: { GiriEditorLabel("段階") }
            .pickerStyle(.menu).tint(.primary)
        }
    }

    private var reviewSection: some View {
        Section {
            AppCardSectionTitle(title: "振り返り", systemImage: "star.bubble", accentColor: AppSectionAccent.ticket,
                                infoTitle: "振り返りについて",
                                infoMessage: "どれも任意です。評価は★1〜3で付けられます。")
                .listRowSeparator(.hidden)
            ratingPicker
            reusePicker
            TextField("想定していた方向と実際の違い", text: reviewText(\.gapNote), axis: .vertical).lineLimit(1...5)
            TextField("改題したい点", text: reviewText(\.revisionNote), axis: .vertical).lineLimit(1...5)
            GiriNamesField(title: "印象的だった回答者", names: notablePlayers, priorityNames: people)
            notableAnswerRows
            TextField("メモ", text: reviewText(\.memo), axis: .vertical).lineLimit(1...6)
        }.appSectionCardStyle(accentColor: AppSectionAccent.ticket)
    }

    // 型チェックが長くならないよう、振り返りの選択の Binding は型を書いて分ける。
    private var rating: Binding<Int> {
        Binding<Int>(get: { draft.review?.rating ?? 0 },
                     set: { (value: Int) in updateReview { (review: inout GiriPromptReview) in review.rating = value == 0 ? nil : value } })
    }

    private var reuse: Binding<Int> {
        Binding<Int>(get: {
            guard let reuse = draft.review?.reuse else { return 0 }
            return reuse ? 1 : 2
        }, set: { (value: Int) in updateReview { (review: inout GiriPromptReview) in review.reuse = value == 0 ? nil : value == 1 } })
    }

    private var notablePlayers: Binding<[String]> {
        Binding<[String]>(get: { draft.review?.notablePlayers ?? [] },
                          set: { (value: [String]) in updateReview { (review: inout GiriPromptReview) in review.notablePlayers = value } })
    }

    /// 0.40：このお題に入れた回答（想定回答・他人の回答）から、印象的だった回答を選ぶ。
    @ViewBuilder private var notableAnswerRows: some View {
        let answers = (store.notes.first { $0.id == noteID }?.effectiveAnswerRecords ?? [])
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if !answers.isEmpty {
            HStack(spacing: 6) {
                GiriEditorLabel("印象的だった回答")
                AppInfoButton(title: "印象的だった回答", message: "このお題に入れた想定回答・他人の回答から選びます。", tintColor: AppSectionAccent.ticket)
            }
            ForEach(answers) { (answer: AnswerRecord) in
                Toggle(isOn: notableAnswer(answer.id)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(answer.text).font(.subheadline).lineLimit(3)
                        if !answer.isOwn { Text(answer.answerer).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                .tint(AppSectionAccent.ticket)
            }
        }
    }

    private func notableAnswer(_ id: String) -> Binding<Bool> {
        Binding<Bool>(get: { draft.review?.notableAnswerIDs.contains(id) ?? false }, set: { (isOn: Bool) in
            updateReview { (review: inout GiriPromptReview) in
                if isOn { if !review.notableAnswerIDs.contains(id) { review.notableAnswerIDs.append(id) } }
                else { review.notableAnswerIDs.removeAll { $0 == id } }
            }
        })
    }

    private var ratingPicker: some View {
        Picker(selection: rating) {
            Text("なし").tag(0)
            ForEach(1...3, id: \.self) { (value: Int) in Text(String(repeating: "★", count: value)).tag(value) }
        } label: { GiriEditorLabel("評価") }
        .pickerStyle(.menu).tint(.primary)
    }

    private var reusePicker: some View {
        Picker(selection: reuse) {
            Text("未設定").tag(0)
            Text("また使いたい").tag(1)
            Text("使わない").tag(2)
        } label: { GiriEditorLabel("また使うか") }
        .pickerStyle(.menu).tint(.primary)
    }

    private func updateReview(_ change: (inout GiriPromptReview) -> Void) {
        var review = draft.review ?? GiriPromptReview()
        change(&review)
        draft.review = review
    }

    private func reviewText(_ keyPath: WritableKeyPath<GiriPromptReview, String>) -> Binding<String> {
        Binding(get: { draft.review?[keyPath: keyPath] ?? "" }, set: { value in updateReview { $0[keyPath: keyPath] = value } })
    }

    private func save() {
        var value = draft
        value.eventName = value.eventName.trimmingCharacters(in: .whitespacesAndNewlines)
        value.block = value.block.trimmingCharacters(in: .whitespacesAndNewlines)
        value.intendedPlayers = value.intendedPlayers.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        value.actualPlayers = value.actualPlayers.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if var review = value.review {
            review.notablePlayers = review.notablePlayers.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            value.review = review.isEmpty ? nil : review
        }
        value.updatedAt = Date()
        if isNew, let eventID = value.eventID, value.order == nil {
            value.order = giriPromptSet(eventID: eventID, notes: store.notes).count
        }
        let saved = value
        update { note in
            if let index = note.uses.firstIndex(where: { $0.id == saved.id }) { note.uses[index] = saved } else { note.uses.append(saved) }
        }
    }

    private func update(_ change: (inout ThoughtNote) -> Void) {
        guard var note = store.notes.first(where: { $0.id == noteID }) else { dismiss(); return }
        change(&note)
        note.updatedAt = Date()
        store.run {
            try store.saveNote(note)
            playLiveStairSaveFeedback()
            dismiss()
        }
    }
}

// MARK: - 提供の編集（複数のお題にまとめて記録できる）

@MainActor
struct GiriPromptProvisionEditor: View {
    @EnvironmentObject private var store: GiriStore
    @Environment(\.dismiss) private var dismiss
    let noteIDs: [String]
    let isNew: Bool
    @State private var draft: GiriPromptProvision
    @State private var deleting = false

    init(noteIDs: [String], provision: GiriPromptProvision, isNew: Bool) {
        self.noteIDs = noteIDs
        self.isNew = isNew
        _draft = State(initialValue: provision)
    }

    var body: some View {
        Form {
            Section {
                AppCardSectionTitle(title: noteIDs.count > 1 ? "\(noteIDs.count)件のお題の提供" : "提供", systemImage: "paperplane", accentColor: AppSectionAccent.artist,
                                    infoTitle: "提供について",
                                    infoMessage: "提供先の会は登録しなくても記録できます。登録した会に結んでも、その会の参加回数・戦績には入りません。")
                    .listRowSeparator(.hidden)
                TextField("提供先の会・大会・サイト", text: $draft.recipientName)
                Picker(selection: Binding(get: { draft.eventID ?? "" }, set: { value in
                    draft.eventID = value.isEmpty ? nil : value
                    if let event = store.events.first(where: { $0.id == value }), draft.recipientName.isEmpty { draft.recipientName = event.title }
                })) {
                    Text("結ばない").tag("")
                    ForEach(giriPromptEventChoices(store)) { event in Text(giriPromptEventTitle(event)).tag(event.id) }
                } label: { GiriEditorLabel("登録した会") }
                .pickerStyle(.menu).tint(.primary)
                GiriPlayerSuggestionField(title: "主催者・団体", text: $draft.organizer, organizer: true, showsLabel: true, textAlignment: .trailing)
                OptionalDateRow(title: "提供した日", selection: $draft.providedAt, components: .date)
            }.appSectionCardStyle(accentColor: AppSectionAccent.artist)

            Section {
                AppCardSectionTitle(title: "採用・使用", systemImage: "checkmark.seal", accentColor: AppSectionAccent.live,
                                    infoTitle: "採用・使用について",
                                    infoMessage: "提供したが使われたか分からない時は「不明」のままにします。不採用とは別に数えます。")
                    .listRowSeparator(.hidden)
                Picker("採用", selection: $draft.adoption) {
                    ForEach(GiriPromptAdoption.allCases) { Text($0.title).tag($0.rawValue) }
                }.pickerStyle(.segmented)
                Picker(selection: $draft.usage) {
                    ForEach(GiriPromptProvisionUsage.allCases) { Text($0.title).tag($0.rawValue) }
                } label: { GiriEditorLabel("使われたか") }
                .pickerStyle(.menu).tint(.primary)
                if draft.usageState == .used {
                    OptionalDateRow(title: "使われた日", selection: $draft.usedAt, components: .date)
                    TextField("使われた段階・対戦など（任意）", text: $draft.usedContext)
                }
            }.appSectionCardStyle(accentColor: AppSectionAccent.live)

            Section {
                AppCardSectionTitle(title: "メモ", systemImage: "text.alignleft", accentColor: AppSectionAccent.memo).listRowSeparator(.hidden)
                TextField("感想・フィードバック", text: $draft.feedback, axis: .vertical).lineLimit(1...5)
                TextField("関連するURL", text: $draft.url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("メモ", text: $draft.memo, axis: .vertical).lineLimit(1...5)
            }.appSectionCardStyle(accentColor: AppSectionAccent.memo)

            if !isNew {
                Section {
                    Button("この提供の記録を削除", role: .destructive) { deleting = true }
                }.appSectionCardStyle(accentColor: AppSectionAccent.artist)
            }
        }
        .appEditorFormStyle()
        .giriNavigationBarStyle()
        .navigationTitle(isNew ? "提供を記録" : "提供を編集")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).fontWeight(.bold) }
        }
        .giriDeleteAlert("提供の記録を削除しますか？", isPresented: $deleting, message: "お題そのものは残ります。") {
            let id = draft.id
            apply { note in note.provisions.removeAll { $0.id == id } }
        }
    }

    private func save() {
        var value = draft
        value.recipientName = value.recipientName.trimmingCharacters(in: .whitespacesAndNewlines)
        value.organizer = value.organizer.trimmingCharacters(in: .whitespacesAndNewlines)
        value.usedContext = value.usedContext.trimmingCharacters(in: .whitespacesAndNewlines)
        value.url = value.url.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.usageState != .used { value.usedAt = nil; value.usedContext = "" }
        // まとめて記録する時は、同じ提供の単位にする（お題ごとに別の記録）。
        let batch = isNew && noteIDs.count > 1 ? UUID().uuidString : value.batchID
        apply { note in
            if isNew {
                var copy = value
                copy.id = UUID().uuidString
                copy.batchID = batch
                copy.createdAt = Date()
                copy.textSnapshot = note.prompt.isEmpty ? nil : note.prompt
                note.provisions.append(copy)
            } else if let index = note.provisions.firstIndex(where: { $0.id == value.id }) {
                var updated = value
                updated.textSnapshot = note.provisions[index].textSnapshot
                note.provisions[index] = updated
            }
        }
    }

    private func apply(_ change: (inout ThoughtNote) -> Void) {
        let now = Date()
        var changed: [ThoughtNote] = []
        for id in noteIDs {
            guard var note = store.notes.first(where: { $0.id == id }) else { continue }
            change(&note)
            note.updatedAt = now
            changed.append(note)
        }
        store.run {
            try store.saveNotes(changed)
            playLiveStairSaveFeedback()
            dismiss()
        }
    }
}

// MARK: - 絞り込み

/// お題作成モードの詳しい絞り込み。同じ分類の中は「または」、分類どうしは「かつ」。
@MainActor
struct GiriPromptFilterSheet: View {
    @EnvironmentObject private var store: GiriStore
    @Environment(\.dismiss) private var dismiss
    @Binding var filter: GiriPromptFilter
    let count: (GiriPromptFilter) -> Int
    /// 0.40：保存した条件（端末の設定）。
    @AppStorage("giriSavedPromptFilters") private var savedFiltersText = ""
    @State private var savingName = ""
    @State private var naming = false

    private var savedFilters: [GiriSavedPromptFilter] { giriSavedPromptFilters(savedFiltersText) }

    var body: some View {
        Form {
            savedSection
            Section {
                AppCardSectionTitle(title: "お題", systemImage: "lightbulb", accentColor: AppSectionAccent.memo,
                                    infoTitle: "絞り込みについて",
                                    infoMessage: "同じ分類の中はどれかに当てはまるお題、分類どうしはすべてに当てはまるお題を出します。")
                    .listRowSeparator(.hidden)
                optionGroup("種類", values: GiriPromptStyle.allCases.map { ($0.rawValue, $0.title) }, selection: $filter.styles)
                optionGroup("完成状態", values: [("", "未設定")] + GiriPromptDraftState.allCases.map { ($0.rawValue, $0.title) }, selection: $filter.draftStates)
                Toggle(isOn: $filter.includesShelved) { GiriEditorLabel("保留・没のお題も出す") }.tint(AppSectionAccent.memo)
            }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
            Section {
                AppCardSectionTitle(title: "使用・提供", systemImage: "calendar.badge.clock", accentColor: AppSectionAccent.live).listRowSeparator(.hidden)
                optionGroup("使用", values: [("unused", "未使用"), ("planned", "使用予定"), ("used", "使用済み")], selection: $filter.usage)
                optionGroup("提供", values: [("none", "提供していない"), ("provided", "提供した"), ("adopted", "採用"), ("rejected", "不採用"), ("unknown", "未確認")], selection: $filter.provision)
            }.appSectionCardStyle(accentColor: AppSectionAccent.live)
            let tags = giriPromptTags(store.notes)
            if !tags.isEmpty {
                Section {
                    AppCardSectionTitle(title: "タグ", systemImage: "number", accentColor: AppSectionAccent.song).listRowSeparator(.hidden)
                    optionGroup("", values: tags.map { ($0, "#" + $0) }, selection: $filter.tags)
                }.appSectionCardStyle(accentColor: AppSectionAccent.song)
            }
            Section {
                AppCardSectionTitle(title: "そのほか", systemImage: "line.3.horizontal.decrease", accentColor: AppSectionAccent.artist).listRowSeparator(.hidden)
                triState("画像", value: $filter.hasImage)
                triState("メモ・意図", value: $filter.hasMemo)
                HStack(spacing: 8) {
                    GiriEditorLabel("作題者")
                    TextField("名前の一部", text: $filter.author).multilineTextAlignment(.trailing)
                }
                OptionalDateRow(title: "作った日（から）", selection: $filter.createdFrom, components: .date)
                OptionalDateRow(title: "作った日（まで）", selection: $filter.createdTo, components: .date)
            }.appSectionCardStyle(accentColor: AppSectionAccent.artist)
        }
        .appEditorFormStyle()
        .giriNavigationBarStyle()
        .alert("条件を保存", isPresented: $naming) {
            TextField("名前（例：未使用の季節もの）", text: $savingName)
            Button("キャンセル", role: .cancel) {}
            Button("保存") {
                savedFiltersText = giriSavedPromptFiltersText(giriSavingPromptFilter(filter, name: savingName, into: savedFilters))
                playLiveStairSaveFeedback()
            }
        } message: { Text("同じ名前の条件は置き換えます。") }
        .navigationTitle("絞り込み（\(count(filter))件）")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("解除") { filter = GiriPromptFilter() }.disabled(filter.activeCount == 0) }
            ToolbarItem(placement: .confirmationAction) { Button("完了") { dismiss() }.fontWeight(.bold) }
        }
    }

    /// 0.40：保存した条件（押すとその条件にする）と、今の条件の保存。
    private var savedSection: some View {
        Section {
            AppCardSectionTitle(title: "保存した条件", systemImage: "bookmark", accentColor: AppSectionAccent.favorite,
                                infoTitle: "保存した条件", infoMessage: "よく使う絞り込みを名前を付けて残せます。この端末に保存します。")
                .listRowSeparator(.hidden)
            ForEach(savedFilters) { item in
                Button { filter = item.filter } label: {
                    HStack {
                        Text(item.name).foregroundStyle(.primary)
                        Spacer(minLength: 8)
                        if item.filter == filter { Image(systemName: "checkmark").foregroundStyle(accentActionColor) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .onDelete { offsets in
                var items = savedFilters
                items.remove(atOffsets: offsets)
                savedFiltersText = giriSavedPromptFiltersText(items)
                playLiveStairDeleteFeedback()
            }
            Button { savingName = ""; naming = true } label: { Label("今の条件を保存", systemImage: "bookmark.circle") }
                .disabled(filter.activeCount == 0)
                .tint(accentActionColor)
        }.appSectionCardStyle(accentColor: AppSectionAccent.favorite)
    }

    @ViewBuilder private func optionGroup(_ title: String, values: [(String, String)], selection: Binding<[String]>) -> some View {
        if !title.isEmpty { Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
        ForEach(values, id: \.0) { value in
            Toggle(isOn: Binding(get: { selection.wrappedValue.contains(value.0) }, set: { isOn in
                if isOn { if !selection.wrappedValue.contains(value.0) { selection.wrappedValue.append(value.0) } }
                else { selection.wrappedValue.removeAll { $0 == value.0 } }
            })) { Text(value.1) }
            .tint(AppSectionAccent.memo)
        }
    }

    private func triState(_ title: String, value: Binding<Bool?>) -> some View {
        Picker(selection: Binding(get: { value.wrappedValue.map { $0 ? 1 : 2 } ?? 0 }, set: { value.wrappedValue = $0 == 0 ? nil : $0 == 1 })) {
            Text("指定しない").tag(0)
            Text("あり").tag(1)
            Text("なし").tag(2)
        } label: { GiriEditorLabel(title) }
        .pickerStyle(.menu).tint(.primary)
    }
}

// MARK: - まとめて操作で使うシート

/// 複数のお題にタグを足す。
@MainActor
struct GiriPromptBulkTagSheet: View {
    @EnvironmentObject private var store: GiriStore
    @Environment(\.dismiss) private var dismiss
    let noteIDs: [String]
    @State private var tag = ""

    var body: some View {
        Form {
            Section {
                AppCardSectionTitle(title: "\(noteIDs.count)件のお題にタグを足す", systemImage: "number", accentColor: AppSectionAccent.memo).listRowSeparator(.hidden)
                TextField("タグ", text: $tag).onSubmit(save)
                let known = giriPromptTags(store.notes)
                if !known.isEmpty {
                    Menu {
                        ForEach(known.prefix(30), id: \.self) { value in Button("#" + value) { tag = value } }
                    } label: { Label("使ったことのあるタグから選ぶ", systemImage: "tag") }
                    .tint(accentActionColor)
                }
            }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
        }
        .appEditorFormStyle()
        .giriNavigationBarStyle()
        .navigationTitle("タグを足す")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("足す", action: save).fontWeight(.bold).disabled(giriNormalizedPromptTags([tag]).isEmpty)
            }
        }
    }

    private func save() {
        guard !giriNormalizedPromptTags([tag]).isEmpty else { return }
        let now = Date()
        let notes = store.notes.filter { noteIDs.contains($0.id) }.map { note -> ThoughtNote in
            var value = note
            value.promptTags = giriNormalizedPromptTags(note.promptTags + [tag])
            value.updatedAt = now
            return value
        }
        store.run {
            try store.saveNotes(notes)
            playLiveStairSaveFeedback()
            dismiss()
        }
    }
}

/// 会を1つ選ぶ（お題を会の出題リストに足す時）。
@MainActor
struct GiriPromptEventPickerSheet: View {
    @EnvironmentObject private var store: GiriStore
    @Environment(\.dismiss) private var dismiss
    let title: String
    let onPick: (GiriEvent) -> Void
    @State private var search = ""

    var body: some View {
        let events = giriPromptEventChoices(store).filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) || $0.organizer.localizedCaseInsensitiveContains(search) }
        List {
            Section {
                AppSearchField(text: $search, placeholder: "会の名前・主催者")
                    .listRowSeparator(.hidden)
                if events.isEmpty { CenteredEmptyMessage(systemImage: "calendar", title: "会がありません") }
                ForEach(events.prefix(200)) { event in
                    Button {
                        onPick(event)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            if let date = GiriEventPresentation.date(event) { Text(GiriDateText.day(date)).font(.caption).foregroundStyle(.secondary) }
                            Text(event.title).foregroundStyle(.primary)
                            if !event.organizer.isEmpty { Text("主催：" + event.organizer).font(.caption).foregroundStyle(.secondary) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }.appSectionCardStyle(accentColor: AppSectionAccent.live)
        }
        .appIndexListStyle()
        .giriNavigationBarStyle()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } } }
    }
}

/// 自分のお題を選ぶ（会の出題リストに足す時）。保留・没のお題は出さない。
@MainActor
struct GiriPromptPickerSheet: View {
    @EnvironmentObject private var store: GiriStore
    @Environment(\.dismiss) private var dismiss
    let excluding: Set<String>
    let onPick: ([String]) -> Void
    @State private var search = ""
    @State private var selected: Set<String> = []
    @State private var quick: GiriPromptQuickFilter = .unused

    var body: some View {
        let notes = giriSortedPrompts(store.notes.filter { note in
            note.isOwnPrompt && !note.isShelvedPrompt && !excluding.contains(note.id)
                && giriPromptMatches(note, quick: quick) && giriPromptSearchMatches(note, query: search, events: store.events)
        }, sort: .starred, events: store.events)
        List {
            Section {
                Picker("お題の切り替え", selection: $quick) {
                    ForEach(GiriPromptQuickFilter.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).tint(AppSectionAccent.memo)
                .listRowSeparator(.hidden)
                AppSearchField(text: $search, placeholder: "お題・タグを検索").listRowSeparator(.hidden)
                if notes.isEmpty { CenteredEmptyMessage(systemImage: "lightbulb", title: "お題がありません") }
                ForEach(notes) { note in
                    Button {
                        if selected.contains(note.id) { selected.remove(note.id) } else { selected.insert(note.id) }
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: selected.contains(note.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected.contains(note.id) ? accentActionColor : Color.secondary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(note.prompt.isEmpty ? note.title : note.prompt).foregroundStyle(.primary).lineLimit(3)
                                GiriPromptStatusLine(note: note)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
        }
        .appIndexListStyle()
        .giriNavigationBarStyle()
        .navigationTitle("お題を選ぶ")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(selected.isEmpty ? "足す" : "\(selected.count)件を足す") {
                    onPick(notes.map(\.id).filter { selected.contains($0) } + selected.filter { id in !notes.contains { $0.id == id } }.sorted())
                    dismiss()
                }
                .fontWeight(.bold).disabled(selected.isEmpty)
            }
        }
    }
}

// MARK: - 会の詳細の出題リスト

/// 会の出題リスト（その会に使う予定・使ったお題）。会の詳細に出す。
@MainActor
struct GiriPromptSetSection: View {
    @EnvironmentObject private var store: GiriStore
    @EnvironmentObject private var navigation: GiriNavigation
    let event: GiriEvent
    @State private var picking = false
    @State private var newPrompt = ""

    var body: some View {
        let entries = giriPromptSet(eventID: event.id, notes: store.notes)
        Section {
            GiriEventCardSectionTitle(title: "出題リスト", systemImage: "list.number", accentColor: AppSectionAccent.memo)
                .listRowSeparator(.hidden)
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                if let note = store.notes.first(where: { $0.id == entry.noteID }) {
                    Button { navigation.openThought(noteID: note.id) } label: { row(index: index, entry: entry, note: note) }
                        .buttonStyle(.plain)
                        .contextMenu { menu(entry, index: index, entries: entries) }
                }
            }
            HStack(spacing: 8) {
                TextField("新しいお題を書いて足す", text: $newPrompt, axis: .vertical).lineLimit(1...4)
                    .onSubmit(addNewPrompt)
                Button("足す", action: addNewPrompt).buttonStyle(.borderless).tint(accentActionColor)
                    .disabled(newPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Button("作ったお題から選ぶ", systemImage: "lightbulb") { picking = true }
                .tint(accentActionColor)
        }
        .appEventDetailCardStyle(accentColor: AppSectionAccent.memo)
        .sheet(isPresented: $picking) {
            NavigationStack {
                GiriPromptPickerSheet(excluding: Set(entries.map(\.noteID))) { ids in add(ids) }
            }
        }
    }

    private func row(index: Int, entry: GiriPromptSetEntry, note: ThoughtNote) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(entry.use.isSpare ? "予備" : "\(index + 1)").font(.subheadline.weight(.bold)).monospacedDigit()
                .foregroundStyle(AppSectionAccent.memo).frame(minWidth: 28, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Text(note.prompt.isEmpty ? note.title : note.prompt).font(.subheadline).foregroundStyle(.primary).lineLimit(3)
                HStack(spacing: 6) {
                    GiriListBadge(text: entry.use.useState.title, color: entry.use.useState == .used ? AppSectionAccent.artist : entry.use.useState == .planned ? AppSectionAccent.live : Color.secondary)
                    if !entry.use.block.isEmpty { Text(entry.use.block).font(.caption).foregroundStyle(.secondary) }
                    if !entry.use.intendedPlayers.isEmpty { Text("→ " + entry.use.intendedPlayers.joined(separator: "・")).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func menu(_ entry: GiriPromptSetEntry, index: Int, entries: [GiriPromptSetEntry]) -> some View {
        ForEach(GiriPromptUseState.allCases.filter { $0 != entry.use.useState }) { state in
            Button(state.title + "にする") { updateUse(entry) { $0.state = state.rawValue } }
        }
        Button(entry.use.isSpare ? "予備から外す" : "予備にする") { updateUse(entry) { $0.isSpare.toggle() } }
        if index > 0 { Button("上へ", systemImage: "arrow.up") { move(entries, from: index, to: index - 1) } }
        if index < entries.count - 1 { Button("下へ", systemImage: "arrow.down") { move(entries, from: index, to: index + 1) } }
        Button("出題リストから外す", systemImage: "minus.circle", role: .destructive) {
            guard var note = store.notes.first(where: { $0.id == entry.noteID }) else { return }
            note.uses.removeAll { $0.id == entry.use.id }
            note.updatedAt = Date()
            store.run { try store.saveNote(note) }
        }
    }

    private func updateUse(_ entry: GiriPromptSetEntry, _ change: (inout GiriPromptUse) -> Void) {
        guard var note = store.notes.first(where: { $0.id == entry.noteID }),
              let index = note.uses.firstIndex(where: { $0.id == entry.use.id }) else { return }
        change(&note.uses[index])
        note.uses[index].updatedAt = Date()
        note.updatedAt = Date()
        store.run { try store.saveNote(note); playLiveStairSaveFeedback() }
    }

    /// 並び替え：出題リストの順番を 0 から振り直す。
    private func move(_ entries: [GiriPromptSetEntry], from: Int, to: Int) {
        var ordered = entries
        let item = ordered.remove(at: from)
        ordered.insert(item, at: to)
        var notes: [String: ThoughtNote] = [:]
        for (position, entry) in ordered.enumerated() {
            guard var note = notes[entry.noteID] ?? store.notes.first(where: { $0.id == entry.noteID }),
                  let index = note.uses.firstIndex(where: { $0.id == entry.use.id }) else { continue }
            note.uses[index].order = position
            notes[entry.noteID] = note
        }
        store.run { try store.saveNotes(Array(notes.values)) }
    }

    private func add(_ ids: [String]) {
        var order = giriPromptSet(eventID: event.id, notes: store.notes).count
        var changed: [ThoughtNote] = []
        for id in ids {
            guard let note = store.notes.first(where: { $0.id == id }) else { continue }
            changed.append(giriNoteAddingUse(note, eventID: event.id, order: order))
            order += 1
        }
        store.run { try store.saveNotes(changed); playLiveStairSaveFeedback() }
    }

    /// 本文だけで新しいお題を作り、この会の使用予定にする。
    private func addNewPrompt() {
        let text = newPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        var note = ThoughtNote(title: String(text.prefix(120)), kind: .prompts)
        note.prompt = text
        note.format = event.eventFormat
        note.promptAuthor = store.preferences.selfName
        note = giriNoteAddingUse(note, eventID: event.id, order: giriPromptSet(eventID: event.id, notes: store.notes).count)
        store.run {
            try store.saveNote(note)
            playLiveStairSaveFeedback()
            newPrompt = ""
        }
    }
}
