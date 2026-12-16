import SwiftUI

/// サイトの詳細・編集・結果入力は、下から出すシートではなく、そのタブの中で遷移する。
enum GiriSiteRoute: Hashable, Identifiable {
    case detail(String)
    case editor(String)
    case cycleResult(String)
    /// 0.14：過去に参加した回を追加する（サイトのID）。
    case pastCycle(String)
    /// 0.23：現在の状況（今の状態・締切・次のお題）だけを直す（サイトのID）。
    case status(String)
    var id: String {
        switch self {
        case .detail(let id): return "detail:" + id
        case .editor(let id): return "editor:" + id
        case .cycleResult(let id): return "result:" + id
        case .pastCycle(let id): return "past:" + id
        case .status(let id): return "status:" + id
        }
    }
}

struct GiriSiteRouteView: View {
    @EnvironmentObject private var store: GiriStore
    let route: GiriSiteRoute
    var body: some View {
        switch route {
        case .detail(let id): GiriSiteDetail(siteID: id)
        case .editor(let id):
            if let site = store.onlineSiteById(id) { GiriSiteEditor(site: site) }
            else { CenteredEmptyMessage(systemImage: "globe", title: "サイトが見つかりません") }
        case .cycleResult(let id): GiriCycleResultEditor(eventID: id)
        case .pastCycle(let id): GiriSitePastCycleEditor(siteID: id)
        case .status(let id):
            if let site = store.onlineSiteById(id) { GiriSiteEditor(site: site, statusOnly: true) }
            else { CenteredEmptyMessage(systemImage: "globe", title: "サイトが見つかりません") }
        }
    }
}

/// 0.14：一覧に出ていない、過去に参加した回を追加する。投稿の締切が分かれば作れる。
/// ルールが複雑なサイトでは、違うシーズンの回に「今のシーズンとルールが同じか」も残す。
struct GiriSitePastCycleEditor: View {
    @EnvironmentObject private var store: GiriStore
    @Environment(\.dismiss) private var dismiss
    let siteID: String
    @State private var seasonName = ""
    @State private var cycleNumber: Int?
    @State private var kind: SitePeriodKind = .regular
    @State private var deadline: Date?
    @State private var votingEnd: Date?
    @State private var league = ""
    @State private var sameRules = true
    @State private var initialized = false
    @State private var discard = false
    @State private var initialSeason = ""

    private var site: OnlineSite? { store.onlineSiteById(siteID) }
    private var changed: Bool { deadline != nil || cycleNumber != nil || seasonName != initialSeason || !league.isEmpty }
    private var usesSeasons: Bool { site.map(siteUsesSeasons) ?? false }
    /// 今のシーズンと違うシーズンで、ルールが複雑なサイトの時だけルールを聞く。
    private var asksRules: Bool {
        guard let site, usesSeasons, siteHasComplexRules(site, events: store.events) else { return false }
        let name = seasonName.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && playerSearchKey(name) != playerSearchKey(site.cycleSettings?.seasonName ?? "")
    }
    /// 記録済みのシーズン名（新しい順）。
    private var knownSeasons: [String] {
        var names: [String] = []
        if let current = site?.cycleSettings?.seasonName, !current.isEmpty { names.append(current) }
        let past = store.events.filter { $0.onlineSiteId == siteID && !$0.siteSeason.isEmpty }
            .sorted { ($0.participationStartDate ?? $0.createdAt) > ($1.participationStartDate ?? $1.createdAt) }
        for event in past where !names.contains(where: { playerSearchKey($0) == playerSearchKey(event.siteSeason) }) {
            names.append(event.siteSeason)
        }
        return names
    }

    var body: some View {
        Form {
            scheduleSection
            cycleSection
            if asksRules { rulesSection }
        }
        .appEditorFormStyle()
        .navigationTitle("参加した回を追加").navigationBarTitleDisplayMode(.inline)
        .giriNavigationBarStyle()
        .navigationBarBackButtonHidden(changed)
        .interactiveDismissDisabled(changed)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if changed { Button { discard = true } label: { Image(systemName: "chevron.left") }.accessibilityLabel("戻る") }
            }
            ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).fontWeight(.bold).disabled(deadline == nil) }
        }
        .giriDiscardChangesAlert(isPresented: $discard) { dismiss() }
        .onAppear(perform: load)
    }

    /// 0.40：まだ記録していない過去の回を日程から出す。押すと参加した回として追加する（画面は閉じず、続けて追加できる）。
    @ViewBuilder private var scheduleSection: some View {
        if let site {
            let choices = sitePastCycleChoices(site, events: store.events)
            if !choices.isEmpty {
                Section {
                    AppCardSectionTitle(title: "日程から選ぶ", systemImage: "calendar", accentColor: AppSectionAccent.live,
                                        infoTitle: "日程から選ぶ",
                                        infoMessage: "サイトの日程から、まだ記録していない過去の回を出します。押すと参加した回として追加します。")
                        .listRowSeparator(.hidden)
                    ForEach(choices, id: \.cycleKey) { descriptor in
                        Button { addFromSchedule(descriptor) } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(siteCycleTitle(site, descriptor: descriptor)).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                    if let deadline = descriptor.round.submissionEnd {
                                        Text("投稿の締切 " + GiriDateText.day(deadline)).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "plus.circle").foregroundStyle(accentActionColor)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(siteCycleTitle(site, descriptor: descriptor) + "を参加した回として追加")
                    }
                }.appSectionCardStyle(accentColor: AppSectionAccent.live)
            }
        }
    }

    private func addFromSchedule(_ descriptor: SiteCycleDescriptor) {
        store.run {
            try store.createSiteCycle(siteID, descriptor: descriptor, join: true)
            playLiveStairSaveFeedback()
        }
    }

    private var cycleSection: some View {
        Section {
            AppCardSectionTitle(title: "参加した回", systemImage: "clock.arrow.circlepath", accentColor: AppSectionAccent.artist,
                                infoTitle: "参加した回の追加",
                                infoMessage: "日程にない過去の回を、投稿の締切から追加します。お題・回答と結果はあとから入れられます。")
                .listRowSeparator(.hidden)
            if usesSeasons { seasonRow }
            Picker("日程", selection: $kind) {
                ForEach(SitePeriodKind.allCases) { value in Text(value.title).tag(value) }
            }.pickerStyle(.menu).tint(Color.primary)
            if kind == .regular {
                HStack(spacing: 12) {
                    GiriEditorLabel("回")
                    Spacer(minLength: 8)
                    Text("第").foregroundStyle(.secondary)
                    TextField("任意", value: $cycleNumber, format: .number)
                        .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(maxWidth: 72)
                    Text("回").foregroundStyle(.secondary)
                }
            }
            OptionalDateRow(title: "投稿の締切", selection: Binding(get: { deadline }, set: { value in
                deadline = value
                if let value, let site { votingEnd = addCalendarDays(value, site.votingDays) }
            }))
            OptionalDateRow(title: "投票の締切", selection: $votingEnd)
            if site?.hasAffiliations == true {
                HStack(spacing: 12) {
                    GiriEditorLabel("リーグ")
                    TextField("その回のリーグ", text: $league).multilineTextAlignment(.trailing)
                }
            }
        }.appSectionCardStyle(accentColor: AppSectionAccent.artist)
    }

    private var seasonRow: some View {
        HStack(spacing: 12) {
            GiriEditorLabel("シーズン")
            TextField("シーズン名", text: $seasonName).multilineTextAlignment(.trailing)
            if knownSeasons.count > 1 {
                Menu {
                    ForEach(knownSeasons, id: \.self) { name in Button(name) { seasonName = name } }
                } label: {
                    Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .accessibilityLabel("記録済みのシーズンから選ぶ")
            }
        }
    }

    private var rulesSection: some View {
        Section {
            AppCardSectionTitle(title: "ルール", systemImage: "list.bullet.rectangle", accentColor: AppSectionAccent.memo)
                .listRowSeparator(.hidden)
            Picker("今のシーズンと", selection: $sameRules) {
                Text("同じ").tag(true)
                Text("違う").tag(false)
            }.pickerStyle(.menu).tint(Color.primary)
        }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
    }

    private func load() {
        guard !initialized, let site else { return }
        initialized = true
        seasonName = site.cycleSettings?.seasonName ?? ""
        initialSeason = seasonName
    }

    private func save() {
        guard let deadline else { return }
        var input = SitePastCycleInput(deadline: deadline)
        input.seasonName = seasonName
        input.cycleNumber = kind == .regular ? cycleNumber : nil
        input.kind = kind
        input.votingEnd = votingEnd
        input.league = league
        input.sameRulesAsCurrent = asksRules ? sameRules : true
        store.run {
            try store.addPastSiteCycle(siteID, input: input)
            playLiveStairSaveFeedback()
            dismiss()
        }
    }
}

