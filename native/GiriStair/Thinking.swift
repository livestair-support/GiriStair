import SwiftUI
import PhotosUI
import UIKit
import ImageIO

/// 「＋」から開く新しいお題・回答の初期値。
struct GiriThoughtCreation: Identifiable {
    let id = UUID()
    var kind: NoteKind = .answers
    var eventID: String? = nil
    var roundID: String? = nil
    var resultStageID: String? = nil
    var format: EventFormat? = nil
    /// 0.35：保存したら、そのお題/回答の画面（回答を入れる画面）を開く。
    var opensNote = false
}

// 回答モードは一覧・戦績と同じ形式タブ。長考は投稿中のお題で回答案を作り、
// それ以外の形式は会ごとにお題・自分の回答・ツボ（他の人の回答）をまとめる。
// Card lists use the source LiveListEventCard directly in a full-width scroll
// container. Grouped List row backgrounds/insets must not wrap these cards.
@MainActor
struct GiriThinkingView: View {
    @EnvironmentObject private var store: GiriStore
    @EnvironmentObject private var navigation: GiriNavigation
    /// 上部の「お題作成｜回答」で切り替える。
    @State private var promptMode = false
    @State private var selectedFormat: EventFormat = .onlineLong
    @State private var didInitializeFormat = false
    /// 検索はモードごとに別に持つ（切り替えても消えない）。
    @State private var answerSearch = ""
    @State private var promptSearch = ""
    @State private var path: [GiriThoughtDestination] = []
    /// 0.37：お題作成モードのよく使う切り替え・詳しい絞り込み・並び（端末に残す）・複数選択。
    @State private var promptQuick: GiriPromptQuickFilter = .all
    @State private var promptFilter = GiriPromptFilter()
    @State private var showingPromptFilter = false
    @State private var promptCollapsed = true
    @State private var answerCollapsed = true
    /// 0.40：保存した絞り込みの条件（GiriPromptFilterSheet で保存する）。
    @AppStorage("giriSavedPromptFilters") private var savedPromptFiltersText = ""
    @AppStorage("giriPromptSort") private var promptSortRaw = GiriPromptSort.created.rawValue
    @State private var selectingPrompts = false
    @State private var selectedPromptIDs: Set<String> = []
    @State private var bulkSheet: GiriPromptBulkSheet?
    @State private var bulkDeleting = false
    @State private var editing: ThoughtNote?
    @State private var creating: GiriThoughtCreation?
    @State private var deleteCandidate: ThoughtNote?
    /// 0.35：お題を入れる画面で保存したお題。シートを閉じたら、そのお題/回答の画面を開く。
    @State private var createdNoteID: String?
    /// 0.23：履歴の並び（端末に残す）。
    @AppStorage("giriThoughtHistoryOrder") private var historyOrder = GiriThoughtHistoryOrder.newest.rawValue

    var body: some View {
        NavigationStack(path: $path) {
            TimelineView(.periodic(from: .now, by: 60)) { timeline in
                thoughtList(now: timeline.date)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    pageHeader
                    modePicker
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $editing) { note in
                NavigationStack { GiriThoughtEditor(note: note) }
            }
            .sheet(item: $creating, onDismiss: {
                guard let id = createdNoteID else { return }
                createdNoteID = nil
                showSavedNote(id)
            }) { request in
                NavigationStack {
                    GiriThoughtEditor(kind: request.kind, eventID: request.eventID, roundID: request.roundID,
                                      resultStageID: request.resultStageID, preferredFormat: request.format,
                                      onCreated: request.opensNote ? { createdNoteID = $0 } : nil)
                }
            }
            .navigationDestination(for: GiriThoughtDestination.self) { destination in
                switch destination {
                case .event(let id): GiriThoughtsForEvent(eventID: id)
                case .site(let id): GiriThoughtsForSite(siteID: id)
                case .round(let eventID, let roundID): GiriRoundWorkspace(eventID: eventID, roundID: roundID)
                case .note(let id): GiriThoughtNotePage(noteID: id)
                case .answerer(let name): GiriThoughtsForPerson(name: name, role: .answerer)
                case .author(let name): GiriThoughtsForPerson(name: name, role: .author)
                case .prompt(let eventID, _): GiriThoughtsForEvent(eventID: eventID)
                }
            }
            // 0.37：お題作成モードの絞り込み・まとめて操作。
            .sheet(isPresented: $showingPromptFilter) {
                NavigationStack {
                    GiriPromptFilterSheet(filter: $promptFilter) { filter in visiblePrompts(quick: promptQuick, filter: filter).count }
                }
            }
            .sheet(item: $bulkSheet) { sheet in
                NavigationStack {
                    switch sheet {
                    case .tags:
                        GiriPromptBulkTagSheet(noteIDs: selectedPromptsInOrder)
                    case .event:
                        GiriPromptEventPickerSheet(title: "会の出題リストに足す") { event in addSelectedPrompts(to: event) }
                    case .provision:
                        GiriPromptProvisionEditor(noteIDs: selectedPromptsInOrder, provision: GiriPromptProvision(providedAt: Date()), isNew: true)
                    }
                }
            }
            .giriDeleteAlert("\(selectedPromptIDs.count)件のお題を削除しますか？", isPresented: $bulkDeleting,
                             message: "選んだお題と、その使用・提供・回答の記録を削除します。") {
                let ids = selectedPromptIDs
                store.run {
                    for id in ids { try store.deleteNote(id) }
                    playLiveStairDeleteFeedback()
                }
                selectedPromptIDs = []
                selectingPrompts = false
            }
            .giriDeleteAlert(deleteCandidate.map(thoughtDeleteTitle) ?? "削除しますか？",
                             isPresented: Binding(get: { deleteCandidate != nil }, set: { if !$0 { deleteCandidate = nil } }),
                             message: deleteCandidate.map { "「\(thoughtTitle($0))」を削除します。" + giriPromptRecordsDeleteNote($0) } ?? "") {
                guard let note = deleteCandidate else { return }
                store.run { try store.deleteNote(note.id); playLiveStairDeleteFeedback() }
                deleteCandidate = nil
            }
        }
        .onAppear {
            if !didInitializeFormat {
                selectedFormat = store.preferences.visibleFormatOrder.first ?? .live
                didInitializeFormat = true
            }
            consumeDestination()
        }
        .modifier(GiriFilterReset(tab: 3, title: promptMode ? "お題作成" : "回答",
                                  enabled: promptMode ? (!promptConditions.isEmpty || promptQuick != .all) : !answerSearch.isEmpty) {
            if promptMode {
                promptQuick = .all; promptFilter = GiriPromptFilter(); promptSearch = ""
            } else { answerSearch = "" }
        })
        .onChange(of: navigation.thoughtDestination) { _, _ in consumeDestination() }
        .onChange(of: store.preferences.visibleFormatOrder) { previous, next in
            if selectedFormat == previous.first || !next.contains(selectedFormat) { selectedFormat = next.first ?? .live }
        }
        // 見えなくなった方の検索欄にキーボードが残らないようにする（入力した文字は残す）。
        .onChange(of: promptMode) { _, _ in
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            selectingPrompts = false
            selectedPromptIDs = []
        }
    }

    private func consumeDestination() {
        guard let destination = navigation.thoughtDestination else { return }
        if case .note(let id) = destination {
            navigation.thoughtDestination = nil
            showSavedNote(id)
            return
        }
        promptMode = false
        let eventID: String?
        switch destination {
        case .event(let id): eventID = id
        case .round(let id, _): eventID = id
        case .prompt(let id, _): eventID = id
        default: eventID = nil
        }
        if let format = eventID.flatMap({ id in store.events.first { $0.id == id }?.eventFormat }),
           store.preferences.isFormatVisible(format) {
            selectedFormat = format
        }
        navigation.thoughtDestination = nil
        if case .prompt(let id, let roundID) = destination {
            openPrompt(eventID: id, roundID: roundID)
        } else {
            path = [destination]
        }
    }

    /// 追加したお題から戻ると同じ回のほかのお題を選べる。
    private func showSavedNote(_ id: String) {
        let note = store.notes.first { $0.id == id }
        promptMode = note?.isOwnPrompt == true
        if let note, note.kind == .answers, let event = eventFor(note) {
            if store.preferences.isFormatVisible(event.eventFormat) { selectedFormat = event.eventFormat }
            if event.eventFormat.hasOnlineRounds, let round = thoughtRound(note, event: event),
               giriAnswerPrompts(in: store.notes, eventID: event.id, roundID: round.id).count > 1 {
                path = [.round(eventID: event.id, roundID: round.id), .note(id)]
                return
            }
        }
        path = [.note(id)]
    }

    /// 0件なら作成、1件なら回答、2件以上なら参加の有無にかかわらず一覧を開く。
    private func openPrompt(eventID: String, roundID: String?) {
        guard let event = store.events.first(where: { $0.id == eventID }) else { path = []; return }
        let round = roundID ?? (event.eventFormat.hasOnlineRounds ? thoughtNewestRound(event)?.id : nil)
        let notes = giriAnswerPrompts(in: store.notes, eventID: eventID, roundID: round)
        if notes.count == 1, let note = notes.first {
            path = [.note(note.id)]
        } else if notes.isEmpty {
            path = []
            creating = GiriThoughtCreation(kind: .answers, eventID: eventID, roundID: round, format: event.eventFormat, opensNote: true)
        } else if let round {
            path = [.round(eventID: eventID, roundID: round)]
        } else {
            path = [.event(eventID)]
        }
    }

    private var pageHeader: some View {
        AppPageHeader(title: "お題/回答", systemImage: promptMode ? "lightbulb" : "text.bubble", accentColor: AppSectionAccent.memo)
            .overlay(alignment: .trailing) {
                HStack(spacing: 10) {
                    Button { creating = newCreation() } label: { headerIcon("plus") }
                        .accessibilityLabel(promptMode ? "お題を作る" : "お題・回答を記録する")
                        .contextMenu {
                            Button("自由メモを作る", systemImage: "square.and.pencil") { creating = GiriThoughtCreation(kind: .free) }
                        }
                }
                .buttonStyle(.plain)
                .padding(.trailing, 18)
            }
    }

    /// 常に見える「お題作成｜回答」の切り替え。LiveStair の一覧の上部と同じ標準の分段で、見出しと同じ背景に置く。
    private var modePicker: some View {
        Picker("お題作成・回答の切り替え", selection: $promptMode) {
            Text("お題作成").tag(true)
            Text("回答").tag(false)
        }
        .pickerStyle(.segmented)
        .tint(AppSectionAccent.memo)
        .accessibilityIdentifier("thought-mode-tabs")
        .padding(.horizontal, 18)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background(appHeaderColor)
    }

