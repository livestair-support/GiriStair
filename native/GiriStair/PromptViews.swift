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
                if !note.isProvidedPrompt || note.isPromptPlanned || note.isPromptUsed {
                    GiriListBadge(text: note.promptUsageText, color: note.isPromptUsed ? AppSectionAccent.artist : note.isPromptPlanned ? AppSectionAccent.live : Color.secondary)
                }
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
    @State private var collapsed = true
    private var note: ThoughtNote? { store.notes.first { $0.id == noteID } }

    var body: some View {
        if let note {
            Section {
                AppCardSectionTitle(title: "使い道", systemImage: "calendar.badge.clock", accentColor: AppSectionAccent.live)
                    .listRowSeparator(.hidden)
                Button("自分で出題する", systemImage: "list.number") {
                    var use = GiriPromptUse()
                    if let id = note.eventId, note.uses.isEmpty, store.events.contains(where: { $0.id == id }) {
                        use.eventID = id
                        use.roundID = note.roundId
                        use.stageID = note.resultStageId
                    }
                    editingUse = GiriPromptUseDraft(use: use, isNew: true)
                }.tint(accentActionColor)
                Button("人に提供した", systemImage: "paperplane") {
                    editingProvision = GiriPromptProvisionDraft(provision: GiriPromptProvision(providedAt: Date()), isNew: true)
                }.tint(accentActionColor)
                if note.uses.isEmpty && note.provisions.isEmpty && !note.used {
                    Text("使い道が決まったら、ここから記録できます。").font(.caption).foregroundStyle(.secondary)
                }
                if let id = note.eventId, let event = store.events.first(where: { $0.id == id }),
                   !note.uses.contains(where: { $0.eventID == id }) {
                    valueRow("以前の関連づけ", event.title)
                }
                useRows(note)
                provisionRows(note)
            }.appSectionCardStyle(accentColor: AppSectionAccent.live)
            statusSection(note)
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
                AppCardSectionTitle(title: "作題メモ・分類", systemImage: "tag", accentColor: AppSectionAccent.memo)
                Spacer(minLength: 8)
                AppHeaderCollapseButton(isCollapsed: $collapsed, tintColor: AppSectionAccent.memo, subject: "作題メモ・分類")
            }
            .listRowSeparator(.hidden)
            if collapsed {
                let details = [note.isStarred ? "優先" : "", note.promptDraftState?.title ?? ""] + note.promptTags.map { "#" + $0 }
                if details.contains(where: { !$0.isEmpty }) {
                    Text(details.filter { !$0.isEmpty }.joined(separator: "・")).font(.subheadline).foregroundStyle(.secondary)
                }
            } else {
                detailRows(note)
            }
        }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
    }

    @ViewBuilder private func detailRows(_ note: ThoughtNote) -> some View {
        Button("タグ・共同作題者・意図を編集", systemImage: "pencil") { editingDetails = true }.tint(accentActionColor)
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

    @ViewBuilder private func useRows(_ note: ThoughtNote) -> some View {
        if note.hasLegacyUseOnly {
            HStack(spacing: 4) {
                Text("以前の使用済みの印").font(.subheadline).foregroundStyle(.secondary)
                AppInfoButton(title: "以前の使用済みの印", message: "場所・日付の分からない使用済みの記録です。使った回数には入りません。", tintColor: AppSectionAccent.live)
                Spacer(minLength: 8)
                Button("外す") { save { $0.used = false } }.buttonStyle(.borderless).font(.subheadline).tint(accentActionColor)
            }
        }
        let planned = note.plannedPromptUses.sorted {
            (giriPromptUseDate($0, events: store.events) ?? .distantFuture) < (giriPromptUseDate($1, events: store.events) ?? .distantFuture)
        }
        let past = note.uses.filter { $0.useState != .planned }.sorted {
            (giriPromptUseDate($0, events: store.events) ?? $0.createdAt) > (giriPromptUseDate($1, events: store.events) ?? $1.createdAt)
        }
        ForEach(planned) { use in useButton(use) }
        if !past.isEmpty {
            DisclosureGroup("出題履歴（\(past.count)件）") {
                ForEach(past) { use in useButton(use) }
            }
        }
    }

    private func useButton(_ use: GiriPromptUse) -> some View {
        Button { editingUse = GiriPromptUseDraft(use: use, isNew: false) } label: { useRow(use) }
            .buttonStyle(.plain)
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
            if !use.intentNote.isEmpty { Text(use.intentNote).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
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

    @ViewBuilder private func provisionRows(_ note: ThoughtNote) -> some View {
        if !note.provisions.isEmpty {
            DisclosureGroup("提供履歴（\(note.provisions.count)件）") {
                ForEach(note.provisions.sorted { ($0.providedAt ?? $0.createdAt) > ($1.providedAt ?? $1.createdAt) }) { provision in
                    Button { editingProvision = GiriPromptProvisionDraft(provision: provision, isNew: false) } label: {
                        provisionRow(provision, note: note)
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private func provisionRow(_ provision: GiriPromptProvision, note: ThoughtNote) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                GiriListBadge(text: provision.adoptionState == .unknown ? "提供済み" : provision.adoptionState.title, color: provision.adoptionState == .adopted ? AppSectionAccent.artist : Color.secondary)
                if provision.usageState != .unknown { GiriListBadge(text: provision.usageState.title, color: AppSectionAccent.live) }
                Text(GiriDateText.day(provision.providedAt)).font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            Text(provision.recipientName.isEmpty ? "提供先を入れていません" : provision.recipientName).font(.subheadline).foregroundStyle(.primary).lineLimit(2)
            if !provision.organizer.isEmpty { Text("主催：" + provision.organizer).font(.caption).foregroundStyle(.secondary) }
            if !provision.memo.isEmpty { Text(provision.memo).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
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
    private let original: GiriPromptUse
    @State private var discard = false
    @State private var draft: GiriPromptUse
    @State private var deleting = false

    init(noteID: String, use: GiriPromptUse, isNew: Bool) {
        self.noteID = noteID
        self.isNew = isNew
        original = use
        _draft = State(initialValue: use)
    }

    private var event: GiriEvent? { draft.eventID.flatMap { id in store.events.first { $0.id == id } } }
    private var people: [String] {
        guard let event else { return [] }
        var seen: Set<String> = []
        return (event.participants + event.teams.flatMap(\.members)).filter {
            let key = playerSearchKey($0)
            return !key.isEmpty && seen.insert(key).inserted
        }
    }

    var body: some View {
        Form {
            Section {
                AppCardSectionTitle(title: "出題する会", systemImage: "calendar.badge.clock", accentColor: AppSectionAccent.live).listRowSeparator(.hidden)
                Picker("状態", selection: $draft.state) {
                    ForEach(GiriPromptUseState.allCases) { Text($0 == .planned ? "候補" : $0.title).tag($0.rawValue) }
                }.pickerStyle(.segmented)
                Picker(selection: Binding(get: { draft.eventID ?? "" }, set: { value in
                    guard value != (draft.eventID ?? "") else { return }
                    draft.eventID = value.isEmpty ? nil : value
                    draft.stageID = nil; draft.roundID = nil; draft.order = nil
                })) {
                    Text("登録していない会・決めていない").tag("")
                    ForEach(giriPromptEventChoices(store)) { event in Text(giriPromptEventTitle(event)).tag(event.id) }
                } label: { GiriEditorLabel("会") }
                .pickerStyle(.menu).tint(.primary)
                if let event {
                    placePicker(event)
                } else {
                    TextField("会の名前（任意）", text: $draft.eventName)
                }
                if event == nil || draft.date != nil {
                    OptionalDateRow(title: event == nil ? "日付" : "出題日", selection: $draft.date, components: .date)
                } else {
                    DisclosureGroup("会と違う日に出題") {
                        OptionalDateRow(title: "出題日", selection: $draft.date, components: .date)
                    }
                }
                Toggle(isOn: $draft.isSpare) { GiriEditorLabel("予備・延長戦用") }.tint(AppSectionAccent.live)
                TextField("メモ（任意）", text: $draft.intentNote, axis: .vertical).lineLimit(1...5)
            }.appSectionCardStyle(accentColor: AppSectionAccent.live)

            if draft.useState == .planned || !draft.intendedPlayers.isEmpty || !draft.intendedBlock.isEmpty {
                Section {
                    AppCardSectionTitle(title: "出題したい相手・組", systemImage: "person.2", accentColor: AppSectionAccent.memo)
                        .listRowSeparator(.hidden)
                    HStack {
                        TextField("例　準決勝・Aブロック", text: $draft.intendedBlock)
                        if let event, let stages = store.appliedRule(for: event)?.stages, !stages.isEmpty {
                            Menu("ルールから") {
                                ForEach(stages) { stage in
                                    Button(stage.name.isEmpty ? "段階" : stage.name) { draft.intendedBlock = stage.name }
                                }
                            }
                        }
                    }
                    participantMenu($draft.intendedPlayers)
                    GiriNamesField(title: "", names: $draft.intendedPlayers, priorityNames: people)
                }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
            }

            if draft.useState == .used {
                Section {
                    AppCardSectionTitle(title: "実際に出題した相手", systemImage: "person.2", accentColor: AppSectionAccent.artist).listRowSeparator(.hidden)
                    TextField("出題した組（任意）", text: $draft.block)
                    if draft.actualPlayers.isEmpty && !draft.intendedPlayers.isEmpty {
                        Button("予定の相手を入れる") { draft.actualPlayers = draft.intendedPlayers }
                    }
                    participantMenu($draft.actualPlayers)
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
        .navigationTitle("自分で出題")
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(draft != original)
        .giriDiscardChangesAlert(isPresented: $discard) { dismiss() }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("キャンセル") { if draft != original { discard = true } else { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).fontWeight(.bold) }
        }
        .giriDeleteAlert("使用の記録を削除しますか？", isPresented: $deleting, message: "お題そのものは残ります。") {
            update { note in note.uses.removeAll { $0.id == draft.id } }
        }
    }

    @ViewBuilder private func participantMenu(_ names: Binding<[String]>) -> some View {
        if !people.isEmpty {
            Menu("参加者から選ぶ", systemImage: "person.crop.circle.badge.plus") {
                ForEach(people, id: \.self) { name in
                    let key = playerSearchKey(name)
                    Toggle(name, isOn: Binding(get: {
                        names.wrappedValue.contains { playerSearchKey($0) == key }
                    }, set: { on in
                        names.wrappedValue.removeAll { playerSearchKey($0) == key }
                        if on { names.wrappedValue.append(name) }
                    }))
                }
            }.menuActionDismissBehavior(.disabled).tint(accentActionColor)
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
        if let eventID = value.eventID, value.order == nil {
            value.order = giriNextPromptOrder(eventID: eventID, notes: store.notes)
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
    private let original: GiriPromptProvision
    @State private var discard = false
    @State private var draft: GiriPromptProvision
    @State private var deleting = false

    init(noteIDs: [String], provision: GiriPromptProvision, isNew: Bool) {
        self.noteIDs = noteIDs
        self.isNew = isNew
        original = provision
        _draft = State(initialValue: provision)
    }

    var body: some View {
        Form {
            Section {
                AppCardSectionTitle(title: noteIDs.count > 1 ? "\(noteIDs.count)件のお題の提供" : "提供", systemImage: "paperplane", accentColor: AppSectionAccent.artist,
                                    infoTitle: "提供について",
                                    infoMessage: "提供先の会は登録しなくても記録できます。登録した会に結んでも、その会の参加回数・戦績には入りません。")
                    .listRowSeparator(.hidden)
                TextField("渡した相手・会の名前", text: $draft.recipientName)
                OptionalDateRow(title: "提供した日", selection: $draft.providedAt, components: .date)
                TextField("メモ（任意）", text: $draft.memo, axis: .vertical).lineLimit(1...5)
                DisclosureGroup("登録した会・主催者") {
                    Picker(selection: Binding(get: { draft.eventID ?? "" }, set: { value in
                        draft.eventID = value.isEmpty ? nil : value
                        if let event = store.events.first(where: { $0.id == value }), draft.recipientName.isEmpty { draft.recipientName = event.title }
                    })) {
                        Text("結ばない").tag("")
                        ForEach(giriPromptEventChoices(store)) { event in Text(giriPromptEventTitle(event)).tag(event.id) }
                    } label: { GiriEditorLabel("登録した会") }
                    .pickerStyle(.menu).tint(.primary)
                    GiriPlayerSuggestionField(title: "主催者・団体", text: $draft.organizer, organizer: true, showsLabel: true, textAlignment: .trailing)
                }
            }.appSectionCardStyle(accentColor: AppSectionAccent.artist)

            Section {
                DisclosureGroup("採用・使用が分かったら") {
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
                    TextField("感想・フィードバック", text: $draft.feedback, axis: .vertical).lineLimit(1...5)
                    TextField("関連するURL", text: $draft.url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }.appSectionCardStyle(accentColor: AppSectionAccent.memo)

            if !isNew {
                Section {
                    Button("この提供の記録を削除", role: .destructive) { deleting = true }
                }.appSectionCardStyle(accentColor: AppSectionAccent.artist)
            }
        }
        .appEditorFormStyle()
        .giriNavigationBarStyle()
        .navigationTitle(isNew ? "人に提供した" : "提供を編集")
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(draft != original)
        .giriDiscardChangesAlert(isPresented: $discard) { dismiss() }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("キャンセル") { if draft != original { discard = true } else { dismiss() } }
            }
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
    @State private var editingEntry: GiriPromptSetEntry?
    @State private var removing: GiriPromptSetEntry?
    @State private var confirmRemoval = false
    @State private var reordering = false

    var body: some View {
        let entries = giriPromptSet(eventID: event.id, notes: store.notes)
        Section {
            HStack {
                GiriEventCardSectionTitle(title: "出題リスト", systemImage: "list.number", accentColor: AppSectionAccent.memo)
                Spacer(minLength: 6)
                if entries.count > 1 {
                    Button("並べ替え") { reordering = true }.font(.subheadline).buttonStyle(.borderless).tint(accentActionColor)
                }
            }.listRowSeparator(.hidden)
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                if let note = store.notes.first(where: { $0.id == entry.noteID }) {
                    HStack(spacing: 10) {
                        Button { editingEntry = entry } label: { row(index: index, entry: entry, note: note) }
                            .buttonStyle(.plain)
                        Menu {
                            Button("相手・段階を割り振る", systemImage: "person.2") { editingEntry = entry }
                            Button("お題・回答を見る", systemImage: "lightbulb") { navigation.openThought(noteID: note.id) }
                            menu(entry)
                        } label: {
                            Image(systemName: "ellipsis.circle").frame(width: 38, height: 38).contentShape(Rectangle())
                        }.buttonStyle(.borderless).accessibilityLabel("出題の操作")
                    }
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
        .sheet(item: $editingEntry) { entry in
            NavigationStack { GiriPromptUseEditor(noteID: entry.noteID, use: entry.use, isNew: false) }
        }
        .sheet(isPresented: $reordering) {
            NavigationStack { GiriPromptOrderEditor(eventID: event.id, entries: entries) }
        }
        .giriDeleteAlert("出題リストから外しますか？", isPresented: $confirmRemoval,
                         message: "この会での出題記録と振り返りを削除します。お題そのものは残ります。") {
            guard let entry = removing, var note = store.notes.first(where: { $0.id == entry.noteID }) else { return }
            note.uses.removeAll { $0.id == entry.use.id }
            note.updatedAt = Date()
            store.run { try store.saveNote(note) }
            removing = nil
        }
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
                    let place = giriPromptAssignment(entry.use, event: event)
                    if !place.isEmpty { Text(place).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                }
                let players = entry.use.useState == .used ? entry.use.actualPlayers : entry.use.intendedPlayers
                if !players.isEmpty {
                    Text(players.joined(separator: "・")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                } else if entry.use.useState == .planned {
                    Text("相手・段階を割り振る").font(.caption).foregroundStyle(accentActionColor)
                }
                if !entry.use.intentNote.isEmpty { Text(entry.use.intentNote).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer(minLength: 4)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func menu(_ entry: GiriPromptSetEntry) -> some View {
        ForEach(GiriPromptUseState.allCases.filter { $0 != entry.use.useState }) { state in
            Button(state.title + "にする") { updateUse(entry) { $0.state = state.rawValue } }
        }
        Button(entry.use.isSpare ? "予備から外す" : "予備にする") { updateUse(entry) { $0.isSpare.toggle() } }
        Button("出題リストから外す", systemImage: "minus.circle", role: .destructive) { removing = entry; confirmRemoval = true }
    }

    private func updateUse(_ entry: GiriPromptSetEntry, _ change: (inout GiriPromptUse) -> Void) {
        guard var note = store.notes.first(where: { $0.id == entry.noteID }),
              let index = note.uses.firstIndex(where: { $0.id == entry.use.id }) else { return }
        change(&note.uses[index])
        note.uses[index].updatedAt = Date()
        note.updatedAt = Date()
        store.run { try store.saveNote(note); playLiveStairSaveFeedback() }
    }

    private func add(_ ids: [String]) {
        var order = giriNextPromptOrder(eventID: event.id, notes: store.notes)
        var changed: [ThoughtNote] = []
        for id in ids {
            guard let note = store.notes.first(where: { $0.id == id }) else { continue }
            changed.append(giriNoteAddingUse(note, eventID: event.id, order: order))
            if order < Int.max { order += 1 }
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
        note = giriNoteAddingUse(note, eventID: event.id, order: giriNextPromptOrder(eventID: event.id, notes: store.notes))
        store.run {
            try store.saveNote(note)
            playLiveStairSaveFeedback()
            newPrompt = ""
        }
    }
}

/// 予備は別枠で、出題順だけを編集する。移動中は保存せず、確定時にまとめて書く。
private struct GiriPromptOrderEditor: View {
    @EnvironmentObject private var store: GiriStore
    @Environment(\.dismiss) private var dismiss
    let eventID: String
    private let original: [String]
    @State private var discard = false
    private var changed: Bool { (regular + spares).map(\.id) != original }
    @State private var regular: [GiriPromptSetEntry]
    @State private var spares: [GiriPromptSetEntry]

    init(eventID: String, entries: [GiriPromptSetEntry]) {
        self.eventID = eventID
        original = entries.map(\.id)
        _regular = State(initialValue: entries.filter { !$0.use.isSpare })
        _spares = State(initialValue: entries.filter { $0.use.isSpare })
    }

    var body: some View {
        List {
            rows("出題順", $regular)
            rows("予備・延長戦用", $spares)
        }
        .appIndexListStyle()
        .environment(\.editMode, .constant(.active))
        .navigationTitle("お題を並べ替え").navigationBarTitleDisplayMode(.inline)
        .giriNavigationBarStyle()
        .interactiveDismissDisabled(changed)
        .giriDiscardChangesAlert(isPresented: $discard) { dismiss() }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("キャンセル") { if changed { discard = true } else { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    store.run {
                        let changes = try giriReorderedPrompts(regular + spares, eventID: eventID, notes: store.notes)
                        if !changes.isEmpty { try store.saveNotes(changes) }
                        playLiveStairSaveFeedback()
                        dismiss()
                    }
                }
            }
        }
    }

    @ViewBuilder private func rows(_ title: String, _ items: Binding<[GiriPromptSetEntry]>) -> some View {
        if !items.wrappedValue.isEmpty {
            Section {
                AppCardSectionTitle(title: title, systemImage: "list.number", accentColor: AppSectionAccent.memo)
                    .listRowSeparator(.hidden)
                ForEach(items.wrappedValue) { entry in
                    if let note = store.notes.first(where: { $0.id == entry.noteID }) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(note.prompt.isEmpty ? note.title : note.prompt).lineLimit(3)
                            if let event = store.events.first(where: { $0.id == eventID }) {
                                let place = giriPromptAssignment(entry.use, event: event)
                                let names = entry.use.useState == .used ? entry.use.actualPlayers : entry.use.intendedPlayers
                                Text(([place] + names).filter { !$0.isEmpty }.joined(separator: "・"))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                    }
                }.onMove { indices, destination in
                    items.wrappedValue.move(fromOffsets: indices, toOffset: destination)
                }
            }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
        }
    }
}
