import SwiftUI
import UIKit

/// Native detail rows reuse LiveDetailView's Form sections and toolbar editing.
struct GiriEventDetail: View {
    @EnvironmentObject private var store: GiriStore
    @EnvironmentObject private var navigation: GiriNavigation
    @Environment(\.dismiss) private var dismiss
    let eventID: String
    @State private var deleteQuestion = false
    @State private var showResultPrompt = false
    @State private var promptRoundID: String?
    @State private var showCycleEditor = false
    @State private var nextDraft: GiriRoundDraftAction?
    /// 0.33：ネットの大会で、開いた時に勝ち上がったかを聞く回と、その後の次の段階の選び方。
    @State private var advanceRoundID: String?
    @State private var askedAdvance = false
    @State private var nextStageQuestion: GiriNextStageQuestion?
    /// 0.14：この会の中に足した大会（その編集を開く）。
    @State private var newTournamentID: String?
    /// 0.17：畳む／開くを切り替えた段階（ネット大喜利の回）。
    @State private var roundToggles: Set<String> = []

    private var event: GiriEvent? { store.events.first { $0.id == eventID } }
    @State private var addingToCalendar = false
    /// 0.29：大会のルール（登録のあとでも選ぶ・作る・直す）。
    @State private var creatingRule: GiriRule?
    @State private var editingRule: GiriRule?
    /// 0.25：会の中の結果（ミニトナメなど）を直す・足す。
    @State private var editingSideResult: GiriSideResult?