    private func headerIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: appFontSize(19), weight: .semibold))
            .foregroundStyle(.primary)
            .frame(width: 44, height: 44)
            .background(appCardColor).clipShape(Circle())
            .overlay { Circle().stroke(Color.primary.opacity(0.10), lineWidth: 1) }
    }

    /// すぐメモ：選んでいる形式で、当日・開催中の会があれば最初から紐付ける（後から変更可）。
    private func newCreation() -> GiriThoughtCreation {
        if promptMode { return GiriThoughtCreation(kind: .prompts, opensNote: true) }
        return GiriThoughtCreation(kind: .answers, eventID: suggestedEventID(selectedFormat), format: selectedFormat)
    }

    private func suggestedEventID(_ format: EventFormat) -> String? {
        guard format != .onlineLong else { return nil }
        let now = Date()
        return store.events.filter { $0.eventFormat == format && $0.isActualParticipant }.first { event in
            if event.participationState(now: now) == .ongoing { return true }
            guard let day = event.eventDate ?? event.startsAt else { return false }
            return Calendar.current.isDate(day, inSameDayAs: now)
        }?.id
    }

    /// モードごとに一覧を別に持ち、切り替えてもそれぞれのスクロール位置を残す。
    /// 見えていない方は、押す・読み上げの対象にしない。
    private func thoughtList(now: Date) -> some View {
        ZStack {
            modeList(prompt: false, now: now)
            modeList(prompt: true, now: now)
        }
        .background(appBackgroundColor)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if promptMode && selectingPrompts { promptBulkBar }
        }
    }

    /// 0.37：選んだお題（一覧の並びのまま）。
    private var selectedPromptsInOrder: [String] {
        let chosen = store.notes.filter { selectedPromptIDs.contains($0.id) }
        return giriSortedPrompts(chosen, sort: GiriPromptSort(rawValue: promptSortRaw) ?? .created, events: store.events).map(\.id)
    }

    /// 0.37：自分のお題の行。選んでいる間は、押すと選ぶ／外す。
    private func promptRow(_ note: ThoughtNote) -> some View {
        Button {
            if selectingPrompts {
                if selectedPromptIDs.contains(note.id) { selectedPromptIDs.remove(note.id) } else { selectedPromptIDs.insert(note.id) }
            } else {
                path.append(.note(note.id))
            }
        } label: {
            HStack(alignment: .center, spacing: 10) {
                if selectingPrompts {
                    Image(systemName: selectedPromptIDs.contains(note.id) ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selectedPromptIDs.contains(note.id) ? accentActionColor : Color.secondary)
                        .accessibilityLabel(selectedPromptIDs.contains(note.id) ? "選んでいる" : "選んでいない")
                }
                GiriThoughtCard(note: note, event: eventFor(note))
            }
        }
        .buttonStyle(.plain).thoughtCardRow()
        .contextMenu { if !selectingPrompts { noteMenu(note) } }
    }

    /// 0.37：選んだお題をまとめて操作する（優先・完成状態・タグ・会の出題リスト・提供・削除）。
    private var promptBulkBar: some View {
        HStack(spacing: 14) {
            Text("\(selectedPromptIDs.count)件を選択").font(.subheadline.weight(.semibold)).monospacedDigit()
            Spacer(minLength: 8)
            Button("すべて選ぶ") { selectedPromptIDs = Set(visiblePrompts(quick: promptQuick, filter: promptFilter).map(\.id)) }
            Menu {
                Button("優先にする", systemImage: "star") { bulkUpdate { $0.isStarred = true } }
                Button("優先を外す", systemImage: "star.slash") { bulkUpdate { $0.isStarred = false } }
                Menu("完成状態") {
                    Button("未設定") { bulkUpdate { $0.draftState = "" } }
                    ForEach(GiriPromptDraftState.allCases) { state in
                        Button(state.title) { bulkUpdate { $0.draftState = state.rawValue } }
                    }
                }
                Button("タグを足す", systemImage: "number") { bulkSheet = .tags }
                Button("会の出題リストに足す", systemImage: "list.number") { bulkSheet = .event }
                Button("提供として記録", systemImage: "paperplane") { bulkSheet = .provision }
                Button("削除", systemImage: "trash", role: .destructive) { bulkDeleting = true }
            } label: {
                Label("まとめて操作", systemImage: "ellipsis.circle")
            }
            .disabled(selectedPromptIDs.isEmpty)
        }
        .font(.subheadline)
        .tint(accentActionColor)
        .buttonStyle(.borderless)
        .padding(.horizontal, 18).padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(appHeaderColor)
    }

    private func bulkUpdate(_ change: (inout ThoughtNote) -> Void) {
        let now = Date()
        var changed: [ThoughtNote] = []
        for note in store.notes where selectedPromptIDs.contains(note.id) {
            var value = note
            change(&value)
            value.updatedAt = now
            changed.append(value)
        }
        store.run { try store.saveNotes(changed); playLiveStairSaveFeedback() }
    }

    /// 選んだお題を、会の出題リストの最後に使用予定として足す。
    private func addSelectedPrompts(to event: GiriEvent) {
        var order = giriNextPromptOrder(eventID: event.id, notes: store.notes)
        var changed: [ThoughtNote] = []
        for id in selectedPromptsInOrder {
            guard let note = store.notes.first(where: { $0.id == id }) else { continue }
            changed.append(giriNoteAddingUse(note, eventID: event.id, order: order))
            if order < Int.max { order += 1 }
        }
        store.run { try store.saveNotes(changed); playLiveStairSaveFeedback() }
        selectedPromptIDs = []
        selectingPrompts = false
    }

    private func modeList(prompt: Bool, now: Date) -> some View {
        let isActive = prompt == promptMode
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if prompt {
                    let prompts = visiblePrompts(quick: promptQuick, filter: promptFilter)
                    promptFilters(count: prompts.count)
                        .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 12)
                    promptContent(prompts)
                } else {
                    answerFilters.padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 12)
                    if selectedFormat == .onlineLong {
                        longContent(now: now)
                    } else {
                        formatContent
                    }
                }
            }.padding(.bottom, 30)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(appBackgroundColor)
        .opacity(isActive ? 1 : 0)
        .allowsHitTesting(isActive)
        .accessibilityHidden(!isActive)
    }

    private var answerFilters: some View {
        VStack(spacing: 12) {
            GiriFormatPicker(selection: $selectedFormat, formats: store.preferences.visibleFormatOrder, identifier: "thought-format-tabs")
            let count = formatNotes(selectedFormat).filter { thoughtSearchMatches($0, event: eventFor($0), query: answerSearch) }.count
            GiriFilterCard(accent: AppSectionAccent.memo, count: count, collapsed: $answerCollapsed,
                           conditions: answerSearch.isEmpty ? [] : ["検索「\(answerSearch)」"]) {
                AppSearchField(text: $answerSearch, placeholder: "お題・回答・回答者・作題者・会を検索")
            }
        }
    }

    /// 0.37：お題作成モードの上：よく使う切り替え・検索・絞り込み・並び・選択。
    private var promptConditions: [String] {
        var values = promptFilter.conditionTexts
        if !promptSearch.isEmpty { values.insert("検索「\(promptSearch)」", at: 0) }
        return values
    }

    private func promptFilters(count: Int) -> some View {
        VStack(spacing: 12) {
            Picker("お題の切り替え", selection: $promptQuick) {
                ForEach(GiriPromptQuickFilter.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .tint(AppSectionAccent.memo)
            .accessibilityIdentifier("prompt-quick-filter")
            GiriFilterCard(accent: AppSectionAccent.memo, count: count, collapsed: $promptCollapsed, conditions: promptConditions) {
                AppSearchField(text: $promptSearch, placeholder: "お題・メモ・タグ・会・提供先を検索")
                if !promptConditions.isEmpty { AppHeaderConditionSummary(conditions: promptConditions) }
            }
            HStack(spacing: 14) {
                Button { showingPromptFilter = true } label: {
                    Label(promptFilter.activeCount == 0 ? "詳細条件" : "詳細条件 \(promptFilter.activeCount)", systemImage: "line.3.horizontal.decrease.circle")
                }
                if promptFilter.activeCount > 0 {
                    Button("解除") { promptFilter = GiriPromptFilter() }
                }
                // 0.40：保存した条件をすぐ選ぶ（保存・削除は絞り込みの画面で）。
                let saved = giriSavedPromptFilters(savedPromptFiltersText)
                if !saved.isEmpty {
                    Menu {
                        ForEach(saved) { item in Button(item.name) { promptFilter = item.filter } }
                    } label: { Image(systemName: "bookmark").frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .accessibilityLabel("保存した条件")
                }
                Spacer(minLength: 8)
                Menu {
                    Picker("並び", selection: $promptSortRaw) {
                        ForEach(GiriPromptSort.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down").frame(width: 32, height: 28).contentShape(Rectangle())
                }
                .accessibilityLabel("並び（\((GiriPromptSort(rawValue: promptSortRaw) ?? .created).title)）")
                Button(selectingPrompts ? "完了" : "選択") {
                    selectingPrompts.toggle()
                    if !selectingPrompts { selectedPromptIDs = [] }
                }
            }
            .font(.subheadline.weight(.semibold))
            .tint(accentActionColor)
            .buttonStyle(.borderless)
        }
    }

    /// 0.37：お題作成モードに出す自分のお題（切り替え・絞り込み・検索・並びの順）。
    private func visiblePrompts(quick: GiriPromptQuickFilter, filter: GiriPromptFilter) -> [ThoughtNote] {
        let matched = store.notes.filter {
            $0.isOwnPrompt && giriPromptMatches($0, quick: quick) && giriPromptMatches($0, filter: filter)
                && giriPromptSearchMatches($0, query: promptSearch, events: store.events)
        }
        return giriSortedPrompts(matched, sort: GiriPromptSort(rawValue: promptSortRaw) ?? .created, events: store.events)
    }

    private func eventFor(_ note: ThoughtNote) -> GiriEvent? { store.events.first { $0.id == note.eventId } }

    private func formatNotes(_ format: EventFormat) -> [ThoughtNote] {
        // 参加していないお題は下に分ける。
        giriParticipationOrdered(store.notes.filter { $0.kind == .answers && $0.effectiveFormat(event: eventFor($0)) == format }
            .sorted { $0.updatedAt > $1.updatedAt })
    }

    @ViewBuilder private func promptContent(_ prompts: [ThoughtNote]) -> some View {
        let statistics = giriPromptStatistics(store.notes)
        thoughtSectionHeading("自分のお題", symbol: "lightbulb", count: prompts.count)
        if statistics.created > 0 {
            // 作ったお題の数は、何度使っても1件。延べの使用回数は使った記録の数（以前の使用済みの印は回数に入れない）。
            Text("作った \(statistics.created)・使用済み \(statistics.usedPrompts)（延べ \(statistics.useCount)回）・予定 \(statistics.planned)・提供 \(statistics.providedPrompts)")
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                .padding(.horizontal, 18).padding(.bottom, 4)
        }
        if prompts.isEmpty {
            emptyCard(promptSearch.isEmpty && promptFilter.activeCount == 0 && promptQuick == .all ? "お題がありません" : "該当するお題がありません", symbol: "lightbulb")
        }
        ForEach(prompts) { note in promptRow(note) }
        let shelved = store.notes.filter { $0.isOwnPrompt && $0.isShelvedPrompt }.count
        if shelved > 0 && !promptFilter.includesShelved {
            Button("保留・没のお題 \(shelved)件も出す") { promptFilter.includesShelved = true }
                .font(.subheadline).tint(accentActionColor)
                .padding(.horizontal, 18).padding(.vertical, 6)
        }
        // 0.37：検索した時は、会・サイトで出たお題（他の人のお題）からも探す。
        if !promptSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let others = store.notes.filter { $0.kind == .answers && thoughtSearchMatches($0, event: eventFor($0), query: promptSearch) }
                .sorted { $0.updatedAt > $1.updatedAt }
            if !others.isEmpty {
                thoughtSectionHeading("会・サイトで出たお題", symbol: "text.bubble", count: others.count)
                ForEach(others.prefix(50)) { note in noteRow(note) }
            }
        }
        let free = store.notes.filter { $0.kind == .free && thoughtSearchMatches($0, event: eventFor($0), query: promptSearch) }
            .sorted { $0.updatedAt > $1.updatedAt }
        if !free.isEmpty {
            thoughtSectionHeading("自由メモ", symbol: "square.and.pencil", count: free.count)
            ForEach(free) { note in noteRow(note) }
        }
    }

    @ViewBuilder private func longContent(now: Date) -> some View {
        let postings = activePostingGroups(now: now)
        let activeIDs = Set(postings.flatMap { $0.notes.map(\.id) })
        let matched = formatNotes(.onlineLong).filter { !activeIDs.contains($0.id) && thoughtSearchMatches($0, event: eventFor($0), query: answerSearch) }
        // 0.23：履歴は並びを選べる（参加していないお題は下に分けたまま）。
        let history = giriParticipationOrdered(giriSortedThoughtHistory(matched, order: GiriThoughtHistoryOrder(rawValue: historyOrder) ?? .newest) { thoughtNoteDate($0, event: eventFor($0)) })
        thoughtSectionHeading("投稿中のお題", symbol: "clock", count: postings.reduce(0) { $0 + max(1, $1.notes.count) })
        if postings.isEmpty {
            emptyCard("現在投稿中のお題はありません", symbol: "text.bubble")
        }
        ForEach(postings) { posting in
            postingGroup(posting, now: now)
        }
        historyHeading(count: history.count)
        if history.isEmpty {
            emptyCard(answerSearch.isEmpty ? "回答の記録がありません" : "該当する記録がありません", symbol: "text.bubble")
        }
        ForEach(history) { note in noteRow(note) }
    }

    /// 生・短考・スプシ系：会ごとにお題をまとめ、会に紐付けていない記録は下に出す。
    @ViewBuilder private var formatContent: some View {
        if answerSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let events = eventsWithNotes(selectedFormat)
            thoughtSectionHeading("会ごとのお題", symbol: "calendar", count: events.count)
            if events.isEmpty {
                emptyCard("お題の記録がありません", symbol: "text.bubble")
            }
            ForEach(events) { event in
                NavigationLink(value: GiriThoughtDestination.event(event.id)) { GiriThoughtEventCard(event: event) }
                    .buttonStyle(.plain).thoughtCardRow()
            }
            let loose = formatNotes(selectedFormat).filter { eventFor($0) == nil }
            if !loose.isEmpty {
                thoughtSectionHeading("会に紐付けていないお題", symbol: "tray", count: loose.count)
                ForEach(loose) { note in noteRow(note) }
            }
        } else {
            let matches = formatNotes(selectedFormat).filter { thoughtSearchMatches($0, event: eventFor($0), query: answerSearch) }
            thoughtSectionHeading("検索結果", symbol: "magnifyingglass", count: matches.count)
            if matches.isEmpty {
                emptyCard("該当する記録がありません", symbol: "text.bubble")
            }
            ForEach(matches) { note in noteRow(note) }
        }
    }

    /// 履歴の見出し：件数の左に、並びを選ぶアイコンのプルダウン。
    private func historyHeading(count: Int) -> some View {
        HStack(spacing: 10) {
            AppCardSectionTitle(title: "履歴", systemImage: "text.bubble", accentColor: AppSectionAccent.memo)
            Spacer(minLength: 8)
            Menu {
                Picker("並び", selection: $historyOrder) {
                    ForEach(GiriThoughtHistoryOrder.allCases) { Text($0.title).tag($0.rawValue) }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accentActionColor)
                    .frame(width: 32, height: 28)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("履歴の並び（\((GiriThoughtHistoryOrder(rawValue: historyOrder) ?? .newest).title)）")
            Text("\(count)件").font(.caption).foregroundStyle(.secondary)
        }.padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 8)
    }

    private func eventsWithNotes(_ format: EventFormat) -> [GiriEvent] {
        let ids = Set(store.notes.filter { $0.kind == .answers }.compactMap(\.eventId))
        return store.events.filter { ids.contains($0.id) && $0.eventFormat == format }
            .sorted { thoughtEventDate($0) > thoughtEventDate($1) }
    }

    private func noteRow(_ note: ThoughtNote) -> some View {
        Button { path.append(.note(note.id)) } label: {
            GiriThoughtCard(note: note, event: eventFor(note))
        }
        .buttonStyle(.plain).thoughtCardRow()
        .contextMenu { noteMenu(note) }
    }

    private func activePostingGroups(now: Date) -> [ThoughtPostingGroup] {
        store.events.filter { $0.eventFormat == .onlineLong && $0.isActualParticipant }.flatMap { event in
            event.effectiveRounds.filter { $0.isSubmissionOpen(now) }.compactMap { round -> ThoughtPostingGroup? in
                let notes = giriAnswerPrompts(in: store.notes, eventID: event.id, roundID: round.id)
                let matches = notes.filter { thoughtSearchMatches($0, event: event, query: answerSearch) }
                if matches.isEmpty && !answerSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
                return ThoughtPostingGroup(event: event, round: round, notes: matches)
            }
        }.sorted { ($0.round.submissionEnd ?? .distantFuture) < ($1.round.submissionEnd ?? .distantFuture) }
    }

    @ViewBuilder private func postingGroup(_ posting: ThoughtPostingGroup, now: Date) -> some View {
        if posting.notes.isEmpty {
            // 0.35：お題がまだない回は、お題を入れる画面を開く（保存したらお題/回答の画面へ）。
            Button {
                creating = GiriThoughtCreation(kind: .answers, eventID: posting.event.id, roundID: posting.round.id,
                                               format: posting.event.eventFormat, opensNote: true)
            } label: {
                GiriListCard(accentColor: GiriEventPresentation.cardAccent(posting.event)) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            GiriListBadge(text: posting.event.meetingTitle, color: GiriBadgeColors.meeting(posting.event))
                            Text(posting.event.title).font(.headline).foregroundStyle(.primary)
                        }
                        Text(thoughtRoundLabel(event: posting.event, round: posting.round)).font(.subheadline).foregroundStyle(.secondary)
                        HStack {
                            Text("投稿中").font(.subheadline.weight(.semibold)).foregroundStyle(AppSectionAccent.artist)
                            if let end = posting.round.submissionEnd {
                                Text("投稿締切 " + GiriDateText.compactDateTime(end)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Label("お題を入れる", systemImage: "plus.circle").font(.subheadline).foregroundStyle(accentActionColor)
                    }.padding(.trailing, 18)
                }
            }.buttonStyle(.plain).thoughtCardRow()
        } else {
            ForEach(posting.notes) { note in
                Button { path.append(.note(note.id)) } label: { GiriThoughtCard(note: note, event: posting.event) }
                    .buttonStyle(.plain).thoughtCardRow()
                    .contextMenu { noteMenu(note) }
            }
        }
    }

    @ViewBuilder private func noteMenu(_ note: ThoughtNote) -> some View {
        GiriPromptCopyButton(note: note)
        Button("編集", systemImage: "pencil") { editing = note }
        if note.kind == .prompts {
            Button(note.isStarred ? "優先を外す" : "優先にする", systemImage: note.isStarred ? "star.slash" : "star") {
                var changed = note; changed.isStarred.toggle(); changed.updatedAt = Date()
                store.run { try store.saveNote(changed) }
            }
            if note.hasLegacyUseOnly {
                Button("未使用に戻す", systemImage: "arrow.uturn.backward") {
                    var changed = note; changed.used = false; changed.updatedAt = Date()
                    store.run { try store.saveNote(changed) }
                }
            }
        } else if note.kind == .answers {
            GiriThoughtShareActions(note: note, event: eventFor(note))
        }
        Button("削除", systemImage: "trash", role: .destructive) { deleteCandidate = note }
    }

    private func emptyCard(_ title: String, symbol: String) -> some View {
        CenteredEmptyMessage(systemImage: symbol, title: title)
            .frame(maxWidth: .infinity, minHeight: 108)
            .appTintedCard(accentColor: AppSectionAccent.memo)
            .thoughtCardRow()
    }
}

/// 0.37：お題作成モードのまとめて操作で開くシート。
private enum GiriPromptBulkSheet: String, Identifiable {
    case tags, event, provision
    var id: String { rawValue }
}

private struct ThoughtPostingGroup: Identifiable {
    let event: GiriEvent
    let round: EventRound
    let notes: [ThoughtNote]
    var id: String { event.id + ":" + round.id }
}

private func thoughtSectionHeading(_ title: String, symbol: String, count: Int) -> some View {
    HStack(spacing: 10) {
        AppCardSectionTitle(title: title, systemImage: symbol, accentColor: AppSectionAccent.memo)
        Spacer(minLength: 8)
        Text("\(count)件").font(.caption).foregroundStyle(.secondary)
    }.padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 8)
}

private extension View {
    func thoughtCardRow() -> some View {
        self.padding(.horizontal, 18).padding(.vertical, 6)
    }
}

/// Latest cycles first. Affiliation and result are each cycle's snapshot.
@MainActor
struct GiriThoughtsForSite: View {
    @EnvironmentObject private var store: GiriStore
    let siteID: String
    @State private var search = ""
    private var site: OnlineSite? { store.onlineSites.first { $0.id == siteID } }
    private var cycles: [GiriEvent] {
        store.events.filter { event in
            guard event.onlineSiteId == siteID &&
                (event.isActualParticipant || store.notes.contains(where: { $0.eventId == event.id })) else { return false }
            let text = [event.title, event.affiliation, event.cycleResult, event.block].joined(separator: " ")
            return search.isEmpty || text.localizedStandardContains(search) || store.notes.contains {
                $0.eventId == event.id && thoughtSearchMatches($0, event: event, query: search)
            }
        }.sorted { thoughtEventDate($0) > thoughtEventDate($1) }
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                AppSearchField(text: $search, placeholder: "所属・結果・お題・回答を検索")
                    .padding(.horizontal, 18).padding(.vertical, 8)
                if cycles.isEmpty {
                    CenteredEmptyMessage(systemImage: "globe", title: "回答の記録がありません")
                        .frame(maxWidth: .infinity, minHeight: 108)
                }
                ForEach(cycles) { event in
                    NavigationLink(value: GiriThoughtDestination.event(event.id)) { GiriThoughtEventCard(event: event) }
                        .buttonStyle(.plain).thoughtCardRow()
                }
            }.padding(.bottom, 24)
        }.background(appBackgroundColor).scrollDismissesKeyboard(.interactively)
            .navigationTitle(site?.name ?? "サイトの回答")
            .navigationBarTitleDisplayMode(.inline).giriNavigationBarStyle()
    }
}

private struct ThoughtStageGroup: Identifiable {
    let id: String
    let title: String
    let notes: [ThoughtNote]
}