/// 0.35：一覧のサイトのカード。大会のカードと同じ形にする（上に今の状況と締切、名前と札、下にシーズン・回・締切）。
/// 投稿する・見送るはカードに出さず、サイト詳細の日程の「投稿する」で決める。
struct GiriSiteListCard: View {
    @EnvironmentObject private var store: GiriStore
    let site: OnlineSite
    let now: Date
    private var accent: Color { GiriEventPresentation.accent(site.format) }

    var body: some View {
        let cycles = siteSeasonCycles(site, events: store.events, now: now)
        let featured = siteFeaturedCycle(cycles, now: now)
        let status = siteListStatus(site, cycles: cycles, now: now)
        GiriListCard(accentColor: accent) {
            VStack(alignment: .leading, spacing: 7) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 4) {
                        GiriOnlineStatusLine(status: status)
                            .frame(minWidth: 92, maxWidth: .infinity, alignment: .leading).layoutPriority(3)
                        GiriListBadge(text: MeetingType.casual.title, color: GiriBadgeColors.meeting(.casual), fitsColumn: true)
                            .frame(width: 70, alignment: .leading).offset(x: 2)
                    }
                    HStack(alignment: .top, spacing: 6) {
                        Text(site.name)
                            .font(.system(size: appFontSize(16), weight: .bold, design: .rounded))
                            .foregroundStyle(.primary).multilineTextAlignment(.leading).lineLimit(2)
                            .truncationMode(.tail)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if let badge = badge(featured, now: now) {
                            GiriListBadge(text: badge.text, color: badge.color).frame(width: 70, alignment: .leading)
                        }
                    }
                }
                details(featured, status: status)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// 札：参加した回は参加状況、見送った回は「見送り」、投稿中でまだ決めていない回は「未定」。
    private func badge(_ cycle: SiteSeasonCycle?, now: Date) -> (text: String, color: Color)? {
        guard let cycle else { return nil }
        if let event = cycle.event, cycle.isJoined {
            let state = event.participationState(now: now)
            return state == .completed ? nil : (state.title, GiriBadgeColors.state(state))
        }
        if cycle.isSkipped { return ("見送り", Color.gray) }
        return cycle.round.isSubmissionOpen(now) ? ("未定", Color.gray) : nil
    }

    /// 大会のカードの下の段と同じ：シーズン（リーグ）・回・投稿締切・投票締切。
    private func details(_ cycle: SiteSeasonCycle?, status: GiriOnlineStatus) -> some View {
        let season = [site.cycleSettings?.seasonName ?? "", site.hasAffiliations ? siteLeague(site, at: now) : ""].filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: "globe").font(.caption2.weight(.semibold)).foregroundStyle(accent).frame(width: 15)
                Text(season.isEmpty ? site.name : season.joined(separator: "・"))
                    .font(.system(size: appFontSize(15), weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            }
            if let cycle {
                let block = cycle.round.block.isEmpty ? site.block : cycle.round.block
                Text([cycle.title, block].filter { !$0.isEmpty }.joined(separator: "・"))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if cycle.round.submissionEnabled, let end = cycle.round.submissionEnd {
                    Text("投稿締切 \(GiriEventPresentation.dateTime(end))").font(.caption).foregroundStyle(.secondary)
                }
                if cycle.round.votingRequired, let end = cycle.round.votingEnd {
                    Text("投票締切 \(GiriEventPresentation.dateTime(end))").font(.caption).foregroundStyle(.secondary)
                }
            }
            if status.phase == "シーズン終了" {
                Text("新しいシーズンを作成できます").font(.caption.weight(.semibold)).foregroundStyle(accentActionColor)
            } else if status.phase == "日程未設定" {
                Text("投稿・投票の日程を設定してください").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.trailing, 18)
    }
}

/// 0.35：サイト詳細の日程。今のシーズンの回を全部（回数が分からない時は今の前後）並べ、
/// 回ごとに「投稿する」のオン／オフで参加・見送りを決める。お題/回答と結果は参加した回だけ出す。
/// シーズンの最後の回が終わったら、前のシーズンの登録を元に新しいシーズンを作るかを聞く。
struct GiriSitePeriodActions: View {
    @EnvironmentObject private var store: GiriStore
    @EnvironmentObject private var navigation: GiriNavigation
    let site: OnlineSite
    let now: Date
    /// 日程の設定・結果の入力をタブの中で開く。ない時は従来どおりシートで開く。
    var onRoute: ((GiriSiteRoute) -> Void)? = nil
    @State private var showingSetup = false
    /// 0.33：現在の状況（第何回か・締切）の編集をシートで開く（タブの中で開けない時）。
    @State private var showingStatus = false
    @State private var resultEvent: GiriEvent?
    @State private var deadlineRequest: GiriSiteDeadlineRequest?
    /// 運営の都合で休みにする回（確認を出す）。
    @State private var breakCycle: SiteSeasonCycle?
    /// 次のシーズンでルールが変わる時、締切の保存のあとに日程・ルールの設定を開く。
    @State private var setupAfterDeadline = false
    /// 0.28：タッグ部門のあるサイトで参加する回（シングル／タッグと相手を選んでから参加する）。
    @State private var joiningCycle: SiteSeasonCycle?
    @State private var joinDivision = ""
    @State private var joinPartner = ""
    private var usesTagDivision: Bool { store.currentAppliedRule(for: site)?.tagDivision != nil || site.division == "tag" }

    var body: some View {
        // The page owns its clock. A List cell must not create a second
        // TimelineView while it is being inserted by the format picker.
        periodRows(now: now)
        .confirmationDialog(breakDialogTitle, isPresented: breakDialogShown, titleVisibility: .visible, presenting: breakCycle) { cycle in
            Button("休みにする") { markBreak(cycle) }
            Button("キャンセル", role: .cancel) {}
        } message: { _ in
            Text("この回は作らず、次の回から番号を1つずつ詰めます。あとで取り消せます。")
        }
        .sheet(isPresented: $showingSetup) { NavigationStack { GiriSiteEditor(site: site) } }
        .sheet(isPresented: $showingStatus) { NavigationStack { GiriSiteEditor(site: site, statusOnly: true) } }
        .sheet(item: $joiningCycle) { cycle in NavigationStack { joinSheet(cycle) }.presentationDetents([.medium]) }
        .sheet(item: $resultEvent) { event in NavigationStack { GiriCycleResultEditor(eventID: event.id) } }
        .sheet(item: $deadlineRequest, onDismiss: {
            guard setupAfterDeadline else { return }
            setupAfterDeadline = false
            openSetup()
        }) { request in
            NavigationStack {
                GiriSiteDeadlineSheet(site: site, request: request) { setupAfterDeadline = true }
            }
        }
    }

