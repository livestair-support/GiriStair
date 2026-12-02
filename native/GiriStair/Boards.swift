import SwiftUI
import PhotosUI

// MARK: - 0.25 組み合わせ（ブロック・トーナメント）の編集
// LiveStair のタイムテーブル作成と同じく、≡で人を入れ替えて組を作り、名前を押して勝ち上がりを決める。

@MainActor
struct GiriStageBoardEditor: View {
    @EnvironmentObject private var store: GiriStore
    @Binding var board: GiriStageBoard
    let stage: ResultStage
    /// 組む元の名前（最初の段階は参加者、あとの段階は前の段階の勝ち上がり）。
    let sourceNames: [String]
    let sourceTitle: String
    let knockout: Bool
    /// 次の段階の名前（ある時だけ。なければ足す）。
    let nextStageName: String?
    /// 0.38：適用したルールのこの段階（通過の条件を使う）。
    var ruleStage: GiriRuleStage? = nil
    /// 勝ち上がりを次の段階の組み合わせに入れる。
    let onAdvance: ([String]) -> Void
    @State private var size = 4
    @State private var photo: PhotosPickerItem?
    @State private var reading = false
    @State private var confirmRebuild = false
    @State private var initialized = false
    /// 0.38：点・結果を入れる組。
    @State private var scoresBlockID: String?
    @State private var showingRanking = false

    private var winners: [String] { giriBoardWinners(board) }
    /// 0.38：この段階の通過の条件（ルールの詳しい条件、なければ以前の上位○人など）。
    private var clauses: [GiriAdvanceClause] { giriEffectiveAdvanceClauses(ruleStage, stage: stage, board: board) }
    private var hasScores: Bool { board.blocks.contains { block in block.entries.contains { $0.effectiveTotal != nil || $0.placement != nil } } }

    var body: some View {
        List {
            if board.origin == "auto" && !board.blocks.isEmpty { originSection }
            setupSection
            boardSection
            if !board.blocks.isEmpty && (hasScores || !clauses.isEmpty) { candidateSection }
            advanceSection
        }
        .environment(\.editMode, .constant(.active))
        .environment(\.defaultMinListRowHeight, settingsMinimumListRowHeight)
        .appIndexListStyle()
        .navigationTitle((stage.name.isEmpty ? "段階" : stage.name) + "の組み合わせ")
        .navigationBarTitleDisplayMode(.inline)
        .giriNavigationBarStyle()
        .onAppear {
            guard !initialized else { return }
            initialized = true
            size = giriBoardBlockSize(stage, knockout: knockout)
            if board.blocks.isEmpty && !sourceNames.isEmpty { board.blocks = giriBoardBlocks(members: sourceNames, size: size) }
        }
        .onChange(of: photo) { _, item in if let item { read(item) } }
        // 0.38：自動で組んだ組み合わせは、組・点・勝ち上がりを直したら確かめたことにする。
        .onChange(of: board.blocks) { _, _ in if board.origin != nil { board.origin = nil } }
        .navigationDestination(item: $scoresBlockID) { id in
            GiriBoardBlockScoresEditor(block: blockBinding(id), slots: giriBoardPointSlots(stage))
        }
        .navigationDestination(isPresented: $showingRanking) { GiriBoardRankingView(board: board, title: stage.name) }
        .alert("組み直しますか？", isPresented: $confirmRebuild) {
            Button("キャンセル", role: .cancel) {}
            Button("組み直す", role: .destructive) { board.blocks = giriBoardBlocks(members: sourceNames, size: size) }
        } message: { Text("今の組と勝ち上がりを消して、" + sourceTitle + "から\(size)人ずつで組み直します。") }
    }

    /// 0.38：前の段階の勝ち上がりから自動で組んだ組み合わせ（確かめるまで印を出す）。
    private var originSection: some View {
        Section {
            HStack(spacing: 6) {
                GiriEditorLabel("組み方")
                AppInfoButton(title: "自動で組んだ組み合わせ", message: "前の段階の勝ち上がりを順に組みました。実際の組と違う時は≡で入れ替えます。",
                              tintColor: AppSectionAccent.ticket)
                Spacer(minLength: 8)
                Text("自動で組んだ（未確認）").font(.subheadline).foregroundStyle(.secondary)
            }
            .moveDisabled(true)
            Button { board.origin = nil; playLiveStairSaveFeedback() } label: {
                Label("この組み合わせで確かめた", systemImage: "checkmark.circle")
            }
            .tint(accentActionColor)
            .moveDisabled(true)
        }
        .appSectionCardStyle(accentColor: AppSectionAccent.ticket)
    }