/// 会のお題一覧。ネットは回（投稿期間）ごと、生・スプシ系などは大会の段階ごとにお題を並べる。
@MainActor
struct GiriThoughtsForEvent: View {
    @EnvironmentObject private var store: GiriStore
    @EnvironmentObject private var navigation: GiriNavigation
    let eventID: String
    @State private var createdID: String?
    @State private var creating: GiriThoughtCreation?
    @State private var bulkAdding = false
    @State private var search = ""
    private var event: GiriEvent? { store.events.first { $0.id == eventID } }
    private var notes: [ThoughtNote] {
        store.notes.filter { $0.eventId == eventID && $0.kind != .prompts && thoughtSearchMatches($0, event: event, query: search) }
            .sorted { $0.createdAt < $1.createdAt }
    }
    private var rounds: [EventRound] {
        (event?.effectiveRounds ?? []).sorted {
            ($0.submissionStart ?? $0.votingEnd ?? .distantPast) > ($1.submissionStart ?? $1.votingEnd ?? .distantPast)
        }
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let event {
                    header(event).thoughtCardRow()
                    AppSearchField(text: $search, placeholder: "お題・回答・回答者・作題者を検索")
                        .padding(.horizontal, 18).padding(.vertical, 8)
                    if event.eventFormat.hasOnlineRounds && !rounds.isEmpty {
                        onlineContent(event)
                    } else {
                        let groups = stageGroups(event)
                        if groups.isEmpty {
                            CenteredEmptyMessage(systemImage: "text.bubble", title: search.isEmpty ? "お題の記録がありません" : "該当する記録がありません")
                                .frame(maxWidth: .infinity, minHeight: 108)
                                .appTintedCard(accentColor: AppSectionAccent.memo)
                                .thoughtCardRow()
                        }
                        ForEach(groups) { group in
                            thoughtSectionHeading(group.title, symbol: "flag", count: group.notes.count)
                            ForEach(Array(group.notes.enumerated()), id: \.element.id) { index, note in
                                NavigationLink(value: GiriThoughtDestination.note(note.id)) {
                                    GiriThoughtCard(note: note, event: event, number: index + 1)
                                }.buttonStyle(.plain).thoughtCardRow()
                            }
                        }
                    }
                    Button {
                        let roundID = event.eventFormat.hasOnlineRounds ? thoughtNewestRound(event)?.id : nil
                        creating = GiriThoughtCreation(kind: .answers, eventID: eventID, roundID: roundID, format: event.eventFormat)
                    } label: {
                        Label("お題を追加", systemImage: "plus.circle").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain).foregroundStyle(accentActionColor)
                    .padding(14).appTintedCard(accentColor: AppSectionAccent.memo).thoughtCardRow()
                    Button { bulkAdding = true } label: {
                        Label("会のお題をまとめて入れる", systemImage: "list.bullet.rectangle").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain).foregroundStyle(accentActionColor)
                    .padding(14).appTintedCard(accentColor: AppSectionAccent.memo).thoughtCardRow()
                } else {
                    CenteredEmptyMessage(systemImage: "text.bubble", title: "この会は削除されています")
                }
            }.padding(.bottom, 24)
        }
        .background(appBackgroundColor).scrollDismissesKeyboard(.interactively)
        .navigationTitle("お題/回答").navigationBarTitleDisplayMode(.inline)
        .giriNavigationBarStyle()
        .sheet(item: $creating, onDismiss: {
            if let id = createdID { createdID = nil; navigation.openThought(noteID: id) }
        }) { request in
            NavigationStack {
                GiriThoughtEditor(kind: request.kind, eventID: request.eventID, roundID: request.roundID,
                                  resultStageID: request.resultStageID, preferredFormat: request.format,
                                  onCreated: request.opensNote ? { createdID = $0 } : nil)
            }
        }
        .sheet(isPresented: $bulkAdding) { NavigationStack { GiriBulkPromptEditor(eventID: eventID) } }
    }

    private func header(_ event: GiriEvent) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            AppCardSectionTitle(title: event.title, systemImage: thoughtFormatSymbol(event.eventFormat), accentColor: GiriEventPresentation.accent(event))
            HStack(spacing: 8) {
                Text(event.eventFormat.title)
                if let date = GiriEventPresentation.date(event) { Text(GiriDateText.day(date, compact: true)) }
            }.font(.subheadline).foregroundStyle(.secondary)
            if !event.hashtag.isEmpty {
                Text("#" + event.hashtag).font(.subheadline.weight(.semibold)).foregroundStyle(accentActionColor).textSelection(.enabled)
            }
            if event.meetingType == .tournament {
                let summary = event.resultProgressSummary
                if !summary.isEmpty { Text(summary).font(.subheadline.weight(.semibold)).foregroundStyle(AppSectionAccent.ticket) }
            }
            if !event.affiliation.isEmpty { LabeledContent("所属", value: event.affiliation) }
            if !event.cycleResult.isEmpty { LabeledContent("結果", value: event.cycleResult) }
            if let rank = event.cyclePlacement { LabeledContent("順位", value: "\(rank)位") }
        }
        .padding(14).appTintedCard(accentColor: GiriEventPresentation.accent(event))
    }

    @ViewBuilder private func onlineContent(_ event: GiriEvent) -> some View {
        let matching = rounds.filter { round in
            search.isEmpty || round.name.localizedStandardContains(search) || notes.contains { thoughtMatches($0, eventID: eventID, roundID: round.id) }
        }
        ForEach(matching) { round in
            // 0.35：お題が1つの回はお題/回答の画面、ない回はお題を入れる画面、2つ以上はその回のお題の一覧。
            let roundNotes = giriAnswerPrompts(in: store.notes, eventID: eventID, roundID: round.id)
            if roundNotes.isEmpty {
                Button { creating = GiriThoughtCreation(kind: .answers, eventID: eventID, roundID: round.id, format: event.eventFormat, opensNote: true) } label: {
                    GiriThoughtRoundCard(event: event, round: round)
                }.buttonStyle(.plain).thoughtCardRow()
            } else {
                NavigationLink(value: roundNotes.count == 1 ? GiriThoughtDestination.note(roundNotes[0].id) : GiriThoughtDestination.round(eventID: eventID, roundID: round.id)) {
                    GiriThoughtRoundCard(event: event, round: round)
                }.buttonStyle(.plain).thoughtCardRow()
            }
        }
        let loose = notes.filter { note in note.roundId == nil || !rounds.contains { $0.id == note.roundId } }
        ForEach(loose) { note in
            NavigationLink(value: GiriThoughtDestination.note(note.id)) { GiriThoughtCard(note: note, event: event) }
                .buttonStyle(.plain).thoughtCardRow()
        }
    }

    private func stageGroups(_ event: GiriEvent) -> [ThoughtStageGroup] {
        // 参加していないお題（参加していないブロックのお題など）は、いちばん下にまとめる。
        let all = notes.filter(\.isParticipatingPrompt)
        let notJoined = notes.filter { !$0.isParticipatingPrompt }
        let stages = event.stageResults
        var groups: [ThoughtStageGroup] = stages.compactMap { stage in
            let items = all.filter { $0.resultStageId == stage.id }
            return items.isEmpty ? nil : ThoughtStageGroup(id: stage.id, title: stage.name.isEmpty ? "段階" : stage.name, notes: items)
        }
        let known = Set(stages.map(\.id))
        let rest = all.filter { note in note.resultStageId.map { !known.contains($0) } ?? true }
        if !rest.isEmpty {
            groups.append(ThoughtStageGroup(id: "none", title: stages.isEmpty ? "お題" : "段階を選んでいないお題", notes: rest))
        }
        if !notJoined.isEmpty {
            groups.append(ThoughtStageGroup(id: "not-joined", title: "参加していないお題", notes: notJoined))
        }
        return groups
    }
}

enum GiriThoughtPersonRole { case answerer, author }

/// プレイヤー詳細から開く「好きな回答」（その人のツボ）と「作ったお題」。
@MainActor
struct GiriThoughtsForPerson: View {
    @EnvironmentObject private var store: GiriStore
    let name: String
    let role: GiriThoughtPersonRole
    @State private var search = ""
    private var key: String { playerSearchKey(name) }
    private var notes: [ThoughtNote] {
        store.notes.filter { note in
            let matches = role == .author ? playerSearchKey(note.promptAuthor) == key
                : note.otherAnswerRecords.contains { playerSearchKey($0.answerer) == key }
            return matches && thoughtSearchMatches(note, event: store.events.first { $0.id == note.eventId }, query: search)
        }.sorted { $0.updatedAt > $1.updatedAt }
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                AppSearchField(text: $search, placeholder: "お題・回答・会を検索")
                    .padding(.horizontal, 18).padding(.vertical, 8)
                let values = notes
                if values.isEmpty {
                    CenteredEmptyMessage(systemImage: role == .author ? "lightbulb" : "text.bubble",
                                         title: search.isEmpty ? (role == .author ? "作ったお題の記録がありません" : "好きな回答の記録がありません") : "該当する記録がありません")
                        .frame(maxWidth: .infinity, minHeight: 108)
                        .appTintedCard(accentColor: AppSectionAccent.memo)
                        .thoughtCardRow()
                }
                ForEach(values) { note in
                    NavigationLink(value: GiriThoughtDestination.note(note.id)) {
                        if role == .author {
                            GiriThoughtCard(note: note, event: store.events.first { $0.id == note.eventId })
                        } else {
                            answerCard(note)
                        }
                    }.buttonStyle(.plain).thoughtCardRow()
                }
            }.padding(.bottom, 24)
        }
        .background(appBackgroundColor).scrollDismissesKeyboard(.interactively)
        .navigationTitle(role == .author ? "\(name)の作ったお題" : "\(name)の回答")
        .navigationBarTitleDisplayMode(.inline)
        .giriNavigationBarStyle()
    }

    private func answerCard(_ note: ThoughtNote) -> some View {
        let records = note.otherAnswerRecords.filter { playerSearchKey($0.answerer) == key }
        let event = store.events.first { $0.id == note.eventId }
        return GiriListCard(accentColor: AppSectionAccent.favorite) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(records) { record in
                    Text("「\(record.text)」").font(.headline).foregroundStyle(.primary).lineLimit(4)
                }
                Text(thoughtTitle(note)).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                if let event { Text(event.title).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 18)
        }
    }
}

private struct GiriThoughtEventCard: View {
    @EnvironmentObject private var store: GiriStore
    let event: GiriEvent
    var body: some View {
        let notes = store.notes.filter { $0.eventId == event.id && $0.kind == .answers }
        let own = notes.reduce(0) { $0 + $1.ownAnswerRecords.count }
        let tsubo = notes.reduce(0) { $0 + $1.otherAnswerRecords.count }
        GiriListCard(accentColor: GiriEventPresentation.cardAccent(event)) {
            VStack(alignment: .leading, spacing: 6) {
                Text(GiriDateText.day(thoughtEventDate(event))).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                HStack {
                    Text(event.title).font(.headline).foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    if event.eventFormat.hasOnlineRounds {
                        Text(thoughtPhase(event: event, round: thoughtNewestRound(event))).font(.caption.weight(.semibold)).foregroundStyle(AppSectionAccent.artist)
                    }
                }
                let cycleLabels = [event.siteSeason, event.siteCycleNumber.map { "第\($0)回" } ?? "", event.affiliation].filter { !$0.isEmpty }
                if !cycleLabels.isEmpty { Text(cycleLabels.joined(separator: "・")).font(.subheadline).foregroundStyle(.secondary) }
                if event.meetingType == .tournament {
                    let summary = event.resultProgressSummary
                    if !summary.isEmpty { Text(summary).font(.subheadline.weight(.semibold)).foregroundStyle(AppSectionAccent.ticket) }
                }
                if !event.cycleResult.isEmpty { Text(event.cycleResult).font(.subheadline).foregroundStyle(.secondary) }
                if let rank = event.cyclePlacement { Text("\(rank)位").font(.subheadline.weight(.semibold)).foregroundStyle(AppSectionAccent.ticket) }
                if !event.hashtag.isEmpty { Text("#" + event.hashtag).font(.caption).foregroundStyle(.secondary) }
                Text("お題\(notes.count)題・自分の回答\(own)件・他人の回答\(tsubo)件").font(.caption).foregroundStyle(.secondary)
            }.padding(.trailing, 18)
        }
    }
}

private struct GiriThoughtRoundCard: View {
    @EnvironmentObject private var store: GiriStore
    let event: GiriEvent
    let round: EventRound
    var body: some View {
        GiriListCard(accentColor: GiriEventPresentation.cardAccent(event)) {
            VStack(alignment: .leading, spacing: 6) {
                Text(thoughtRoundLabel(event: event, round: round)).font(.headline).foregroundStyle(.primary)
                Text(thoughtPhase(event: event, round: round)).font(.subheadline.weight(.semibold)).foregroundStyle(AppSectionAccent.artist)
                if let end = round.votingEnd ?? round.submissionEnd {
                    Text("締切 \(GiriDateText.dateTime(end))").font(.caption).foregroundStyle(.secondary)
                }
                let notes = store.notes.filter { $0.kind == .answers && thoughtMatches($0, eventID: event.id, roundID: round.id) }
                Text("\(notes.count)題").font(.caption).foregroundStyle(.secondary)
                if let result = event.tournamentResult?.stages.last(where: { $0.roundId == round.id || ($0.roundId == nil && $0.stageId == round.effectiveStageId) }) {
                    Text(thoughtStageSummary(result)).font(.caption.weight(.medium)).foregroundStyle(AppSectionAccent.ticket)
                }
            }.padding(.trailing, 18)
        }
    }
}

@MainActor
struct GiriRoundWorkspace: View {
    @EnvironmentObject private var store: GiriStore
    let eventID: String
    let roundID: String
    var body: some View {
        Form { GiriRoundWorkspaceSections(eventID: eventID, roundID: roundID) }
            .appEditorFormStyle().navigationTitle("お題/回答")
            .navigationBarTitleDisplayMode(.inline).giriNavigationBarStyle()
    }
}

/// 「追加」は必ず新規。閉じるまでは元の画面に留まり、保存できた時だけ回答画面へ移る。
struct GiriAddPromptButton: View {
    @EnvironmentObject private var navigation: GiriNavigation
    let event: GiriEvent
    let roundID: String?
    var title = "お題を追加"
    var source = "round"
    @State private var showingEditor = false
    @State private var createdID: String?

    var body: some View {
        Button(title, systemImage: "plus.circle") { showingEditor = true }
            .accessibilityIdentifier("thought.add.\(source).\(event.id)")
            .buttonStyle(.borderless).tint(accentActionColor)
            .sheet(isPresented: $showingEditor, onDismiss: {
                if let id = createdID { createdID = nil; navigation.openThought(noteID: id) }
            }) {
                NavigationStack {
                    GiriThoughtEditor(kind: .answers, eventID: event.id, roundID: roundID,
                                      preferredFormat: event.eventFormat, onCreated: { createdID = $0 })
                }
            }
    }
}

struct GiriRoundPromptActions: View {
    @EnvironmentObject private var store: GiriStore
    @EnvironmentObject private var navigation: GiriNavigation
    let event: GiriEvent
    let roundID: String?
    var fromNote = false

    var body: some View {
        let count = giriAnswerPrompts(in: store.notes, eventID: event.id, roundID: roundID).count
        HStack(spacing: 14) { actions(count) }
            .buttonStyle(.borderless).tint(accentActionColor)
    }

    @ViewBuilder private func actions(_ count: Int) -> some View {
        if count > 1 || (count == 1 && !fromNote) {
            Button {
                navigation.openPrompt(eventID: event.id, roundID: roundID)
            } label: {
                Label(count == 1 ? "お題/回答を開く" : "この回のお題（\(count)件）", systemImage: count == 1 ? "lightbulb" : "list.bullet")
            }
            .accessibilityIdentifier("thought.open.\(event.id)")
        }
        GiriAddPromptButton(event: event, roundID: roundID, title: fromNote ? "この回にお題を追加" : "お題を追加")
    }
}

/// The period and its prompt cards are kept in the Thinking tab.
@MainActor
struct GiriRoundWorkspaceSections: View {
    @EnvironmentObject private var store: GiriStore
    @EnvironmentObject private var navigation: GiriNavigation
    let eventID: String
    let roundID: String
    @State private var editing: ThoughtNote?
    @State private var bulkAdding = false
    @State private var deleteCandidate: ThoughtNote?
    private var event: GiriEvent? { store.events.first { $0.id == eventID } }
    private var round: EventRound? { event?.effectiveRounds.first { $0.id == roundID } }
    var body: some View {
        let notes = giriAnswerPrompts(in: store.notes, eventID: eventID, roundID: roundID)
        Group {
            periodSection
            Section {
                AppCardSectionTitle(title: "この回のお題（\(notes.count)件）", systemImage: "lightbulb", accentColor: AppSectionAccent.memo)
                    .listRowSeparator(.hidden)
                if let event, round != nil {
                    GiriAddPromptButton(event: event, roundID: roundID)
                    Button("お題をまとめて入れる", systemImage: "list.bullet.rectangle") { bulkAdding = true }
                        .tint(accentActionColor)
                }
                ForEach(notes) { note in
                    NavigationLink(value: GiriThoughtDestination.note(note.id)) {
                        promptLabel(note)
                    }
                    .accessibilityIdentifier("round.prompt.\(note.id)")
                    .contextMenu {
                        GiriPromptCopyButton(note: note)
                        Button("編集", systemImage: "pencil") { editing = note }
                        Button("削除", systemImage: "trash", role: .destructive) { deleteCandidate = note }
                    }
                }
            }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
        }
        .sheet(item: $editing) { note in NavigationStack { GiriThoughtEditor(note: note) } }
        .sheet(isPresented: $bulkAdding) { NavigationStack { GiriBulkPromptEditor(eventID: eventID, roundID: roundID) } }
        .giriDeleteAlert("お題と回答を削除しますか？",
                         isPresented: Binding(get: { deleteCandidate != nil }, set: { if !$0 { deleteCandidate = nil } }),
                         message: deleteCandidate.map { "「\(thoughtTitle($0))」を削除します。" } ?? "") {
            guard let note = deleteCandidate else { return }
            store.run { try store.deleteNote(note.id); playLiveStairDeleteFeedback() }
            deleteCandidate = nil
        }
    }
    private func promptLabel(_ note: ThoughtNote) -> some View {
        HStack(spacing: 10) {
            if !note.imageDataBase64.isEmpty {
                GiriThoughtImage(base64: note.imageDataBase64).frame(width: 56, height: 56)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(thoughtTitle(note)).font(.body.weight(.semibold)).lineLimit(3)
                let submitted = note.submittedAnswers.count
                let status = note.isParticipatingPrompt ? "回答案 \(note.ownAnswerRecords.count)件" : "参加していないお題"
                Text("\(status)・提出 \(submitted)件").font(.caption).foregroundStyle(.secondary)
                if let text = note.submittedAnswers.first?.text { Text(text).font(.subheadline).lineLimit(2) }
            }
        }
    }

    private var periodSection: some View {
        Section {
            AppCardSectionTitle(title: event?.title ?? "削除された会", systemImage: "globe", accentColor: AppSectionAccent.artist)
                .listRowSeparator(.hidden)
            if let event, let round {
                HStack(alignment: .firstTextBaseline) {
                    Text(thoughtRoundLabel(event: event, round: round)).font(.subheadline.weight(.semibold))
                    Spacer(minLength: 8)
                    NavigationLink { GiriRoundEditor(eventID: eventID, round: round) } label: { Image(systemName: "pencil") }
                        .accessibilityLabel("日程を編集")
                }
                GiriThoughtScheduleDisclosure(event: event, round: round)
                if event.meetingType == .tournament {
                    Button { navigation.openResultEntry(eventID, roundID: roundID) } label: { Label("この回の結果", systemImage: "trophy") }
                        .tint(accentActionColor)
                }
            } else {
                Text("日程は削除されています。保存したお題と回答は残っています。").font(.subheadline).foregroundStyle(.secondary)
            }
        }.appSectionCardStyle(accentColor: AppSectionAccent.artist)
    }
}

@MainActor
private struct GiriThoughtNotePage: View {
    @EnvironmentObject private var store: GiriStore
    @Environment(\.dismiss) private var dismiss
    let noteID: String
    @State private var editing = false
    @State private var deleting = false
    /// 0.17：回答の欄のタブ（自分の回答・他人の回答）。
    @State private var mode: GiriAnswerMode = .own
    /// 0.18：お題を上に固定して、見ながら回答を考える。
    @State private var pinned = false
    private var note: ThoughtNote? { store.notes.first { $0.id == noteID } }
    private var event: GiriEvent? { store.events.first { $0.id == note?.eventId } }
    var body: some View {
        ScrollViewReader { proxy in
            pageForm.environment(\.giriRevealPosting, { proxy.scrollTo(giriPostingFormID, anchor: .bottom) })
        }
        .navigationTitle(note?.kind == .prompts ? "お題" : note?.kind == .free ? "メモ" : "お題/回答")
    }