    var body: some View {
        Group {
            if let event {
                Form {
                    basic(event)
                    // 0.36：URLから読んだ会は、開いた時にページを読み直して参加者の増減を出す（会が終わったら確定する）。
                    if event.participantSync != nil { GiriParticipantWatchSection(eventID: event.id) }
                    if event.eventFormat == .live && (event.parentEventId != nil || store.events.contains { $0.parentEventId == event.id }) {
                        innerTournaments(event)
                    }
                    if event.isKumiteEvent {
                        // 0.24：組手は主役を先に、対戦相手（出順）をその後に出す。
                        if !event.kumiteMains.isEmpty { participants(event.kumiteMains, title: "主役", numbered: false) }
                        if !event.kumiteOpponents.isEmpty { participants(event.kumiteOpponentOrder, title: "対戦相手", numbered: true) }
                    } else if (event.meetingType == .tournament || event.battleKind != nil) && event.tournamentFormat != .individual {
                        // チーム戦はチームとして表示し、チームに分けていない参加者（即席チーム）だけを出す。
                        if !event.unassignedParticipants.isEmpty { participants(event.unassignedParticipants, title: "チーム未定の参加者", numbered: false) }
                    } else if !event.participants.isEmpty && !(event.eventFormat.isOnline && event.meetingType == .tournament) {
                        let bracket = event.knockout && event.meetingType == .tournament
                        participants(event.participants, title: bracket ? "トーナメント表" : "参加者", numbered: bracket)
                    }
                    teams(event)
                    if event.meetingType == .tournament { ruleSection(event) }
                    if event.isKumiteEvent { kumiteSection(event) }
                    // 0.25：通常会・企画の中のミニトナメ・ミニ組手・総当たりなどの結果（戦績・集計には入れない）。
                    // 0.27：基本情報で「対戦がある」にした会と、もう結果を入れた会だけに出す。
                    if event.meetingType != .tournament && event.eventFormat.hasLiveTiming && (event.battleKind != nil || !event.sideResults.isEmpty) { sideResultsSection(event) }
                    if !event.stageBoards.isEmpty {
                        Section {
                            NavigationLink { GiriBoardBracketView(event: event) } label: {
                                Label("トーナメント表・組み合わせ", systemImage: "rectangle.split.3x1")
                            }
                            .tint(accentActionColor)
                        }.appEventDetailCardStyle(accentColor: AppSectionAccent.ticket)
                    }
                    thoughtsLink(event)
                    // 0.37：出題リスト（この会に使う予定・使ったお題）。自分が主催の会と、使用のある会に出す。
                    if event.isHosted(byKeys: store.preferences.selfKeys) || store.notes.contains(where: { $0.uses.contains { $0.eventID == event.id } }) {
                        GiriPromptSetSection(event: event)
                    }
                    if event.eventFormat.hasOnlineRounds {
                        // 0.17：新しい段階を上に。各段階は畳める（いちばん新しい段階だけ開いておく）。
                        // 0.33：敗退した後の、結果もお題・回答もない回（勝ち進んでいない回）は出さない。
                        let visible = visibleRounds(event)
                        ForEach(Array(visible.reversed())) { round in
                            roundSection(event, round: round, isNewest: visible.last?.id == round.id)
                        }
                        if event.meetingType == .tournament && canAddNextStage(event, visible: visible) {
                            // 1回目に「全N回」を入れた段階は次の回、それ以外は次の段階を候補から選んで追加する。
                            let parallel = giriNextRoundIsParallel(event.effectiveRounds)
                            Section {
                                Button {
                                    if parallel { nextDraft = .sameStage }
                                    else { nextStageQuestion = giriOnlineNextStageQuestion(event, rule: store.appliedRule(for: event), allowSameStage: false) }
                                } label: {
                                    Label(parallel ? "同じ段階の次の回を追加" : "次の段階を追加", systemImage: "plus.circle")
                                }
                            }.appEventDetailCardStyle(accentColor: AppSectionAccent.artist)
                        }
                    }
                    if event.meetingType == .casual && event.onlineSiteId != nil { cycleResults(event) }
                    if event.meetingType == .tournament { resultSections(event) }
                    if !event.memo.isEmpty {
                        Section {
                            GiriEventCardSectionTitle(title: "メモ", systemImage: "text.alignleft", accentColor: AppSectionAccent.memo).listRowSeparator(.hidden)
                            Text(event.memo).textSelection(.enabled)
                        }.appEventDetailCardStyle(accentColor: AppSectionAccent.memo)
                    }
                }
                .appEditorFormStyle()
            } else {
                CenteredEmptyMessage(systemImage: "calendar", title: "記録がありません")
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(appBackgroundColor)
            }
        }
        .navigationTitle("詳細")
        .navigationBarTitleDisplayMode(.inline)
        .giriNavigationBarStyle()
        .toolbar {
            if let event {
                // LiveDetailView と同じ並び：ほかの操作 → 削除 → 編集
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        ShareLink(item: shareText(event)) { Label("共有", systemImage: "square.and.arrow.up") }
                        // 0.19：LiveStair と同じく、1件ずつ iPhone のカレンダーに追加できる。
                        if event.eventFormat.hasLiveTiming && (event.startsAt ?? event.eventDate) != nil {
                            Button { addingToCalendar = true } label: { Label("カレンダーに追加", systemImage: "calendar.badge.plus") }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle").foregroundStyle(accentActionColor).frame(width: 32, height: 32)
                    }
                    .accessibilityLabel("ほかの操作")
                    Button(role: .destructive) { deleteQuestion = true } label: {
                        Image(systemName: "trash").foregroundStyle(accentActionColor)
                    }
                    .accessibilityLabel("この記録を削除")
                    NavigationLink { GiriEventEditor(event: event) } label: { Text("編集") }
                }
            }
        }
        .giriDeleteAlert("記録を削除しますか？", isPresented: $deleteQuestion,
                         message: "「\(event?.title ?? "")」を削除します。設定の「最近削除した会」に30日間残ります。") {
            do {
                try store.deleteEvent(eventID, keepsInTrash: true)
                playLiveStairDeleteFeedback()
                dismiss()
            } catch { store.errorMessage = error.localizedDescription }
        }
        .task { offerResultIfNeeded() }
        .alert("結果を入力しますか？", isPresented: $showResultPrompt) {
            Button("後で", role: .cancel) {}
            Button("入力する") {
                if event?.meetingType == .casual && event?.onlineSiteId != nil { showCycleEditor = true }
                else { navigation.openResultEntry(eventID, roundID: promptRoundID) }
            }
        } message: { Text(resultPromptMessage) }
        .navigationDestination(isPresented: $showCycleEditor) { GiriCycleResultEditor(eventID: eventID) }
        .sheet(item: $editingSideResult) { item in
            if let event { NavigationStack { GiriSideResultEditor(eventID: event.id, item: item, candidates: event.participants) } }
        }
        .sheet(isPresented: $addingToCalendar) {
            if let event { GiriCalendarEventEditor(event: event) { addingToCalendar = false }.ignoresSafeArea() }
        }
        .sheet(item: $nextDraft) { action in
            NavigationStack { GiriNextRoundEditor(eventID: eventID, sameStage: action.isSameStage, presetName: action.name) }
        }
        .navigationDestination(item: $newTournamentID) { id in
            if let child = store.events.first(where: { $0.id == id }) { GiriEventEditor(event: child) }
        }
        .modifier(GiriAdvanceDialogs(advanceRoundID: $advanceRoundID, nextStageQuestion: $nextStageQuestion, nextDraft: $nextDraft,
                                     title: advanceTitle,
                                     onAnswer: { id, advanced in answerAdvance(id, advanced: advanced) },
                                     onEnter: { id in navigation.openResultEntry(eventID, roundID: id) }))
    }

    /// 0.33：勝ち進んだところまでの回（敗退の後の、結果もお題・回答もない回は出さない）。
    private func visibleRounds(_ event: GiriEvent) -> [EventRound] {
        let noted = Set(store.notes.filter { $0.eventId == event.id }.compactMap(\.roundId))
        return giriReachedRounds(event, notedRoundIDs: noted)
    }

    /// 0.33：次の段階を足せるか。最終結果を入れた後と、最後の回で敗退した後は出さない。
    private func canAddNextStage(_ event: GiriEvent, visible: [EventRound]) -> Bool {
        guard !event.hasFinalResult else { return false }
        guard let last = visible.last else { return true }
        let stages = event.tournamentResult?.stages ?? []
        return !stages.contains { stage in
            stage.outcome == .eliminated && (stage.roundId == last.id || (stage.roundId == nil && stage.stageId == last.effectiveStageId))
        }
    }

    private var advanceTitle: String {
        guard let id = advanceRoundID, let round = event?.effectiveRounds.first(where: { $0.id == id }) else { return "勝ち上がりましたか？" }
        return "「\(roundTitle(round))」は勝ち上がりましたか？"
    }

    /// 0.33：勝ち上がった・敗退したを結果に入れて保存する。勝ち上がった時は、次の段階を候補から選んで開く。
    private func answerAdvance(_ roundID: String, advanced: Bool) {
        guard let current = store.events.first(where: { $0.id == eventID }) else { return }
        let updated = giriRecordingAdvance(current, roundID: roundID, advanced: advanced)
        do {
            try store.saveResult(event: updated, notes: [])
            playLiveStairSaveFeedback()
        } catch {
            store.errorMessage = error.localizedDescription
            return
        }
        guard advanced else { return }
        let question = giriOnlineNextStageQuestion(updated, rule: store.appliedRule(for: updated))
        // 確認を閉じてから、次の段階の選び方を出す。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { nextStageQuestion = question }
    }

    /// 0.25：会の中の小さな企画の結果。押すと直せる。戦績・集計には入れない。
    private func sideResultsSection(_ event: GiriEvent) -> some View {
        Section {
            GiriEventCardSectionTitle(title: "会の中の結果", systemImage: "flag.checkered", accentColor: AppSectionAccent.ticket)
                .overlay(alignment: .trailing) {
                    AppInfoButton(title: "会の中の結果", message: "ミニトナメ・ミニ組手・総当たりなどの結果を残します。戦績・集計には入れません。", tintColor: AppSectionAccent.ticket)
                }
                .listRowSeparator(.hidden)
            ForEach(event.sideResults) { item in
                Button { editingSideResult = item } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(item.displayTitle).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                            Spacer(minLength: 8)
                            Text(item.result).font(.subheadline.weight(.semibold)).foregroundStyle(AppSectionAccent.ticket)
                        }
                        if !item.members.isEmpty {
                            Text(item.members.joined(separator: "・")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        if !item.memo.isEmpty { Text(item.memo).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Button { editingSideResult = GiriSideResult(kind: event.battleKind ?? "tournament") } label: { Label("結果を追加", systemImage: "plus.circle") }
                .tint(accentActionColor)
        }.appEventDetailCardStyle(accentColor: AppSectionAccent.ticket)
    }

    /// 0.24：組手の結果だけ（主役・対戦相手は上の欄）。対戦ごとの記録は「組手の結果」で入れる。
    private func kumiteSection(_ event: GiriEvent) -> some View {
        let decided = event.kumiteBouts.filter { KumiteOutcome(rawValue: $0.outcome) != nil }
        return Section {
            GiriEventCardSectionTitle(title: "組手の結果", systemImage: "star", accentColor: AppSectionAccent.favorite).listRowSeparator(.hidden)
            if !decided.isEmpty {
                detailValue("通算", giriKumiteRecord(decided).text + "（\(decided.count)戦）")
                ForEach(Array(event.kumiteBouts.enumerated()), id: \.element.id) { index, bout in
                    if let outcome = KumiteOutcome(rawValue: bout.outcome) {
                        HStack(spacing: 10) {
                            Text("第\(index + 1)戦").font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: 48, alignment: .leading)
                            Text(bout.opponents.joined(separator: "・")).font(.subheadline).lineLimit(2)
                            Spacer(minLength: 8)
                            Text(outcome.title).font(.subheadline.weight(.semibold))
                                .foregroundStyle(outcome == .win ? AppSectionAccent.ticket : Color.secondary)
                        }
                    }
                }
            }
            NavigationLink { GiriKumiteResultEditor(eventID: event.id) } label: {
                Label(decided.isEmpty ? "組手の結果を記録" : "組手の結果を見る・直す", systemImage: "square.and.pencil")
            }
            .tint(accentActionColor)
        }.appEventDetailCardStyle(accentColor: AppSectionAccent.favorite)
    }

    /// 0.14：同じ日の会の中の大会。元の会と、この会の中の大会を行き来でき、ここから大会を足せる。
    @ViewBuilder private func innerTournaments(_ event: GiriEvent) -> some View {
        let parent = event.parentEventId.flatMap { id in store.events.first { $0.id == id } }
        let children = store.events.filter { $0.parentEventId == event.id }
            .sorted { $0.createdAt < $1.createdAt }
        Section {
            // 0.27：大会1・大会2…と分けた同じ会の大会。
            GiriEventCardSectionTitle(title: "同じ会の大会", systemImage: "trophy", accentColor: AppSectionAccent.ticket)
                .listRowSeparator(.hidden)
            if let parent {
                NavigationLink { GiriEventDetail(eventID: parent.id) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("元の会").font(.caption).foregroundStyle(.secondary)
                        Text(parent.title).font(.subheadline.weight(.semibold))
                    }
                }
            }
            ForEach(children) { child in
                NavigationLink { GiriEventDetail(eventID: child.id) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(child.title).font(.subheadline.weight(.semibold))
                        let summary = child.finalResultTitle ?? "結果未入力"
                        Text(summary).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            // 0.19：大会を足すのは、戦績の結果の入力（この会の中の大会）から。
        }.appEventDetailCardStyle(accentColor: AppSectionAccent.ticket)
    }

    /// 0.29：大会のルール。選んだルールの中身をそのまま見せ、ここから選ぶ・作る・直すができる。
    private func ruleSection(_ event: GiriEvent) -> some View {
        // 0.37：この大会に適用した時のルール（ルール一覧の内容を後で直しても変わらない）。
        let rule = store.appliedRule(for: event)
        return Section {
            GiriEventCardSectionTitle(title: "ルール", systemImage: "list.bullet.rectangle", accentColor: AppSectionAccent.ticket)
                .listRowSeparator(.hidden)
            HStack(spacing: 8) {
                Text("ルール").foregroundStyle(.secondary)
                Spacer(minLength: 8)
                GiriRuleMenuPicker(kind: event.eventFormat.isOnline ? .online : .live, scope: .tournament, selectedID: event.ruleID,
                                   onSelect: { setRule($0, for: event) },
                                   onCreate: { creatingRule = giriRule(from: event) })
            }
            if let rule {
                GiriRuleDetailRows(rule: rule)
                // 直すのはルール一覧のルール（なければこの大会の写し）。保存すると、この大会は直した内容になる。
                Button("このルールを直す", systemImage: "square.and.pencil") { editingRule = store.rule(rule.id) ?? rule }
                    .buttonStyle(.borderless).font(.subheadline).tint(accentActionColor)
            } else {
                Text("ルールを選ぶか作ると、段階・勝ち抜け・審査方法などをここで見られます。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .appEventDetailCardStyle(accentColor: AppSectionAccent.ticket)
        .sheet(item: $creatingRule) { rule in
            NavigationStack { GiriRuleEditor(rule: rule, isNew: true) { saved in setRule(saved.id, for: event, saved: saved) } }
        }
        .sheet(item: $editingRule) { rule in
            NavigationStack { GiriRuleEditor(rule: rule, contextEventID: event.id) { saved in refreshAppliedRule(saved, for: event) } }
        }
    }

    /// この大会から直したルールの内容を、この大会の写しにする（大会の段階・日程は作り直さない）。
    private func refreshAppliedRule(_ rule: GiriRule, for event: GiriEvent) {
        guard var current = store.events.first(where: { $0.id == event.id }),
              current.ruleID == rule.id || (current.ruleID == nil && current.appliedRule?.id == rule.id) else { return }
        current.ruleID = rule.id
        current.appliedRule = rule
        store.run { try store.saveEvent(current) }
    }

    private func setRule(_ id: String?, for event: GiriEvent, saved: GiriRule? = nil) {
        guard var current = store.events.first(where: { $0.id == event.id }) else { return }
        if let id, let rule = saved ?? store.rule(id) { giriApplyRule(rule, to: &current) } else { current.ruleID = nil; current.appliedRule = nil }
        store.run {
            try store.saveEvent(current)
            playLiveStairSaveFeedback()
        }
    }

    private func basic(_ event: GiriEvent) -> some View {
        Section {
            GiriEventCardSectionTitle(title: "基本情報", systemImage: "slider.horizontal.3", accentColor: AppSectionAccent.live).listRowSeparator(.hidden)
            detailValue("形式", event.eventFormat.title)
            detailValue("会の種類", event.meetingTitle)
            if event.meetingType == .tournament {
                detailValue("参加形式", giriTournamentFormatText(event))
                if event.eventFormat == .live && event.knockout { detailValue("対戦形式", "トーナメント") }
                if !event.judging.isEmpty { detailValue("審査方法", event.judging) }
            }
            // 0.31：道具を持っていく会。
            if event.eventFormat == .live && event.needsTools { detailValue("道具", "持っていく") }
            if let kind = event.battleKind, event.meetingType != .tournament {
                detailValue("対戦", GiriSideResult.kinds.first { $0.value == kind }?.title ?? "その他")
            }
            if event.eventFormat == .live && event.selfRole != .player {
                detailValue("自分の立場", event.selfRole.shortTitle(tournament: event.meetingType == .tournament))
            }
            if !event.isActualParticipant && event.status != .canceled {
                Button {
                    guard var current = self.event else { return }
                    current.isParticipating = true
                    current.isInterested = false
                    if current.status == .canceled { current.status = .planned }
                    let me = store.preferences.selfName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !me.isEmpty && !current.participants.contains(where: { store.preferences.isSelf($0) }) {
                        current.participants.append(me)
                    }
                    store.run {
                        try store.saveEvent(current)
                        playLiveStairSaveFeedback()
                    }
                } label: { Label("この回に参加する", systemImage: "person.badge.plus") }
                    .tint(accentActionColor)
            }
            if event.eventFormat == .live {
                Picker("参加", selection: participationChoice) {
                    Text("参加").tag("participating")
                    Text("興味あり").tag("interested")
                    Text("キャンセル").tag("canceled")
                }.pickerStyle(.menu).tint(.primary)
            }
            detailValue("参加状況", event.participationState().title)
            adaptiveName(event.title)
            if event.eventFormat == .live { seriesRow(event) }
            if !event.hashtag.isEmpty {
                HStack {
                    Text("ハッシュタグ").foregroundStyle(.secondary)
                    Spacer()
                    detailValueText("#" + event.hashtag).textSelection(.enabled)
                }
            }
            if !event.organizer.isEmpty && event.organizerIsGroup {
                if let group = store.groupByName(event.organizer) {
                    NavigationLink { GiriGroupDetail(groupID: group.id) } label: {
                        HStack { Text("主催者").foregroundStyle(.secondary); Spacer(); detailValueText(event.organizerText) }
                    }
                } else { detailValue("主催者", event.organizerText) }
            } else if !event.organizer.isEmpty {
                if let player = store.playerByName(event.organizer) {
                    NavigationLink { GiriPlayerDetail(playerID: player.id) } label: {
                        HStack { Text("主催者").foregroundStyle(.secondary); Spacer(); detailValueText(event.organizer) }
                    }
                } else { detailValue("主催者", event.organizer) }
            }
            if !event.coOrganizers.isEmpty { detailValue("共催", event.coOrganizers.joined(separator: "・")) }
            if !event.mcs.isEmpty { detailValue("MC", event.mcs.joined(separator: "・")) }
            if !event.judges.isEmpty { detailValue("審査員", event.judges.joined(separator: "・")) }
            if !event.reserveNames.isEmpty { detailValue("リザーバー", event.reserveNames.joined(separator: "・")) }
            if event.eventFormat.hasLiveTiming {
                if let day = event.eventDate ?? event.startsAt {
                    HStack {
                        Text("日付").foregroundStyle(.secondary)
                        Spacer()
                        Text(giriDetailDate(day))
                            .font(.body.weight(.semibold))
                            .foregroundColor(liveDateWeekdayColor(day))
                            .multilineTextAlignment(.trailing)
                    }
                } else { detailValue("日付", "未定") }
                if let opens = event.opensAt { detailValue("開場", giriDetailTime(opens)) }
                NavigationLink { GiriLiveTimingEditor(eventID: eventID) } label: {
                    HStack {
                        Text("開始").foregroundStyle(.secondary)
                        Spacer()
                        detailValueText(giriDetailTime(event.startsAt))
                        Text("終了").foregroundStyle(.secondary).padding(.leading, 16)
                        Spacer()
                        detailValueText(giriDetailTime(event.endsAt))
                    }
                }
                if (event.eventFormat == .live || event.eventFormat == .hybrid), let venue = store.venueDirectory.first(where: { $0.id == event.venueId || $0.name == event.venue && !event.venue.isEmpty }) {
                    NavigationLink { GiriVenueDetail(venueID: venue.id) } label: {
                        HStack {
                            Text("会場").foregroundStyle(.secondary)
                            Spacer()
                            detailValueText(venue.name + (venue.prefecture.isEmpty ? "" : "（\(venue.prefecture)）"))
                                .lineLimit(1).minimumScaleFactor(0.62).allowsTightening(true)
                        }
                    }
                } else if event.eventFormat == .live || event.eventFormat == .hybrid { detailValue("会場", event.venue.isEmpty ? "未設定" : event.venue) }
                if !event.venueRoom.isEmpty { detailValue("部屋", event.venueRoom) }
                if event.eventFormat == .live || event.entryFee != nil {
                    detailValue("参加費", event.entryFee.map(giriYenText) ?? "未入力")
                }
            }
            // 募集期間の開始・締切（入れた時だけ）。
            if let start = event.entryStart { detailValue("エントリー開始", GiriDateText.dateTime(start)) }
            if let end = event.entryEnd { detailValue("エントリー締切", GiriDateText.dateTime(end)) }
            // イベントページ・サイトのURL（どの形式でも）。
            if !event.siteUrl.isEmpty, let url = URL(string: event.siteUrl), ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
                Link(destination: url) { Label(event.siteUrl, systemImage: "globe").lineLimit(2) }
            }
            if event.eventFormat != .live {
                if !event.affiliation.isEmpty { detailValue("所属・部", event.affiliation) }
                if !event.block.isEmpty { detailValue("ブロック", event.block) }
            }
        }.appEventDetailCardStyle(accentColor: AppSectionAccent.live)
    }

    /// 同じシリーズ（名前が同じで回数違い、またはシリーズ名が同じ）の会へ。
    @ViewBuilder private func seriesRow(_ event: GiriEvent) -> some View {
        let seriesEvents = giriSeriesEvents(of: event, in: store.events)
        if seriesEvents.count >= 2 || !event.series.isEmpty {
            let key = event.seriesKey
            NavigationLink {
                GiriProfileRecordsPage(title: event.seriesTitle) { $0.eventFormat == .live && $0.seriesKey == key }
            } label: {
                HStack {
                    Text("シリーズ").foregroundStyle(.secondary)
                    Spacer()
                    detailValueText(event.seriesTitle + "（\(seriesEvents.count)回）")
                }
            }
        }
    }

    private func participants(_ names: [String], title: String, numbered: Bool) -> some View {
        Section {
            GiriEventCardSectionTitle(title: title, systemImage: numbered ? "list.number" : "person.2", accentColor: AppSectionAccent.artist)
                .overlay(alignment: .trailing) { Text("\(names.count)人").font(.subheadline).foregroundStyle(.secondary) }
                .listRowSeparator(.hidden)
            ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                HStack(spacing: 8) {
                    if numbered { Text("\(index + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 22, alignment: .trailing) }
                    playerRow(name)
                }
            }
        }.appEventDetailCardStyle(accentColor: AppSectionAccent.artist)
    }

    @ViewBuilder private func teams(_ event: GiriEvent) -> some View {
        ForEach(event.teams) { team in
            Section {
                // 0.30：チーム名を使わない会は、自分のチーム／チームとだけ出す（メンバーは下に並ぶ）。
                GiriEventCardSectionTitle(title: team.name.isEmpty || event.noTeamNames ? (team.isMine || event.myTeamId == team.id ? "自分のチーム" : "チーム") : team.name,
                                    systemImage: team.isMine || event.myTeamId == team.id ? "person.3.fill" : "person.3", accentColor: AppSectionAccent.artist)
                    .listRowSeparator(.hidden)
                ForEach(Array(team.members.enumerated()), id: \.offset) { _, name in playerRow(name) }
            }.appEventDetailCardStyle(accentColor: AppSectionAccent.artist)
        }
        if event.teams.isEmpty, let legacy = event.tournamentResult, legacy.format != .individual,
           !legacy.members.isEmpty || !legacy.teamName.isEmpty {
            Section {
                GiriEventCardSectionTitle(title: legacy.teamName.isEmpty ? "自分のチーム" : legacy.teamName, systemImage: "person.3.fill", accentColor: AppSectionAccent.artist).listRowSeparator(.hidden)
                ForEach(Array(legacy.members.enumerated()), id: \.offset) { _, name in playerRow(name) }
            }.appEventDetailCardStyle(accentColor: AppSectionAccent.artist)
        }
    }

    @ViewBuilder private func playerRow(_ name: String) -> some View {
        if let player = store.playerByName(name) {
            NavigationLink { GiriPlayerDetail(playerID: player.id) } label: {
                HStack(spacing: 10) {
                    if store.showPlayerIcons {
                        if let data = Data(base64Encoded: player.iconDataBase64), let image = UIImage(data: data) {
                            Image(uiImage: image).resizable().scaledToFill().frame(width: 32, height: 32).clipShape(Circle())
                        } else {
                            Image(systemName: "person.fill").foregroundStyle(AppSectionAccent.artist).frame(width: 32, height: 32)
                                .background(AppSectionAccent.artist.opacity(0.14)).clipShape(Circle())
                        }
                    }
                    Text(name).foregroundStyle(.primary)
                }
            }
        } else { Text(name) }
    }

    @ViewBuilder private func resultSections(_ event: GiriEvent) -> some View {
        if event.isSelfPlayer { ownResultSection(event) }
        standingsSection(event)
    }

    private func ownResultSection(_ event: GiriEvent) -> some View {
        Section {
            HStack {
                GiriEventCardSectionTitle(title: "自分の結果", systemImage: "trophy", accentColor: AppSectionAccent.ticket)
                // 結果入力は戦績タブで開く（この詳細は一覧タブに残る）。
                Button { navigation.openResultEntry(eventID) } label: { Text(event.hasRecordedResult ? "編集" : "記録").font(.subheadline) }
                    .buttonStyle(.borderless)
                    .tint(accentActionColor)
            }.listRowSeparator(.hidden)
            if event.hasFinalResult {
                detailValue("最終結果", event.finalResultTitle ?? "未記録")
            } else {
                detailValue("進行状況", latestProgress(event))
            }
            if let rank = event.effectivePlacement, event.finalResultTitle != "\(rank)位", rank > 2 { detailValue("最終順位", "\(rank)位") }
            if let result = event.tournamentResult, !result.memo.isEmpty { Text(result.memo).textSelection(.enabled) }
            else if !event.resultText.isEmpty { Text(event.resultText).textSelection(.enabled) }
            ForEach(event.tournamentResult?.stages ?? []) { stage in
                Button { navigation.openResultEntry(eventID, roundID: stage.roundId, stageID: stage.id) } label: {
                    HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(stage.name).font(.headline).foregroundStyle(.primary)
                        let format = [stage.group, stage.lineup, stage.judging].filter { !$0.isEmpty }
                        if !format.isEmpty { Text(format.joined(separator: "・")).font(.caption).foregroundStyle(.secondary) }
                        HStack(spacing: 10) {
                            let text = giriStageResultText(stage)
                            if !text.isEmpty { Text(text.hasPrefix(stage.name) ? String(text.dropFirst(stage.name.count)).trimmingCharacters(in: .whitespaces) : text) }
                            if let rank = stage.teamPlacement { Text("チーム\(rank)位") }
                            if let rank = stage.individualPlacement { Text("個人\(rank)位") }
                        }.font(.subheadline).foregroundStyle(.secondary)
                        if let points = stage.points, let voters = stage.voterCount, let perVoter = stage.pointsPerVoter {
                            Text(points.formatted(.number.precision(.fractionLength(0...2))) + "点 ÷ \(voters)人 = 1人あたり " + giriScoreText(perVoter))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        if !stage.memo.isEmpty { Text(stage.memo).font(.subheadline).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }.appEventDetailCardStyle(accentColor: AppSectionAccent.ticket)
    }

    /// 大会の上位成績。プレイヤーとして出ていない大会（主催・観覧など）は、ここから記録する。
    @ViewBuilder private func standingsSection(_ event: GiriEvent) -> some View {
        if !event.standings.isEmpty || !event.isSelfPlayer {
            Section {
                HStack {
                    GiriEventCardSectionTitle(title: "大会の上位成績", systemImage: "medal", accentColor: AppSectionAccent.ticket)
                    if !event.isSelfPlayer {
                        Button { navigation.openResultEntry(eventID) } label: { Text(event.standings.isEmpty ? "記録" : "編集").font(.subheadline) }
                            .buttonStyle(.borderless)
                            .tint(accentActionColor)
                    }
                }.listRowSeparator(.hidden)
                if event.standings.isEmpty {
                    Text("まだ記録がありません").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(event.standings.sorted { $0.placement < $1.placement }) { standing in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(standing.placement == 1 ? "優勝" : standing.placement == 2 ? "準優勝" : "\(standing.placement)位").font(.headline)
                            if !standing.teamName.isEmpty { Text(standing.teamName).font(.headline) }
                        }
                        ForEach(Array(standing.playerNames.enumerated()), id: \.offset) { _, name in playerRow(name) }
                        if !standing.memo.isEmpty { Text(standing.memo).font(.subheadline).foregroundStyle(.secondary) }
                    }
                }
            }.appEventDetailCardStyle(accentColor: AppSectionAccent.ticket)
        }
    }

    // LiveDetailView.swift adaptiveEventNameRow and detailValueText.
    private func adaptiveName(_ value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text("会・大会名").foregroundStyle(.secondary)
                Spacer(minLength: 16)
                detailValueText(value)
                    .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("会・大会名").foregroundStyle(.secondary)
                detailValueText(value)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 2)
        }
        .textSelection(.enabled)
    }

    private func detailValueText(_ value: String) -> some View {
        Text(value.isEmpty ? "未設定" : value)
            .font(.body.weight(.semibold))
            .foregroundStyle(.primary)
            .multilineTextAlignment(.trailing)
    }

    private func detailValue(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            detailValueText(value)
        }
    }

    private var participationChoice: Binding<String> {
        Binding(get: {
            guard let event else { return "participating" }
            return event.status == .canceled ? "canceled" : event.isInterested ? "interested" : "participating"
        }, set: { value in
            guard var current = event else { return }
            current.isInterested = value == "interested"
            current.isParticipating = value == "participating"
            if value == "canceled" { current.status = .canceled }
            else if current.status == .canceled || value == "interested" { current.status = .planned }
            store.run { try store.saveEvent(current) }
        })
    }

    private func roundTitle(_ round: EventRound) -> String {
        guard let number = giriRoundNumberText(round, in: event?.effectiveRounds ?? []) else { return round.name }
        return "\(round.name) \(number)"
    }

    private func thoughtsLink(_ event: GiriEvent) -> some View {
        Section {
            GiriEventCardSectionTitle(title: "お題・回答", systemImage: "lightbulb", accentColor: AppSectionAccent.memo).listRowSeparator(.hidden)
            // 0.35：お題があれば回答を入れる画面、なければお題を入れる画面（ネットの会は今の回）。
            Button { navigation.openPrompt(eventID: event.id) } label: {
                HStack {
                    Label("お題/回答を開く", systemImage: "arrow.up.forward.square")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }
            }.tint(accentActionColor)
        }.appEventDetailCardStyle(accentColor: AppSectionAccent.memo)
    }

    private func roundSection(_ event: GiriEvent, round: EventRound, isNewest: Bool) -> some View {
        Section {
            Button {
                withAnimation { toggleRound(round.id, newest: isNewest) }
            } label: {
                HStack {
                    GiriEventCardSectionTitle(title: roundTitle(round), systemImage: "calendar", accentColor: AppSectionAccent.artist)
                    Spacer(minLength: 8)
                    if !roundExpanded(round.id, newest: isNewest), !round.block.isEmpty {
                        Text(round.block).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Image(systemName: roundExpanded(round.id, newest: isNewest) ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowSeparator(.hidden)
            if roundExpanded(round.id, newest: isNewest) { roundRows(event, round: round) }
        }.appEventDetailCardStyle(accentColor: AppSectionAccent.artist)
    }

    /// 畳んだ／開いた段階。何も触っていない時は、いちばん新しい段階だけ開く。
    private func roundExpanded(_ id: String, newest: Bool) -> Bool {
        roundToggles.contains(id) ? !newest : newest
    }

    private func toggleRound(_ id: String, newest: Bool) {
        if roundToggles.contains(id) { roundToggles.remove(id) } else { roundToggles.insert(id) }
    }

    @ViewBuilder private func roundRows(_ event: GiriEvent, round: EventRound) -> some View {
            if !round.block.isEmpty { detailValue("ブロック", round.block) }
            scheduleValue("投稿開始", round.submissionStart)
            scheduleValue("投稿締切", round.submissionEnd)
            scheduleValue("投票開始", round.votingStart)
            scheduleValue("投票締切", round.votingEnd)
            NavigationLink("日程を編集") { GiriRoundEditor(eventID: eventID, round: round) }
            GiriRoundPromptActions(event: event, roundID: round.id)
            if event.meetingType == .tournament {
                Button { navigation.openResultEntry(eventID, roundID: round.id) } label: {
                    HStack {
                        Text("この回の結果").foregroundStyle(.primary)
                        Spacer()
                        Text(roundResult(event, round: round)).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
    }

    private func scheduleValue(_ title: String, _ date: Date?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(GiriDateText.dateTime(date)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
        }
    }

    private func cycleResults(_ event: GiriEvent) -> some View {
        Section {
            GiriEventCardSectionTitle(title: "この回の結果", systemImage: "chart.bar", accentColor: AppSectionAccent.ticket).listRowSeparator(.hidden)
            if !event.siteSeason.isEmpty { detailValue("シーズン", event.siteSeason) }
            if let number = event.siteCycleNumber { detailValue("対象回", "第\(number)回") }
            if !event.affiliation.isEmpty { detailValue("今回のリーグ", event.affiliation) }
            if event.leagueMovement != .unchanged { detailValue("リーグの変更", event.leagueMovement.title) }
            if event.siteQualification != .none { detailValue("特別戦への出場", event.siteQualification.title) }
            if let placement = event.cyclePlacement { detailValue("順位", "\(placement)位") }
            if !event.cycleResult.isEmpty { Text(event.cycleResult).textSelection(.enabled) }
            if !event.nextAffiliation.isEmpty { detailValue("変更後のリーグ", event.nextAffiliation) }
            if let effective = event.nextLeagueEffectiveDate, event.leagueMovement != .unchanged { detailValue("リーグ変更の適用日", GiriDateText.dateTime(effective)) }
            let progress = GiriCycleAnswerProgress(eventID: event.id, notes: store.notes)
            if progress.total > 0 { Text(progress.text).font(.subheadline).foregroundStyle(.secondary) }
            NavigationLink(event.hasCycleResult || progress.recorded > 0 ? "結果を編集" : "結果を入力") { GiriCycleResultEditor(eventID: eventID) }
        }.appEventDetailCardStyle(accentColor: AppSectionAccent.ticket)
    }

    private func roundResult(_ event: GiriEvent, round: EventRound) -> String {
        guard let stage = event.tournamentResult?.stages.first(where: { $0.roundId == round.id && $0.hasRecord }) else {
            // 0.37：お題/回答で入れた提出回答の結果があれば、それを出す（回答が1つなら順位も）。
            let answers = giriRoundOwnAnswerResults(in: store.notes, eventID: event.id, roundID: round.id)
            if answers.count == 1, let placement = answers[0].placement { return "\(placement)位（回答の結果）" }
            return answers.isEmpty ? "未入力" : "回答の結果あり"
        }
        var values: [String] = []
        if stage.outcome != .unrecorded { values.append(stage.outcome.title) }
        if let placement = stage.placement { values.append("\(placement)位") }
        return values.isEmpty ? "入力済み" : values.joined(separator: "・")
    }

    private func latestProgress(_ event: GiriEvent) -> String {
        let summary = event.resultProgressSummary
        if !summary.isEmpty { return summary }
        let stages = event.tournamentResult?.stages ?? []
        for round in event.effectiveRounds.reversed() {
            if let stage = stages.first(where: { $0.roundId == round.id && $0.outcome != .unrecorded }) { return stage.outcome.title }
        }
        return stages.last(where: { $0.outcome != .unrecorded })?.outcome.title ?? "未記録"
    }

    private func offerResultIfNeeded() {
        guard let event, event.isActualParticipant, event.isSelfPlayer else { return }
        guard event.meetingType == .tournament || event.onlineSiteId != nil else { return }
        let now = Date()
        // 0.33：ネットの大会は、準決勝までの最後の回の投票が終わったら、開いた時に勝ち上がったかを聞く（答えるまで次の段階は足さない）。
        if !askedAdvance, let round = giriAdvanceQuestionRound(event, now: now) {
            askedAdvance = true
            do {
                // 同じ回の「結果を入力しますか？」は出さない。
                try store.markResultPrompted(eventID: eventID, key: "round:" + round.id)
                advanceRoundID = round.id
            } catch { store.errorMessage = error.localizedDescription }
            return
        }
        if event.eventFormat.hasOnlineRounds && !event.effectiveRounds.isEmpty {
            let finished = event.effectiveRounds.filter { round in
                guard let end = round.votingEnd, end <= now else { return false }
                let key = "round:" + round.id
                guard !event.promptedResultKeys.contains(key) else { return false }
                if event.meetingType == .casual {
                    let progress = GiriCycleAnswerProgress(eventID: event.id, notes: store.notes)
                    return !event.hasCycleResult && (progress.total == 0 || progress.recorded < progress.total)
                }
                // 0.37：お題/回答で提出した回答の結果を入れた回は、入力済みとして案内しない。
                return !event.hasRecordedResult(for: round)
                    && giriRoundOwnAnswerResults(in: store.notes, eventID: event.id, roundID: round.id).isEmpty
            }.sorted { ($0.votingEnd ?? .distantPast) > ($1.votingEnd ?? .distantPast) }
            guard let round = finished.first else { return }
            do {
                try store.markResultPrompted(eventID: eventID, key: "round:" + round.id)
                promptRoundID = round.id
                showResultPrompt = true
            } catch { store.errorMessage = error.localizedDescription }
        } else if event.meetingType == .tournament && event.hasEnded() && !event.hasFinalResult && !event.promptedResultKeys.contains("final") {
            do {
                try store.markResultPrompted(eventID: eventID, key: "final")
                promptRoundID = nil
                showResultPrompt = true
            } catch { store.errorMessage = error.localizedDescription }
        }
    }

    private var resultPromptMessage: String {
        if let id = promptRoundID, let round = event?.effectiveRounds.first(where: { $0.id == id }) { return roundTitle(round) }
        return event?.title ?? ""
    }

    private func shareText(_ event: GiriEvent) -> String {
        var lines = [event.title, event.eventFormat.title + "・" + event.meetingTitle]
        if let day = event.eventDate ?? event.startsAt { lines.append(giriDetailDate(day)) }
        if !event.venue.isEmpty { lines.append(event.venue) }
        if !event.siteUrl.isEmpty { lines.append(event.siteUrl) }
        if let outcome = event.tournamentResult?.outcome, outcome != .unrecorded { lines.append(outcome.title) }
        if !event.memo.isEmpty { lines.append(event.memo) }
        return lines.joined(separator: "\n")
    }
}

struct GiriLiveTimingEditor: View {
    @EnvironmentObject private var store: GiriStore
    @Environment(\.dismiss) private var dismiss
    let eventID: String
    @State private var day: Date?
    @State private var start: Date?
    @State private var end: Date?
    @State private var opens: Date?
    @State private var loaded = false
    @State private var originalDay: Date?
    @State private var originalStart: Date?
    @State private var originalEnd: Date?
    @State private var originalOpens: Date?
    @State private var isLive = false
    @State private var leave = false

    private var dirty: Bool { day != originalDay || start != originalStart || end != originalEnd || opens != originalOpens }
    var body: some View {
        Form {
            Section {
                GiriEventCardSectionTitle(title: "日付・時刻", systemImage: "calendar", accentColor: AppSectionAccent.live).listRowSeparator(.hidden)
                OptionalDateRow(title: "日付", selection: $day, components: .date)
                if isLive { OptionalDateRow(title: "開場", selection: $opens) }
                OptionalDateRow(title: "開始", selection: $start)
                OptionalDateRow(title: "終了", selection: $end)
            }.appEventDetailCardStyle(accentColor: AppSectionAccent.live)
        }.appEditorFormStyle()
            .navigationTitle("日程を編集").navigationBarTitleDisplayMode(.inline)
            .giriNavigationBarStyle()
            .navigationBarBackButtonHidden(dirty)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if dirty { Button { leave = true } label: { Image(systemName: "chevron.left") }.accessibilityLabel("戻る") }
                }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: save) }
            }
            .onAppear {
                if !loaded, let event = store.events.first(where: { $0.id == eventID }) {
                    day = event.eventDate; start = event.startsAt; end = event.endsAt; opens = event.opensAt
                    isLive = event.eventFormat == .live
                    originalDay = day; originalStart = start; originalEnd = end; originalOpens = opens; loaded = true
                }
            }
            .interactiveDismissDisabled(dirty)
            .giriDiscardChangesAlert(isPresented: $leave) { dismiss() }
    }
    private func save() {
        guard var event = store.events.first(where: { $0.id == eventID }) else { return }
        event.eventDate = day; event.startsAt = start; event.endsAt = end
        if isLive { event.opensAt = opens }
        do { try giriEditorValidate(event); try store.saveEvent(event); playLiveStairSaveFeedback(); dismiss() }
        catch { store.errorMessage = error.localizedDescription }
    }
}

private func giriDetailDate(_ day: Date) -> String {
    GiriDateText.day(day)
}

private func giriDetailTime(_ date: Date?) -> String {
    GiriDateText.time(date)
}

/// 0.33：ネットの大会の「勝ち上がりましたか？」と、次の段階の選び方（詳細の本体の式を短くするため分ける）。
struct GiriAdvanceDialogs: ViewModifier {
    @Binding var advanceRoundID: String?
    @Binding var nextStageQuestion: GiriNextStageQuestion?
    @Binding var nextDraft: GiriRoundDraftAction?
    let title: String
    let onAnswer: (String, Bool) -> Void
    let onEnter: (String) -> Void

    func body(content: Content) -> some View {
        content
            .confirmationDialog(title, isPresented: Binding(get: { advanceRoundID != nil }, set: { if !$0 { advanceRoundID = nil } }),
                                titleVisibility: .visible, presenting: advanceRoundID) { id in
                Button("勝ち上がった") { onAnswer(id, true) }
                Button("敗退した") { onAnswer(id, false) }
                Button("結果を入力する") { onEnter(id) }
                Button("あとで", role: .cancel) {}
            } message: { _ in
                Text("勝ち上がった時は、次の段階を選んで日程を入れます。敗退した時は、最終結果も入れます。")
            }
            .confirmationDialog(nextStageQuestion?.title ?? "", isPresented: Binding(get: { nextStageQuestion != nil }, set: { if !$0 { nextStageQuestion = nil } }),
                                titleVisibility: .visible, presenting: nextStageQuestion) { question in
                if question.sameStage {
                    Button("追加する") { nextDraft = GiriRoundDraftAction.sameStage }
                } else {
                    ForEach(question.candidates, id: \.self) { name in
                        Button(name) { nextDraft = GiriRoundDraftAction.named(name) }
                    }
                    Button("ほかの名前で追加") { nextDraft = GiriRoundDraftAction.nextStage }
                }
                Button("あとで", role: .cancel) {}
            } message: { question in Text(question.message) }
    }
}