    /// 0.38：組の点・順位と通過の条件から出した通過の候補。押した時だけ、結果が空の人に入れる。
    private var candidateSection: some View {
        let evaluation = giriAdvanceCandidates(board, clauses: clauses, lapRanking: ruleStage?.rankBy ?? "")
        let entries = board.blocks.flatMap(giriBoardEntries)
        let pending = evaluation.candidates.filter { candidate in
            entries.first { playerSearchKey($0.name) == candidate.id }?.result.isEmpty ?? true
        }
        let advancing = evaluation.candidates.filter { $0.result != .eliminated }.map(\.name)
        return Section {
            AppCardSectionTitle(title: "通過の候補", systemImage: "wand.and.stars", accentColor: AppSectionAccent.ticket,
                                infoTitle: "通過の候補について",
                                infoMessage: "組の点（または公式の順位）と通過の条件から候補を出します。押した時だけ、結果が空の人に入れます。")
                .listRowSeparator(.hidden)
                .moveDisabled(true)
            HStack(spacing: 6) {
                GiriEditorLabel("通過の条件")
                if clauses.isEmpty {
                    AppInfoButton(title: "通過の条件", message: "ルールの段階で詳しい条件（各組の上位＋全体の上位など）を決めると、組が2つ以上でも候補を出せます。",
                                  tintColor: AppSectionAccent.ticket)
                }
                Spacer(minLength: 8)
                Text(giriAdvanceClausesText(clauses) ?? "決めていません").font(.subheadline).multilineTextAlignment(.trailing)
            }
            .moveDisabled(true)
            if !advancing.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    GiriEditorLabel(evaluation.isComplete ? "候補" : "候補（暫定）")
                    Spacer(minLength: 8)
                    Text(advancing.joined(separator: "・")).font(.subheadline).multilineTextAlignment(.trailing)
                }
                .moveDisabled(true)
            }
            ForEach(evaluation.notes, id: \.self) { note in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    GiriEditorLabel("決められない")
                    Spacer(minLength: 8)
                    Text(note).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                }
                .moveDisabled(true)
            }
            Button {
                board = giriBoardApplyingCandidates(board, evaluation)
                playLiveStairSaveFeedback()
            } label: { Label("候補を結果に入れる（\(pending.count)人）", systemImage: "checkmark.circle") }
            .disabled(pending.isEmpty)
            .tint(accentActionColor)
            .moveDisabled(true)
            if hasScores {
                Button { showingRanking = true } label: { Label("全体の順位を見る", systemImage: "list.number") }
                    .tint(accentActionColor)
                    .moveDisabled(true)
            }
        }
        .appSectionCardStyle(accentColor: AppSectionAccent.ticket)
    }

    private func blockBinding(_ id: String) -> Binding<GiriBoardBlock> {
        Binding(get: { board.blocks.first { $0.id == id } ?? GiriBoardBlock(id: id) },
                set: { value in if let index = board.blocks.firstIndex(where: { $0.id == id }) { board.blocks[index] = value } })
    }

    private var setupSection: some View {
        Section {
            AppCardSectionTitle(title: "組み合わせを作る", systemImage: "square.grid.2x2", accentColor: AppSectionAccent.ticket,
                                infoTitle: "組み合わせについて",
                                infoMessage: "≡で人を入れ替えて組を作り、名前を押すと勝ち上がりになります。勝ち上がりは次の段階の組み合わせに入れられます。")
                .listRowSeparator(.hidden)
                .moveDisabled(true)
            Stepper("1組　\(size)人" + (size == 2 ? "（対戦）" : ""), value: $size, in: 2...20)
                .moveDisabled(true)
            Button {
                if board.blocks.isEmpty { board.blocks = giriBoardBlocks(members: sourceNames, size: size) } else { confirmRebuild = true }
            } label: { Label(sourceTitle + "から組む（\(sourceNames.count)人）", systemImage: "person.3.sequence") }
            .disabled(sourceNames.isEmpty)
            .tint(accentActionColor)
            .moveDisabled(true)
            PhotosPicker(selection: $photo, matching: .images) {
                Label(reading ? "読み取り中…" : "画像から読み取る（ブロック表・トーナメント表）", systemImage: "text.viewfinder")
            }
            .disabled(reading)
            .tint(accentActionColor)
            .moveDisabled(true)
        }
        .appSectionCardStyle(accentColor: AppSectionAccent.ticket)
    }

    private var boardSection: some View {
        let rows = giriBoardRows(board.blocks)
        return Section {
            AppCardSectionTitle(title: "組と勝ち上がり", systemImage: "list.number", accentColor: AppSectionAccent.artist)
                .listRowSeparator(.hidden)
                .moveDisabled(true)
            if board.blocks.isEmpty {
                Text("まだ組がありません。上の「から組む」か画像の読み取りで作ります。").font(.subheadline).foregroundStyle(.secondary)
                    .moveDisabled(true)
            }
            ForEach(rows) { row in rowView(row) }
                .onMove { from, to in
                    var moved = rows
                    moved.move(fromOffsets: from, toOffset: to)
                    board.blocks = giriBoardBlocks(rows: moved, previous: board.blocks)
                }
            Button {
                board.blocks.append(GiriBoardBlock(name: giriBoardBlockName(board.blocks.count, size: size)))
            } label: { Label(size == 2 ? "試合を追加" : "組を追加", systemImage: "plus.circle") }
            .tint(accentActionColor)
            .moveDisabled(true)
        }
        .appSectionCardStyle(accentColor: AppSectionAccent.artist)
    }

    @ViewBuilder private func rowView(_ row: GiriBoardRow) -> some View {
        switch row {
        case .header(let id):
            if let index = board.blocks.firstIndex(where: { $0.id == id }) {
                HStack(spacing: 8) {
                    TextField("組の名前", text: Binding(get: { board.blocks.indices.contains(index) ? board.blocks[index].name : "" },
                                                     set: { if board.blocks.indices.contains(index) { board.blocks[index].name = $0 } }))
                        .font(.subheadline.weight(.bold))
                    Spacer(minLength: 8)
                    Text("\(board.blocks[index].members.count)人・勝ち上がり\(board.blocks[index].winners.count)人").font(.caption).foregroundStyle(.secondary)
                    // 0.38：組の点・順位・結果を入れる。
                    Button { scoresBlockID = id } label: { Image(systemName: "number.square") }
                        .buttonStyle(.borderless)
                        .tint(accentActionColor)
                        .disabled(board.blocks[index].members.isEmpty)
                        .accessibilityLabel("この組の点・結果を入れる")
                    Button(role: .destructive) { removeBlock(id) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("この組を削除")
                }
                .moveDisabled(true)
                .listRowBackground(AppSectionAccent.artist.opacity(0.08))
            }
        case .member(let name):
            let blockIndex = board.blocks.firstIndex { block in block.members.contains { playerSearchKey($0) == playerSearchKey(name) } }
            let won = blockIndex.map { board.blocks[$0].winners.contains { playerSearchKey($0) == playerSearchKey(name) } } ?? false
            let entry = blockIndex.flatMap { index in board.blocks[index].entries.first { playerSearchKey($0.name) == playerSearchKey(name) } }
            Button {
                if let blockIndex { board.blocks[blockIndex] = giriBoardTogglingWinner(board.blocks[blockIndex], name: name) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: won ? "crown.fill" : "circle")
                        .foregroundStyle(won ? AppSectionAccent.ticket : Color.secondary)
                        .frame(width: 22)
                    Text(name).font(won ? .body.weight(.bold) : .body).foregroundStyle(.primary)
                    if store.preferences.isSelf(name) {
                        Text("自分").font(.caption2.weight(.bold)).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(AppSectionAccent.favorite))
                    }
                    Spacer(minLength: 0)
                    // 0.38：入れた点と結果。
                    if let total = entry?.effectiveTotal {
                        Text(giriBoardPointText(total)).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                    }
                    if let result = entry?.entryResult, !result.isWinner {
                        Text(result.title).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(name + (won ? "（勝ち上がり）" : ""))
        }
    }

    private var advanceSection: some View {
        Section {
            AppCardSectionTitle(title: "勝ち上がり", systemImage: "crown", accentColor: AppSectionAccent.ticket)
                .listRowSeparator(.hidden)
                .moveDisabled(true)
            Text(winners.isEmpty ? "名前を押すと勝ち上がりになります。" : winners.joined(separator: "・"))
                .font(.subheadline).foregroundStyle(winners.isEmpty ? Color.secondary : Color.primary)
                .moveDisabled(true)
            if stage.effectiveKind != .final {
                Button {
                    onAdvance(winners)
                    playLiveStairSaveFeedback()
                } label: {
                    Label((nextStageName.map { "「\($0)」" } ?? "次の段階") + "の組み合わせに入れる（\(winners.count)人）", systemImage: "arrow.right.circle")
                }
                .disabled(winners.isEmpty)
                .tint(accentActionColor)
                .moveDisabled(true)
            }
        }
        .appSectionCardStyle(accentColor: AppSectionAccent.ticket)
    }

    private func removeBlock(_ id: String) {
        guard let index = board.blocks.firstIndex(where: { $0.id == id }) else { return }
        let members = board.blocks[index].members
        let previous = board.blocks
        board.blocks.remove(at: index)
        // 組を消しても人は消さず、前の組（なければ次の組）に移す。
        if !members.isEmpty {
            if index > 0 { board.blocks[index - 1].members += members }
            else if !board.blocks.isEmpty { board.blocks[0].members.insert(contentsOf: members, at: 0) }
            // 0.38：点は人について移す（組の中の順位・結果は外す）。
            board.blocks = giriBoardMovingEntries(board.blocks, previous: previous)
        }
    }

    private func read(_ item: PhotosPickerItem) {
        reading = true
        Task { @MainActor in
            defer { reading = false; photo = nil }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw GiriParticipantReadError.unreadable }
                let lines = try await GiriParticipantOCR.recognizeLines(data)
                let known = sourceNames + giriParticipantKnownNames(store)
                let blocks = giriBoardBlocks(lines: lines, known: known, size: size)
                guard !blocks.isEmpty else { throw GiriParticipantReadError.noText }
                board.blocks = blocks
                if let first = blocks.first, blocks.allSatisfy({ $0.members.count == first.members.count }) { size = max(2, first.members.count) }
            } catch {
                store.errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - 0.25 トーナメント表（組み合わせの表示）

/// 段階ごとの組み合わせを左から右へ並べる（トーナメントは勝ち上がりが右へ進む）。
struct GiriBoardBracketView: View {
    @EnvironmentObject private var store: GiriStore
    let event: GiriEvent

    private var columns: [(stage: ResultStage, board: GiriStageBoard)] {
        event.stageResults.compactMap { stage in
            guard let board = event.stageBoards.first(where: { $0.id == stage.id }), !board.blocks.isEmpty else { return nil }
            return (stage, board)
        }
    }

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(columns, id: \.stage.id) { column in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(column.stage.name.isEmpty ? column.stage.effectiveKind.title : column.stage.name)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(AppSectionAccent.ticket)
                        ForEach(column.board.blocks) { block in blockCard(block) }
                    }
                    .frame(width: 168, alignment: .leading)
                }
            }
            .padding(18)
        }
        .background(appBackgroundColor)
        .navigationTitle("トーナメント表")
        .navigationBarTitleDisplayMode(.inline)
        .giriNavigationBarStyle()
    }

    private func blockCard(_ block: GiriBoardBlock) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(block.name).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(block.members, id: \.self) { name in
                let won = block.winners.contains { playerSearchKey($0) == playerSearchKey(name) }
                HStack(spacing: 4) {
                    if won { Image(systemName: "crown.fill").font(.caption2).foregroundStyle(AppSectionAccent.ticket) }
                    Text(name)
                        .font(won ? .subheadline.weight(.bold) : .subheadline)
                        .foregroundStyle(won || block.winners.isEmpty ? Color.primary : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if store.preferences.isSelf(name) {
                        Circle().fill(AppSectionAccent.favorite).frame(width: 6, height: 6)
                    }
                    // 0.38：入れた点。
                    if let total = block.entries.first(where: { playerSearchKey($0.name) == playerSearchKey(name) })?.effectiveTotal {
                        Spacer(minLength: 2)
                        Text(giriBoardPointText(total)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(.secondarySystemBackground)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(AppSectionAccent.ticket.opacity(0.25), lineWidth: 1))
    }
}

// MARK: - 0.38 組の点・順位・結果

/// 1つの組の出場者ごとに、お題ごとの点（または合計）・公式の順位・結果を入れる。
@MainActor
struct GiriBoardBlockScoresEditor: View {
    @EnvironmentObject private var store: GiriStore
    @Binding var block: GiriBoardBlock
    /// お題ごとの点の欄の数（全お題で1回の投票の時は1）。
    let slots: Int

    var body: some View {
        Form {
            summarySection
            ForEach(block.members, id: \.self) { member in memberSection(member) }
        }
        .appEditorFormStyle()
        .environment(\.editMode, .constant(.inactive))
        .navigationTitle((block.name.isEmpty ? "組" : block.name) + "の点・結果")
        .navigationBarTitleDisplayMode(.inline)
        .giriNavigationBarStyle()
    }

    private var summarySection: some View {
        let ranking = giriBoardBlockRanking(block)
        let scored = giriBoardEntries(block).filter { $0.effectiveTotal != nil }.count
        return Section {
            AppCardSectionTitle(title: "組の点・結果", systemImage: "number.square", accentColor: AppSectionAccent.ticket,
                                infoTitle: "組の点・結果について",
                                infoMessage: "点を入れると組の順位を出します。公式の順位が分かる時はそちらを使います。結果を入れると勝ち上がりにも入ります。")
                .listRowSeparator(.hidden)
            HStack {
                GiriEditorLabel("点を入れた人")
                Spacer(minLength: 8)
                Text("\(scored)/\(block.members.count)人").font(.subheadline).monospacedDigit()
            }
            HStack {
                GiriEditorLabel("組の順位")
                Spacer(minLength: 8)
                Text(ranking.isEmpty ? "まだありません" : ranking.isComplete ? "確定" : "暫定（点が欠けています）").font(.subheadline)
                    .foregroundStyle(ranking.isComplete ? Color.primary : Color.secondary)
            }
        }
        .appSectionCardStyle(accentColor: AppSectionAccent.ticket)
    }

    private func entryBinding(_ member: String) -> Binding<GiriBoardEntry> {
        let key = playerSearchKey(member)
        return Binding(get: { giriBoardEntries(block).first { playerSearchKey($0.name) == key } ?? GiriBoardEntry(name: member) },
                       set: { value in block = giriBoardSettingEntry(value, in: block) })
    }

    private func memberSection(_ member: String) -> some View {
        let entry = entryBinding(member)
        let ranking = giriBoardBlockRanking(block)
        let standing = ranking.standings.first { $0.id == playerSearchKey(member) }
        return Section {
            HStack(spacing: 8) {
                Text(member).font(.headline)
                if store.preferences.isSelf(member) {
                    Text("自分").font(.caption2.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(AppSectionAccent.favorite))
                }
                Spacer(minLength: 8)
                if let rank = standing?.rank {
                    Text("\(rank)位" + ((standing?.isOfficial ?? false) || ranking.isComplete ? "" : "（暫定）"))
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                }
            }
            .listRowSeparator(.hidden)
            ForEach(0..<max(1, slots), id: \.self) { slot in pointRow(entry, slot: slot) }
            if slots > 1 { totalRow(entry) }
            placementRow(entry)
            resultRows(entry)
            TextField("メモ", text: entry.memo, axis: .vertical).lineLimit(1...4)
        }
        .appSectionCardStyle(accentColor: AppSectionAccent.artist)
    }

    private func pointRow(_ entry: Binding<GiriBoardEntry>, slot: Int) -> some View {
        let count = max(1, slots)
        let binding = Binding<Double?>(get: {
            entry.wrappedValue.points.indices.contains(slot) ? entry.wrappedValue.points[slot] : nil
        }, set: { (value: Double?) in
            var updated = entry.wrappedValue
            while updated.points.count < count { updated.points.append(nil) }
            updated.points[slot] = value
            entry.wrappedValue = updated
        })
        return HStack(spacing: 8) {
            GiriEditorLabel(count > 1 ? "お題\(slot + 1)の点" : "点")
            Spacer(minLength: 8)
            TextField("未入力", value: binding, format: .number)
                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 100)
            Text("点").foregroundStyle(.secondary)
        }
    }

    /// お題ごとの点の時の合計（入れない時はお題ごとの点を足す）。
    private func totalRow(_ entry: Binding<GiriBoardEntry>) -> some View {
        let computed = entry.wrappedValue.pointsTotal
        return HStack(spacing: 8) {
            GiriEditorLabel("合計")
            AppInfoButton(title: "合計について", message: "空ならお題ごとの点を足します。合計しか分からない時だけ入れます。", tintColor: AppSectionAccent.artist)
            Spacer(minLength: 8)
            TextField(computed.map(giriBoardPointText) ?? "未入力", value: entry.total, format: .number)
                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 100)
            Text("点").foregroundStyle(.secondary)
        }
    }

    private func placementRow(_ entry: Binding<GiriBoardEntry>) -> some View {
        HStack(spacing: 8) {
            GiriEditorLabel("公式の順位")
            AppInfoButton(title: "公式の順位", message: "主催が発表した組の中の順位です。分かる時は、点から出した順位より優先します。", tintColor: AppSectionAccent.artist)
            Spacer(minLength: 8)
            TextField("未入力", value: entry.placement, format: .number)
                .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(maxWidth: 80)
            Text("位").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func resultRows(_ entry: Binding<GiriBoardEntry>) -> some View {
        Picker(selection: entry.result) {
            Text("未入力").tag("")
            ForEach(GiriBoardEntryResult.allCases) { (item: GiriBoardEntryResult) in Text(item.title).tag(item.rawValue) }
        } label: { GiriEditorLabel("結果") }
        .pickerStyle(.menu).tint(Color.primary)
        if entry.wrappedValue.entryResult == .advanced {
            Picker(selection: entry.advanceReason) {
                Text("未設定").tag("")
                ForEach(GiriAdvanceReason.allCases) { (item: GiriAdvanceReason) in Text(item.title).tag(item.rawValue) }
            } label: { GiriEditorLabel("通過の理由") }
            .pickerStyle(.menu).tint(Color.primary)
        }
    }
}

/// 段階全体の点の順位（全員の点がそろうまでは暫定）。
struct GiriBoardRankingView: View {
    @EnvironmentObject private var store: GiriStore
    let board: GiriStageBoard
    let title: String

    var body: some View {
        let ranking = giriBoardOverallRanking(board)
        List {
            Section {
                AppCardSectionTitle(title: ranking.isComplete ? "全体の順位" : "全体の順位（暫定）", systemImage: "list.number", accentColor: AppSectionAccent.ticket,
                                    infoTitle: "全体の順位について",
                                    infoMessage: "組ごとの点を合わせた順位です。点が欠けている人がいる間は暫定で、確定の順位にはしません。")
                    .listRowSeparator(.hidden)
                if ranking.isEmpty {
                    CenteredEmptyMessage(text: "まだ点がありません")
                }
                ForEach(ranking.standings) { standing in
                    HStack(spacing: 10) {
                        Text(standing.rank.map { "\($0)" } ?? "–").font(.subheadline.weight(.bold)).monospacedDigit()
                            .frame(width: 30, alignment: .trailing)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(standing.name).font(store.preferences.isSelf(standing.name) ? .body.weight(.bold) : .body)
                            if !standing.blockName.isEmpty { Text(standing.blockName).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer(minLength: 8)
                        Text(standing.total.map(giriBoardPointText) ?? "未入力").font(.subheadline).monospacedDigit()
                            .foregroundStyle(standing.total == nil ? Color.secondary : Color.primary)
                    }
                }
            }
            .appSectionCardStyle(accentColor: AppSectionAccent.ticket)
        }
        .environment(\.defaultMinListRowHeight, settingsMinimumListRowHeight)
        .appIndexListStyle()
        .navigationTitle((title.isEmpty ? "段階" : title) + "の順位")
        .navigationBarTitleDisplayMode(.inline)
        .giriNavigationBarStyle()
    }
}

// MARK: - 0.25 会の中の結果（ミニトナメ・ミニ組手・総当たりなど）

@MainActor
struct GiriSideResultEditor: View {
    @EnvironmentObject private var store: GiriStore
    @Environment(\.dismiss) private var dismiss
    let eventID: String
    let candidates: [String]
    @State private var draft: GiriSideResult
    @State private var original: GiriSideResult
    @State private var deleting = false
    @State private var discard = false

    init(eventID: String, item: GiriSideResult, candidates: [String]) {
        self.eventID = eventID
        self.candidates = candidates
        _draft = State(initialValue: item)
        _original = State(initialValue: item)
    }

    private var event: GiriEvent? { store.events.first { $0.id == eventID } }
    private var isNew: Bool { !(event?.sideResults.contains { $0.id == draft.id } ?? false) }
    private var changed: Bool { draft != original }

    /// 種類ごとのよくある結果（押すと入る。自由に書ける）。
    private var quickResults: [String] {
        switch draft.kind {
        case "tournament": return ["優勝", "準優勝", "ベスト4", "1回戦敗退"]
        case "kumite": return ["勝ち", "負け", "引き分け"]
        case "roundRobin": return ["1位", "2位", "3位"]
        default: return []
        }
    }

    var body: some View {
        Form {
            Section {
                AppCardSectionTitle(title: "会の中の結果", systemImage: "flag.checkered", accentColor: AppSectionAccent.ticket,
                                    infoTitle: "会の中の結果", infoMessage: "通常会・企画の中で行ったミニトナメ・ミニ組手・総当たりなどの結果です。戦績・集計には入れません。")
                    .listRowSeparator(.hidden)
                Picker(selection: $draft.kind) {
                    ForEach(GiriSideResult.kinds, id: \.value) { Text($0.title).tag($0.value) }
                } label: { GiriEditorLabel("種類") }
                .pickerStyle(.menu).tint(Color.primary)
                TextField("名前（任意。例：ミニトナメ「〇〇杯」）", text: $draft.title)
                TextField("結果（例：優勝・2勝1敗）", text: $draft.result)
                if !quickResults.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(quickResults, id: \.self) { value in
                                Button(value) { draft.result = value }
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(Capsule().fill(accentActionColor.opacity(0.1)))
                                    .buttonStyle(.plain)
                                    .foregroundStyle(accentActionColor)
                            }
                        }
                    }
                }
            }
            .appSectionCardStyle(accentColor: AppSectionAccent.ticket)
            Section {
                AppCardSectionTitle(title: "一緒に出た人", systemImage: "person.2", accentColor: AppSectionAccent.artist)
                    .listRowSeparator(.hidden)
                GiriNamesField(title: "", names: $draft.members, priorityNames: candidates.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
            }
            .appSectionCardStyle(accentColor: AppSectionAccent.artist)
            Section {
                TextField("メモ", text: $draft.memo, axis: .vertical).lineLimit(2...6)
            }
            .appSectionCardStyle(accentColor: AppSectionAccent.memo)
            if !isNew {
                Section { Button("この結果を削除", role: .destructive) { deleting = true } }
                    .appSectionCardStyle(accentColor: AppSectionAccent.memo)
            }
        }
        .appEditorFormStyle()
        .giriNavigationBarStyle()
        .navigationTitle(isNew ? "結果を追加" : "結果を編集")
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(changed)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { if changed { discard = true } else { dismiss() } } }
            ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).fontWeight(.bold) }
        }
        .giriDiscardChangesAlert(isPresented: $discard) { dismiss() }
        .giriDeleteAlert("結果を削除しますか？", isPresented: $deleting, message: "「\(draft.displayTitle)」の結果を削除します。") {
            guard var event else { return }
            event.sideResults.removeAll { $0.id == draft.id }
            store.run { try store.saveEvent(event); playLiveStairDeleteFeedback(); dismiss() }
        }
    }

    private func save() {
        guard var event else { return }
        var value = draft
        value.title = value.title.trimmingCharacters(in: .whitespacesAndNewlines)
        value.result = value.result.trimmingCharacters(in: .whitespacesAndNewlines)
        value.memo = value.memo.trimmingCharacters(in: .whitespacesAndNewlines)
        value.members = value.members.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if let index = event.sideResults.firstIndex(where: { $0.id == value.id }) { event.sideResults[index] = value } else { event.sideResults.append(value) }
        store.run { try store.saveEvent(event); playLiveStairSaveFeedback(); dismiss() }
    }
}