    private var pageForm: some View {
        Form {
            if let note {
                // 固定している時は、締切などの会の情報は出さない。
                if !pinned && !note.isOwnPrompt { contextSection(note) }
                if note.kind == .answers || note.isOwnPrompt {
                    GiriNoteSections(note: note, event: event, mode: $mode, pinned: $pinned)
                } else {
                    Section { GiriThoughtNoteRows(note: note, event: event, onEdit: { editing = true }) }
                        .appSectionCardStyle(accentColor: AppSectionAccent.memo)
                }
            } else {
                CenteredEmptyMessage(systemImage: "text.bubble", title: "このメモは削除されています")
            }
        }
        .appEditorFormStyle()
        .safeAreaInset(edge: .top, spacing: 0) {
            if pinned, let note { GiriPinnedPrompt(note: note) { withAnimation { pinned = false } } }
        }
        .navigationBarTitleDisplayMode(.inline)
        .giriNavigationBarStyle()
        .toolbar {
            if let note {
                // LiveDetailView と同じ並び：共有 → 削除 → 編集
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if note.kind == .answers {
                        Menu { GiriThoughtShareActions(note: note, event: event) } label: {
                            Image(systemName: "square.and.arrow.up").foregroundStyle(accentActionColor)
                        }
                        .accessibilityLabel("お題・回答を共有")
                    }
                    Button(role: .destructive) { deleting = true } label: {
                        Image(systemName: "trash").foregroundStyle(accentActionColor)
                    }
                    .accessibilityLabel("削除")
                    Button("編集") { editing = true }
                }
            }
        }
        .sheet(isPresented: $editing) {
            if let note { NavigationStack { GiriThoughtEditor(note: note) } }
        }
        .giriDeleteAlert(note.map(thoughtDeleteTitle) ?? "削除しますか？", isPresented: $deleting,
                         message: "「\(note.map(thoughtTitle) ?? "")」を削除します。" + (note.map(giriPromptRecordsDeleteNote) ?? "")) {
            store.run {
                try store.deleteNote(noteID)
                playLiveStairDeleteFeedback()
                dismiss()
            }
        }
    }

    /// 大会は「この大会の」、ネット大喜利の通常のサイトは「このサイトの」、それ以外は「この会の」お題一覧。
    @ViewBuilder private func listLink(_ event: GiriEvent) -> some View {
        if event.meetingType == .tournament {
            NavigationLink(value: GiriThoughtDestination.event(event.id)) { listLabel("この大会のお題一覧") }
        } else if let siteID = event.onlineSiteId, event.eventFormat.hasOnlineRounds {
            NavigationLink(value: GiriThoughtDestination.site(siteID)) { listLabel("このサイトのお題一覧") }
        } else {
            NavigationLink(value: GiriThoughtDestination.event(event.id)) { listLabel("この会のお題一覧") }
        }
    }

    private func listLabel(_ title: String) -> some View {
        Label { Text(title).foregroundStyle(.primary) } icon: { Image(systemName: "list.bullet").foregroundStyle(accentActionColor) }
    }

    @ViewBuilder private func contextSection(_ note: ThoughtNote) -> some View {
        if let event {
            Section {
                AppCardSectionTitle(title: event.title, systemImage: thoughtFormatSymbol(event.eventFormat), accentColor: AppSectionAccent.artist)
                    .listRowSeparator(.hidden)
                if let round = event.effectiveRounds.first(where: { $0.id == (note.roundId ?? "legacy") }), event.eventFormat.hasOnlineRounds {
                    Text(thoughtRoundLabel(event: event, round: round)).font(.subheadline.weight(.semibold))
                    GiriThoughtScheduleDisclosure(event: event, round: round)
                    GiriRoundPromptActions(event: event, roundID: round.id, fromNote: true)
                } else if let stage = event.stageResults.first(where: { $0.id == note.resultStageId }) {
                    Text(stage.name).font(.subheadline.weight(.semibold))
                    let detail = [stage.group, stage.lineup, stage.judging].filter { !$0.isEmpty }
                    if !detail.isEmpty { Text(detail.joined(separator: "・")).font(.caption).foregroundStyle(.secondary) }
                } else if let date = GiriEventPresentation.date(event) {
                    Text(GiriDateText.day(date)).font(.subheadline).foregroundStyle(.secondary)
                }
                listLink(event)
            }.appSectionCardStyle(accentColor: AppSectionAccent.artist)
        }
    }
}

/// 0.39：集計の元のお題/回答の一覧でも使う。
struct GiriThoughtCard: View {
    let note: ThoughtNote
    let event: GiriEvent?
    var number: Int? = nil
    /// 0.35：会のお題は、一覧のカードと同じく会の種類（大会・通常・企画など）の色にする。会のないお題・メモはメモの色。
    private var accent: Color {
        guard note.kind == .answers, let event else { return AppSectionAccent.memo }
        return GiriEventPresentation.cardAccent(event)
    }
    var body: some View {
        GiriListCard(accentColor: accent) {
            // 0.23：画像のお題は、画像の横にお題だけを置き、会・状況・回答は画像の下から左詰めで出す。
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 12) {
                    if let image = thoughtUIImage(note) {
                        Image(uiImage: image).resizable().scaledToFill().frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        if let number { Text("お題\(number)").font(.caption.weight(.semibold)).foregroundStyle(AppSectionAccent.memo) }
                        if note.kind == .answers && !note.isParticipatingPrompt {
                            Text("参加していないお題").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(Color.secondary.opacity(0.12)))
                        }
                        Text(thoughtTitle(note)).font(.headline).foregroundStyle(.primary).lineLimit(3)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 6) {
                    if note.kind == .prompts {
                        // 0.37：優先・完成状態・使用（回数・予定）・提供・タグ。
                        GiriPromptStatusLine(note: note)
                        if let event { Text(event.title).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    } else if note.kind == .free {
                        if !note.body.isEmpty { Text(note.body).font(.subheadline).foregroundStyle(.secondary).lineLimit(3) }
                    } else {
                        answerSummary
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.trailing, 18)
        }
    }

    @ViewBuilder private var answerSummary: some View {
        if let event, number == nil {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                GiriListBadge(text: event.meetingTitle, color: GiriBadgeColors.meeting(event))
                Text(event.title + thoughtPlaceLabel(note, event: event)).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            if event.eventFormat == .onlineLong, let round = thoughtRound(note, event: event) {
                // 0.23：状況の横に、その状況の締切（年と、投稿・投票のどちらの締切か）を1行で出す。
                let phase = thoughtPhase(event: event, round: round)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(phase).font(.subheadline.weight(.semibold)).foregroundStyle(AppSectionAccent.artist)
                    if let deadline = thoughtPhaseDeadline(phase: phase, round: round) {
                        Text(deadline).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
            }
        }
        if !note.promptAuthor.isEmpty {
            Text("作題　" + thoughtAuthorText(note)).font(.caption).foregroundStyle(.secondary)
        }
        let own = note.ownAnswerRecords
        if let featured = own.first(where: \.isSubmitted) ?? own.first, featured.text != thoughtTitle(note) {
            if note.effectivePromptStyle == .fill {
                GiriFilledPromptText(prompt: note.prompt, answer: featured.text).font(.subheadline).lineLimit(3)
            } else {
                Text(featured.text).font(.subheadline).foregroundStyle(.primary).lineLimit(3)
            }
        }
        let others = note.otherAnswerRecords
        if let first = others.first {
            Text("\(first.answerer)「\(first.text)」").font(.subheadline).foregroundStyle(.primary).lineLimit(2)
        }
        Text("自分の回答\(own.count)件・他人の回答\(others.count)件").font(.caption).foregroundStyle(.secondary)
        let summary = thoughtResultSummary(note, event: event)
        if !summary.isEmpty { Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
    }
}

/// 押した時だけXの投稿画面・共有シートを開く（自動投稿はしない）。
/// お題の画像がある時は、画像と文を一緒に共有できる。
private struct GiriThoughtShareActions: View {
    let note: ThoughtNote
    let event: GiriEvent?
    var record: AnswerRecord? = nil
    var body: some View {
        let text = thoughtShareText(note, event: event, record: record)
        let imageText = thoughtShareText(note, event: event, record: record, includePrompt: false)
        if let url = thoughtTweetURL(note, event: event, record: record) {
            Link(destination: url) { Label("Xで投稿を作成", systemImage: "square.and.pencil") }
        }
        if let image = thoughtUIImage(note) {
            let picture = Image(uiImage: image)
            ShareLink(item: picture, message: Text(imageText), preview: SharePreview("お題の画像", image: picture)) {
                Label("お題の画像と共有", systemImage: "photo")
            }
        }
        ShareLink(item: text) {
            Label("文字で共有", systemImage: "square.and.arrow.up")
        }
    }
}

@MainActor
private struct GiriThoughtNoteRows: View {
    @EnvironmentObject private var store: GiriStore
    let note: ThoughtNote
    let event: GiriEvent?
    let onEdit: () -> Void
    /// 0.17：一覧（overview）・お題の欄・回答の欄（自分／他人のタブ）。
    var part: GiriNoteRowsPart = .overview
    /// 回答の欄のタブ（自分の回答・他人の回答）。
    var mode: Binding<GiriAnswerMode>? = nil
    /// 0.14：移動せずに足す回答（案）。
    @State private var newAnswer = ""
    @State private var newOtherAnswerer = ""
    @State private var newOtherAnswer = ""
    @FocusState private var addingAnswer: Bool
    @State private var pendingEditFocus: GiriAnswerMode?
    /// 自分の回答案と他人の回答の並びを別々に端末に残す。
    @AppStorage("giriAnswerOrder") private var answerOrder = GiriAnswerOrder.added.rawValue
    @AppStorage("giriOtherAnswerOrder") private var otherAnswerOrder = GiriAnswerOrder.added.rawValue
    @Environment(\.giriRevealPosting) private var revealPosting
    @State private var editingAnswerID: String?
    @State private var editingAnswerText = ""
    private var isLong: Bool { note.effectiveFormat(event: event) == .onlineLong }
    var body: some View {
        if part != .answers { promptRows }
        // 0.37：自分のお題（prompts）も、想定回答と他の人の回答を入れられる。
        if note.kind != .free {
            let own = note.ownAnswerRecords
            let others = note.otherAnswerRecords
            switch part {
            case .prompt:
                // 0.18：「このお題に参加」はお題の登録・編集で決める（この画面には出さない）。
                // 0.37：自分のお題は、お題の下に補足のメモを出す。
                if note.kind == .prompts && !note.body.isEmpty {
                    Text(note.body).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                }
            case .answers:
                Picker("回答", selection: modeBinding) {
                    ForEach(GiriAnswerMode.allCases) { Text($0 == .own && note.kind == .prompts ? "想定回答" : $0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)
                postingForm(for: modeBinding.wrappedValue)
                if modeBinding.wrappedValue == .own {
                    ownList(own)
                } else {
                    othersList(others)
                }
                if !note.memo.isEmpty {
                    Text(note.memo).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                }
            case .overview:
                if !note.isParticipatingPrompt {
                    Label("参加していないお題", systemImage: "eye.slash").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                ownList(own)
                othersList(others)
                if !note.memo.isEmpty {
                    Text(note.memo).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if !note.usesAnswerRecords && !note.body.isEmpty && !note.answers.isEmpty {
                    Text(note.body).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                } else if note.kind == .prompts && !note.body.isEmpty {
                    Text(note.body).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        } else if !note.body.isEmpty {
            Text(note.body).textSelection(.enabled)
        }
    }

    @ViewBuilder private var promptRows: some View {
        Text(part == .prompt ? giriCharacterWrapped(thoughtTitle(note)) : thoughtTitle(note)).font(.headline).textSelection(.enabled)
            // 一覧（overview）からの長押しの「編集」もここで開く。
            .sheet(isPresented: editingAnswerShown) { answerEditSheet }
        if !note.imageDataBase64.isEmpty {
            // 0.22：お題の画面では、固定してもしなくても同じ大きさで出す（一覧などはこれまでどおり）。
            if part == .prompt { GiriThoughtImage(base64: note.imageDataBase64).frame(maxHeight: giriPromptImageHeight) }
            else { GiriThoughtImage(base64: note.imageDataBase64) }
        }
        if !note.promptAuthor.isEmpty {
            HStack {
                Text("作題").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Text(thoughtAuthorText(note)).font(.subheadline.weight(.semibold))
            }
        }
    }

    private var modeBinding: Binding<GiriAnswerMode> { mode ?? .constant(.own) }

    private func answerListHeader(_ title: String, count: Int, selection: Binding<String>, own: Bool) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if count > 1 {
                let orders: [GiriAnswerOrder] = own ? GiriAnswerOrder.allCases : [.added, .newest]
                Menu {
                    Picker("並び", selection: selection) {
                        ForEach(orders) { Text($0.title).tag($0.rawValue) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accentActionColor)
                        .frame(width: 32, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("回答の並び（\((GiriAnswerOrder(rawValue: selection.wrappedValue) ?? .added).title)）")
                .accessibilityIdentifier(own ? "answers.order.own" : "answers.order.others")
            }
        }
    }

    @ViewBuilder private func ownList(_ own: [AnswerRecord]) -> some View {
        if !own.isEmpty {
            let title = note.kind == .prompts ? "想定回答" : isLong ? "回答案（出す回答に印）" : "自分の回答"
            answerListHeader(title, count: own.count, selection: $answerOrder, own: true)
        }
        ForEach(giriSortedAnswers(own, order: GiriAnswerOrder(rawValue: answerOrder) ?? .added)) { record in
            ownRow(record)
        }
    }

    @ViewBuilder private func othersList(_ others: [AnswerRecord]) -> some View {
        if !others.isEmpty {
            answerListHeader("他人の回答（ツボ）", count: others.count, selection: $otherAnswerOrder, own: false)
        }
        ForEach(giriSortedAnswers(others, order: GiriAnswerOrder(rawValue: otherAnswerOrder) ?? .added)) { record in
            otherRow(record)
        }
    }

    /// このお題に参加したか。参加していないお題（参加していないブロックのお題を考えるなど）は一覧で下に分ける。
    private var participationToggle: some View {
        Toggle(isOn: Binding(get: { note.isParticipatingPrompt }, set: { value in
            var updated = note
            updated.participates = value
            updated.updatedAt = Date()
            store.run { try store.saveNote(updated) }
        })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("このお題に参加").font(.subheadline.weight(.semibold))
                Text("外すと、参加していないお題として一覧の下に出します。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .tint(AppSectionAccent.memo)
    }

    /// 画面外の入力欄は、スクロールして行が表示されてから本文にフォーカスする。
    private func postingForm(for mode: GiriAnswerMode) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if mode == .own { ownPostingFields } else { othersPostingFields }
        }
        .padding(.vertical, 4)
        .id(giriPostingFormID)
        .onChange(of: pendingEditFocus, initial: true) { _, requested in
            guard requested == mode else { return }
            pendingEditFocus = nil
            addingAnswer = true
        }
        .task(id: addingAnswer) {
            // キーボードが開いた後も「投稿」または「更新」まで見せる。
            guard addingAnswer else { return }
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            withAnimation(.easeOut(duration: 0.2)) { revealPosting?() }
        }
    }

    /// 他人の回答の投稿：回答者と回答を入れて「投稿」。
    @ViewBuilder private var othersPostingFields: some View {
        Text(editingOtherID == nil ? "他人の回答を投稿" : "他人の回答を編集").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        GiriPlayerSuggestionField(title: "回答者", text: $newOtherAnswerer)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(.secondarySystemBackground)))
        TextField("回答を入力してください", text: $newOtherAnswer, axis: .vertical)
            .lineLimit(2...6)
            .focused($addingAnswer)
            .accessibilityIdentifier("answer.input.others")
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(.secondarySystemBackground)))
        postingButtons(editing: editingOtherID != nil, disabled: newOtherAnswerer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                       || newOtherAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       post: postOtherAnswer)
    }

    private func postOtherAnswer() {
        if let id = editingOtherID {
            let updated = giriNoteEditingAnswer(note, id: id, text: newOtherAnswer, answerer: newOtherAnswerer)
            store.run {
                try store.saveNote(updated)
                playLiveStairSaveFeedback()
                cancelEditing()
            }
            return
        }
        guard let updated = giriNoteAddingOtherAnswer(note, answerer: newOtherAnswerer, text: newOtherAnswer) else { return }
        store.run {
            try store.saveNote(updated)
            newOtherAnswer = ""
            newOtherAnswerer = ""
        }
    }

    private func ownRow(_ record: AnswerRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Button { toggleSubmitted(record.id) } label: {
                    Image(systemName: record.isSubmitted ? "checkmark.square.fill" : "square")
                        .foregroundStyle(record.isSubmitted ? accentActionColor : Color.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(record.isSubmitted ? "提出した回答の印を外す" : "提出した回答にする")
                .accessibilityIdentifier("answer.submit." + record.id)
                if !record.mark.isEmpty {
                    Text(record.mark).font(.subheadline.weight(.bold)).foregroundStyle(AppSectionAccent.ticket)
                }
                Group {
                    if note.effectivePromptStyle == .fill { GiriFilledPromptText(prompt: note.prompt, answer: record.text) }
                    else { Text(giriCharacterWrapped(record.text)) }
                }
                .font(.subheadline)
                .accessibilityIdentifier("answer.text." + record.id)
                .frame(maxWidth: .infinity, alignment: .leading)
                if record.isSubmitted {
                    Text(isLong ? "採用" : "出した").font(.caption.weight(.semibold)).foregroundStyle(accentActionColor)
                }
            }
            let result = thoughtAnswerResult(record)
            if !result.isEmpty { Text(result).font(.caption.weight(.medium)).foregroundStyle(AppSectionAccent.ticket) }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        // コピー・編集・印・削除・共有は長押しのメニューから。
        .contextMenu {
            copyButton(record)
            Button("編集", systemImage: "pencil") { beginEditing(record) }
            Menu("印を付ける", systemImage: "circle.circle") {
                ForEach(["◎", "〇", "△", "×"], id: \.self) { mark in
                    Button(mark) { saveAnswer(id: record.id, mark: mark) }
                }
                Menu("点数") {
                    ForEach(1...10, id: \.self) { point in Button("\(point)点") { saveAnswer(id: record.id, mark: String(point)) } }
                }
                if !record.mark.isEmpty { Button("印を外す", role: .destructive) { saveAnswer(id: record.id, mark: "") } }
            }
            GiriThoughtShareActions(note: note, event: event, record: record)
            Button("削除", systemImage: "trash", role: .destructive) { saveAnswer(id: record.id, delete: true) }
        }
    }

    /// 一覧（overview）には入力欄がないので、そこからの編集だけ別の画面で開く。
    private var editingAnswerShown: Binding<Bool> {
        Binding(get: { part == .overview && editingAnswerID != nil }, set: { if !$0 { editingAnswerID = nil } })
    }

    /// 0.20：回答をそのままコピーする（大喜利サイトに貼り付けられる）。
    private func copyButton(_ record: AnswerRecord) -> some View {
        Button("コピー", systemImage: "doc.on.doc") {
            UIPasteboard.general.string = record.text
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }

    /// 0.20：回答の編集は、別の画面ではなく投稿の入力欄に戻して直す。
    private func beginEditing(_ record: AnswerRecord) {
        editingAnswerText = record.text
        editingAnswerID = record.id
        guard part != .overview else { return }
        let target: GiriAnswerMode = record.isOwn ? .own : .others
        mode?.wrappedValue = target
        if record.isOwn {
            newAnswer = record.text
        } else {
            newOtherAnswerer = record.answerer
            newOtherAnswer = record.text
        }
        // 同じ欄にフォーカスが残っている時も、編集を押すたびに戻す。
        pendingEditFocus = target
        revealPosting?()
    }

    private func cancelEditing() {
        pendingEditFocus = nil
        editingAnswerID = nil
        newAnswer = ""
        newOtherAnswer = ""
        newOtherAnswerer = ""
        addingAnswer = false
    }

    /// 編集中の回答（自分の回答・他人の回答の入力欄で別々に扱う）。
    private var editingOwnID: String? {
        guard part != .overview, let id = editingAnswerID, note.ownAnswerRecords.contains(where: { $0.id == id }) else { return nil }
        return id
    }
    private var editingOtherID: String? {
        guard part != .overview, let id = editingAnswerID, note.otherAnswerRecords.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    /// 入力欄の下のボタン：編集中は「キャンセル」と「更新」、それ以外は「投稿」。
    private func postingButtons(editing: Bool, disabled: Bool, post: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Spacer()
            if editing {
                Button("キャンセル", action: cancelEditing)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
                    .tint(accentActionColor)
            }
            Button(editing ? "更新" : "投稿", action: post)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .tint(accentActionColor)
                .disabled(disabled)
        }
    }

    private var answerEditSheet: some View {
        NavigationStack {
            GiriAnswerTextEditor(text: $editingAnswerText) {
                if let id = editingAnswerID { saveAnswer(id: id, text: editingAnswerText) }
                editingAnswerID = nil
            } onCancel: { editingAnswerID = nil }
        }
    }

    /// 長考の投稿フォーム：回答案を1つずつ書いて「投稿」で足す（改行は回答の中の改行）。
    @ViewBuilder private var ownPostingFields: some View {
        Text(editingOwnID == nil ? "回答案を投稿" : "回答案を編集").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        TextField("回答案を入力してください", text: $newAnswer, axis: .vertical)
            .lineLimit(2...6)
            .focused($addingAnswer)
            .accessibilityIdentifier("answer.input.own")
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(.secondarySystemBackground)))
        postingButtons(editing: editingOwnID != nil, disabled: newAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, post: postAnswer)
    }

    private func postAnswer() {
        if let id = editingOwnID {
            let updated = giriNoteEditingAnswer(note, id: id, text: newAnswer)
            store.run {
                try store.saveNote(updated)
                playLiveStairSaveFeedback()
                cancelEditing()
            }
            return
        }
        guard let updated = giriNoteAddingAnswer(note, text: newAnswer) else { return }
        store.run {
            try store.saveNote(updated)
            newAnswer = ""
            addingAnswer = true
        }
    }

    private func saveAnswer(id: String, text: String? = nil, mark: String? = nil, delete: Bool = false) {
        let updated = giriNoteEditingAnswer(note, id: id, text: text, mark: mark, delete: delete)
        store.run {
            try store.saveNote(updated)
            if delete { playLiveStairDeleteFeedback() }
        }
    }

    private func otherRow(_ record: AnswerRecord) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(record.answerer).font(.caption.weight(.semibold)).foregroundStyle(AppSectionAccent.favorite)
            Text(giriCharacterWrapped(record.text)).font(.subheadline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .contextMenu {
            copyButton(record)
            Button("編集", systemImage: "pencil") { beginEditing(record) }
            GiriThoughtShareActions(note: note, event: event, record: record)
            Button("削除", systemImage: "trash", role: .destructive) { saveAnswer(id: record.id, delete: true) }
        }
    }

    /// お題と別に、この画面のまま回答を足す。改行で続けて入れられる（行の先頭の印も読む）。
    private var quickAddRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "plus.circle.fill").font(.subheadline).foregroundStyle(accentActionColor)
            TextField(isLong ? "回答案を追加" : "回答を追加", text: $newAnswer)
                .font(.subheadline)
                .focused($addingAnswer)
                .submitLabel(.next)
                .onSubmit(addAnswer)
            if !newAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("追加", action: addAnswer)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
                    .tint(accentActionColor)
            }
        }
        .padding(.vertical, 2)
        .sheet(isPresented: editingAnswerShown) { answerEditSheet }
    }

    private func addAnswer() {
        guard let updated = giriNoteAddingAnswers(note, text: newAnswer) else { return }
        store.run {
            try store.saveNote(updated)
            newAnswer = ""
            // 続けて入れられるように、入力欄にとどまる。
            addingAnswer = true
        }
    }

    private func toggleSubmitted(_ id: String) {
        var updated = note
        var answers = updated.effectiveAnswerRecords
        guard let index = answers.firstIndex(where: { $0.id == id }), answers[index].isOwn else { return }
        answers[index].isSubmitted.toggle()
        updated.answerRecords = answers
        updated.usesAnswerRecords = true
        updated.isOthersAnswer = false
        updated.answerer = ""
        updated.answers = answers.map(\.text)
        updated.updatedAt = Date()
        store.run { try store.saveNote(updated) }
    }
}

/// 0.14：投稿・投票の日程は畳める。畳んだ時は今の状態と次の締切だけを出す。
/// 開いたか畳んだかは端末に残す（次に開いた時も同じ）。
private struct GiriThoughtScheduleDisclosure: View {
    let event: GiriEvent
    let round: EventRound
    @AppStorage("giriThoughtScheduleExpanded") private var expanded = false
    var body: some View {
        // 0.18：状態と締切を1行に。開閉の「>」は一覧へのリンクと同じ色にする。
        Button { withAnimation { expanded.toggle() } } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(thoughtPhase(event: event, round: round))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(AppSectionAccent.artist)
                if let deadline = giriThoughtCurrentDeadline(round) {
                    Text("締切 " + thoughtDateTime(deadline)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(.tertiaryLabel))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        if expanded {
            GiriThoughtPeriodRow(title: "投稿", start: round.submissionStart, end: round.submissionEnd, enabled: round.submissionEnabled, accent: AppSectionAccent.artist)
            GiriThoughtPeriodRow(title: "投票", start: round.votingStart, end: round.votingEnd, enabled: round.votingRequired, accent: AppSectionAccent.memo)
        }
    }
}

private struct GiriThoughtPeriodRow: View {
    let title: String
    let start: Date?
    let end: Date?
    let enabled: Bool
    let accent: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            scheduleLine(title + "開始", date: start, missing: "開始未定")
            scheduleLine(title + "締切", date: end, missing: "締切未定")
        }.fixedSize(horizontal: false, vertical: true).padding(.vertical, 4)
    }
    private func scheduleLine(_ title: String, date: Date?, missing: String) -> some View {
        let isPast = date.map { $0 < Date() } ?? false
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "clock").font(.subheadline).foregroundStyle(isPast || !enabled ? Color.secondary : accent).frame(width: 20)
            Text(title).foregroundStyle(isPast || !enabled ? Color.secondary : Color.primary).lineLimit(2)
            Spacer(minLength: 8)
            Text(date.map(thoughtDateTime) ?? missing).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
        }.opacity(isPast ? 0.6 : 1)
    }
}