    @ViewBuilder private func periodRows(now: Date) -> some View {
        let values = siteSeasonCycles(site, events: store.events, now: now)
        let seasonEnded = siteSeasonHasEnded(site, rounds: values.map(\.round), now: now)
        let active = values.contains { $0.round.isSubmissionOpen(now) || $0.round.isVotingOpen(now) }
        VStack(alignment: .leading, spacing: 12) {
            if let seasonLabel = currentSeasonLabel { Text(seasonLabel).font(.subheadline.weight(.semibold)) }
            if seasonEnded { seasonEndPrompt }
            if site.cycleSettings == nil {
                Text("投稿・投票の日程を設定してください").font(.subheadline).foregroundStyle(.secondary)
                actionButton("日程を設定", systemImage: "calendar.badge.clock") { openSetup() }
            } else if site.cycleSettings?.waitingForNext == true && !active && !seasonEnded {
                // シーズンの合間など：次のお題が分かったら締切を入れて再開する。
                Text("次のお題を待っています").font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 16) {
                    actionButton("次のお題の締切を入れる", systemImage: "calendar.badge.plus") { deadlineRequest = .resume }
                    if usesSeasons { actionButton("新しいシーズンを作成", systemImage: "plus.circle") { deadlineRequest = .nextSeason } }
                }
            }
            if site.recurrence == .irregular && !values.contains(where: { $0.round.isSubmissionOpen(now) }) {
                actionButton("次の回の締切を入れる", systemImage: "calendar.badge.plus") { deadlineRequest = .nextCycle }
            }
            if let pause = siteCurrentBreak(site, now: now) { breakRow(pause) }
            if values.isEmpty && site.cycleSettings != nil && site.cycleSettings?.waitingForNext != true {
                Text("今は投稿・投票の期間外です").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(values) { cycle in
                if cycle.id != values.first?.id { Divider().overlay(appSeparatorColor) }
                cycleBlock(cycle, now: now)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// シーズンの最後の回が終わった：前のシーズンの登録を元に、新しいシーズンを作るかを聞く。
    private var seasonEndPrompt: some View {
        let name = site.cycleSettings?.seasonName.isEmpty == false ? site.cycleSettings?.seasonName ?? "シーズン" : "シーズン"
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(name)が終わりました").font(.subheadline.weight(.semibold))
            Text("新しいシーズンを作成しますか？前のシーズンの締切・回数・ルールを元に作り、違う所だけ直せます。")
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 16) {
                actionButton("新しいシーズンを作成", systemImage: "plus.circle") { deadlineRequest = .nextSeason }
                actionButton("特別週を追加", systemImage: "calendar.badge.plus") { openSetup() }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppSectionAccent.artist.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// 1つの回：名前と状況、「投稿する」のオン／オフ、投稿・投票の日程、参加した回のお題/回答と結果。
    private func cycleBlock(_ cycle: SiteSeasonCycle, now: Date) -> some View {
        let phase = cyclePhase(cycle, now: now)
        let ended = (cycle.end ?? .distantFuture) <= now
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(cycle.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text(phase.text).font(.caption.weight(.semibold)).foregroundStyle(phase.active ? AppSectionAccent.artist : Color.secondary)
                }
                Spacer(minLength: 8)
                if !ended && (canBreak(cycle) || canFixNumber(cycle) || (!cycle.isJoined && !cycle.isSkipped)) {
                    Menu {
                        if !cycle.isJoined && !cycle.isSkipped {
                            Button("見送りにする", systemImage: "forward") { skip(cycle) }
                        }
                        // 0.33：今の回の番号や締切がサイトと違う時は、現在の状況の編集で直す。
                        if canFixNumber(cycle) {
                            Button("第何回か・締切を直す", systemImage: "number") { openStatus() }
                        }
                        if canBreak(cycle) {
                            Button("運営の都合で休み", systemImage: "moon.zzz") { breakCycle = cycle }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.subheadline).foregroundStyle(.secondary)
                            .frame(width: 26, height: 22).contentShape(Rectangle())
                    }
                    .accessibilityLabel("この回のその他")
                }
                Text("投稿する").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Toggle("投稿する", isOn: Binding(get: { cycle.isJoined }, set: { on in
                    if on { requestJoin(cycle) } else { skip(cycle) }
                }))
                .labelsHidden()
                .tint(AppSectionAccent.artist)
            }
            if cycle.round.submissionEnabled {
                scheduleRow("投稿", start: cycle.round.submissionStart, end: cycle.round.submissionEnd)
            }
            if cycle.round.votingRequired {
                scheduleRow("投票", start: cycle.round.votingStart, end: cycle.round.votingEnd)
            }
            if let event = cycle.event, cycle.isJoined {
                let round = event.effectiveRounds.first { $0.id == cycle.round.id } ?? event.effectiveRounds.first
                GiriRoundPromptActions(event: event, roundID: round?.id).font(.subheadline)
                if ended {
                    Button { if let onRoute { onRoute(.cycleResult(event.id)) } else { resultEvent = event } } label: {
                        HStack {
                            Text("この回の結果").foregroundStyle(.primary)
                            Spacer(minLength: 8)
                            Text(resultSummary(event)).foregroundStyle(.secondary).lineLimit(1)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .font(.subheadline).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func scheduleRow(_ title: String, start: Date?, end: Date?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.caption).foregroundStyle(.secondary).frame(width: 30, alignment: .leading)
            Text(GiriDateText.dateTime(start) + " 〜 " + GiriDateText.dateTime(end))
                .font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
        }
    }

    /// 回の状況と、参加・見送り・未定。
    private func cyclePhase(_ cycle: SiteSeasonCycle, now: Date) -> (text: String, active: Bool) {
        var parts: [String] = []
        let active = cycle.round.isSubmissionOpen(now) || cycle.round.isVotingOpen(now)
        if cycle.round.isSubmissionOpen(now) { parts.append("投稿中") }
        if cycle.round.isVotingOpen(now) { parts.append("投票中") }
        if parts.isEmpty {
            if let start = cycle.start, start > now { parts.append("開始前") } else { parts.append("終了") }
        }
        parts.append(cycle.isJoined ? "投稿する" : cycle.isSkipped ? "見送り" : "未定")
        return (parts.joined(separator: "・"), active)
    }

    private func resultSummary(_ event: GiriEvent) -> String {
        var parts: [String] = []
        if !event.cycleResult.isEmpty { parts.append(event.cycleResult) }
        if let rank = event.cyclePlacement { parts.append("\(rank)位") }
        let progress = GiriCycleAnswerProgress(eventID: event.id, notes: store.notes)
        if progress.total > 0 { parts.append(progress.text) }
        if parts.isEmpty && event.hasCycleResult { return "記録済み" }
        return parts.isEmpty ? "未入力" : parts.joined(separator: "・")
    }

    private var usesSeasons: Bool { siteUsesSeasons(site) }

    private var currentSeasonLabel: String? {
        guard let settings = site.cycleSettings, !settings.seasonName.isEmpty else { return nil }
        let league = site.hasAffiliations ? siteLeague(site) : ""
        return [settings.seasonName, league].filter { !$0.isEmpty }.joined(separator: "・")
    }

    private func openSetup() {
        if let onRoute { onRoute(.editor(site.id)) } else { showingSetup = true }
    }

    private func actionButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage).font(.subheadline.weight(.semibold))
        }
        .buttonStyle(.borderless)
        .tint(accentActionColor)
    }

    /// 運営の都合で休みの回：投稿期間のあいだ、取り消せるようにする。
    private func breakRow(_ round: EventRound) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("今回はお休み", systemImage: "moon.zzz")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("運営の都合で休み（次の回から番号を詰めています）").font(.caption).foregroundStyle(.secondary)
            if let start = round.submissionStart {
                actionButton("休みを取り消す", systemImage: "arrow.uturn.backward") { unmarkBreak(start) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 0.33：番号の付く通常の回は、第何回か・締切を直せる（現在の状況の編集を開く）。
    private func canFixNumber(_ cycle: SiteSeasonCycle) -> Bool {
        guard site.recurrence == .weekly, site.cycleSettings?.waitingForNext != true, let descriptor = cycle.descriptor else { return false }
        return descriptor.kind == .regular && descriptor.cycleNumber != nil
    }

    private func openStatus() {
        if let onRoute { onRoute(.status(site.id)) } else { showingStatus = true }
    }

    /// 決まった間隔で出る通常の回だけ、休みにできる。
    private func canBreak(_ cycle: SiteSeasonCycle) -> Bool {
        guard site.recurrence == .weekly, let descriptor = cycle.descriptor else { return false }
        return descriptor.kind == .regular && !descriptor.cycleKey.hasPrefix("special:") && descriptor.round.submissionStart != nil
    }

    private var breakDialogTitle: String {
        guard let cycle = breakCycle else { return "運営の都合で休みにしますか？" }
        return (cycle.descriptor?.cycleNumber.map { "第\($0)回を" } ?? "この回を") + "運営の都合で休みにしますか？"
    }

    private var breakDialogShown: Binding<Bool> {
        Binding(get: { breakCycle != nil }, set: { if !$0 { breakCycle = nil } })
    }

    private func markBreak(_ cycle: SiteSeasonCycle) {
        guard let start = cycle.descriptor?.round.submissionStart else { return }
        store.run {
            try store.setSiteCycleBreak(site.id, start: start, isBreak: true)
            playLiveStairSaveFeedback()
        }
        breakCycle = nil
    }

    private func unmarkBreak(_ start: Date) {
        store.run {
            try store.setSiteCycleBreak(site.id, start: start, isBreak: false)
            playLiveStairSaveFeedback()
        }
    }

    private func skip(_ cycle: SiteSeasonCycle) {
        store.run {
            try store.setSiteCycleSkipped(site.id, descriptor: cycle.descriptor, event: cycle.event, skipped: true)
            playLiveStairSaveFeedback()
        }
    }

    /// 0.28：タッグ部門のあるサイトは、参加する回ごとにシングル／タッグと相手を選ぶ。
    private func requestJoin(_ cycle: SiteSeasonCycle) {
        guard usesTagDivision else { join(cycle); return }
        let last = giriLastTagPartner(site: site, events: store.events)
        joinDivision = site.division == "tag" ? "tag" : (cycle.event?.tagPartner.isEmpty == false ? "tag" : "")
        joinPartner = cycle.event?.tagPartner.isEmpty == false ? (cycle.event?.tagPartner ?? "") : last
        joiningCycle = cycle
    }

    private func joinSheet(_ cycle: SiteSeasonCycle) -> some View {
        Form {
            Section {
                AppCardSectionTitle(title: "この回の参加", systemImage: "person.2", accentColor: AppSectionAccent.favorite)
                    .listRowSeparator(.hidden)
                Picker(selection: $joinDivision) {
                    Text("シングル").tag("")
                    Text("タッグ").tag("tag")
                } label: { GiriEditorLabel("部門") }
                .pickerStyle(.menu).tint(.primary)
                if joinDivision == "tag" {
                    GiriPlayerSuggestionField(title: "タッグの相手", text: $joinPartner, showsLabel: true, textAlignment: .trailing)
                }
            }.appSectionCardStyle(accentColor: AppSectionAccent.favorite)
        }
        .appEditorFormStyle()
        .giriNavigationBarStyle()
        .navigationTitle("投稿する").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { joiningCycle = nil } }
            ToolbarItem(placement: .confirmationAction) {
                Button("投稿する") {
                    let partner = joinDivision == "tag" ? joinPartner.trimmingCharacters(in: .whitespacesAndNewlines) : ""
                    joiningCycle = nil
                    join(cycle, partner: partner, setsPartner: true)
                }
                .fontWeight(.bold)
                .disabled(joinDivision == "tag" && joinPartner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    /// 0.35：この回に参加する（お題/回答は開かない。開くのは「お題/回答を開く」から）。
    private func join(_ cycle: SiteSeasonCycle, partner: String = "", setsPartner: Bool = false) {
        store.run {
            var event: GiriEvent
            if let descriptor = cycle.descriptor {
                let keys = Set(siteSeasonDescriptors(site, now: now).map(\.cycleKey))
                event = try store.createSiteCycle(site.id, descriptor: descriptor, join: true, currentKeys: keys, now: now)
            } else if var existing = cycle.event {
                if !existing.isActualParticipant {
                    existing.isParticipating = true; existing.isInterested = false; existing.siteSkipped = false; existing.status = .planned
                    try store.saveEvent(existing)
                }
                event = existing
            } else { return }
            // 0.28：選んだ部門と相手をこの回に残し、次に選ぶ時の初期値にする。
            if setsPartner {
                if event.tagPartner != partner {
                    event.tagPartner = partner
                    try store.saveEvent(event)
                }
                if var updated = store.onlineSiteById(site.id), updated.division != (partner.isEmpty ? "" : "tag") || (!partner.isEmpty && updated.tagPartner != partner) {
                    updated.division = partner.isEmpty ? "" : "tag"
                    if !partner.isEmpty { updated.tagPartner = partner }
                    try store.saveOnlineSite(updated)
                }
            }
            playLiveStairSaveFeedback()
        }
    }
}

/// 一覧のカードから入れる日付の種類。
enum GiriSiteDeadlineRequest: String, Identifiable {
    /// resume：次のお題を待っている間（シーズンの合間など）から再開する。
    case nextCycle, nextSeason, resume
    var id: String { rawValue }
}

/// 次の回（締切が決まっていないサイト）や次のシーズンの最初の回を、投稿締切1つで追加する。
struct GiriSiteDeadlineSheet: View {
    @EnvironmentObject private var store: GiriStore
    @Environment(\.dismiss) private var dismiss
    let site: OnlineSite
    let request: GiriSiteDeadlineRequest
    /// 次のシーズンでルールが変わる時（保存のあとに設定を開く）。
    var onRulesChange: (() -> Void)? = nil
    @State private var deadline: Date? = nil
    @State private var votingEnd: Date? = nil
    @State private var cycleNumber = 1
    @State private var rulesChange = false
    /// 0.23：次のシーズンのルール（nil は前のシーズンと同じ）。
    @State private var seasonRuleID: String?
    @State private var creatingRule: GiriRule?
    /// 0.30：次のシーズンの日程（シーズンごとに確認して、開始時期や日数を合わせる）。
    @State private var submissionDays = 7
    @State private var votingDays = 7
    @State private var timing: SiteNextPromptTiming = .withVoting
    @State private var intervalDays = 7
    @State private var cycleCount: Int?

    /// シーズン明けのルール変更は、ルールが複雑なサイトだけ聞く。
    private var asksRules: Bool { request == .nextSeason && siteHasComplexRules(site, events: store.events) }

    private var pageTitle: String {
        switch request {
        case .nextSeason: return "新しいシーズン"
        case .resume: return "次のお題"
        case .nextCycle: return "次の回"
        }
    }

    private var sectionTitle: String {
        switch request {
        case .nextSeason: return "第\(nextSeasonNumber)シーズン"
        case .resume: return "次のお題"
        case .nextCycle: return "次の回"
        }
    }

    var body: some View {
        Form {
            Section {
                AppCardSectionTitle(title: sectionTitle, systemImage: "calendar.badge.plus", accentColor: AppSectionAccent.artist,
                                    infoTitle: "締切について",
                                    infoMessage: request == .nextSeason
                                        ? "サイトの告知に合わせて、最初の回の投稿開始か締切を入れます。シーズンごとに開始時期を合わせられます。"
                                        : "サイトに書いてある投稿の締切を入れます。投票の締切は投票期間から自動で入ります。")
                    .listRowSeparator(.hidden)
                if request == .nextSeason {
                    OptionalDateRow(title: "最初の回の投稿開始", selection: Binding(get: { deadline.map { addCalendarDays($0, -submissionDays) } }, set: { value in
                        deadline = value.map { addCalendarDays($0, submissionDays) }
                    }))
                }
                OptionalDateRow(title: request == .nextSeason ? "最初の回の投稿締切" : "投稿の締切", selection: Binding(get: { deadline }, set: { value in
                    deadline = value
                    if let value { votingEnd = addCalendarDays(value, site.votingDays) }
                }))
                if request == .nextSeason, let summary = seasonSummary {
                    Text(summary).font(.caption).foregroundStyle(.secondary)
                }
                if request == .nextCycle {
                    OptionalDateRow(title: "投票の締切", selection: $votingEnd)
                }
                if request == .resume {
                    Stepper(value: $cycleNumber, in: 1...max(9999, cycleNumber)) {
                        HStack {
                            GiriEditorLabel("回")
                            Spacer()
                            Text("第\(cycleNumber)回").font(.body.weight(.semibold))
                        }
                    }
                }
            }.appSectionCardStyle(accentColor: AppSectionAccent.artist)
            if request == .nextSeason {
                scheduleSection
                // 0.23：シーズンごとのルール。同じ・別のルール・新しく作るから選ぶ。
                Section {
                    AppCardSectionTitle(title: "このシーズンのルール", systemImage: "list.bullet.rectangle", accentColor: AppSectionAccent.memo,
                                        infoTitle: "ルールについて",
                                        infoMessage: "選んだルールの日程・リーグ・1シーズンの回数を入れ、プレーオフ・入れ替え戦の日程も作ります。")
                        .listRowSeparator(.hidden)
                    HStack(spacing: 8) {
                        GiriEditorLabel("ルール")
                        Spacer(minLength: 8)
                        GiriRuleMenuPicker(kind: .online, selectedID: seasonRuleID ?? site.currentRuleID,
                                           noneTitle: site.currentRuleID == nil ? "選ばない" : "前のシーズンと同じ",
                                           onSelect: { seasonRuleID = $0; loadSchedule() },
                                           onCreate: {
                                               var rule = store.currentAppliedRule(for: site) ?? giriRule(from: site)
                                               rule.id = UUID().uuidString
                                               rule.name = [site.name, "第\(nextSeasonNumber)シーズン"].joined(separator: " ")
                                               creatingRule = rule
                                           })
                    }
                    if let rule = chosenRule {
                        GiriRuleDetailRows(rule: rule)
                    } else {
                        Text("ルールを選ぶと、日程・リーグ・1シーズンの回数をルールに合わせます。").font(.caption).foregroundStyle(.secondary)
                    }
                }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
            }
            if asksRules && store.rules.filter({ $0.kind == .online && $0.effectiveScope == .regular }).isEmpty {
                Section {
                    AppCardSectionTitle(title: "ルール", systemImage: "list.bullet.rectangle", accentColor: AppSectionAccent.memo,
                                        infoTitle: "ルールの変更",
                                        infoMessage: "変更がある時は、保存のあとに日程・リーグの設定を開きます。")
                        .listRowSeparator(.hidden)
                    Picker("前のシーズンから", selection: $rulesChange) {
                        Text("変更なし").tag(false)
                        Text("変更あり").tag(true)
                    }.pickerStyle(.menu).tint(Color.primary)
                }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
            }
        }
        .appEditorFormStyle()
        .sheet(item: $creatingRule) { rule in
            NavigationStack { GiriRuleEditor(rule: rule, isNew: true) { saved in seasonRuleID = saved.id; loadSchedule(rule: saved) } }
        }
        .navigationTitle(pageTitle).navigationBarTitleDisplayMode(.inline)
        .giriNavigationBarStyle()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).fontWeight(.bold).disabled(deadline == nil) }
        }
        .onAppear {
            guard deadline == nil else { return }
            cycleNumber = siteSuggestedResumeCycleNumber(site, events: store.events)
            let start = fiveMinuteSelection(Date())
            deadline = addCalendarDays(start, site.submissionDays)
            votingEnd = deadline.map { addCalendarDays($0, site.votingDays) }
            if request == .nextSeason {
                submissionDays = site.submissionDays
                loadSchedule()
            }
        }
    }

    /// 0.30：このシーズンのルール（選んでいない時は前のシーズンのルール）。新しいシーズンには、ルール一覧の今の内容を使う
    /// （保存する startNextSiteSeason と同じ。前のシーズンの写しは前のシーズンにだけ使う）。
    private var chosenRule: GiriRule? { (seasonRuleID ?? site.currentRuleID).flatMap { store.rule($0) } }

    private var schedule: SiteSeasonSchedule? {
        guard let deadline else { return nil }
        return SiteSeasonSchedule(firstDeadline: deadline, submissionDays: submissionDays, votingDays: votingDays,
                                  timing: timing, intervalDays: intervalDays, regularCycleCount: timing == .irregular ? nil : cycleCount)
    }

    /// 0.30：前のシーズン（選んだルール）の日程を入れる。入れてある開始日はそのままにする。
    private func loadSchedule(rule: GiriRule? = nil) {
        let start = deadline.map { addCalendarDays($0, -submissionDays) } ?? fiveMinuteSelection(Date())
        let value = siteSeasonSchedule(site, rule: rule ?? chosenRule, firstDeadline: addCalendarDays(start, site.submissionDays))
        submissionDays = value.submissionDays
        votingDays = value.votingDays
        timing = value.timing
        intervalDays = value.intervalDays
        cycleCount = value.regularCycleCount
        deadline = addCalendarDays(start, submissionDays)
    }

    /// 最初の回と（回数が決まっていれば）最後の回の結果発表。
    private var seasonSummary: String? {
        guard let schedule else { return nil }
        var round = EventRound()
        round.submissionStart = schedule.firstStart()
        round = completeRoundSchedule(round, submissionDays: schedule.submissionDays, votingDays: schedule.votingDays)
        var parts = ["第1回の結果発表 " + GiriDateText.dateTime(round.votingEnd)]
        if schedule.regularCycleCount != nil,
           let last = siteSeasonLastCycleEnd(siteStartingNextSeason(site, schedule: schedule, rule: nil)) {
            parts.append("最後の回の結果発表 " + GiriDateText.dateTime(last))
        }
        return parts.joined(separator: "・")
    }

    /// 0.30：シーズンごとに確認する日程。前のシーズン（ルール）から入れて、変わった所だけ直す。
    private var scheduleSection: some View {
        Section {
            AppCardSectionTitle(title: "このシーズンの日程", systemImage: "arrow.triangle.2.circlepath", accentColor: AppSectionAccent.artist,
                                infoTitle: "日程について",
                                infoMessage: "前のシーズンの日程を入れています。サイトの告知と違う所だけ直してください。")
                .listRowSeparator(.hidden)
            Picker(selection: $timing) {
                ForEach(SiteNextPromptTiming.allCases) { Text($0.title).tag($0) }
            } label: { GiriEditorLabel("次のお題") }
            .pickerStyle(.menu).tint(.primary)
            Stepper("投稿期間　\(submissionDays)日", value: Binding(get: { submissionDays }, set: { days in
                // 開始日はそのままにして、締切を数え直す。
                let start = deadline.map { addCalendarDays($0, -submissionDays) }
                submissionDays = days
                if let start { deadline = addCalendarDays(start, days) }
            }), in: 1...365)
            Stepper("投票期間　\(votingDays)日", value: $votingDays, in: 1...365)
            if timing == .interval {
                Stepper("お題の間隔　\(intervalDays)日", value: $intervalDays, in: 1...365)
            }
            if timing != .irregular {
                Toggle("1シーズンの回数が決まっている", isOn: Binding(get: { cycleCount != nil }, set: { cycleCount = $0 ? (cycleCount ?? site.cycleSettings?.regularCycleCount ?? 8) : nil }))
                    .tint(AppSectionAccent.artist)
                if let count = cycleCount {
                    Stepper(value: Binding(get: { count }, set: { cycleCount = $0 }), in: 1...9999) {
                        HStack {
                            GiriEditorLabel("1シーズン")
                            Spacer()
                            Text("全\(count)回").font(.body.weight(.semibold))
                        }
                    }
                }
            }
        }.appSectionCardStyle(accentColor: AppSectionAccent.artist)
    }

    private var nextSeasonNumber: Int { siteNextSeasonNumber(site.cycleSettings ?? SiteCycleSettings()) }

    private func save() {
        guard let deadline else { return }
        store.run {
            if request == .nextSeason {
                guard let schedule else { return }
                try store.startNextSiteSeason(site.id, schedule: schedule, ruleID: seasonRuleID)
            } else if request == .resume {
                try store.resumeSiteCycle(site.id, firstDeadline: deadline, cycleNumber: cycleNumber)
            } else {
                if let votingEnd, votingEnd < deadline { throw GiriEditorValidationError.schedule("投票の締切を投稿の締切より後にしてください。") }
                try store.addSiteIrregularCycle(site.id, deadline: deadline, votingEnd: votingEnd)
            }
            try store.ensureCurrentSiteCycles()
            playLiveStairSaveFeedback()
            if asksRules && rulesChange && store.rules.filter({ $0.kind == .online && $0.effectiveScope == .regular }).isEmpty { onRulesChange?() }
            dismiss()
        }
    }
}

private enum SiteSetupPhase: String, CaseIterable, Identifiable {
    /// waiting：投稿中でも投票中でもない（シーズンの合間など）。
    case posting, voting, waiting
    var id: String { rawValue }
    var title: String {
        switch self {
        case .posting: return "投稿中"
        case .voting: return "投票中"
        case .waiting: return "次のお題待ち"
        }
    }
}

/// 登録と設定で共通の、通常サイトのかんたん設定。必要なのは「今の状態と締切」と
/// 「次のお題の出方」だけで、次の回からは自動で進める。リーグとシーズンは使うサイトだけ。
struct GiriSiteCycleSettingsForm: View {
    @EnvironmentObject private var store: GiriStore
    @Binding var site: OnlineSite
    var isNew = false
    /// 0.23：サイト詳細の「現在の状況」の編集では、投稿・投票（今の状態・締切・次のお題）だけを出す。
    var statusOnly = false
    @State private var initialized = false
    @State private var timing: SiteNextPromptTiming = .withVoting
    @State private var phase: SiteSetupPhase = .posting
    @State private var deadline: Date = fiveMinuteSelection(Date())
    @State private var intervalDays = 7
    @State private var currentCycle = 1
    @State private var seasons = false
    @State private var specialExpanded = false
    @State private var editingSpecial: SiteSpecialPeriod?
    @State private var initialPeriodID = UUID().uuidString
    /// 次のお題待ち：分かっていれば次のお題の開始。
    @State private var nextStart: Date?
    /// 次のお題待ちにした時、前の決まりで作る回をここまでにする（今の回より前）。
    @State private var waitingCutoff = Date()
    /// 0.23：今のサイトの設定から作るルール（シートで開く）。
    @State private var creatingRule: GiriRule?

    private var settings: Binding<SiteCycleSettings> {
        Binding(get: { site.cycleSettings ?? SiteCycleSettings() }, set: { site.cycleSettings = $0 })
    }

    var body: some View {
        Group {
            if !statusOnly { ruleSection }
            scheduleSection
            if !statusOnly {
                leagueSection
                seasonSection
                specialSection
            }
        }
        .onAppear(perform: initialize)
        .sheet(item: $creatingRule) { rule in
            NavigationStack { GiriRuleEditor(rule: rule, isNew: true) { saved in selectRule(saved.id, saved: saved) } }
        }
        .sheet(item: $editingSpecial) { period in
            NavigationStack {
                GiriSiteSpecialPeriodEditor(period: period) { saved in
                    var value = settings.wrappedValue
                    if let index = value.specialPeriods.firstIndex(where: { $0.id == saved.id }) { value.specialPeriods[index] = saved }
                    else { value.specialPeriods.append(saved) }
                    settings.wrappedValue = value
                }
            }
        }
    }

    /// 0.23：シーズンごとのルール。選ぶと日程・リーグ・回数・プレーオフをルールに合わせる。
    private var ruleSection: some View {
        Section {
            AppCardSectionTitle(title: "ルール", systemImage: "list.bullet.rectangle", accentColor: AppSectionAccent.memo,
                                infoTitle: "ルールについて",
                                infoMessage: "保存したルールを選ぶと、日程・リーグ・1シーズンの回数・プレーオフなどをまとめて入れます。シーズンごとに選べます。")
                .listRowSeparator(.hidden)
            HStack(spacing: 8) {
                GiriEditorLabel(seasons ? "今のシーズンのルール" : "ルール")
                Spacer(minLength: 8)
                GiriRuleMenuPicker(kind: .online, selectedID: site.currentRuleID,
                                   onSelect: { selectRule($0) },
                                   onCreate: { creatingRule = giriRule(from: site) })
            }
            if let rule = store.currentAppliedRule(for: site) {
                Text(rule.summary).font(.caption).foregroundStyle(.secondary)
            } else {
                Button("今の設定からルールを作る", systemImage: "square.and.arrow.down") { creatingRule = giriRule(from: site) }
                    .buttonStyle(.borderless).tint(accentActionColor)
            }
        }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
    }

    private func selectRule(_ id: String?, saved: GiriRule? = nil) {
        if let id, let rule = saved ?? store.rule(id) {
            // 今の状態と締切（サイトに書いてある値）はそのままにして、日数・出方・回数・リーグをルールに合わせる。
            let kept = (phase: phase, deadline: deadline, nextStart: nextStart, cycle: currentCycle)
            giriApplyRule(rule, to: &site)
            initialized = false
            initialize()
            phase = kept.phase; deadline = kept.deadline; nextStart = kept.nextStart; currentCycle = kept.cycle
            timing = rule.timing
            if rule.timing == .interval { intervalDays = rule.intervalDays }
            updateSchedule()
            // 締切から数え直した最後の回に合わせて、プレーオフなどの日程を作り直す。
            let planned = giriRulePlanPeriods(rule, site: site)
            site.cycleSettings?.specialPeriods = planned
        } else {
            site.removeSeasonRule(forSeason: site.cycleSettings?.seasonID)
        }
    }

    private var scheduleSection: some View {
        Section {
            AppCardSectionTitle(title: "投稿・投票", systemImage: "arrow.triangle.2.circlepath", accentColor: AppSectionAccent.artist,
                                infoTitle: "投稿・投票について",
                                infoMessage: "投稿締切＝投票開始、投票締切＝結果発表として扱い、次の回からは自動で進めます。")
                .listRowSeparator(.hidden)
            if editsCurrentDeadline {
                Picker(selection: Binding(get: { phase }, set: changePhase)) {
                    ForEach(SiteSetupPhase.allCases) { Text($0.title).tag($0) }
                } label: { GiriEditorLabel("今の状態") }
                .pickerStyle(.menu).tint(.primary)
                if phase == .waiting {
                    OptionalDateRow(title: "次のお題の開始",
                                    selection: Binding(get: { nextStart }, set: { nextStart = $0; updateSchedule() }))
                } else {
                    OptionalDateRow(title: phase == .posting ? "投稿の締切" : "投票の締切",
                                    selection: Binding(get: { deadline }, set: { if let date = $0 { deadline = date; updateSchedule() } }))
                }
                // 0.33：今の回の番号（サイトと違う時にここで直す）。シーズンのないサイトも番号で並べる。
                if timing != .irregular {
                    Stepper(value: Binding(get: { currentCycle }, set: { currentCycle = $0; updateSchedule() }), in: 1...max(9999, currentCycle)) {
                        HStack {
                            GiriEditorLabel(phase == .waiting ? "次のお題" : "今のお題")
                            Spacer()
                            Text("第\(currentCycle)回").font(.body.weight(.semibold))
                        }
                    }
                }
            }
            Picker(selection: Binding(get: { timing }, set: { timing = $0; updateSchedule() })) {
                ForEach(SiteNextPromptTiming.allCases) { Text($0.title).tag($0) }
            } label: { GiriEditorLabel("次のお題") }
            .pickerStyle(.menu).tint(.primary)
            Stepper("投稿期間　\(site.submissionDays)日", value: Binding(get: { site.submissionDays }, set: { site.submissionDays = $0; updateSchedule() }), in: 1...365)
            Stepper("投票期間　\(site.votingDays)日", value: Binding(get: { site.votingDays }, set: { site.votingDays = $0; updateSchedule() }), in: 1...365)
            if timing == .interval {
                Stepper("お題の間隔　\(intervalDays)日", value: Binding(get: { intervalDays }, set: { intervalDays = $0; updateSchedule() }), in: 1...365)
            }
            Text(summaryText).font(.caption).foregroundStyle(.secondary)
        }.appSectionCardStyle(accentColor: AppSectionAccent.artist)
    }

    /// 締切が決まっていないサイトは、最初の1回だけここで入れる（次からは一覧のカードから）。
    private var editsCurrentDeadline: Bool {
        let periods = settings.wrappedValue.specialPeriods
        return timing != .irregular || isNew || periods.isEmpty || periods.contains { $0.id == initialPeriodID }
    }

    private var summaryText: String {
        if phase == .waiting && editsCurrentDeadline {
            if let nextStart { return "次のお題 " + GiriDateText.dateTime(nextStart) + " から、次の回からは自動で進めます。" }
            return "次のお題が分かったら、一覧のカードから締切を入れます。"
        }
        if timing == .irregular {
            return "締切が過ぎたら、一覧のカードから次の回の締切を入れます。"
        }
        let value = settings.wrappedValue
        var round = EventRound()
        round.submissionStart = value.anchorStart
        round = completeRoundSchedule(round, submissionDays: site.submissionDays, votingDays: site.votingDays)
        let next = addCalendarDays(value.anchorStart, value.intervalDays)
        return "この回の結果発表 " + GiriDateText.dateTime(round.votingEnd) + "・次のお題 " + GiriDateText.dateTime(next) + " から"
    }

    private var leagueSection: some View {
        Section {
            AppCardSectionTitle(title: "リーグ・ブロック", systemImage: "list.number", accentColor: AppSectionAccent.memo,
                                infoTitle: "リーグについて",
                                infoMessage: "1部・2部のように所属が変わるサイトで使います。結果を記録する時に昇格・降格を選びます。")
                .listRowSeparator(.hidden)
            Toggle("リーグがある", isOn: $site.hasAffiliations).tint(AppSectionAccent.memo)
            if site.hasAffiliations {
                ForEach(Array(settings.wrappedValue.leagues.indices), id: \.self) { index in
                    HStack(spacing: 8) {
                        Text("\(index + 1)").font(.caption).foregroundStyle(.secondary).frame(width: 18)
                        TextField("上位からリーグ名", text: leagueName(index))
                        if index > 0 {
                            Button { moveLeague(index, by: -1) } label: { Image(systemName: "chevron.up") }.buttonStyle(.borderless).accessibilityLabel("上位へ")
                        }
                        if index + 1 < settings.wrappedValue.leagues.count {
                            Button { moveLeague(index, by: 1) } label: { Image(systemName: "chevron.down") }.buttonStyle(.borderless).accessibilityLabel("下位へ")
                        }
                        Button(role: .destructive) { var value = settings.wrappedValue; value.leagues.remove(at: index); settings.wrappedValue = value } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                    }
                }
                Button("リーグ名を追加", systemImage: "plus.circle") { var value = settings.wrappedValue; value.leagues.append(""); settings.wrappedValue = value }.buttonStyle(.borderless)
                Picker(selection: $site.affiliation) {
                    Text("未設定").tag("")
                    ForEach(Array(settings.wrappedValue.leagues.enumerated()), id: \.offset) { _, name in
                        if !name.isEmpty { Text(name).tag(name) }
                    }
                    if !site.affiliation.isEmpty && !settings.wrappedValue.leagues.contains(site.affiliation) { Text(site.affiliation).tag(site.affiliation) }
                } label: { GiriEditorLabel("今のリーグ") }
                .pickerStyle(.menu).tint(.primary)
                // 0.28：ルールにタッグ部門がある時は、シングル／タッグと相手を入れる。
                if store.currentAppliedRule(for: site)?.tagDivision != nil || site.division == "tag" {
                    Picker(selection: $site.division) {
                        Text("シングル").tag("")
                        Text("タッグ").tag("tag")
                    } label: { GiriEditorLabel("部門") }
                    .pickerStyle(.menu).tint(.primary)
                    if site.division == "tag" {
                        GiriPlayerSuggestionField(title: "タッグの相手", text: $site.tagPartner, showsLabel: true, textAlignment: .trailing)
                    }
                }
                if seasons {
                    Picker(selection: settings.leagueChangesPerSeason) {
                        Text("毎回").tag(false)
                        Text("シーズンごと").tag(true)
                    } label: { GiriEditorLabel("入れ替え") }
                    .pickerStyle(.menu).tint(.primary)
                }
            }
            HStack(spacing: 12) {
                GiriEditorLabel("ブロック")
                TextField("任意", text: $site.block).multilineTextAlignment(.trailing)
            }
        }.appSectionCardStyle(accentColor: AppSectionAccent.memo)
    }

    private var seasonSection: some View {
        Section {
            AppCardSectionTitle(title: "シーズン", systemImage: "flag.checkered", accentColor: AppSectionAccent.artist,
                                infoTitle: "シーズンについて",
                                infoMessage: "○回で1シーズンのサイトで使います。最後の回が終わると、一覧のカードから次のシーズンを始められます。")
                .listRowSeparator(.hidden)
            Toggle("シーズンがある", isOn: Binding(get: { seasons }, set: changeSeason))
                .tint(AppSectionAccent.artist)
            if seasons {
                Stepper(value: Binding(get: { settings.wrappedValue.seasonNumber ?? 1 }, set: { number in
                    var value = settings.wrappedValue
                    value.seasonNumber = number
                    value.seasonName = "第\(number)シーズン"
                    settings.wrappedValue = value
                }), in: 1...9999) {
                    HStack {
                        GiriEditorLabel("今のシーズン")
                        Spacer()
                        Text("第\(settings.wrappedValue.seasonNumber ?? 1)シーズン").font(.body.weight(.semibold))
                    }
                }
                if timing != .irregular {
                    Toggle("1シーズンの回数が決まっている", isOn: Binding(get: { settings.wrappedValue.regularCycleCount != nil }, set: { enabled in
                        var value = settings.wrappedValue
                        value.regularCycleCount = enabled ? max(currentCycle, 8) : nil
                        settings.wrappedValue = value
                    }))
                    .tint(AppSectionAccent.artist)
                    if let last = settings.wrappedValue.regularCycleCount {
                        Stepper(value: Binding(get: { last }, set: { var value = settings.wrappedValue; value.regularCycleCount = $0; settings.wrappedValue = value }), in: currentCycle...max(9999, currentCycle)) {
                            HStack {
                                GiriEditorLabel("1シーズン")
                                Spacer()
                                Text("全\(last)回").font(.body.weight(.semibold))
                            }
                        }
                    }
                }
                Toggle("シーズンの合計成績を記録", isOn: settings.trackSeasonTotals)
                    .tint(AppSectionAccent.artist)
            }
        }.appSectionCardStyle(accentColor: AppSectionAccent.artist)
    }

    private var specialSection: some View {
        Section {
            DisclosureGroup(timing == .irregular ? "回の日程" : "特別週（プレーオフ・入れ替え戦など）", isExpanded: $specialExpanded) {
                ForEach(settings.wrappedValue.specialPeriods) { period in
                    Button { editingSpecial = period } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(period.title.isEmpty ? period.kind.title : period.title).foregroundStyle(.primary)
                            Text(GiriDateText.dateTime(period.round.submissionStart) + " 〜 " + GiriDateText.dateTime(period.round.votingEnd))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain)
                    .swipeActions { Button("削除", role: .destructive) { var value = settings.wrappedValue; value.specialPeriods.removeAll { $0.id == period.id }; settings.wrappedValue = value } }
                }
                Button(timing == .irregular ? "回を追加" : "特別週を追加", systemImage: "plus.circle") { addPeriod() }
                    .buttonStyle(.borderless)
                Text(timing == .irregular ? "回ごとに投稿・投票の日時を保存します。" : "通常の回と別の日程（プレーオフ・入れ替え戦・エキシビション・短い最終回）を1件ずつ追加します。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.appSectionCardStyle(accentColor: AppSectionAccent.artist)
    }

    private func addPeriod() {
        var period = SiteSpecialPeriod()
        if timing == .irregular {
            period = siteIrregularPeriod(site, deadline: addCalendarDays(fiveMinuteSelection(Date()), site.submissionDays))
        } else {
            period.kind = .exhibition
            period.title = "特別週"
            period.seasonName = settings.wrappedValue.seasonName
            period.round.name = period.title
            period.round.promptNumber = currentCycle
        }
        editingSpecial = period
    }

    private func initialize() {
        guard !initialized else { return }
        initialized = true
        if site.cycleSettings == nil {
            var value = SiteCycleSettings()
            value.pattern = .overlapping
            value.anchorStart = fiveMinuteSelection(Date())
            value.intervalDays = site.submissionDays
            site.cycleSettings = value
            if isNew { site.recurrence = .weekly }
        }
        if let cap = settings.wrappedValue.regularCycleCount, cap < settings.wrappedValue.anchorCycleNumber {
            var corrected = settings.wrappedValue
            corrected.regularCycleCount = nil
            settings.wrappedValue = corrected
        }
        let value = settings.wrappedValue
        timing = SiteNextPromptTiming.current(site)
        intervalDays = value.intervalDays
        seasons = value.seasonID != nil || value.seasonNumber != nil || value.trackSeasonTotals || !value.seasonName.isEmpty
        currentCycle = value.anchorCycleNumber
        specialExpanded = timing == .irregular || !value.specialPeriods.isEmpty
        // 今の回から、締切と状態を読み直す（開くだけでは保存内容を変えない）。
        let now = Date()
        let allDescriptors = siteCycleDescriptors(site, around: now)
        let activeStarts = allDescriptors.filter { !$0.cycleKey.hasPrefix("special:") && $0.isActive(now) }.compactMap(\.start)
        waitingCutoff = min(activeStarts.min() ?? now, now)
        let descriptors = allDescriptors
            .filter { site.recurrence == .irregular || ($0.ruleRevisionID == value.ruleRevisionID && !$0.cycleKey.hasPrefix("special:")) }
            .sorted { ($0.round.submissionStart ?? .distantPast) > ($1.round.submissionStart ?? .distantPast) }
        if value.waitingForNext {
            phase = .waiting; nextStart = nil
        } else if let active = descriptors.first(where: { $0.round.isSubmissionOpen(Date()) }), let end = active.round.submissionEnd {
            phase = .posting; deadline = end; currentCycle = active.cycleNumber ?? value.anchorCycleNumber
        } else if let active = descriptors.first(where: { $0.round.isVotingOpen(Date()) }), let end = active.round.votingEnd {
            phase = .voting; deadline = end; currentCycle = active.cycleNumber ?? value.anchorCycleNumber
        } else if let start = value.notBefore, start > now, site.recurrence != .irregular {
            // 次のお題の開始だけ分かっている間。
            phase = .waiting; nextStart = start
        } else {
            var round = EventRound(); round.submissionStart = value.anchorStart
            round = completeRoundSchedule(round, submissionDays: site.submissionDays, votingDays: site.votingDays)
            phase = .posting
            deadline = round.submissionEnd ?? deadline
        }
        if site.hasAffiliations && value.leagues.isEmpty && !site.affiliation.isEmpty {
            var changed = value; changed.leagues = [site.affiliation]; settings.wrappedValue = changed
        }
        if isNew {
            timing = .withVoting
            phase = .posting
            deadline = addCalendarDays(fiveMinuteSelection(Date()), site.submissionDays)
            updateSchedule()
        }
    }

    private func changePhase(_ value: SiteSetupPhase) {
        // 次のお題待ちにする時は、記録した回の続きを次の番号の候補にする。
        if value == .waiting && phase != .waiting { currentCycle = siteSuggestedResumeCycleNumber(site, events: store.events) }
        phase = value
        updateSchedule()
    }

    /// 今の状態・締切・出方を、日程の計算に使う保存項目へ反映する。
    private func updateSchedule() {
        applySiteTiming(timing, to: &site, intervalDays: intervalDays)
        var value = settings.wrappedValue
        if phase == .waiting && editsCurrentDeadline {
            applyWaiting(to: &value)
            settings.wrappedValue = value
            return
        }
        let anchor = siteAnchorStart(posting: phase == .posting, deadline: deadline,
                                     submissionDays: site.submissionDays, votingDays: site.votingDays)
        if editsCurrentDeadline { value.waitingForNext = false }
        if let limit = value.notBefore, anchor < limit { value.notBefore = nil }
        if timing == .irregular {
            // 新しく作る時だけ、今の回を1件用意する。既存の回の日程は個別に編集する。
            if isNew || value.specialPeriods.isEmpty || value.specialPeriods.contains(where: { $0.id == initialPeriodID }) {
                var period = value.specialPeriods.first { $0.id == initialPeriodID } ?? SiteSpecialPeriod(id: initialPeriodID)
                period.kind = .regular
                period.title = period.title.isEmpty ? "第1回" : period.title
                var round = period.round
                round.name = period.title
                round.promptNumber = max(1, round.promptNumber)
                round.submissionStart = anchor
                round.submissionEnd = addCalendarDays(anchor, site.submissionDays)
                round.votingStart = round.submissionEnd
                round.votingEnd = addCalendarDays(anchor, site.submissionDays + site.votingDays)
                period.round = round
                period.seasonName = value.seasonName
                value.specialPeriods.removeAll { $0.id == initialPeriodID }
                value.specialPeriods.append(period)
            }
        } else {
            value.anchorStart = anchor
            value.anchorCycleNumber = currentCycle
            if let last = value.regularCycleCount, last < currentCycle { value.regularCycleCount = nil }
        }
        settings.wrappedValue = value
        site.startHour = Calendar.current.component(.hour, from: anchor)
        site.startMinute = Calendar.current.component(.minute, from: anchor)
        site.weekday = Calendar.current.component(.weekday, from: anchor)
    }

    /// 投稿中でも投票中でもない（シーズンの合間など）。次のお題の開始が分かれば、そこから自動で進める。
    /// 分からない間は通常の回を作らず、前の決まりの回は今の回より前で止める。
    private func applyWaiting(to value: inout SiteCycleSettings) {
        if timing == .irregular {
            value.specialPeriods.removeAll { $0.id == initialPeriodID }
            value.waitingForNext = true
            return
        }
        if let nextStart {
            value.anchorStart = nextStart
            value.notBefore = nextStart
            value.waitingForNext = false
            site.startHour = Calendar.current.component(.hour, from: nextStart)
            site.startMinute = Calendar.current.component(.minute, from: nextStart)
            site.weekday = Calendar.current.component(.weekday, from: nextStart)
        } else {
            if !value.waitingForNext { value.anchorStart = waitingCutoff }
            value.waitingForNext = true
            value.notBefore = nil
        }
        value.anchorCycleNumber = currentCycle
        if let last = value.regularCycleCount, last < currentCycle { value.regularCycleCount = nil }
    }

    private func changeSeason(_ enabled: Bool) {
        seasons = enabled
        var value = settings.wrappedValue
        let oldRuleKey = giriSeasonRuleKey(value.seasonID)
        defer {
            // 0.23：シーズンの有無を切り替えても、選んだルールは今の期間のものとして引き継ぐ。
            let newRuleKey = giriSeasonRuleKey(site.cycleSettings?.seasonID)
            site.moveSeasonRule(from: oldRuleKey, to: newRuleKey)
        }
        if enabled {
            if value.seasonID == nil { value.seasonID = UUID().uuidString }
            if value.seasonNumber == nil { value.seasonNumber = 1 }
            if value.seasonName.isEmpty { value.seasonName = "第\(value.seasonNumber ?? 1)シーズン" }
        } else {
            value.seasonID = nil
            value.seasonNumber = nil
            value.seasonName = ""
            value.seasonStart = nil
            value.seasonEndsAt = nil
            value.regularCycleCount = nil
            value.seasonLengthDays = nil
            value.trackSeasonTotals = false
            value.leagueChangesPerSeason = false
        }
        settings.wrappedValue = value
    }
    private func leagueName(_ index: Int) -> Binding<String> {
        Binding(get: { settings.wrappedValue.leagues.indices.contains(index) ? settings.wrappedValue.leagues[index] : "" }, set: { name in var value = settings.wrappedValue; if value.leagues.indices.contains(index) { value.leagues[index] = name; settings.wrappedValue = value } })
    }
    private func moveLeague(_ index: Int, by offset: Int) {
        var value = settings.wrappedValue
        guard value.leagues.indices.contains(index + offset) else { return }
        value.leagues.swapAt(index, index + offset); settings.wrappedValue = value
    }
}

private struct GiriSiteSpecialPeriodEditor: View {
    @Environment(\.dismiss) private var dismiss
    let onSave: (SiteSpecialPeriod) -> Void
    @State private var draft: SiteSpecialPeriod
    @State private var original: SiteSpecialPeriod
    @State private var discard = false
    init(period: SiteSpecialPeriod, onSave: @escaping (SiteSpecialPeriod) -> Void) {
        self.onSave = onSave
        _draft = State(initialValue: period); _original = State(initialValue: period)
    }
    private var changed: Bool { draft != original }
    var body: some View {
        Form {
            Section {
                AppCardSectionTitle(title: "個別の日程", systemImage: "calendar", accentColor: AppSectionAccent.artist).listRowSeparator(.hidden)
                TextField("名前", text: $draft.title)
                Picker("種類", selection: $draft.kind) { ForEach(SitePeriodKind.allCases) { Text($0.title).tag($0) } }.pickerStyle(.menu).tint(.primary)
                TextField("シーズン名", text: $draft.seasonName)
                if draft.kind == .regular { Stepper("第\(draft.round.promptNumber)回", value: $draft.round.promptNumber, in: 1...999) }
                GiriSchedulePeriodRow(title: "投稿", start: $draft.round.submissionStart, end: $draft.round.submissionEnd)
                GiriSchedulePeriodRow(title: "投票", start: $draft.round.votingStart, end: $draft.round.votingEnd)
            }.appSectionCardStyle(accentColor: AppSectionAccent.artist)
        }
        .appEditorFormStyle().navigationTitle("個別の日程").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { if changed { discard = true } else { dismiss() } } }
            ToolbarItem(placement: .confirmationAction) { Button("保存") { draft.round.name = draft.title.isEmpty ? draft.kind.title : draft.title; onSave(draft); dismiss() }.disabled(!validDates) }
        }
        .interactiveDismissDisabled(changed)
        .giriDiscardChangesAlert(isPresented: $discard) { dismiss() }
    }
    private var validDates: Bool {
        let r = draft.round
        guard r.submissionStart != nil || r.votingStart != nil else { return false }
        if let a = r.submissionStart, let b = r.submissionEnd, b < a { return false }
        if let a = r.votingStart, let b = r.votingEnd, b < a { return false }
        return true
    }
}