/// お題・自分の回答・ツボ（他の人の回答）を1つの画面で記録する。長考は回答案を並べて
/// 採用した回答に印を付け、それ以外は出した回答に印を付ける。画像のお題は文字を読み取れる。
@MainActor
struct GiriThoughtEditor: View {
    @EnvironmentObject private var store: GiriStore
    @Environment(\.dismiss) private var dismiss
    @State private var initial: ThoughtNote
    @State private var draft: ThoughtNote
    @State private var primaryText: String
    @State private var bodyText: String
    @State private var memoText: String
    @State private var ownAnswers: [AnswerRecord]
    @State private var otherAnswers: [AnswerRecord]
    @State private var initialOwn: [AnswerRecord]
    @State private var initialOthers: [AnswerRecord]
    /// 回答案をメモのように1行に1つで書く（印は先頭に △・〇 など）。
    @State private var answerMemo: String
    @State private var selectedFormat: EventFormat
    @State private var relationInitialized = false
    @State private var showingAllEvents = false
    @State private var eventSearch = ""
    @State private var readingImage = false
    @State private var recognizing = false
    @State private var ocrLines: [String] = []
    @State private var showingOCR = false
    @State private var error: String?
    @State private var discard = false

    /// 0.15：新しく作る時だけ true。登録済みのお題の編集には回答の欄を出さない（回答はお題の画面で足す・直す）。
    private let isNewNote: Bool
    /// 0.35：新しいお題を保存した時に呼ぶ（お題/回答の画面を開く）。ある時は「回答を入れますか？」を聞かずに閉じる。
    private let onCreated: ((String) -> Void)?

    init(note: ThoughtNote? = nil, kind: NoteKind = .answers, eventID: String? = nil, roundID: String? = nil,
         resultStageID: String? = nil, preferredFormat: EventFormat? = nil, onCreated: ((String) -> Void)? = nil) {
        isNewNote = note == nil
        self.onCreated = onCreated
        var value = note ?? ThoughtNote()
        if note == nil {
            value.kind = kind
            value.eventId = eventID
            value.roundId = roundID
            value.resultStageId = resultStageID
            value.format = preferredFormat
        }
        let records = value.effectiveAnswerRecords
        _initial = State(initialValue: value)
        _draft = State(initialValue: value)
        _primaryText = State(initialValue: thoughtEditorPrimaryText(value))
        _bodyText = State(initialValue: value.body)
        _memoText = State(initialValue: value.memo)
        _ownAnswers = State(initialValue: records.filter(\.isOwn))
        _otherAnswers = State(initialValue: records.filter { !$0.isOwn })
        _initialOwn = State(initialValue: records.filter(\.isOwn))
        _initialOthers = State(initialValue: records.filter { !$0.isOwn })
        _answerMemo = State(initialValue: giriAnswerMemo(records.filter(\.isOwn)))
        _selectedFormat = State(initialValue: preferredFormat ?? value.format ?? (value.answerCategory == "long" ? .onlineLong : .live))
    }

    private var event: GiriEvent? { store.events.first { $0.id == draft.eventId } }
    private var isLong: Bool { selectedFormat == .onlineLong }
    /// 0.28：チーム戦の大会のメンバー（自分を除く）。
    private var teammates: [String] { event?.teammates(isSelf: store.preferences.isSelf, stageID: draft.resultStageId ?? draft.roundId) ?? [] }

    /// 0.16：新しいお題を保存したあと、どちらのモードで回答を入れるかを選ぶ。
    /// 0.17：「このお題に参加」はお題の側で決める（nil は触っていない）。
    @State private var participatesDraft: Bool?
    @State private var savedNoteID: String?
    @State private var modeChoice = false
    @State private var chosenMode: GiriAnswerMode?

    var body: some View {
        if let mode = chosenMode, let id = savedNoteID {
            GiriAnswerModePage(noteID: id, initialMode: mode)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("完了") { dismiss() }.fontWeight(.bold) }
                }
        } else {
            editorBody
                .alert("回答を入れますか？", isPresented: $modeChoice) {
                    Button("自分の回答") { chosenMode = .own }
                    Button("他人の回答") { chosenMode = .others }
                    Button("あとで", role: .cancel) { dismiss() }
                } message: { Text("お題を保存しました。") }
        }
    }

    private var editorBody: some View {
        Form {
            if draft.isOwnPrompt {
                // 以前の関連づけだけは直せるようにする。新しい出題先は出題の記録で選ぶ。
                if initial.eventId != nil {
                    Section {
                        DisclosureGroup("以前の関連づけ") {
                            eventPicker
                            if let event, !event.effectiveRounds.isEmpty { roundPicker }
                            else if let event, !event.stageResults.isEmpty { stagePicker(event) }
                        }
                    }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
                }
            } else {
                periodSection
                if !(isNewNote && onCreated != nil && draft.roundId != nil) { relationSection }
            }
            promptSection
            if draft.kind == .answers {
                // 0.16：どの形式でも、登録はお題だけ。回答は保存のあとに「自分の回答」「他人の回答」の画面で入れる。
                if !isNewNote && ownAnswers.contains(where: \.isSubmitted) {
                    Section {
                        AppCardSectionTitle(title: isLong ? "採用した回答の結果" : "出した回答の結果", systemImage: "trophy", accentColor: AppSectionAccent.ticket)
                            .listRowSeparator(.hidden)
                        // 0.31：結果画面から読み取ったほかの人の回答は、ツボ（他人の回答）に移す（同じ回答は足さない）。
                        GiriAnswerResultFields(records: Binding(get: { ownAnswers }, set: { value in
                            ownAnswers = value.filter(\.isOwn)
                            for record in value where !record.isOwn {
                                let key = giriResultKey(record.text)
                                if !otherAnswers.contains(where: { $0.id == record.id || giriResultKey($0.text) == key }) { otherAnswers.append(record) }
                            }
                        }), teammates: teammates)
                    }.appSectionCardStyle(accentColor: AppSectionAccent.ticket)
                }
                if !isNewNote {
                    Section {
                        AppCardSectionTitle(title: "メモ", systemImage: "note.text", accentColor: AppSectionAccent.memo)
                            .listRowSeparator(.hidden)
                        TextField("手応え・覚えておきたいことなど", text: $memoText, axis: .vertical).lineLimit(2...10)
                    }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
                }
                if !bodyText.isEmpty && !initial.usesAnswerRecords {
                    Section {
                        AppCardSectionTitle(title: "元の本文", systemImage: "doc.text", accentColor: AppSectionAccent.memo)
                            .listRowSeparator(.hidden)
                        Text(bodyText).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                    }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
                }
            } else {
                Section {
                    AppCardSectionTitle(title: "メモ", systemImage: "square.and.pencil", accentColor: AppSectionAccent.memo)
                        .listRowSeparator(.hidden)
                    TextField("メモを入力", text: $bodyText, axis: .vertical).lineLimit(6...30)
                }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
        }
        .appEditorFormStyle().scrollDismissesKeyboard(.interactively)
        .environment(\.defaultMinListRowHeight, 48)
        .navigationTitle(draft.kind == .prompts ? "お題を作る" : draft.kind == .answers ? (isNewNote ? "お題を登録" : "お題を編集") : "メモ")
        .navigationBarTitleDisplayMode(.inline).giriNavigationBarStyle()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("キャンセル") { if isDirty { discard = true } else { dismiss() } }.disabled(readingImage)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存", action: save).fontWeight(.bold).disabled(readingImage)
            }
        }
        .tint(accentActionColor)
        .interactiveDismissDisabled(isDirty || readingImage)
        .giriDiscardChangesAlert(isPresented: $discard) { dismiss() }
        .onAppear {
            guard !relationInitialized else { return }
            if let event { selectedFormat = event.eventFormat }
            else if !store.preferences.isFormatVisible(selectedFormat), initial.format == nil,
                    let first = store.preferences.visibleFormatOrder.first { selectedFormat = first }
            relationInitialized = true
        }
        .onChange(of: selectedFormat) { _, value in
            if relationInitialized, let event, event.eventFormat != value {
                draft.eventId = nil; draft.roundId = nil; draft.resultStageId = nil
            }
        }
        .sheet(isPresented: $showingAllEvents) { allEventsPicker }
        .sheet(isPresented: $showingOCR) {
            NavigationStack {
                GiriThoughtOCRSheet(lines: ocrLines, onPrompt: { text in
                    primaryText = text
                }, onAuthor: { name in
                    let revised = name.contains("（改）") || name.contains("(改)")
                    draft.promptAuthor = name.replacingOccurrences(of: "（改）", with: "").replacingOccurrences(of: "(改)", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if revised { draft.promptRevised = true }
                })
            }
        }
    }

    @ViewBuilder private var periodSection: some View {
        if let event, event.eventFormat.hasOnlineRounds, let round = thoughtRound(draft, event: event) {
            Section {
                AppCardSectionTitle(title: event.title, systemImage: thoughtFormatSymbol(event.eventFormat), accentColor: AppSectionAccent.artist)
                    .listRowSeparator(.hidden)
                Text(thoughtRoundLabel(event: event, round: round)).font(.subheadline.weight(.semibold))
                Text(thoughtPhase(event: event, round: round)).font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppSectionAccent.artist)
                GiriThoughtPeriodRow(title: "投稿", start: round.submissionStart, end: round.submissionEnd, enabled: round.submissionEnabled, accent: AppSectionAccent.artist)
                GiriThoughtPeriodRow(title: "投票", start: round.votingStart, end: round.votingEnd, enabled: round.votingRequired, accent: AppSectionAccent.memo)
                // 戦績で入れたこの回の結果。
                if let stage = event.tournamentResult?.stages.last(where: { $0.roundId == round.id }) {
                    let summary = thoughtStageSummary(stage)
                    if !summary.isEmpty {
                        Text("この回の結果　" + summary).font(.subheadline.weight(.semibold)).foregroundStyle(AppSectionAccent.ticket)
                    }
                }
            }.appSectionCardStyle(accentColor: AppSectionAccent.artist)
        }
    }

    private var relationSection: some View {
        Section {
            AppCardSectionTitle(title: "関連する会", systemImage: "link", accentColor: AppSectionAccent.memo,
                                infoTitle: "関連する会について",
                                infoMessage: "会は後からでも選べます。選ばずに保存したお題は、お題/回答の「会に紐付けていないお題」に入ります。")
                .listRowSeparator(.hidden)
            Picker(selection: $selectedFormat) {
                ForEach(store.preferences.formatChoices(including: selectedFormat)) { format in Text(format.title).tag(format) }
            } label: { GiriEditorLabel("形式") }
            .pickerStyle(.menu).tint(.primary)
            eventPicker
            if let event, event.eventFormat.hasOnlineRounds, !event.effectiveRounds.isEmpty { roundPicker }
            if let event, !event.stageResults.isEmpty, !(event.eventFormat.hasOnlineRounds && !event.effectiveRounds.isEmpty) { stagePicker(event) }
        }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
    }

    /// 長考の回答を考える時だけ、お題の種類（通常・画像・穴埋め）を選ぶ。
    /// 0.16：どの形式でもお題の種類（通常・画像・穴埋め）を選ぶ。0.37：自分のお題でも選ぶ（セリフ・なりきりを足した）。
    private var choosesPromptStyle: Bool { draft.kind != .free }
    private var promptStyle: GiriPromptStyle { choosesPromptStyle ? draft.effectivePromptStyle : (draft.imageDataBase64.isEmpty ? .plain : .image) }
    private var promptPlaceholder: String {
        if draft.kind == .free { return "タイトル（任意）" }
        guard choosesPromptStyle else { return draft.kind == .answers ? "お題（画像だけでも可）" : "お題を入力" }
        switch promptStyle {
        case .plain: return "お題"
        case .image: return "お題の文（任意）"
        case .fill: return "お題（〇〇の部分を回答で埋めます）"
        case .line: return "お題（セリフを考える場面）"
        case .roleplay: return "お題（なりきる人・もの）"
        }
    }

    private var participationBinding: Binding<Bool> {
        Binding(get: { participatesDraft ?? (isNewNote ? giriDefaultPromptParticipation(event: event) : initial.isParticipatingPrompt) },
                set: { participatesDraft = $0 })
    }

    private var promptSection: some View {
        Section {
            AppCardSectionTitle(title: draft.kind == .free ? "タイトル" : "お題", systemImage: draft.kind == .free ? "square.and.pencil" : "lightbulb", accentColor: AppSectionAccent.memo)
                .listRowSeparator(.hidden)
            if choosesPromptStyle {
                Picker(selection: Binding(get: { promptStyle }, set: { draft.promptStyle = $0.rawValue })) {
                    ForEach(GiriPromptStyle.allCases) { Text($0.title).tag($0) }
                } label: { GiriEditorLabel("お題の種類") }
                .pickerStyle(.menu).tint(.primary)
            }
            TextField(promptPlaceholder, text: $primaryText, axis: .vertical)
                .lineLimit(1...10)
                .accessibilityIdentifier("thought.prompt.input")
            if choosesPromptStyle && promptStyle == .fill {
                let blanks = giriPromptBlankCount(primaryText)
                Text(blanks == 0 ? "埋める所を〇〇・△△・××で書いてください" : blanks == 1 ? "回答は〇〇に入る言葉だけを書きます" : "回答は\(blanks)か所を「／」で区切って書きます")
                    .font(.caption).foregroundStyle(.secondary)
            }
            // 通常お題は画像を付けない。
            if !(choosesPromptStyle && promptStyle == .plain) {
                GiriThoughtImagePicker(base64: $draft.imageDataBase64, reading: $readingImage, error: $error)
            }
            if !draft.imageDataBase64.isEmpty && !(choosesPromptStyle && promptStyle == .plain) {
                Button {
                    recognizeImage()
                } label: {
                    Label(recognizing ? "読み取り中" : "画像の文字を読み取る", systemImage: "text.viewfinder")
                }
                .disabled(recognizing || readingImage)
            }
            // 0.35：ネット大喜利は、お題ごとにお題のページのURLを入れられる。
            if draft.kind == .answers && selectedFormat.hasOnlineRounds {
                HStack(spacing: 8) {
                    GiriEditorLabel("URL")
                    TextField("お題のページ（任意）", text: $draft.url)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .multilineTextAlignment(.trailing)
                }
            }
            if draft.kind == .answers {
                GiriPlayerSuggestionField(title: "作題者", text: $draft.promptAuthor, showsLabel: true, textAlignment: .trailing)
                if !draft.promptAuthor.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Toggle("（改）", isOn: $draft.promptRevised).tint(AppSectionAccent.memo)
                }
                // 0.17：参加したかはお題の側で決める。
                Toggle(isOn: participationBinding) { GiriEditorLabel("このお題に参加") }
                    .tint(AppSectionAccent.memo)
            }
        }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
    }

    /// 回答案はメモのように1行に1つ。最後に提出した回答を選び、△・〇などの印や点数は行の先頭に書く。
    private var ownSection: some View {
        Section {
            AppCardSectionTitle(title: isLong ? "回答案" : "自分の回答", systemImage: "text.bubble", accentColor: AppSectionAccent.memo,
                                infoTitle: isLong ? "回答案について" : "自分の回答について",
                                infoMessage: "1行に1つ書きます。行の先頭に △ や 〇、「3・」のような点数を付けると印になります。" + (isLong ? "最後に採用した回答を選びます。" : "最後に出した回答を選びます。"))
                .listRowSeparator(.hidden)
            ZStack(alignment: .topLeading) {
                if answerMemo.isEmpty {
                    Text("・回答案\n△・迷っている案").font(.body).foregroundStyle(.tertiary)
                        .padding(.top, 8).padding(.leading, 5).allowsHitTesting(false)
                }
                TextEditor(text: Binding(get: { answerMemo }, set: { text in
                    answerMemo = text
                    ownAnswers = giriReconcileAnswers(giriAnswerLines(text), previous: ownAnswers)
                }))
                .frame(minHeight: 150)
                .scrollContentBackground(.hidden)
            }
            if !ownAnswers.isEmpty {
                Menu {
                    ForEach(ownAnswers) { record in
                        Button { toggleSubmitted(record.id) } label: {
                            if record.isSubmitted { Label(answerDisplay(record), systemImage: "checkmark") }
                            else { Text(answerDisplay(record)) }
                        }
                    }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        GiriEditorLabel(isLong ? "採用した回答" : "出した回答")
                        Spacer(minLength: 8)
                        Text(submittedSummary).font(.subheadline.weight(.semibold))
                            .foregroundStyle(ownAnswers.contains(where: \.isSubmitted) ? Color.primary : Color.secondary)
                            .multilineTextAlignment(.trailing).lineLimit(3)
                        Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .tint(.primary)
            }
            // 穴埋めは、お題に入れた形で確かめられる。
            if choosesPromptStyle && promptStyle == .fill && !ownAnswers.isEmpty {
                ForEach(ownAnswers) { record in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if !record.mark.isEmpty { Text(record.mark).font(.subheadline.weight(.bold)).foregroundStyle(AppSectionAccent.ticket) }
                        GiriFilledPromptText(prompt: primaryText, answer: record.text).font(.subheadline)
                    }
                }
            }
            Button("貼り付けた文章から追加", systemImage: "doc.on.clipboard") {
                guard let text = UIPasteboard.general.string, !text.isEmpty else { return }
                answerMemo = answerMemo.isEmpty ? text : answerMemo + "\n" + text
                ownAnswers = giriReconcileAnswers(giriAnswerLines(answerMemo), previous: ownAnswers)
            }
        }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
    }

    private func answerDisplay(_ record: AnswerRecord) -> String {
        let text = choosesPromptStyle && promptStyle == .fill ? giriFilledPromptText(prompt: primaryText, answer: record.text) : record.text
        return record.mark.isEmpty ? text : record.mark + " " + text
    }

    private var submittedSummary: String {
        let submitted = ownAnswers.filter(\.isSubmitted)
        guard !submitted.isEmpty else { return "選ぶ" }
        return submitted.map(\.text).joined(separator: "\n")
    }

    private func toggleSubmitted(_ id: String) {
        guard let index = ownAnswers.firstIndex(where: { $0.id == id }) else { return }
        ownAnswers[index].isSubmitted.toggle()
    }

    private var othersSection: some View {
        Section {
            AppCardSectionTitle(title: teammates.isEmpty ? "ツボ（他の人の回答）" : "ツボ・チームメンバーの回答", systemImage: "face.smiling", accentColor: AppSectionAccent.favorite,
                                infoTitle: "ツボについて",
                                infoMessage: teammates.isEmpty
                                    ? "面白かった他の人の回答を回答者と一緒に残します。プレイヤー詳細の「好きな回答」にも出ます。"
                                    : "チームメンバーが出した回答は「チームメンバーの回答」にすると、結果を入れて、その人の成績（プレイヤー詳細）に数えます。")
                .listRowSeparator(.hidden)
            ForEach(otherAnswers) { record in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        GiriPlayerSuggestionField(title: "回答者", text: otherBinding(record.id).answerer, showsLabel: true, textAlignment: .trailing,
                                                  priorityNames: teammates)
                        Button(role: .destructive) { otherAnswers.removeAll { $0.id == record.id } } label: {
                            Image(systemName: "minus.circle").frame(minWidth: 28, minHeight: 32)
                        }.buttonStyle(.borderless).accessibilityLabel("このツボを外す")
                    }
                    TextField("回答", text: otherBinding(record.id).text, axis: .vertical).lineLimit(1...8)
                    if !teammates.isEmpty {
                        Toggle(isOn: otherBinding(record.id).isTeammate) { GiriEditorLabel("チームメンバーの回答") }
                            .tint(AppSectionAccent.favorite)
                        if record.isTeammate {
                            GiriIntegerField(title: "順位（任意）", value: otherBinding(record.id).placement, suffix: "位")
                            HStack {
                                TextField("得点（任意）", value: otherBinding(record.id).points, format: .number).keyboardType(.decimalPad)
                                Text("点").foregroundStyle(.secondary)
                            }
                            GiriIntegerField(title: "投票人数（任意）", value: otherBinding(record.id).voterCount, suffix: "人")
                        }
                    }
                }.padding(.vertical, 4)
            }
            Button("ツボを追加", systemImage: "plus.circle") { otherAnswers.append(AnswerRecord()) }
            if !teammates.isEmpty {
                Button("チームメンバーの回答を追加", systemImage: "person.2.badge.plus") {
                    var record = AnswerRecord(answerer: teammates.first ?? "")
                    record.isTeammate = true
                    otherAnswers.append(record)
                }
            }
        }.appSectionCardStyle(accentColor: AppSectionAccent.favorite)
    }

    private var primaryEvents: [GiriEvent] {
        let now = Date()
        return store.events.filter { event in
            guard event.eventFormat == selectedFormat, event.isActualParticipant else { return false }
            return selectedFormat != .onlineLong || event.participationState(now: now) == .ongoing
        }.sorted { thoughtEventComesFirst($0, $1, now: now) }
    }

    private var allEvents: [GiriEvent] {
        store.events.filter { $0.eventFormat == selectedFormat && (eventSearch.isEmpty || [$0.title, $0.organizer, $0.venue, $0.hashtag].joined(separator: " ").localizedStandardContains(eventSearch)) }
            .sorted { thoughtEventComesFirst($0, $1, now: Date()) }
    }

    private func selectEvent(_ id: String?) {
        guard draft.eventId != id else { return }
        draft.eventId = id
        draft.resultStageId = nil
        draft.roundId = nil
        if draft.kind == .answers, let event, event.eventFormat.hasOnlineRounds {
            draft.roundId = thoughtNewestRound(event)?.id
        }
    }

    private var eventPicker: some View {
        Group {
            Picker(selection: Binding(
                get: { draft.eventId }, set: selectEvent
            )) {
                Text("関連づけなし").tag(nil as String?)
                ForEach(primaryEvents) { event in Text(thoughtEventPickerTitle(event)).tag(Optional(event.id)) }
                if let selected = event, !primaryEvents.contains(where: { $0.id == selected.id }) {
                    Text(thoughtEventPickerTitle(selected)).tag(Optional(selected.id))
                }
                if let id = draft.eventId, event == nil { Text("削除された会").tag(Optional(id)) }
            } label: { GiriEditorLabel("会") }
            .pickerStyle(.menu).tint(.primary)
            Button("その他の会から選ぶ", systemImage: "ellipsis.circle") { showingAllEvents = true }
        }
    }

    private var allEventsPicker: some View {
        NavigationStack {
            List {
                ForEach(allEvents) { event in
                    Button {
                        selectEvent(event.id)
                        showingAllEvents = false
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(event.title).foregroundStyle(.primary)
                            Text(thoughtEventPickerTitle(event)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .appIndexListStyle().searchable(text: $eventSearch, prompt: "会・主催者・会場・ハッシュタグ")
            .navigationTitle("その他の会").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { showingAllEvents = false } } }
        }
    }

    private var roundPicker: some View {
        Picker(selection: $draft.roundId) {
            Text("関連づけなし").tag(nil as String?)
            if let event {
                ForEach(event.effectiveRounds.sorted { ($0.submissionStart ?? .distantPast) > ($1.submissionStart ?? .distantPast) }) { round in
                    Text(thoughtRoundLabel(event: event, round: round)).tag(Optional(round.id))
                }
            }
            if let id = draft.roundId, !(event?.effectiveRounds.contains(where: { $0.id == id }) ?? false) {
                Text("削除された日程").tag(Optional(id))
            }
        } label: { GiriEditorLabel("日程") }
        .pickerStyle(.menu).tint(.primary)
    }

    private func stagePicker(_ event: GiriEvent) -> some View {
        Picker(selection: $draft.resultStageId) {
            Text("選ばない").tag(nil as String?)
            ForEach(event.stageResults) { stage in Text(stage.name.isEmpty ? "段階" : stage.name).tag(Optional(stage.id)) }
            if let id = draft.resultStageId, !event.stageResults.contains(where: { $0.id == id }) {
                Text("削除された段階").tag(Optional(id))
            }
        } label: { GiriEditorLabel("段階") }
        .pickerStyle(.menu).tint(.primary)
    }

    private func ownBinding(_ id: String) -> Binding<AnswerRecord> {
        Binding(get: { ownAnswers.first { $0.id == id } ?? AnswerRecord(id: id) }, set: { value in
            if let index = ownAnswers.firstIndex(where: { $0.id == id }) { ownAnswers[index] = value }
        })
    }

    private func otherBinding(_ id: String) -> Binding<AnswerRecord> {
        Binding(get: { otherAnswers.first { $0.id == id } ?? AnswerRecord(id: id) }, set: { value in
            if let index = otherAnswers.firstIndex(where: { $0.id == id }) { otherAnswers[index] = value }
        })
    }

    private var isDirty: Bool {
        draft != initial || primaryText != thoughtEditorPrimaryText(initial) || bodyText != initial.body ||
            memoText != initial.memo || ownAnswers != initialOwn || otherAnswers != initialOthers
    }

    private func recognizeImage() {
        guard let data = Data(base64Encoded: draft.imageDataBase64) else { return }
        recognizing = true
        error = nil
        Task { @MainActor in
            defer { recognizing = false }
            do {
                let text = try await GiriParticipantOCR.recognize(data)
                ocrLines = thoughtLines(text)
                showingOCR = !ocrLines.isEmpty
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func save() {
        let primary = primaryText.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
        func cleaned(_ records: [AnswerRecord]) -> [AnswerRecord] {
            records.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.map { record in
                var copy = record
                copy.text = record.text.trimmingCharacters(in: .whitespacesAndNewlines)
                copy.answerer = record.answerer.trimmingCharacters(in: .whitespacesAndNewlines)
                return copy
            }
        }
        let own = cleaned(ownAnswers)
        let others = cleaned(otherAnswers)
        if draft.kind == .answers {
            guard !own.isEmpty || !others.isEmpty || !primary.isEmpty || !draft.imageDataBase64.isEmpty else {
                error = "お題か回答を入力してください。"; return
            }
            if others.contains(where: { $0.answerer.isEmpty }) {
                error = "ツボの回答者を入力してください。"; return
            }
            if ownAnswers.contains(where: { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && ($0.placement != nil || $0.points != nil || $0.voterCount != nil) }) {
                error = "結果を記録した回答の本文を入力してください。"; return
            }
        } else if (draft.kind != .free && primary.isEmpty && draft.imageDataBase64.isEmpty) || (primary.isEmpty && body.isEmpty && draft.imageDataBase64.isEmpty) {
            error = draft.kind == .free ? "タイトルか本文を入力してください。" : "お題か画像を入力してください。"
            return
        }
        var saved = draft
        // 長考で通常お題を選んだ時は画像を付けない。長考以外は種類を保存しない（以前の版と同じ）。
        if choosesPromptStyle {
            saved.promptStyle = promptStyle.rawValue
            if promptStyle == .plain { saved.imageDataBase64 = "" }
        }
        let firstAnswer = (own + others).first?.text
        let fallbackTitle = firstAnswer ?? (body.components(separatedBy: .newlines).first ?? "メモ")
        saved.title = String((!primary.isEmpty ? primary : !saved.imageDataBase64.isEmpty ? "画像のお題" : fallbackTitle).prefix(120))
        saved.prompt = draft.kind == .free ? "" : primary
        saved.promptAuthor = draft.promptAuthor.trimmingCharacters(in: .whitespacesAndNewlines)
        if saved.promptAuthor.isEmpty { saved.promptRevised = false }
        saved.url = draft.url.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.kind == .answers {
            // 0.8以降は1つのお題に自分の回答とツボをまとめ、回答者は各回答に持たせる。
            saved.answerRecords = own + others
            saved.usesAnswerRecords = true
            saved.answers = saved.answerRecords.map(\.text)
            saved.isOthersAnswer = false
            saved.answerer = ""
            saved.answerCategory = isLong ? "long" : "other"
            saved.memo = memoText.trimmingCharacters(in: .whitespacesAndNewlines)
            saved.body = initial.body
        } else {
            saved.body = bodyText
        }
        if !draft.isOwnPrompt { saved.format = event?.eventFormat ?? selectedFormat }
        saved.used = draft.kind == .prompts && draft.used
        // 0.16：新しいお題は、関連する会に参加していれば「このお題に参加」から始める。
        if draft.kind == .answers {
            if let participatesDraft { saved.participates = participatesDraft }
            else if isNewNote { saved.participates = giriDefaultPromptParticipation(event: event) }
        }
        saved.updatedAt = Date()
        do {
            try store.saveNote(saved)
            playLiveStairSaveFeedback()
            if isNewNote, let onCreated {
                initial = saved
                draft = saved
                onCreated(saved.id)
                dismiss()
            } else if isNewNote && draft.kind == .answers {
                savedNoteID = saved.id
                initial = saved
                draft = saved
                modeChoice = true
            } else {
                dismiss()
            }
        }
        catch { self.error = "保存できませんでした。内容を残したまま再試行できます。\n\(error.localizedDescription)" }
    }
}

/// 画像のお題から読み取った文字。行を選んでお題にし、作題者の名前は行ごとに入れる。
private struct GiriThoughtOCRSheet: View {
    @Environment(\.dismiss) private var dismiss
    let lines: [String]
    let onPrompt: (String) -> Void
    let onAuthor: (String) -> Void
    @State private var selected: Set<Int> = []
    var body: some View {
        List {
            Section {
                AppCardSectionTitle(title: "読み取った文字", systemImage: "text.viewfinder", accentColor: AppSectionAccent.scan,
                                    infoTitle: "読み取った文字について",
                                    infoMessage: "お題にする行を選んで「お題にする」を押します。作題者の名前がある行は右の「作題者」で入れられます。")
                    .listRowSeparator(.hidden)
                ForEach(lines.indices, id: \.self) { index in
                    HStack(spacing: 10) {
                        Button {
                            if selected.contains(index) { selected.remove(index) } else { selected.insert(index) }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: selected.contains(index) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected.contains(index) ? accentActionColor : Color.secondary)
                                Text(lines[index]).foregroundStyle(.primary).frame(maxWidth: .infinity, alignment: .leading)
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        Button("作題者") {
                            onAuthor(giriAuthorFromOCR(lines[index]))
                            dismiss()
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderless)
                        .tint(accentActionColor)
                    }
                }
            }.appSectionCardStyle(accentColor: AppSectionAccent.scan)
        }
        .appIndexListStyle()
        .navigationTitle("文字の読み取り").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("お題にする") {
                    onPrompt(selected.sorted().map { lines[$0] }.joined())
                    dismiss()
                }
                .disabled(selected.isEmpty)
            }
        }
    }
}

/// 「作題：〇〇」「作 〇〇（改）」などから名前の部分を取り出す。
func giriAuthorFromOCR(_ line: String) -> String {
    var value = line.trimmingCharacters(in: .whitespacesAndNewlines)
    for prefix in ["作題者", "作題", "出題者", "出題", "作"] where value.hasPrefix(prefix) {
        value = String(value.dropFirst(prefix.count))
        break
    }
    while let first = value.first, [":", "：", " ", "　", "・", "/", "／"].contains(first) { value.removeFirst() }
    return value.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Result entry and Thinking use the same submitted-answer fields. Unsubmitted
/// drafts and other people's answers stay in the binding unchanged.
struct GiriAnswerResultFields: View {
    @EnvironmentObject private var store: GiriStore
    @Binding var records: [AnswerRecord]
    /// 0.28：チーム戦のメンバー（自分を除く）。いる時は、出した回答の原案と、メンバーの回答の結果も入れる。
    var teammates: [String] = []
    /// 0.34：結果のスクショの読み取りを出すか（大会の回の画面では、回の上の読み取りを使う）。
    var showsReader = true
    /// 0.31：結果画面から読めた自分の回答の結果（大会の回の結果にも入れる）。
    var onOwnResult: ((AnswerRecord, Int?) -> Void)? = nil
    /// 0.15：結果のページのスクリーンショットから、出した回答の順位・得点・投票人数を読む。
    @State private var resultPhoto: PhotosPickerItem?
    @State private var readingResult = false
    /// 0.35：結果の画面のほかの人の回答は、希望する時だけ他人の回答に入れる。
    @State private var readsOtherAnswers = false
    var body: some View {
        let submitted = records.filter { $0.isOwn && $0.isSubmitted }
        if submitted.isEmpty {
            Text(showsReader ? "提出した回答をお題/回答で選んでください。" : "提出した回答は、上の「結果のスクショから読み取る」かお題/回答で入れます。")
                .font(.subheadline).foregroundStyle(.secondary)
        } else if showsReader {
            PhotosPicker(selection: $resultPhoto, matching: .images, photoLibrary: .shared()) {
                Label(readingResult ? "読み取り中" : "結果のスクショから読み取る", systemImage: "text.viewfinder")
            }
            .disabled(readingResult)
            .tint(accentActionColor)
            .onChange(of: resultPhoto) { _, item in readResult(item) }
            Toggle(isOn: $readsOtherAnswers) { GiriEditorLabel("ほかの人の回答も入れる") }
                .tint(AppSectionAccent.ticket)
        }
        ForEach(submitted) { record in
            VStack(alignment: .leading, spacing: 8) {
                Text(record.text).font(.subheadline.weight(.semibold)).lineLimit(4)
                // 0.35：名前は左、値と単位は右にそろえる（ライブ登録の入力の行と同じ形）。
                resultNumbers(record)
                if !teammates.isEmpty {
                    // 0.28：チームで出した回答の原案（成績は原案の人に数える）。
                    // 空は「チーム」（チームで生んだ回答。誰の成績にも数えない）。
                    Picker(selection: recordBinding(record.id).drafter) {
                        Text("チーム（原案なし）").tag("")
                        Text("自分").tag(giriSelfDrafter)
                        ForEach(teammates, id: \.self) { Text($0).tag($0) }
                        let drafter = record.drafter
                        if !drafter.isEmpty && drafter != giriSelfDrafter && !teammates.contains(drafter) { Text(drafter).tag(drafter) }
                    } label: { GiriEditorLabel("原案") }
                    .pickerStyle(.menu).tint(.primary)
                }
                TextField("回答のメモ", text: recordBinding(record.id).memo, axis: .vertical).lineLimit(1...5)
            }.padding(.vertical, 4)
        }
        // 0.28：チームメンバーの回答（他の人の回答で「チームメンバー」にしたもの）の結果。
        ForEach(records.filter { !$0.isOwn && $0.isTeammate }) { record in
            VStack(alignment: .leading, spacing: 8) {
                Text(record.answerer).font(.caption.weight(.semibold)).foregroundStyle(AppSectionAccent.favorite)
                Text(record.text).font(.subheadline.weight(.semibold)).lineLimit(4)
                resultNumbers(record)
            }.padding(.vertical, 4)
        }
    }

    /// 0.35：順位・得点・投票人数・1人あたり・内訳。名前は左に小さく灰色、値と単位は右にそろえる。
    @ViewBuilder private func resultNumbers(_ record: AnswerRecord) -> some View {
        resultRow("順位", unit: "位") {
            TextField("未入力", value: recordBinding(record.id).placement, format: .number).keyboardType(.numberPad)
        }
        resultRow("得点", unit: "点") {
            TextField("未入力", value: recordBinding(record.id).points, format: .number).keyboardType(.decimalPad)
        }
        resultRow("投票人数", unit: "人") {
            TextField("未入力", value: recordBinding(record.id).voterCount, format: .number).keyboardType(.numberPad)
        }
        if let value = record.pointsPerVoter {
            resultRow("1人あたり", unit: "点") { Text(giriScoreText(value)).monospacedDigit() }
        }
        // 0.31：結果画面の点の内訳（何点に何人）。
        if !record.pointCounts.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                GiriEditorLabel("内訳")
                Spacer(minLength: 8)
                Text(giriPointCountsText(record.pointCounts)).font(.subheadline).multilineTextAlignment(.trailing)
            }
        }
    }

    private func resultRow<Field: View>(_ title: String, unit: String, @ViewBuilder field: () -> Field) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            GiriEditorLabel(title)
            Spacer(minLength: 8)
            field().multilineTextAlignment(.trailing).frame(maxWidth: 140, alignment: .trailing)
            Text(unit).font(.subheadline).foregroundStyle(.secondary).frame(width: 18, alignment: .leading)
        }
    }
    /// 回答の文が載っている行の近くの「◯位」「◯点」と、ページの投票人数を、まだ入れていない欄にだけ入れる。
    private func readResult(_ item: PhotosPickerItem?) {
        guard let item else { return }
        readingResult = true
        Task {
            defer { readingResult = false; resultPhoto = nil }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw GiriParticipantReadError.unreadable }
                let lines = try await GiriParticipantOCR.recognizeLines(data)
                // 0.31：回答ごとに「〇〇さんの作品」と順位・得点が並ぶ結果画面は、全部の回答を読み、
                // 自分の回答の結果と内訳を入れる（0.35：ほかの人の回答と得点は、希望した時だけ残す）。
                if readFullPage(lines) { return }
                let voters = giriVoterCountReading(lines: lines)
                var found = 0
                for index in records.indices where records[index].isOwn && records[index].isSubmitted {
                    let reading = giriAnswerResultReading(lines: lines, answer: records[index].text)
                    if reading != nil { found += 1 }
                    if records[index].placement == nil, let value = reading?.placement { records[index].placement = value }
                    if records[index].points == nil, let value = reading?.points { records[index].points = value }
                    if records[index].voterCount == nil, let voters { records[index].voterCount = voters }
                }
                if found == 0 { store.errorMessage = "結果の画像から、出した回答が見つかりませんでした。回答の文が写っている画面を選んでください。" }
            } catch { store.errorMessage = error.localizedDescription }
        }
    }

    /// 0.31：結果画面を回答ごとに読めた時は true（自分の回答が見つからない時は false にして、以前の読み方にする）。
    private func readFullPage(_ lines: [GiriOCRLine]) -> Bool {
        let page = giriNetResultPage(lines: lines)
        let own = records.indices.filter { records[$0].isOwn && records[$0].isSubmitted }
        guard page.entries.count >= 2,
              let entryIndex = giriNetResultOwnEntry(page, answers: own.map { records[$0].text }, isSelf: store.preferences.isSelf) else { return false }
        let entry = page.entries[entryIndex]
        let entryKey = giriResultKey(entry.text)
        let target = own.first { index in
            let key = giriResultKey(records[index].text)
            return !key.isEmpty && (key == entryKey || key.hasPrefix(String(entryKey.prefix(8))) || entryKey.hasPrefix(String(key.prefix(8))))
        } ?? (own.count == 1 ? own.first : nil)
        guard let target else { return false }
        if records[target].placement == nil { records[target].placement = entry.placement }
        if records[target].points == nil { records[target].points = entry.points }
        if records[target].voterCount == nil { records[target].voterCount = page.voterCount }
        if records[target].pointCounts.isEmpty { records[target].pointCounts = entry.pointCounts }
        onOwnResult?(records[target], page.submissionCount)
        // 0.35：ほかの人の回答は、希望した時だけ入れる（同じ回答はもう一度足さない）。
        if readsOtherAnswers {
            records.append(contentsOf: giriOtherAnswerRecords(page, excluding: entryIndex, existing: records))
        }
        return true
    }

    private func recordBinding(_ id: String) -> Binding<AnswerRecord> {
        Binding(get: { records.first { $0.id == id } ?? AnswerRecord(id: id) }, set: { value in
            if let index = records.firstIndex(where: { $0.id == id }) { records[index] = value }
        })
    }
}

private struct GiriThoughtImagePicker: View {
    @Binding var base64: String
    @Binding var reading: Bool
    @Binding var error: String?
    @State private var selection: PhotosPickerItem?

    var body: some View {
        Group {
            if !base64.isEmpty { GiriThoughtImage(base64: base64) }
            HStack {
                PhotosPicker(selection: $selection, matching: .images, photoLibrary: .shared()) {
                    Label(reading ? "読み込み中" : base64.isEmpty ? "画像を追加" : "画像を変更", systemImage: "photo")
                }
                .disabled(reading)
                Spacer()
                if !base64.isEmpty {
                    Button("解除") { base64 = "" }.disabled(reading)
                }
            }
            .tint(accentActionColor)
        }
        .onChange(of: selection) { _, item in
            guard let item else { return }
            reading = true
            error = nil
            Task {
                defer { reading = false; selection = nil }
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        throw ThoughtImageError.unreadable
                    }
                    base64 = try thoughtCompressedImage(data).base64EncodedString()
                } catch is CancellationError {
                    // Cancellation retains the existing image.
                } catch {
                    self.error = error.localizedDescription
                }
            }
        }
    }
}

struct GiriThoughtImage: View {
    let base64: String
    @State private var showingFullImage = false

    var body: some View {
        Group {
            if let data = Data(base64Encoded: base64), let image = UIImage(data: data) {
                Button { showingFullImage = true } label: {
                    Image(uiImage: image)
                        .resizable().scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("画像のお題を拡大")
                .sheet(isPresented: $showingFullImage) {
                    NavigationStack {
                        ThoughtZoomImage(image: image)
                            .ignoresSafeArea(edges: .bottom)
                            .navigationTitle("画像のお題")
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) {
                                    Button("完了") { showingFullImage = false }
                                }
                            }
                    }
                }
            } else {
                Label("画像を表示できませんでした", systemImage: "photo.badge.exclamationmark")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

private struct ThoughtZoomImage: UIViewRepresentable {
    let image: UIImage

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.backgroundColor = .black
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 5
        scroll.delegate = context.coordinator
        let picture = UIImageView(image: image)
        picture.contentMode = .scaleAspectFit
        picture.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scroll.addSubview(picture)
        context.coordinator.imageView = picture
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        guard let picture = context.coordinator.imageView else { return }
        picture.image = image
        if scroll.zoomScale == 1 {
            picture.frame = scroll.bounds
            scroll.contentSize = scroll.bounds.size
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var imageView: UIImageView?
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
    }
}

private enum ThoughtImageError: LocalizedError {
    case unreadable, tooLarge
    var errorDescription: String? {
        switch self {
        case .unreadable: return "画像を読み込めませんでした。別の画像を選んでください。"
        case .tooLarge: return "画像が大きすぎます。小さい画像を選んでください。"
        }
    }
}

private func thoughtCompressedImage(_ data: Data) throws -> Data {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
              kCGImageSourceCreateThumbnailFromImageAlways: true,
              kCGImageSourceThumbnailMaxPixelSize: 1280,
              kCGImageSourceCreateThumbnailWithTransform: true,
          ] as CFDictionary) else {
        throw ThoughtImageError.unreadable
    }
    let image = UIImage(cgImage: thumbnail)
    for quality in [0.75, 0.6, 0.45, 0.3] {
        if let encoded = image.jpegData(compressionQuality: quality), encoded.count <= 1_048_576 {
            return encoded
        }
    }
    throw ThoughtImageError.tooLarge
}

private func thoughtMatches(_ note: ThoughtNote, eventID: String, roundID: String) -> Bool {
    note.eventId == eventID && (note.roundId == roundID || (roundID == "legacy" && note.roundId == nil))
}

private func thoughtTitle(_ note: ThoughtNote) -> String {
    if !note.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return note.prompt }
    if !note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return note.title }
    return note.imageDataBase64.isEmpty ? "メモ" : "画像のお題"
}

private func thoughtLines(_ value: String) -> [String] {
    value.components(separatedBy: .newlines)
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
}

private func thoughtRoundLabel(event: GiriEvent, round: EventRound) -> String {
    var parts: [String]
    if event.meetingType == .tournament {
        parts = [round.name]
        if let number = giriRoundNumberText(round, in: event.effectiveRounds) { parts.append(number) }
    } else {
        parts = [event.siteSeason, event.siteCycleNumber.map { "第\($0)回" } ?? "投稿・投票"].filter { !$0.isEmpty }
        if event.sitePeriodKind != .regular { parts.append(event.sitePeriodKind.title) }
    }
    if !event.affiliation.isEmpty { parts.append(event.affiliation) }
    let block = round.block.isEmpty ? event.block : round.block
    if !block.isEmpty { parts.append(block) }
    return parts.joined(separator: " · ")
}

private func thoughtDateTime(_ date: Date) -> String { GiriDateText.dateTime(date) }

private func thoughtFormatSymbol(_ format: EventFormat) -> String {
    switch format {
    case .live: return "person.3"
    case .onlineLong: return "globe"
    case .onlineShort: return "bolt"
    case .hybrid: return "tablecells"
    }
}

private func thoughtRound(_ note: ThoughtNote, event: GiriEvent) -> EventRound? {
    let id = note.roundId ?? "legacy"
    return event.effectiveRounds.first { $0.id == id }
}

private func thoughtNewestRound(_ event: GiriEvent, now: Date = Date()) -> EventRound? {
    let rounds = event.effectiveRounds
    let active = rounds.filter { $0.isSubmissionOpen(now) || $0.isVotingOpen(now) }
        .sorted { ($0.votingEnd ?? $0.submissionEnd ?? .distantFuture) < ($1.votingEnd ?? $1.submissionEnd ?? .distantFuture) }
    return active.first ?? rounds.max { ($0.submissionStart ?? $0.votingEnd ?? .distantPast) < ($1.submissionStart ?? $1.votingEnd ?? .distantPast) }
}

/// 0.23：状況に合わせた締切（投稿中・終了・開始前は投稿締切、投票中は投票締切）。
private func thoughtPhaseDeadline(phase: String, round: EventRound) -> String? {
    if phase == "投票中", let end = round.votingEnd { return "投票締切 " + GiriDateText.compactDateTime(end) }
    if let end = round.submissionEnd { return "投稿締切 " + GiriDateText.compactDateTime(end) }
    if let end = round.votingEnd { return "投票締切 " + GiriDateText.compactDateTime(end) }
    return nil
}

/// 0.23：履歴の並びの日付（回の投稿締切。なければ作った日）。
private func thoughtNoteDate(_ note: ThoughtNote, event: GiriEvent?) -> Date {
    if let event, let round = thoughtRound(note, event: event) {
        return round.submissionEnd ?? round.votingEnd ?? round.submissionStart ?? note.createdAt
    }
    return note.createdAt
}

private func thoughtEventDate(_ event: GiriEvent) -> Date {
    event.effectiveRounds.compactMap { $0.submissionStart ?? $0.votingStart ?? $0.votingEnd }.max() ??
    event.eventDate ?? event.startsAt ?? event.createdAt
}

private func thoughtPhase(event: GiriEvent, round: EventRound?, now: Date = Date()) -> String {
    if event.isInterested { return "興味あり" }
    if let round {
        var phases: [String] = []
        if round.isSubmissionOpen(now) { phases.append("投稿中") }
        if round.isVotingOpen(now) { phases.append("投票中") }
        if !phases.isEmpty { return phases.joined(separator: "・") }
        if let end = round.votingEnd ?? round.submissionEnd, end <= now { return "終了" }
        if let start = round.submissionStart ?? round.votingStart, now < start { return "開始前" }
    }
    return event.participationState(now: now).title
}

private func thoughtStageSummary(_ result: ResultStage) -> String {
    var parts: [String] = []
    if result.outcome != .unrecorded { parts.append(result.outcome.title) }
    if let rank = result.placement { parts.append("\(rank)位") }
    if let rank = result.individualPlacement { parts.append("個人\(rank)位") }
    if let rank = result.teamPlacement { parts.append("チーム\(rank)位") }
    if let value = result.pointsPerVoter { parts.append("1人あたり" + giriScoreText(value)) }
    return parts.joined(separator: " · ")
}
private func thoughtAnswerResult(_ record: AnswerRecord) -> String {
    var parts: [String] = []
    if let placement = record.placement { parts.append("\(placement)位") }
    if let points = record.points { parts.append(points.formatted(.number.precision(.fractionLength(0...2))) + "点") }
    if let value = record.pointsPerVoter { parts.append("1人あたり" + giriScoreText(value)) }
    return parts.joined(separator: " · ")
}
private func thoughtResultSummary(_ note: ThoughtNote, event: GiriEvent?) -> String {
    if note.kind == .prompts { return note.used ? "使用済み" : "未使用" }
    guard note.kind == .answers else { return String(note.body.prefix(100)) }
    var parts: [String] = []
    for record in note.submittedAnswers.prefix(2) {
        let result = thoughtAnswerResult(record)
        if !result.isEmpty { parts.append(result) }
    }
    if let event, let result = event.tournamentResult?.stages.last(where: {
        $0.roundId == note.roundId && $0.roundId != nil
    }) {
        let summary = thoughtStageSummary(result)
        if !summary.isEmpty { parts.append(summary) }
    }
    return parts.joined(separator: " · ")
}

private func thoughtDeleteTitle(_ note: ThoughtNote) -> String {
    switch note.kind {
    case .prompts: return "お題を削除しますか？"
    case .answers: return "お題と回答を削除しますか？"
    case .free: return "メモを削除しますか？"
    }
}

private func thoughtAuthorText(_ note: ThoughtNote) -> String {
    note.promptAuthor + (note.promptRevised ? "（改）" : "")
}

private func thoughtUIImage(_ note: ThoughtNote) -> UIImage? {
    guard !note.imageDataBase64.isEmpty, let data = Data(base64Encoded: note.imageDataBase64) else { return nil }
    return UIImage(data: data)
}

/// カードに出す、会の中での位置（ネットの回・大会の段階）。
private func thoughtPlaceLabel(_ note: ThoughtNote, event: GiriEvent) -> String {
    if event.eventFormat.hasOnlineRounds, let round = thoughtRound(note, event: event) {
        return "　" + thoughtRoundLabel(event: event, round: round)
    }
    if let stage = event.stageResults.first(where: { $0.id == note.resultStageId }), !stage.name.isEmpty {
        return "　" + stage.name
    }
    return ""
}
private func thoughtEventPickerTitle(_ event: GiriEvent) -> String {
    let date = GiriEventPresentation.date(event) ?? event.eventDate ?? event.startsAt
    let dateText = date.map { GiriDateText.day($0, compact: true) + " " } ?? ""
    return dateText + event.title
}

private func thoughtEventComesFirst(_ first: GiriEvent, _ second: GiriEvent, now: Date) -> Bool {
    let firstDate = GiriEventPresentation.date(first) ?? first.eventDate ?? first.startsAt ?? first.createdAt
    let secondDate = GiriEventPresentation.date(second) ?? second.eventDate ?? second.startsAt ?? second.createdAt
    let firstToday = Calendar.current.isDate(firstDate, inSameDayAs: now)
    let secondToday = Calendar.current.isDate(secondDate, inSameDayAs: now)
    if firstToday != secondToday { return firstToday }
    let firstDistance = abs(firstDate.timeIntervalSince(now))
    let secondDistance = abs(secondDate.timeIntervalSince(now))
    if firstDistance != secondDistance { return firstDistance < secondDistance }
    return first.title.localizedStandardCompare(second.title) == .orderedAscending
}


private func thoughtEditorPrimaryText(_ note: ThoughtNote) -> String {
    if note.kind == .answers && note.usesAnswerRecords { return note.prompt }
    return note.prompt.isEmpty ? note.title : note.prompt
}

private func thoughtSearchMatches(_ note: ThoughtNote, event: GiriEvent?, query: String) -> Bool {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return true }
    var fields = [note.title, note.prompt, note.body, note.memo, note.answerer, note.promptAuthor,
                  event?.title ?? "", event?.hashtag ?? "", event?.organizer ?? "", event?.affiliation ?? "", event?.block ?? ""]
    fields += note.effectiveAnswerRecords.flatMap { [$0.text, $0.answerer] }
    return fields.joined(separator: " ").localizedStandardContains(trimmed)
}
/// Explicit taps open a compose screen; the app never sends a post itself.
private func thoughtTweetURL(_ note: ThoughtNote, event: GiriEvent?, record: AnswerRecord? = nil) -> URL? {
    var components = URLComponents(string: "https://twitter.com/intent/tweet")
    components?.queryItems = [URLQueryItem(name: "text", value: thoughtShareText(note, event: event, record: record))]
    return components?.url
}

/// ツボ上げの形：「回答者「回答」」を並べ、会のハッシュタグを最後に付ける。
/// ハッシュタグがない会は会の名前を先頭に残す。画像と一緒に共有する時は、お題は画像で伝える。
private func thoughtShareText(_ note: ThoughtNote, event: GiriEvent?, record: AnswerRecord? = nil, includePrompt: Bool = true) -> String {
    var parts: [String] = []
    let hashtag = event?.hashtag ?? ""
    if let event, hashtag.isEmpty { parts.append(event.title) }
    if note.kind == .answers {
        if includePrompt && !note.prompt.isEmpty { parts.append("お題：" + note.prompt) }
        let records: [AnswerRecord]
        if let record { records = [record] }
        else {
            let others = note.otherAnswerRecords
            let submitted = note.submittedAnswers
            records = !others.isEmpty ? others : (submitted.isEmpty ? note.ownAnswerRecords : submitted)
        }
        // 穴埋めはお題に入れた文で共有する。
        let fill = note.effectivePromptStyle == .fill
        let lines = records.filter { !$0.text.isEmpty }.map { record -> String in
            let text = fill ? giriFilledPromptText(prompt: note.prompt, answer: record.text) : record.text
            return record.isOwn ? text : "\(record.answerer)「\(text)」"
        }
        parts.append(lines.joined(separator: "\n"))
    } else {
        parts.append(thoughtTitle(note))
        if !note.body.isEmpty { parts.append(note.body) }
    }
    if !hashtag.isEmpty { parts.append("#" + hashtag) }
    return parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
}

/// 穴埋めのお題を回答で埋めた表示（お題の文は薄く、回答で埋めた所は太く）。
struct GiriFilledPromptText: View {
    let prompt: String
    let answer: String
    var body: some View { Text(attributed) }

    private var attributed: AttributedString {
        var value = AttributedString()
        for segment in giriFilledPromptSegments(prompt: prompt, answer: answer) {
            var part = AttributedString(segment.text)
            if segment.isFill {
                part.inlinePresentationIntent = .stronglyEmphasized
                part.foregroundColor = Color.primary
            } else {
                part.foregroundColor = Color.secondary
            }
            value += part
        }
        return value
    }
}

/// 0.15：回答案の文を直す（改行も入れられる）。
struct GiriAnswerTextEditor: View {
    @Binding var text: String
    let onSave: () -> Void
    let onCancel: () -> Void
    var body: some View {
        Form {
            Section {
                AppCardSectionTitle(title: "回答", systemImage: "text.bubble", accentColor: AppSectionAccent.memo)
                    .listRowSeparator(.hidden)
                TextField("回答", text: $text, axis: .vertical).lineLimit(3...10)
            }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
        }
        .appEditorFormStyle()
        .navigationTitle("回答を編集").navigationBarTitleDisplayMode(.inline)
        .giriNavigationBarStyle()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("キャンセル", action: onCancel) }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存", action: onSave).fontWeight(.bold)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .presentationDetents([.medium])
    }
}

/// 0.16：回答のモード（自分の回答・他人の回答）。
enum GiriAnswerMode: String, CaseIterable, Identifiable, Hashable {
    case own, others
    var id: String { rawValue }
    var title: String { self == .own ? "自分の回答" : "他人の回答" }
}

/// 0.16：お題を上に出し、自分の回答／他人の回答を切り替えて入れる画面。
@MainActor
struct GiriAnswerModePage: View {
    @EnvironmentObject private var store: GiriStore
    let noteID: String
    @State private var mode: GiriAnswerMode
    @State private var pinned = false
    init(noteID: String, initialMode: GiriAnswerMode) {
        self.noteID = noteID
        _mode = State(initialValue: initialMode)
    }
    private var note: ThoughtNote? { store.notes.first { $0.id == noteID } }
    private var event: GiriEvent? { store.events.first { $0.id == note?.eventId } }
    var body: some View {
        ScrollViewReader { proxy in
            pageForm.environment(\.giriRevealPosting, { proxy.scrollTo(giriPostingFormID, anchor: .bottom) })
        }
    }

    private var pageForm: some View {
        Form {
            if let note {
                GiriNoteSections(note: note, event: event, mode: $mode, pinned: $pinned)
            } else {
                CenteredEmptyMessage(systemImage: "text.bubble", title: "このお題は削除されています")
            }
        }
        .appEditorFormStyle()
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) {
            if pinned, let note { GiriPinnedPrompt(note: note) { withAnimation { pinned = false } } }
        }
        .navigationTitle("お題/回答").navigationBarTitleDisplayMode(.inline)
        .giriNavigationBarStyle()
    }
}

/// 0.16：会のお題をまとめて入れる（1行に1つ）。保存したあとで、それぞれのお題に回答を入れる。
@MainActor
struct GiriBulkPromptEditor: View {
    @EnvironmentObject private var store: GiriStore
    @Environment(\.dismiss) private var dismiss
    let eventID: String
    var roundID: String? = nil
    @State private var text = ""
    @State private var stageID = ""
    @State private var pickedRoundID: String?
    @State private var participates = false
    @State private var initialized = false
    private var event: GiriEvent? { store.events.first { $0.id == eventID } }
    private var preview: [ThoughtNote] {
        giriBulkPromptNotes(text: text, eventID: eventID, roundID: roundID ?? pickedRoundID, resultStageID: stageID.isEmpty ? nil : stageID,
                            format: event?.eventFormat, participates: participates)
    }
    var body: some View {
        Form {
            Section {
                AppCardSectionTitle(title: event?.title ?? "会", systemImage: "calendar", accentColor: AppSectionAccent.artist,
                                    infoTitle: "まとめて入れる", infoMessage: "1行に1つずつお題を書きます。「〇〇」などがあるお題は穴埋めお題になります。")
                    .listRowSeparator(.hidden)
                if let event, event.eventFormat.hasOnlineRounds, !event.effectiveRounds.isEmpty {
                    if let roundID, let round = event.effectiveRounds.first(where: { $0.id == roundID }) {
                        Text(thoughtRoundLabel(event: event, round: round)).font(.subheadline)
                    } else {
                        Picker("日程", selection: $pickedRoundID) {
                            Text("関連づけなし").tag(nil as String?)
                            ForEach(event.effectiveRounds) { round in Text(thoughtRoundLabel(event: event, round: round)).tag(Optional(round.id)) }
                        }.pickerStyle(.menu).tint(.primary)
                    }
                } else if let stages = event?.stageResults, !stages.isEmpty, roundID == nil {
                    Picker(selection: $stageID) {
                        Text("選ばない").tag("")
                        ForEach(stages) { stage in Text(stage.name.isEmpty ? "段階" : stage.name).tag(stage.id) }
                    } label: { GiriEditorLabel("段階") }
                    .pickerStyle(.menu).tint(Color.primary)
                }
                Toggle(isOn: $participates) { GiriEditorLabel("このお題に参加") }
                    .tint(AppSectionAccent.memo)
            }.appSectionCardStyle(accentColor: AppSectionAccent.artist)
            Section {
                AppCardSectionTitle(title: "お題（1行に1つ）", systemImage: "lightbulb", accentColor: AppSectionAccent.memo)
                    .listRowSeparator(.hidden)
                TextField("お題を1行に1つずつ", text: $text, axis: .vertical).lineLimit(6...30)
                Button("貼り付けた文章から追加", systemImage: "doc.on.clipboard") {
                    guard let pasted = UIPasteboard.general.string, !pasted.isEmpty else { return }
                    text = text.isEmpty ? pasted : text + "\n" + pasted
                }
                .tint(accentActionColor)
                if !preview.isEmpty {
                    Text("\(preview.count)題を登録します").font(.caption).foregroundStyle(.secondary)
                }
            }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
        }
        .appEditorFormStyle()
        .navigationTitle("お題をまとめて入れる").navigationBarTitleDisplayMode(.inline)
        .giriNavigationBarStyle()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存", action: save).fontWeight(.bold).disabled(preview.isEmpty)
            }
        }
        .interactiveDismissDisabled(!text.isEmpty)
        .onAppear {
            guard !initialized else { return }
            initialized = true
            if roundID == nil, let event, event.eventFormat.hasOnlineRounds { pickedRoundID = thoughtNewestRound(event)?.id }
            participates = giriDefaultPromptParticipation(event: event)
        }
    }
    private func save() {
        let notes = preview
        store.run {
            try store.saveNotes(notes)
            playLiveStairSaveFeedback()
            dismiss()
        }
    }
}

/// 0.17：お題の画面の欄（一覧の中のお題・お題の欄・回答の欄）。
enum GiriNoteRowsPart { case overview, prompt, answers }

/// 一覧の長押しメニューと、通常・固定中のお題の見出しで同じ内容をコピーする。
private struct GiriPromptCopyButton: View {
    let note: ThoughtNote
    var iconHeight: CGFloat? = nil
    @State private var copied = false

    var body: some View {
        if let text = note.promptCopyText {
            copyButton("お題をコピー") { UIPasteboard.general.string = text }
        } else if note.kind != .free, let image = thoughtUIImage(note) {
            copyButton("お題の画像をコピー") { UIPasteboard.general.image = image }
        }
    }

    private func copyButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            copied = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } label: {
            let label = Label(copied ? "コピーしました" : title, systemImage: copied ? "checkmark" : "doc.on.doc")
            if let iconHeight {
                label.labelStyle(.iconOnly).font(.body.weight(.semibold)).foregroundStyle(accentActionColor)
                    .frame(width: 36, height: iconHeight).contentShape(Rectangle())
            } else {
                label
            }
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copied = false }
        }
    }
}

/// 0.17：お題の欄（お題・画像・作題者・このお題に参加）と、回答の欄（自分の回答／他人の回答のタブ）。
struct GiriNoteSections: View {
    let note: ThoughtNote
    let event: GiriEvent?
    @Binding var mode: GiriAnswerMode
    /// 0.18：お題を上に固定している時は、お題の欄を出さない（上に出ている）。
    @Binding var pinned: Bool
    var body: some View {
        if !pinned {
            Section {
                HStack {
                    AppCardSectionTitle(title: "お題", systemImage: "lightbulb", accentColor: AppSectionAccent.memo)
                    Spacer(minLength: 8)
                    GiriPromptCopyButton(note: note, iconHeight: 32).buttonStyle(.borderless)
                    Button { withAnimation { pinned = true } } label: {
                        Image(systemName: "pin").font(.body.weight(.semibold)).foregroundStyle(accentActionColor)
                            .frame(width: 36, height: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("お題を上に固定")
                }
                .listRowSeparator(.hidden)
                GiriThoughtNoteRows(note: note, event: event, onEdit: {}, part: .prompt)
                // 0.35：お題のページ（入れてある時だけ）。
                if let url = giriWebURL(note.url) {
                    Link(destination: url) {
                        HStack(spacing: 8) {
                            Label("お題のページを開く", systemImage: "safari")
                            Spacer(minLength: 8)
                            Image(systemName: "arrow.up.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                    .tint(accentActionColor)
                }
            }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
        }
        if note.isOwnPrompt && !pinned { GiriPromptManagementSections(noteID: note.id) }
        Section {
            AppCardSectionTitle(title: "回答", systemImage: "text.bubble", accentColor: mode == .own ? AppSectionAccent.artist : AppSectionAccent.favorite)
                .listRowSeparator(.hidden)
            GiriThoughtNoteRows(note: note, event: event, onEdit: {}, part: .answers, mode: $mode)
        }.appSectionCardStyle(accentColor: mode == .own ? AppSectionAccent.artist : AppSectionAccent.favorite)
    }
}

/// 0.18：上に固定したお題（ヘッダーのように出す）。ピンを押すと固定を外す。
struct GiriPinnedPrompt: View {
    let note: ThoughtNote
    let onUnpin: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // 0.23：固定しても「お題」の見出しは残す。
            HStack(spacing: 8) {
                AppCardSectionTitle(title: "お題", systemImage: "lightbulb", accentColor: AppSectionAccent.memo)
                Spacer(minLength: 8)
                GiriPromptCopyButton(note: note, iconHeight: 28).buttonStyle(.plain)
                Button(action: onUnpin) {
                    Image(systemName: "pin.fill").font(.body.weight(.semibold)).foregroundStyle(accentActionColor)
                        .frame(width: 36, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("お題の固定を外す")
            }
            // 回答と同じく、単語で切らずに文字数で折り返す。
            Text(giriCharacterWrapped(thoughtTitle(note))).font(.headline).lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
            // 0.22：固定しない時と同じ大きさ（画像は押すと拡大）。
            if !note.imageDataBase64.isEmpty {
                GiriThoughtImage(base64: note.imageDataBase64).frame(maxHeight: giriPromptImageHeight)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appTintedCard(accentColor: AppSectionAccent.memo)
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
        .background(appBackgroundColor)
    }
}

// MARK: - 0.21 回答案の入力欄をキーボードの上に見せる

let giriPostingFormID = "giri-posting-form"

/// お題の画面の画像の高さ（固定した時も同じ）。
let giriPromptImageHeight: CGFloat = 130

private struct GiriRevealPostingKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    /// お題の画面で、回答案の入力欄（見出しから「投稿」まで）をキーボードの上に見せる。
    var giriRevealPosting: (() -> Void)? {
        get { self[GiriRevealPostingKey.self] }
        set { self[GiriRevealPostingKey.self] = newValue }
    }
}
