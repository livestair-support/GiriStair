import Foundation

/// Run on macOS with the production Models/Store/Scheduling files; no mock codec.
@main
struct DomainRegression {
    @MainActor
    static func main() throws {
        var passed = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
            guard try condition() else { throw GiriDataError.invalid("Regression: \(message)") }
            passed += 1
        }
        func reject(_ data: Data, _ message: String) throws {
            do { _ = try GiriJSON.decode(data) }
            catch { passed += 1; return }
            throw GiriDataError.invalid("Regression accepted invalid input: \(message)")
        }
        do {
            var first = ThoughtNote(title: "先", kind: .answers)
            first.eventId = "event"; first.roundId = "round"
            var other = ThoughtNote(title: "別の組", kind: .answers)
            other.eventId = first.eventId; other.roundId = first.roundId; other.participates = false
            var legacy = ThoughtNote(title: "以前の回", kind: .answers)
            legacy.eventId = first.eventId
            var own = ThoughtNote(title: "自作", kind: .prompts)
            own.eventId = first.eventId; own.roundId = first.roundId
            let notes = [other, legacy, own, first]
            try check(giriAnswerPrompts(in: notes, eventID: "event", roundID: "round") == [first, other],
                      "a single participating prompt does not hide the other prompt")
            try check(giriAnswerPrompts(in: notes, eventID: "event", roundID: "legacy") == [legacy] &&
                      giriAnswerPrompts(in: notes, eventID: "other", roundID: "round").isEmpty, "keep legacy and unrelated rounds distinct")
        }
        do {
            var taps = GiriTabTaps()
            try check(!taps.record(1, at: 1) && !taps.record(2, at: 1.1) && taps.record(2, at: 1.2),
                      "only consecutive taps on the same tab request a reset")
            try check(!taps.record(2, at: 1.3) && !taps.record(2, at: 3) && !taps.record(4, at: 3.1) && !taps.record(2, at: 3.2),
                      "a third tap, delay or settings tap does not clear filters")
            let filter = GiriPromptFilter(usage: ["planned"], tags: ["冬"], hasImage: true)
            try check(filter.conditionTexts == ["使用予定", "#冬", "画像あり"], "the closed filter shows each active condition")
            var first = giriNoteAddingUse(ThoughtNote(title: "先", kind: .prompts), eventID: "meeting", order: 3)
            first.uses[0].intendedBlock = "予選"
            first.uses[0].intendedPlayers = ["参加者A"]
            first.uses[0].intentNote = "最初の組"
            var second = giriNoteAddingUse(ThoughtNote(title: "次", kind: .prompts), eventID: "meeting", order: 5)
            second = giriNoteAddingUse(second, eventID: "other", order: 9)
            let notes = [first, second]
            try check(!giriPromptMatches(first, quick: .unused) && giriPromptSearchMatches(first, query: "参加者A", events: []) &&
                      giriNextPromptOrder(eventID: "meeting", notes: notes) == 6, "candidate filters and ordering with gaps")
            let reversed = Array(giriPromptSet(eventID: "meeting", notes: notes).reversed())
            let changed = try giriReorderedPrompts(reversed, eventID: "meeting", notes: notes)
            try check(giriPromptSet(eventID: "meeting", notes: changed).map(\.noteID) == [second.id, first.id] &&
                      changed.first?.uses.first?.intendedPlayers == ["参加者A"] && changed.last?.uses.last?.order == 9,
                      "reordering keeps assignments and other meetings intact")
        }
        do {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("GiriCycleScores-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = GiriStore(directory: directory)
            var meeting = GiriEvent(title: "回答別の成績")
            meeting.eventFormat = .onlineLong
            try store.saveEvent(meeting)
            var first = ThoughtNote(title: "1", kind: .answers)
            first.eventId = meeting.id
            first.answerRecords = [AnswerRecord(text: "提出", isSubmitted: true), AnswerRecord(text: "案"),
                                   AnswerRecord(text: "他人", isSubmitted: true, points: 99, answerer: "別の人")]
            var second = ThoughtNote(title: "2", kind: .answers)
            second.eventId = meeting.id
            second.answerRecords = [AnswerRecord(text: "回答2", isSubmitted: true)]
            try store.saveNotes([first, second])
            let original = store.notes
            var edited = original
            edited[0].answerRecords[0].points = 0
            edited[1].answerRecords[0].placement = 2
            meeting.cyclePlacement = 10
            try store.saveCycleResult(event: meeting, answerNotes: edited, originals: original)
            let reopened = GiriStore(directory: directory)
            let progress = GiriCycleAnswerProgress(eventID: meeting.id, notes: reopened.notes)
            try check(progress.recorded == 2 && progress.total == 2 && reopened.events.first?.cyclePlacement == 10,
                      "save both submitted results together with an independent overall rank")
            let saved = reopened.savedDocument
            var rejected = false
            do { try reopened.saveCycleResult(event: meeting, answerNotes: edited, originals: original) }
            catch { rejected = true }
            try check(rejected && saved == reopened.savedDocument, "reject stale changes without overwriting result data")
        }
        do {
            guard let page = giriScheduleURL("sample.example/users/me") else { throw GiriDataError.invalid("schedule source") }
            try check(page.scheme == "https" && giriScheduleURL("http://sample.example") == nil &&
                      giriScheduleURL("https://a:b@sample.example") == nil && giriScheduleURL("https://127.0.0.1") == nil,
                      "only public HTTPS URLs without credentials")
            let links = [
                GiriScheduleLink(href: "/events/1/", title: "大喜利", context: "2099年5月10日\n参加予定", heading: "今後の予定"),
                GiriScheduleLink(href: "/events/1?utm_source=test#summary", title: "次の大喜利", context: "", heading: ""),
                GiriScheduleLink(href: "/events/2", title: "前の会", context: "前の会\t2021/04/23\t興味あり", heading: "過去の予定"),
                GiriScheduleLink(href: "/other/5", title: "別の形式", context: "2020-11-18\nキャンセル待ち", heading: "過去の予定"),
                GiriScheduleLink(href: "/meetup/3", title: "未定", context: "参加者 10人", heading: ""),
                GiriScheduleLink(href: "/events/8", title: "別の会", context: "2027年12月1日", heading: "みんなのイベント"),
                GiriScheduleLink(href: "/users/person", title: "大喜利", context: "2021/04/23", heading: ""),
                GiriScheduleLink(href: "https://another.example/events/1", title: "別サイト", context: "", heading: "")
            ]
            let items = giriScheduleItems(links, page: page, now: Date(timeIntervalSince1970: 1_800_000_000))
            try check(items.count == 4 && items.first(where: { $0.period == .upcoming })?.title == "次の大喜利" &&
                      items.first(where: { $0.period == .upcoming })?.status == .attending, "group and deduplicate schedule links")
            try check(items.filter { $0.period == .past }.map(\.status) == [.interested, .reserve] &&
                      items.first(where: { $0.period == .unknown })?.status == .unknown &&
                      giriScheduleStatus("参加\n不参加") == .unknown, "past schedule order and ambiguous participation")
            let conflicts = [GiriScheduleLink(href: "/events/1", title: "次の大喜利", context: "不参加", heading: ""),
                             GiriScheduleLink(href: "/events/4", title: "日付誤り", context: "2026年2月30日", heading: "")]
            let merged = giriScheduleItems(links + conflicts, page: page)
            try check(merged.first { $0.url.path.hasPrefix("/events/1") }?.status == .unknown &&
                      merged.first { $0.url.path == "/events/4" }?.date == nil, "ambiguous links and invalid dates need review")
            var profile = AppPreferences()
            profile.selfName = "本人"
            profile.selfAliases = ["別名"]
            profile.scheduleURLs = [page.absoluteString, "https://another.example/me"]
            var detail = GiriEventPageDraft()
            detail.participants = [GiriParticipantCandidate(id: 0, source: "別名", name: "別名", registered: nil, truncated: false,
                                                           suspiciousPrefix: nil, section: .reserve, included: true)]
            try check(giriScheduleStatus(for: detail, hint: .unknown, isSelf: profile.isSelf) == .reserve &&
                      giriScheduleStatus(for: detail, hint: .attending, isSelf: profile.isSelf) == .unknown,
                      "match aliases but never decide conflicting status automatically")
            let restored = try JSONDecoder().decode(AppPreferences.self, from: JSONEncoder().encode(profile))
            let older = try JSONDecoder().decode(AppPreferences.self, from: Data("{}".utf8))
            try check(restored == profile && older.scheduleURLs.isEmpty, "optional multiple schedule URLs survive backup")
        }
        do {
            var current = GiriEvent(title: "参加者を絞る")
            current.eventDate = GiriDates.parse("2026-06-10", calendarOnly: true)
            current.venue = "会場A"
            current.organizer = "主催"
            current.coOrganizers = ["共催"]
            current.participants = ["春", "夏", "秋"]
            var anotherVenue = current
            anotherVenue.venue = "会場B"; anotherVenue.participants = ["春", "夏", "別の人"]
            var lastYear = current
            lastYear.eventDate = GiriDates.parse("2025-06-10", calendarOnly: true)
            var otherHost = current
            otherHost.coOrganizers = ["共同主催"]
            var missing = current
            missing.participants = ["春", "冬"]
            let events = [current, anotherVenue, lastYear, otherHost, missing]
            func filtered(_ expanded: Bool) -> GiriEventListMatches {
                giriEventListMatches(in: events, year: "2026", venue: "会場A", hostKeys: [playerSearchKey("共催")],
                                     playerKeys: [[playerSearchKey("春")], [playerSearchKey("夏"), playerSearchKey("別名")]],
                                     stage: nil, collectChoices: expanded, date: { $0.eventDate })
            }
            let result = filtered(true)
            try check(result.events == [current] && result.players == ["春", "夏", "秋"] && filtered(false).events == result.events,
                      "filter by everyone selected and keep the same list after collapse")
            try check(result.years == ["2025", "2026"] && result.venues == ["会場A", "会場B"] &&
                      result.hosts == ["主催", "共催", "共同主催"], "each menu allows alternatives that meet the other conditions")
        }
        do {
            var note = ThoughtNote(title: "以前のお題", kind: .answers)
            try check(note.promptCopyText == "以前のお題", "legacy title-only prompts remain copyable")
            note.prompt = "こんな〇〇は嫌だ\n" + String(repeating: "長いお題", count: 50)
            note.promptAuthor = "作題者"
            note.memo = "自分用のメモ"
            note.answerRecords = [AnswerRecord(text: "案", isSubmitted: true, points: 2),
                                  AnswerRecord(text: "ツボ1", answerer: "甲"), AnswerRecord(text: "案"),
                                  AnswerRecord(text: "ツボ2", answerer: "乙")]
            note.usesAnswerRecords = true
            try check(note.promptCopyText == note.prompt && note.promptCopyText != giriCharacterWrapped(note.prompt),
                      "copy the complete original prompt with blanks and line breaks, without author, memo or wrapping marks")
            let reordered = giriSortedAnswers(note.ownAnswerRecords, order: .newest)
            try check(reordered.map(\.id) == [note.answerRecords[2].id, note.answerRecords[0].id] &&
                      reordered.last?.points == 2 && reordered.last?.isSubmitted == true &&
                      giriSortedAnswers(note.otherAnswerRecords, order: .newest).map(\.text) == ["ツボ2", "ツボ1"],
                      "identical answers retain their individual scores and submissions, other answers sort separately")
            note.prompt = ""
            note.title = "案"
            try check(note.promptCopyText == nil, "never copy an answer in place of an absent prompt")
            note.kind = .prompts
            note.title = "画像のお題"
            note.imageDataBase64 = "aW1hZ2U="
            try check(note.promptCopyText == nil, "image-only prompt does not copy its placeholder")
            note.prompt = "画像の説明"
            try check(note.promptCopyText == "画像の説明", "copy the prompt text when a picture also exists")
        }
        // UI dates keep LiveStair's Gregorian Japanese roles and local day.
        do {
        // Build local fixtures in the same calendar/timezone as the UI. On
        // macOS, changing NSTimeZone.default does not change TimeZone.current.
        let displayCalendar = Calendar(identifier: .gregorian)
        guard let cultureDay = displayCalendar.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 9, minute: 5)),
              let yearBoundary = displayCalendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 0, minute: 5)) else {
            throw GiriDataError.invalid("Could not create local display date fixtures")
        }
        try check(GiriDateText.day(cultureDay) == "2026年11月3日(火祝)", "full date and holiday badge match LiveStair")
        try check(GiriDateText.day(cultureDay, compact: true) == "2026/11/3(火祝)", "narrow list dates retain the year")
        try check(GiriDateText.time(cultureDay) == "9:05", "display hours do not add a leading zero")
        try check(GiriDateText.dateTime(cultureDay) == "11/3(火) 9:05", "deadline text follows ticket schedule format")
        try check(GiriDateText.month(cultureDay) == "2026年11月", "month header uses Japanese year and month")
        try check(GiriDateText.calendarDay(cultureDay) == "11月3日(火祝)", "selected calendar day omits the year")
        try check(GiriDateText.timeRange(nil, cultureDay) == "9:05" && GiriDateText.timeRange(nil, nil) == "--:--", "missing times never become fictitious midnight or duplicated placeholders")
        try check(GiriDateText.day(nil) == "日付未定" && GiriDateText.dateTime(nil) == "未定", "undated records keep their placeholder")
        try check(GiriDateText.day(yearBoundary) == "2027年1月1日(金祝)", "local Gregorian year rollover retains the holiday marker")
        let ordinaryDay = cultureDay.addingTimeInterval(86400)
        try check(GiriDateText.day(ordinaryDay) == "2026年11月4日(水)", "ordinary weekdays have no holiday marker")
        }

        let legacy = Data(#"""
        {"schemaVersion":1,"events":[{"id":"legacy","title":"旧データ","kind":"online","meetingType":"tournament","createdAt":"2026-10-29T13:00:00.123456Z","participants":["本人","仲間"],"eventDate":"2026-10-30","submissionStart":"2026-10-29T22:00:00.000","submissionEnd":"2026-11-05T22:00:00.000","votingStart":"2026-11-05T22:00:00.000","votingEnd":"2026-11-12T22:00:00.000","resultText":"予選敗退","placement":null}],"notes":[{"id":"legacy-note","title":"考えた回答","kind":"answers","createdAt":"2026-10-29T13:00:00Z","updatedAt":"2026-10-29T13:00:00Z","body":"旧本文を保持","eventId":"legacy"}]}
        """#.utf8)
        let restored = try GiriJSON.decode(legacy)
        try check(restored.preferences.submissionStartHour == 22 && restored.preferences.submissionStartDayOffset == -1, "legacy preference defaults")
        try check(restored.events[0].effectiveRounds.first?.id == "legacy", "old single window becomes stable legacy round")
        try check(restored.notes[0].body == "旧本文を保持" && restored.notes[0].answers.isEmpty, "old note body stays unsplit")
        try check(GiriDates.calendarString(restored.events[0].eventDate ?? .distantPast) == "2026-10-30", "calendar date stays day-only")
        let encoded = try GiriJSON.encode(restored)
        let encodedString = String(decoding: encoded, as: UTF8.self)
        try check(encodedString.contains("13:00:00.123456Z"), "microsecond timestamp retained")
        let again = try GiriJSON.decode(encoded)
        try check(again == restored, "legacy document roundtrip")
        // 参加費と使わない形式は任意項目。旧JSONは未入力・全形式表示のまま読む。
        try check(restored.events[0].entryFee == nil && restored.preferences.hiddenFormats.isEmpty, "documents without fee or hidden formats keep their defaults")
        var feeDocument = restored
        feeDocument.events[0].entryFee = 1500
        feeDocument.preferences.hiddenFormats = [.hybrid]
        let feeRoundTrip = try GiriJSON.decode(GiriJSON.encode(feeDocument))
        try check(feeRoundTrip.events[0].entryFee == 1500 && feeRoundTrip.preferences.hiddenFormats == [.hybrid], "entry fee and hidden formats survive backup and restore")
        try check(feeRoundTrip.preferences.visibleFormatOrder == [.live, .onlineLong, .onlineShort], "hidden formats leave the tabs while keeping the saved order")
        var allHidden = AppPreferences(); allHidden.hiddenFormats = EventFormat.allCases
        try check(allHidden.visibleFormatOrder == EventFormat.allCases, "an all-hidden value never empties the format tabs")
        var liveHidden = AppPreferences(); liveHidden.hiddenFormats = [.live]
        try check(!liveHidden.formatChoices(including: nil).contains(.live) && liveHidden.formatChoices(including: .live).last == .live, "a record of a hidden format keeps its own format as a choice")
        var freeEvent = GiriEvent(); freeEvent.entryFee = 0
        try check((try? freeEvent.validate()) != nil, "a free event (0 yen) is valid")
        try check(restored.events[0].hashtag.isEmpty, "documents without a hashtag keep it empty")
        try check(giriNormalizedHashtag(" ＃大喜利 文化杯Ω ") == "大喜利文化杯Ω" && giriNormalizedHashtag("##吉永対策会") == "吉永対策会", "hashtags are stored without # and spaces")
        try reject(Data(#"{"schemaVersion":1,"events":[{"id":"fee","title":"負","kind":"live","meetingType":"casual","createdAt":"2026-10-29T13:00:00Z","entryFee":-1}],"notes":[]}"#.utf8), "negative entry fee")
        let local = GiriDates.parse("2026-10-29T22:00:00.000")
        try check(local.map { Calendar.current.component(.hour, from: $0) == 22 } ?? false, "unzoned Dart time stays local")
        try check(GiriDates.parse("2026-02-30", calendarOnly: true) == nil, "invalid calendar day refused")
        try reject(Data(#"{"schemaVersion":2,"events":[],"notes":[]}"#.utf8), "future schema")
        try reject(Data(#"{"schemaVersion":1,"events":[],"notes":[],"players":[{"id":"p","name":"名"},{"id":"p","name":"別"}]}"#.utf8), "duplicate IDs")
        try reject(Data(#"{"schemaVersion":1,"events":[],"notes":[],"venues":[{"id":"v","name":"会場","latitude":35}]}"#.utf8), "unpaired coordinates")
        try reject(Data(#"{"schemaVersion":1,"events":[],"notes":[],"preferences":{"notificationsEnabled":"false"}}"#.utf8), "invalid boolean type")
        try reject(Data(#"{"schemaVersion":1,"events":[],"notes":[],"players":[{"id":"p","name":"ひらがな"},{"id":"q","name":"ヒラガナ"}]}"#.utf8), "normalized duplicate names")

        var round = EventRound()
        round.submissionStart = GiriDates.parse("2026-10-29T22:00:00Z")
        let complete = completeRoundSchedule(round)
        try check(complete.submissionEnd == addCalendarDays(round.submissionStart ?? .distantPast, 7) && complete.votingStart == complete.submissionEnd && complete.votingEnd == addCalendarDays(round.submissionStart ?? .distantPast, 14), "7 plus 7 day derivation")
        var manual = complete
        manual.submissionEnd = GiriDates.parse("2026-11-04T20:00:00Z")
        try check(completeRoundSchedule(manual).submissionEnd == manual.submissionEnd, "manual dates never overwritten")
        let prompt = addNextRound(complete, sameStage: true, defaultStart: Date())
        let stage = addNextRound(complete, sameStage: false, defaultStart: Date())
        try check(prompt.effectiveStageId == complete.effectiveStageId && prompt.promptNumber == 2 && stage.effectiveStageId != complete.effectiveStageId, "prompt cycles independent from next stage")
        var score = ResultStage()
        score.voterCount = 10; score.points = 15; score.maxPointsPerVoter = 3
        try check(score.voteRate == 50, "score denominator uses max points")
        score.voterCount = 0
        try check(score.voteRate == nil, "zero voters have no rate")
        var event = GiriEvent()
        event.meetingType = .tournament
        var result = TournamentResult()
        result.stages = [score]; result.stages[0].outcome = .champion
        event.tournamentResult = result
        var podium = TournamentStanding()
        podium.playerNames = ["別の人"]
        event.standings = [podium]
        try check(event.effectivePlacement == nil && !event.hasFinalResult, "stage wins and podium others do not imply my win")
        event.tournamentResult?.outcome = .champion
        try check(event.effectivePlacement == 1 && event.hasFinalResult, "explicit own final winner")
        var voteOnly = complete
        voteOnly.submissionEnabled = false
        let votingNow = complete.votingStart ?? .distantPast
        try check(!voteOnly.isSubmissionOpen(votingNow) && voteOnly.isVotingOpen(votingNow), "elimination preserves required voting")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("GiriDomain-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        try legacy.write(to: temp.appendingPathComponent("giristair.json"))
        let store = GiriStore(directory: temp)
        try check(store.loaded && store.events.count == 1, "loads actual Flutter filename")
        var preferences = store.preferences
        preferences.selfName = "本人"; preferences.onboardingCompleted = true
        try store.savePreferences(preferences)
        try check(try Data(contentsOf: store.migrationBackupURL) == legacy, "first native mutation preserves exact original bytes")
        try store.deleteEvent("legacy")
        try check(store.notes[0].eventId == nil && store.notes[0].roundId == nil && store.notes[0].body == "旧本文を保持", "event deletion retains notes")
        var site = OnlineSite()
        site.name = "週次サイト"; site.recurrence = .weekly; site.weekday = 7
        try store.saveOnlineSite(site)
        let sunday = GiriDates.parse("2026-11-01", calendarOnly: true) ?? Date()
        let preview = try store.createSiteCycle(site.id, weekOf: sunday, join: false)
        let joined = try store.createSiteCycle(site.id, weekOf: sunday, join: true)
        try check(!preview.isParticipating && joined.id == preview.id && store.events.count == 1 && joined.participants == ["本人"], "joining existing site preview is idempotent")
        let secondJoin = try store.createSiteCycle(site.id, weekOf: sunday)
        try check(secondJoin.id == joined.id && secondJoin.participants == ["本人"], "repeated joining does not duplicate self or cycle")
        try check(siteCycleStart(site, weekOf: sunday) == siteCycleStart(site, weekOf: addCalendarDays(sunday, 1)), "Sunday cycle boundary")
        var person = store.playerByName("本人") ?? GiriPlayer(name: "本人")
        var authored = joined
        authored.organizer = "本人"; authored.teams = [GiriTeam(members: ["本人", "仲間"], isMine: true)]
        authored.standings = [TournamentStanding(playerNames: ["本人"])]
        authored.tournamentResult = TournamentResult(members: ["本人"])
        try store.saveEvent(authored)
        person.name = "新しい名前"
        try store.savePlayer(person)
        let renamed = store.events[0]
        try check(renamed.organizer == "新しい名前" && renamed.teams[0].members[0] == "新しい名前" && renamed.standings[0].playerNames[0] == "新しい名前" && store.preferences.selfName == "新しい名前", "rename all identity relations atomically")
        let savedBytes = try Data(contentsOf: store.fileURL)
        let beforeFailedWrite = store.notes
        let blockedBackup = temp.appendingPathComponent("giristair.json.bak")
        if FileManager.default.fileExists(atPath: blockedBackup.path) { try FileManager.default.removeItem(at: blockedBackup) }
        try FileManager.default.createDirectory(at: blockedBackup, withIntermediateDirectories: true)
        var rejectedWrite = false
        do { try store.saveNote(ThoughtNote(title: "保存失敗で追加されない")) } catch { rejectedWrite = true }
        let afterFailedWrite = try Data(contentsOf: store.fileURL)
        try check(rejectedWrite && store.notes == beforeFailedWrite && afterFailedWrite == savedBytes, "durable write failure never publishes mutation")
        try FileManager.default.removeItem(at: blockedBackup)
        var rejectedRestore = false
        do { try store.restoreBackup(Data("{broken".utf8)) } catch { rejectedRestore = true }
        let afterRejectedRestore = try Data(contentsOf: store.fileURL)
        try check(rejectedRestore && afterRejectedRestore == savedBytes, "bad restore does not replace disk")
        let broken = temp.appendingPathComponent("broken", isDirectory: true)
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        let brokenFile = broken.appendingPathComponent("giristair.json")
        let invalid = Data("not JSON".utf8)
        try invalid.write(to: brokenFile)
        let failed = GiriStore(directory: broken)
        try check(!failed.loaded && failed.errorMessage != nil, "malformed load is visible")
        var rejectedSave = false
        do { try failed.saveEvent(GiriEvent()) } catch { rejectedSave = true }
        let afterRejectedSave = try Data(contentsOf: brokenFile)
        try check(rejectedSave && afterRejectedSave == invalid && !failed.loaded, "load failure disables destructive empty saves")
        try failed.restoreBackup(savedBytes)
        try check(failed.loaded && !failed.events.isEmpty, "explicit valid restore recovers failed load")
        let restoreCopies = try FileManager.default.contentsOfDirectory(atPath: broken.path).filter { $0.hasPrefix("giristair.unreadable-") }
        try check(restoreCopies.count == 1, "restore retains corrupt original separately")

        do {
            let receiver = GiriStore(directory: temp.appendingPathComponent("account-sync"))
            let initial = try receiver.accountSnapshot()
            var localNotifications = 0
            receiver.onAccountDataChanged = { localNotifications += 1 }
            var receiverPreferences = receiver.preferences
            receiverPreferences.notificationsEnabled = true
            receiverPreferences.onboardingCompleted = true
            try receiver.savePreferences(receiverPreferences)
            try receiver.recordBackupExported()
            let deviceBackupAt = receiver.lastBackupAt
            let deviceSnapshot = try receiver.accountSnapshot()
            try check(initial.isPristine && deviceSnapshot.data == initial.data && localNotifications == 0,
                      "device-only values do not affect account snapshots or trigger sync")

            let incoming = try failed.accountSnapshot()
            try receiver.applyAccountSnapshot(incoming.data)
            try check(receiver.events == failed.events && receiver.notes == failed.notes && receiver.preferences.selfName == failed.preferences.selfName,
                      "account snapshot applies archived records and account profile")
            try check(receiver.preferences.notificationsEnabled && receiver.preferences.onboardingCompleted && receiver.lastBackupAt == deviceBackupAt && localNotifications == 0,
                      "account pulls preserve device state and do not trigger another upload")
            try receiver.saveNote(ThoughtNote(title: "同期するメモ"))
            try check(localNotifications == 1, "a durable local record mutation triggers sync")

            try receiver.deleteAllData(notifyAccount: false)
            let reloaded = GiriStore(directory: receiver.directory)
            try check(reloaded.events.isEmpty && reloaded.notes.isEmpty && reloaded.players.isEmpty && reloaded.onlineSites.isEmpty && localNotifications == 1,
                      "an account deletion durably clears local records without uploading them")
            try check(!FileManager.default.fileExists(atPath: receiver.migrationBackupURL.path) &&
                      !FileManager.default.fileExists(atPath: receiver.directory.appendingPathComponent("giristair.json.bak").path),
                      "an account deletion clears local recovery copies")
        }
        // Feature additions remain optional in schema 1 and retain old values.
        try check(restored.events[0].eventFormat == .onlineLong && !restored.events[0].isInterested && restored.events[0].promptedResultKeys.isEmpty, "old online records default to long think without losing participation")
        try check(!restored.preferences.hasShownInitialResultPrompt && !restored.notes[0].isOthersAnswer && !restored.notes[0].usesAnswerRecords, "old preferences and thoughts decode feature defaults")
        try check(EventFormat.allCases.count == 4 && Set(EventFormat.allCases.map(\.rawValue)).count == 4, "four distinct formats remain independently identifiable")
        var feature = GiriEvent(title: "機能検証")
        feature.eventFormat = .onlineShort
        try check(feature.kind == .online && feature.eventFormat == .onlineShort && feature.eventFormat.hasLiveTiming, "short think retains legacy kind and single event timing")
        feature.eventFormat = .hybrid
        try check(feature.eventFormat.hasLiveTiming && feature.eventFormat.hasOnlineRounds, "hybrid supports both its actual schedule parts")
        let now = Date()
        feature.startsAt = now.addingTimeInterval(-3600); feature.endsAt = now.addingTimeInterval(3600)
        try check(feature.participationState(now: now) == .ongoing, "active hybrid is participating now without raw attended")
        feature.isInterested = true
        try check(feature.participationState(now: now) == .interested && !feature.isActualParticipant && !feature.isCountableParticipation(now: now), "interest never counts as attendance")
        feature.isInterested = false; feature.endsAt = now.addingTimeInterval(-60)
        try check(feature.isCountableParticipation(now: now), "participating records automatically become countable after their schedule")
        feature.status = .canceled
        try check(!feature.isActualParticipant && !feature.isCountableParticipation(now: now), "canceled records are excluded from automatic counts")
        var windows = EventRound(name: "予選1回戦")
        windows.submissionStart = now
        windows.submissionEnd = addCalendarDays(now, 3)
        windows.votingStart = addCalendarDays(now, 4)
        windows.votingEnd = addCalendarDays(now, 6)
        let inherited = addNextRound(windows, sameStage: true, defaultStart: .distantPast, submissionDays: 20, votingDays: 30)
        try check(inherited.submissionStart == windows.votingEnd && inherited.submissionEnd == addCalendarDays(windows.votingEnd ?? now, 3), "next cycle inherits actual three-day submission instead of defaults")
        try check(inherited.votingStart == addCalendarDays(windows.votingEnd ?? now, 4) && inherited.votingEnd == addCalendarDays(windows.votingEnd ?? now, 6), "actual vote gap and two-day duration are inherited")
        try check(inherited.effectiveStageId == windows.effectiveStageId && inherited.promptNumber == 2, "same stage cycle increases its occurrence only")
        if let losAngeles = TimeZone(identifier: "America/Los_Angeles") {
            var dstCalendar = Calendar(identifier: .gregorian); dstCalendar.timeZone = losAngeles
            if let before = dstCalendar.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 22)) {
                var dst = EventRound(); dst.submissionStart = before
                dst.submissionEnd = addCalendarDays(before, 7, calendar: dstCalendar)
                dst.votingStart = dst.submissionEnd
                dst.votingEnd = addCalendarDays(before, 14, calendar: dstCalendar)
                let shifted = addNextRound(dst, defaultStart: before, calendar: dstCalendar)
                try check(shifted.submissionEnd.map { dstCalendar.component(.hour, from: $0) == 22 } ?? false, "weekly durations preserve clock time across daylight saving instead of copying 169 hours")
            }
        }
        var progress = GiriEvent(title: "継続中の大会")
        progress.eventFormat = .onlineLong; progress.meetingType = .tournament
        var endedRound = windows
        endedRound.submissionStart = now.addingTimeInterval(-86400 * 6)
        endedRound.submissionEnd = now.addingTimeInterval(-86400 * 3)
        endedRound.votingStart = endedRound.submissionEnd
        endedRound.votingEnd = now.addingTimeInterval(-60)
        progress.rounds = [endedRound]
        try check(progress.hasEnded(now: now) && progress.endedRoundsNeedingResult(now: now).count == 1, "ended online vote offers the one pending result")
        progress.tournamentResult = TournamentResult(stages: [ResultStage(name: endedRound.name, outcome: .advanced, roundId: endedRound.id, stageId: endedRound.effectiveStageId)])
        try check(!progress.hasEnded(now: now) && progress.participationState(now: now) == .ongoing, "advancement stays ongoing while the next stage is only an unsaved draft")
        var repeated = progress
        var secondRound = endedRound
        secondRound.id = "second-cycle"; secondRound.stageId = endedRound.effectiveStageId; secondRound.promptNumber = 2
        repeated.rounds.append(secondRound)
        repeated.tournamentResult = TournamentResult(stages: [ResultStage(name: endedRound.name, placement: 3, stageId: endedRound.effectiveStageId)])
        try check(repeated.endedRoundsNeedingResult(now: now).count == 2, "a stage-wide rank never suppresses scores for separate repeated rounds")
        repeated.tournamentResult?.stages.append(ResultStage(name: endedRound.name, placement: 2, roundId: endedRound.id, stageId: endedRound.effectiveStageId))
        try check(repeated.endedRoundsNeedingResult(now: now).map(\.id) == [secondRound.id], "a recorded first cycle does not mark its second cycle recorded")
        let roundsBeforeDraft = progress.rounds
        _ = nextEventRound(rounds: progress.rounds, preferences: AppPreferences(), referenceDate: now)
        try check(progress.rounds == roundsBeforeDraft, "preparing an inherited next-stage draft never mutates the saved rounds")
        var oldAnswer = ThoughtNote(id: "old-answer", title: "お題", body: "旧回答A\n旧回答B", answers: ["旧回答A", "旧回答B"])
        let bridged = oldAnswer.effectiveAnswerRecords
        try check(bridged.map(\.text) == oldAnswer.answers && bridged.map(\.id) == oldAnswer.effectiveAnswerRecords.map(\.id), "legacy answer text receives stable editor identities without mutation")
        oldAnswer.answerRecords = [AnswerRecord(id: "submitted-a", text: "提出A", isSubmitted: true, placement: 2, points: 15, voterCount: 10, maxPointsPerVoter: 3), AnswerRecord(id: "submitted-b", text: "提出B", isSubmitted: true), AnswerRecord(id: "rejected", text: "没回答")]
        oldAnswer.usesAnswerRecords = true
        try check(oldAnswer.submittedAnswers.count == 2 && oldAnswer.answerRecords[0].voteRate == 50 && oldAnswer.answerRecords[0].pointsPerVoter == 1.5, "multiple submitted answers keep independent rank, weighted vote rate and points per voter")
        oldAnswer.isOthersAnswer = true; oldAnswer.answerer = "回答者"
        // 0.8：旧「他人の回答」メモは、その人の回答（ツボ）として読み、自分の提出には数えない。
        try check(oldAnswer.submittedAnswers.isEmpty && oldAnswer.otherAnswerRecords.count == 3 && oldAnswer.otherAnswerRecords.allSatisfy { $0.answerer == "回答者" }, "a legacy other-person note is read as that person's answers, not one's submissions")
        let featureDirectory = temp.appendingPathComponent("features", isDirectory: true)
        let featureStore = GiriStore(directory: featureDirectory)
        try featureStore.saveNote(oldAnswer)
        let savedAnswer = featureStore.notes[0]
        try check(savedAnswer.answers == ["提出A", "提出B", "没回答"] && savedAnswer.isOthersAnswer && savedAnswer.answerer == "回答者", "structured answers synchronize legacy strings and preserve attribution")
        var cleared = savedAnswer; cleared.answerRecords = []
        try featureStore.saveNote(cleared)
        try check(featureStore.notes[0].answers.isEmpty && featureStore.notes[0].effectiveAnswerRecords.isEmpty && featureStore.notes[0].body == oldAnswer.body, "clearing structured answers does not resurrect or delete legacy memo body")
        try featureStore.saveEvent(progress)
        try featureStore.markResultPrompted(eventID: progress.id, key: endedRound.resultPromptKey)
        try featureStore.markResultPrompted(eventID: progress.id, key: endedRound.resultPromptKey)
        var featurePreferences = featureStore.preferences; featurePreferences.hasShownInitialResultPrompt = true
        try featureStore.savePreferences(featurePreferences)
        let reopenedFeatures = GiriStore(directory: featureDirectory)
        try check(reopenedFeatures.preferences.hasShownInitialResultPrompt && reopenedFeatures.events[0].promptedResultKeys == [endedRound.resultPromptKey], "startup and round prompt decisions survive restart without duplicate keys")
        let beforeAtomicResult = try reopenedFeatures.exportBackup()
        var changedResult = progress; changedResult.resultText = "保存されない結果"
        var invalidAnswer = savedAnswer; invalidAnswer.answerRecords[0].placement = 0
        var atomicRejected = false
        do { try reopenedFeatures.saveResult(event: changedResult, notes: [invalidAnswer]) } catch { atomicRejected = true }
        let afterAtomicResult = try reopenedFeatures.exportBackup()
        try check(atomicRejected && afterAtomicResult == beforeAtomicResult, "invalid answer result cannot partially save the event result")
        let rankingSite = OnlineSite(name: "所属の変わるサイト", recurrence: .weekly, affiliation: "一部", hasAffiliations: true)
        try reopenedFeatures.saveOnlineSite(rankingSite)
        let currentCycle = try reopenedFeatures.createSiteCycle(rankingSite.id, weekOf: now)
        let nextPreview = try reopenedFeatures.createSiteCycle(rankingSite.id, weekOf: now, weekOffset: 1, join: false)
        var rankedCycle = currentCycle; rankedCycle.cyclePlacement = 3; rankedCycle.cycleResult = "昇格"
        try reopenedFeatures.saveCycleResult(event: rankedCycle, nextAffiliation: "上位部")
        try check(reopenedFeatures.events.first { $0.id == currentCycle.id }?.affiliation == "一部" && reopenedFeatures.onlineSites.first { $0.id == rankingSite.id }?.affiliation == "上位部", "cycle result preserves historical affiliation while updating next default")
        try check(reopenedFeatures.events.first { $0.id == nextPreview.id }?.affiliation == "上位部", "unjoined next-week preview receives the changed affiliation")
        let joinedNext = try reopenedFeatures.createSiteCycle(rankingSite.id, weekOf: now, weekOffset: 1)
        try reopenedFeatures.saveCycleResult(event: rankedCycle, nextAffiliation: "古い結果の変更")
        try check(reopenedFeatures.events.first { $0.id == joinedNext.id }?.affiliation == "上位部" && reopenedFeatures.onlineSites.first { $0.id == rankingSite.id }?.affiliation == "上位部", "editing an older result cannot rewrite later joined affiliation or current default")
        let featureRoundtrip = try GiriJSON.decode(reopenedFeatures.exportBackup())
        try check(featureRoundtrip == reopenedFeatures.document, "new optional fields roundtrip with schema one and all legacy values")
        var remindersPreferences = AppPreferences(notificationsEnabled: true)
        remindersPreferences.reminderMinutes = 0
        // 0.23：当日通知は別の種類（下のテストで確かめる）。
        remindersPreferences.dayNotify = false
        var remindersEvent = GiriEvent(title: "ハイブリッド通知")
        remindersEvent.eventFormat = .hybrid; remindersEvent.startsAt = now.addingTimeInterval(10800)
        var reminderRound = EventRound(); reminderRound.submissionEnd = now.addingTimeInterval(86400); reminderRound.votingEnd = now.addingTimeInterval(172800)
        remindersEvent.rounds = [reminderRound]
        let allReminders = planNativeReminders(events: [remindersEvent], preferences: remindersPreferences, now: now)
        try check(allReminders.count == 3 && allReminders.contains { $0.id.hasSuffix(":start") } && allReminders.contains { $0.id.hasSuffix(":submission") } && allReminders.contains { $0.id.hasSuffix(":voting") }, "hybrid schedules its start plus posting and voting reminders")
        remindersEvent.isInterested = true
        try check(planNativeReminders(events: [remindersEvent], preferences: remindersPreferences, now: now).isEmpty, "interested events never schedule participant reminders")
        remindersEvent.isInterested = false; remindersEvent.rounds[0].submissionEnabled = false
        let voteReminders = planNativeReminders(events: [remindersEvent], preferences: remindersPreferences, now: now)
        try check(voteReminders.count == 2 && voteReminders.contains { $0.id.hasSuffix(":voting") } && !voteReminders.contains { $0.id.hasSuffix(":submission") }, "elimination retains required voting and removes posting reminder")
        let nearestReminder = planNativeReminders(events: [remindersEvent], preferences: remindersPreferences, now: now, limit: 1)
        try check(nearestReminder.count == 1 && nearestReminder[0].id.hasSuffix(":start"), "notification cap retains the nearest eligible item")

        // 0.6 recurring sites: independent cadence, explicit seasonal exceptions,
        // and league decisions with dates instead of inferred site algorithms.
        do {
            let anchor = GiriDates.parse("2026-01-01T22:00:00Z") ?? Date()
            func day(_ offset: Int) -> Date { addCalendarDays(anchor, offset) }
            var serial = OnlineSite(name: "交互サイト", recurrence: .weekly)
            serial.submissionDays = 7; serial.votingDays = 7
            serial.cycleSettings = SiteCycleSettings(pattern: .alternating, anchorStart: anchor, intervalDays: 14)
            let serialVote = siteCycleDescriptors(serial, around: day(8)).filter { $0.isActive(day(8)) }
            try check(serialVote.count == 1 && serialVote[0].round.isVotingOpen(day(8)) && !serialVote[0].round.isSubmissionOpen(day(8)), "serial seven plus seven has only the previous vote in week two")
            let serialNext = siteCycleDescriptors(serial, around: day(15)).filter { $0.round.isSubmissionOpen(day(15)) }
            try check(serialNext.count == 1 && serialNext[0].cycleNumber == 2 && serialNext[0].start == day(14), "alternating cadence starts the next prompt after fourteen days")
            var overlap = serial
            overlap.id = "overlap-seven"; overlap.cycleSettings?.pattern = .overlapping; overlap.cycleSettings?.intervalDays = 7
            let overlapActive = siteCycleDescriptors(overlap, around: day(8)).filter { $0.isActive(day(8)) }
            try check(overlapActive.count == 2 && overlapActive.contains { $0.round.isSubmissionOpen(day(8)) } && overlapActive.contains { $0.round.isVotingOpen(day(8)) }, "overlap seven plus seven shows old voting and new posting together")
            overlap.votingDays = 3
            let shortVote = siteCycleDescriptors(overlap, around: day(8)).filter { $0.isActive(day(8)) }
            try check(shortVote.count == 2, "weekly posting with three-day voting still shows both active phases")
            let afterVote = siteCycleDescriptors(overlap, around: day(11)).filter { $0.isActive(day(11)) }
            try check(afterVote.count == 1 && afterVote[0].round.isSubmissionOpen(day(11)), "three-day vote ends before that week's posting ends")
            var startingNow = overlap
            startingNow.cycleSettings?.anchorStart = day(7)
            let unknownPrevious = siteCycleDescriptors(startingNow, around: day(8)).filter { $0.round.isVotingOpen(day(8)) }
            try check(unknownPrevious.count == 1 && unknownPrevious[0].cycleNumber == nil && unknownPrevious[0].title == "前の回", "nonseason registration at cycle one still retains an already ongoing preceding vote")

            var season = overlap
            season.id = "season-ten-weeks"; season.hasAffiliations = true; season.affiliation = "二部"
            season.cycleSettings = SiteCycleSettings(pattern: .overlapping, anchorStart: day(28), intervalDays: 7, anchorCycleNumber: 5, seasonName: "第12シーズン", seasonStart: anchor, seasonLengthDays: 70, regularCycleCount: 9, leagues: ["一部", "二部"], leagueChangesPerSeason: true, seasonEndsAt: day(70))
            let middle = siteCycleDescriptors(season, around: day(29)).filter { $0.round.isSubmissionOpen(day(29)) }
            try check(middle.count == 1 && middle[0].cycleNumber == 5 && middle[0].seasonName == "第12シーズン", "registering midseason retains the actual fifth cycle and season name")
            var finalPrompt = EventRound(name: "短縮された最終お題")
            finalPrompt.promptNumber = 9
            finalPrompt.submissionStart = day(56); finalPrompt.submissionEnd = day(59).addingTimeInterval(43200)
            finalPrompt.votingStart = finalPrompt.submissionEnd; finalPrompt.votingEnd = day(62).addingTimeInterval(43200)
            var playoffRound = EventRound(name: "プレーオフ")
            playoffRound.submissionStart = day(63); playoffRound.submissionEnd = day(66)
            playoffRound.votingStart = day(67); playoffRound.votingEnd = day(70)
            let shortFinal = SiteSpecialPeriod(id: "final-short", title: "最終お題", kind: .regular, round: finalPrompt)
            let playoff = SiteSpecialPeriod(id: "playoff", title: "プレーオフ", kind: .playoff, round: playoffRound)
            season.cycleSettings?.specialPeriods = [shortFinal, playoff]
            let finalPeriods = siteCycleDescriptors(season, around: day(60))
            try check(finalPeriods.filter { $0.start == day(56) }.count == 1 && finalPeriods.first { $0.cycleKey == "special:final-short" }?.cycleNumber == 9, "shortened ninth prompt replaces its regular template without duplication")
            try check(finalPeriods.first { $0.cycleKey == "special:final-short" }?.round.submissionEnd == finalPrompt.submissionEnd, "half-week custom timestamps remain exact rather than rounded to whole weeks")
            try check(!siteCycleDescriptors(season, around: day(65)).contains { $0.kind == .regular && ($0.cycleNumber ?? 0) > 9 }, "nine regular rounds do not fabricate a tenth regular round in special weeks")
            let firstPlayoff = siteCycleDescriptors(season, around: day(67)).first { $0.kind == .playoff }
            let laterPlayoff = siteCycleDescriptors(season, around: day(69)).first { $0.kind == .playoff }
            try check(firstPlayoff?.cycleKey == laterPlayoff?.cycleKey && firstPlayoff?.round.id == laterPlayoff?.round.id, "special period identities stay stable across refreshes")
            try check(firstPlayoff?.round.votingStart == day(67), "special submission and voting windows can have independent gaps")
            try check(!siteCycleDescriptors(season, around: day(75)).contains { $0.kind == .regular && $0.isActive(day(75)) }, "a finished season never silently creates regular rounds for a guessed next season")

            var replacementSeason = season
            replacementSeason.id = "six-week-site"
            replacementSeason.cycleSettings = SiteCycleSettings(pattern: .overlapping, anchorStart: anchor, intervalDays: 7, seasonName: "第3期", seasonStart: anchor, seasonLengthDays: 42, regularCycleCount: 5, leagues: ["一部", "二部"], leagueChangesPerSeason: true, seasonEndsAt: day(42))
            var replacements: [SiteSpecialPeriod] = []
            for index in 0..<3 {
                var special = EventRound(name: "入れ替え戦\(index + 1)")
                special.submissionStart = day(32 + index * 2); special.submissionEnd = day(34 + index * 2)
                special.votingStart = day(36 + index * 2); special.votingEnd = day(38 + index * 2)
                replacements.append(SiteSpecialPeriod(id: "replacement-\(index)", title: special.name, kind: .replacement, round: special))
            }
            replacementSeason.cycleSettings?.specialPeriods = replacements
            let specialWindows = siteCycleDescriptors(replacementSeason, around: day(36)).filter { $0.kind == .replacement }
            try check(specialWindows.count == 3 && Set(specialWindows.map(\.cycleKey)).count == 3, "six-week season supports three independent replacement-match posting windows")
            try check(!siteCycleDescriptors(replacementSeason, around: day(38)).contains { $0.kind == .regular && ($0.cycleNumber ?? 0) > 5 }, "replacement weeks are not mistaken for sixth regular rounds")
            try check(siteLeagueAfterMovement(season, from: "二部", movement: .promoted) == "一部" && siteLeagueAfterMovement(season, from: "一部", movement: .relegated) == "二部", "ordered league names determine the next confirmed promotion or relegation")
            try check(siteLeagueAfterMovement(season, from: "一部", movement: .promoted) == nil, "promotion above the top league does not wrap around")

            let siteDirectory = temp.appendingPathComponent("site-seasons", isDirectory: true)
            let seasonStore = GiriStore(directory: siteDirectory)
            try seasonStore.saveOnlineSite(season)
            guard let descriptor = siteCycleDescriptors(season, around: day(29)).first(where: { $0.cycleNumber == 5 }) else { throw GiriDataError.invalid("Missing season fixture") }
            let seasonPreview = try seasonStore.createSiteCycle(season.id, descriptor: descriptor, join: false)
            let seasonJoined = try seasonStore.createSiteCycle(season.id, descriptor: descriptor, join: true)
            try check(seasonPreview.id == seasonJoined.id && seasonJoined.siteSeason == "第12シーズン" && seasonJoined.siteCycleNumber == 5 && seasonJoined.affiliation == "二部", "joining preserves cycle identity and snapshots the season and league")
            try check(seasonJoined.siteSeasonEnd == day(70), "season boundary is snapshotted for later result edits")
            var qualificationOnly = seasonJoined; qualificationOnly.siteQualification = .replacement
            try seasonStore.saveCycleResult(event: qualificationOnly)
            try check(qualificationOnly.hasCycleResult && !seasonStore.onlineSites[0].leagueChanges.contains { $0.sourceEventID == seasonJoined.id } && siteLeague(seasonStore.onlineSites[0], at: day(71)) == "二部", "replacement qualification counts as a result without implying promotion")
            var promotion = qualificationOnly; promotion.leagueMovement = .promoted; promotion.nextLeagueEffectiveDate = day(70)
            try seasonStore.saveCycleResult(event: promotion, nextAffiliation: "一部")
            let promotedSite = seasonStore.onlineSites[0]
            try check(siteLeague(promotedSite, at: day(69)) == "二部" && siteLeague(promotedSite, at: day(70)) == "一部", "seasonal promotion applies at the confirmed boundary rather than immediately")
            var undo = promotion; undo.leagueMovement = .unchanged; undo.nextAffiliation = ""; undo.nextLeagueEffectiveDate = nil
            try seasonStore.saveCycleResult(event: undo)
            try check(!seasonStore.onlineSites[0].leagueChanges.contains { $0.sourceEventID == seasonJoined.id } && siteLeague(seasonStore.onlineSites[0], at: day(71)) == "二部", "undoing the only promotion removes its pending assignment and restores the baseline")
            try seasonStore.saveCycleResult(event: promotion, nextAffiliation: "一部")
            var renamedSeason = seasonStore.onlineSites[0]
            renamedSeason.cycleSettings?.seasonName = "第13シーズン"
            renamedSeason.cycleSettings?.seasonID = UUID().uuidString
            renamedSeason.cycleSettings?.seasonStart = day(70)
            renamedSeason.cycleSettings?.anchorStart = day(70); renamedSeason.cycleSettings?.anchorCycleNumber = 1
            renamedSeason.affiliation = "二部"
            try seasonStore.saveOnlineSite(renamedSeason)
            let historicalJoined = seasonStore.events.first { $0.id == seasonJoined.id }
            try check(historicalJoined?.siteSeason == "第12シーズン" && historicalJoined?.affiliation == "二部" && historicalJoined?.siteSeasonEnd == day(70), "starting another season never rewrites joined historical season and league")
            let editedDescriptor = SiteCycleDescriptor(cycleKey: descriptor.cycleKey, round: playoffRound, seasonName: "上書き禁止", cycleNumber: 99, kind: .other, title: "上書き禁止")
            let stillJoined = try seasonStore.createSiteCycle(season.id, descriptor: editedDescriptor)
            try check(stillJoined.rounds == seasonJoined.rounds && stillJoined.siteSeason == seasonJoined.siteSeason, "refreshing a joined cycle never overwrites its individually edited dates or snapshots")
            let specialPreview = try seasonStore.createSiteCycle(season.id, descriptor: firstPlayoff ?? descriptor, join: false)
            let specialJoined = try seasonStore.createSiteCycle(season.id, descriptor: laterPlayoff ?? descriptor)
            try check(specialPreview.id == specialJoined.id, "joining the same explicit special window is idempotent")
            let serialized = try seasonStore.exportBackup()
            try check(try GiriJSON.decode(serialized) == seasonStore.document, "season settings, special windows, league history and snapshots roundtrip in schema one")
            var irregular = replacementSeason; irregular.id = "irregular-site"; irregular.recurrence = .irregular
            let irregularWindows = siteCycleDescriptors(irregular, around: day(36))
            try check(irregularWindows.count == 3 && irregularWindows.allSatisfy { $0.kind == .replacement }, "irregular sites expose explicit periods without fabricating weekly regular cycles")
            guard let customDescriptor = siteCycleDescriptors(overlap, around: day(8)).first else { throw GiriDataError.invalid("Missing customized preview fixture") }
            try seasonStore.saveOnlineSite(overlap)
            var customPreview = try seasonStore.createSiteCycle(overlap.id, descriptor: customDescriptor, join: false)
            customPreview.rounds[0].votingEnd = day(30); customPreview.siteScheduleCustomized = true
            try seasonStore.saveEvent(customPreview)
            let refreshedPreview = try seasonStore.createSiteCycle(overlap.id, descriptor: customDescriptor, join: false)
            try check(refreshedPreview.rounds[0].votingEnd == day(30) && !refreshedPreview.isActualParticipant, "explicit edits to an unjoined preview survive automatic schedule refresh")
            var deletionSite = season; deletionSite.id = "delete-promotion"; deletionSite.leagueChanges = []; deletionSite.leagueBaseline = nil
            try seasonStore.saveOnlineSite(deletionSite)
            let deletionEvent = try seasonStore.createSiteCycle(deletionSite.id, descriptor: descriptor)
            var toDelete = deletionEvent; toDelete.leagueMovement = .promoted; toDelete.nextLeagueEffectiveDate = day(70)
            try seasonStore.saveCycleResult(event: toDelete, nextAffiliation: "一部")
            try seasonStore.deleteEvent(toDelete.id)
            guard let deletedResultSite = seasonStore.onlineSites.first(where: { $0.id == deletionSite.id }) else { throw GiriDataError.invalid("Missing delete site") }
            try check(!deletedResultSite.leagueChanges.contains { $0.sourceEventID == toDelete.id } && siteLeague(deletedResultSite, at: day(71)) == "二部", "deleting a result removes its scheduled promotion without clearing unrelated season history")
            var noPostsSite = season; noPostsSite.id = "season-without-posts"; noPostsSite.leagueChanges = []; noPostsSite.leagueBaseline = nil
            try seasonStore.saveOnlineSite(noPostsSite)
            noPostsSite = seasonStore.onlineSites.first { $0.id == noPostsSite.id } ?? noPostsSite
            noPostsSite.cycleSettings?.seasonID = UUID().uuidString
            noPostsSite.cycleSettings?.seasonName = "第13シーズン"; noPostsSite.cycleSettings?.seasonStart = day(70); noPostsSite.cycleSettings?.anchorStart = day(70); noPostsSite.cycleSettings?.anchorCycleNumber = 1
            noPostsSite.affiliation = "一部"
            try seasonStore.saveOnlineSite(noPostsSite)
            let noPostsHistory = seasonStore.onlineSites.first { $0.id == noPostsSite.id }?.leagueChanges ?? []
            try check(noPostsHistory.contains { $0.seasonName == "第12シーズン" && $0.toLeague == "二部" } && noPostsHistory.contains { $0.seasonName == "第13シーズン" && $0.toLeague == "一部" }, "season league history survives a new season even without any joined posts")
            var customOrder = AppPreferences(); customOrder.formatOrder = [.onlineLong, .onlineLong, .hybrid]
            try check(customOrder.effectiveFormatOrder == [.onlineLong, .hybrid, .live, .onlineShort], "format preference removes duplicates while retaining all four categories")
            try seasonStore.savePreferences(customOrder)
            try check(seasonStore.preferences.formatOrder == customOrder.effectiveFormatOrder, "saved format order is normalized")
            var hideAll = seasonStore.preferences; hideAll.hiddenFormats = EventFormat.allCases
            var refusedHideAll = false
            do { try seasonStore.savePreferences(hideAll) } catch { refusedHideAll = true }
            try check(refusedHideAll && seasonStore.preferences.hiddenFormats.isEmpty, "at least one format stays in use")
            var hideSome = seasonStore.preferences; hideSome.hiddenFormats = [.hybrid, .onlineShort, .hybrid]
            try seasonStore.savePreferences(hideSome)
            try check(seasonStore.preferences.hiddenFormats == [.onlineShort, .hybrid], "hidden formats are stored once in a stable order")
            hideSome.hiddenFormats = []
            try seasonStore.savePreferences(hideSome)
            try check(EventFormat.hybrid.rawValue == "hybrid" && EventFormat.hybrid.title == "スプシ系", "the spreadsheet category keeps the legacy hybrid raw value")
            var categorized = ThoughtNote(title: "分類", kind: .answers); categorized.answerCategory = "long"
            try seasonStore.saveNote(categorized)
            try check(try GiriJSON.decode(seasonStore.exportBackup()).notes.last?.answerCategory == "long", "standalone answer category survives backup and restore")
        }

        // 0.7 season identity and rules are independent of arbitrary names,
        // global prompt numbers and unknown historical boundaries.
        do {
            let anchor = GiriDates.parse("2026-10-29T22:00:00Z") ?? Date()
            func day(_ offset: Int) -> Date { addCalendarDays(anchor, offset) }
            var site = OnlineSite(id: "stable-season", name: "更新されたサイト", recurrence: .weekly)
            site.submissionDays = 7; site.votingDays = 3
            site.hasAffiliations = true; site.affiliation = "二部"
            site.cycleSettings = SiteCycleSettings(pattern: .overlapping, anchorStart: anchor, intervalDays: 7,
                anchorCycleNumber: 38, seasonName: "秋の陣", seasonLengthDays: 1, regularCycleCount: 8,
                leagues: ["一部", "二部"], leagueChangesPerSeason: true, trackSeasonTotals: true)
            let periods = siteCycleDescriptors(site, around: day(1))
            try check(periods.contains { $0.cycleNumber == 38 && $0.round.isSubmissionOpen(day(1)) }, "global prompt 38 is not blocked by an old eight-round cap")
            try check(!periods.contains { ($0.start ?? anchor) < anchor } && site.cycleSettings?.seasonEnd == nil, "unknown season boundaries are not reconstructed from current rules or legacy length")
            let legacySettings = SiteCycleSettings(pattern: .overlapping, anchorStart: anchor, intervalDays: 7,
                anchorCycleNumber: 38, seasonName: "秋の陣", seasonStart: day(-259), seasonLengthDays: 1, regularCycleCount: 8)
            let repairedSettings = try JSONDecoder().decode(SiteCycleSettings.self, from: JSONEncoder().encode(legacySettings))
            try check(repairedSettings.seasonStart == nil && repairedSettings.legacyInferredSeasonStart == day(-259) && repairedSettings.regularCycleCount == nil && repairedSettings.seasonLengthDays == 1, "recognizable legacy reverse-inferred date is cleared while its deprecated length is retained")
            var manualStart = legacySettings; manualStart.seasonStart = day(-200)
            let retainedStart = try JSONDecoder().decode(SiteCycleSettings.self, from: JSONEncoder().encode(manualStart))
            try check(retainedStart.seasonStart == day(-200), "explicit historical dates different from the old formula are preserved")
            var oldEvent = GiriEvent(title: "古い自動終了日")
            oldEvent.eventFormat = .onlineLong; oldEvent.siteSeasonEnd = day(70)
            let repairedEvent = try GiriJSON.decode(GiriJSON.encode(GiriDocument(events: [oldEvent]))).events[0]
            try check(repairedEvent.siteSeasonEnd == nil && repairedEvent.legacyInferredSeasonEnd == day(70), "old generated season end is retained for compatibility without becoming a confirmed promotion date")

            let directory = temp.appendingPathComponent("season-rules-07", isDirectory: true)
            let rulesStore = GiriStore(directory: directory)
            try rulesStore.saveOnlineSite(site)
            guard let saved = rulesStore.onlineSites.first, let settings = saved.cycleSettings,
                  let seasonID = settings.seasonID, let firstRuleID = settings.ruleRevisionID,
                  let first = siteCycleDescriptors(saved, around: day(1)).first(where: { $0.cycleNumber == 38 }) else {
                throw GiriDataError.invalid("Missing stable season fixture")
            }
            let joined = try rulesStore.createSiteCycle(saved.id, descriptor: first)
            try check(joined.siteSeasonID == seasonID && joined.siteRuleRevisionID == firstRuleID && joined.siteSeasonStart == nil && joined.siteSeasonEnd == nil, "joined snapshots use stable identity and preserve unknown bounds")
            var promotion = joined; promotion.leagueMovement = .promoted
            var unknownDateRejected = false
            do { try rulesStore.saveCycleResult(event: promotion, nextAffiliation: "一部") } catch { unknownDateRejected = true }
            try check(unknownDateRejected && rulesStore.events[0].leagueMovement == .unchanged, "seasonal promotion with unknown boundary requires an explicit date and cannot partially save")
            promotion.nextLeagueEffectiveDate = day(14)
            try rulesStore.saveCycleResult(event: promotion, nextAffiliation: "一部")
            try check(siteLeague(rulesStore.onlineSites[0], at: day(13)) == "二部" && siteLeague(rulesStore.onlineSites[0], at: day(14)) == "一部", "explicit league effective dates work without a season start or length")
            var changed = rulesStore.onlineSites[0]
            changed.cycleSettings?.anchorStart = day(7); changed.cycleSettings?.anchorCycleNumber = 39
            changed.submissionDays = 3; changed.votingDays = 2
            try rulesStore.saveOnlineSite(changed)
            let revised = rulesStore.onlineSites[0]
            try check(revised.cycleSettings?.seasonID == seasonID && revised.cycleSettings?.ruleRevisionID != firstRuleID && revised.ruleHistory.count == 1, "changing posting rules creates a rule revision inside the same season")
            let overlap = siteCycleDescriptors(revised, around: day(8))
            try check(overlap.contains { $0.ruleRevisionID == firstRuleID && $0.round.isVotingOpen(day(8)) && $0.round.votingEnd == day(10) }, "the previous rule's ongoing vote keeps its original duration")
            try check(overlap.contains { $0.cycleNumber == 39 && $0.round.submissionStart == day(7) && $0.round.submissionEnd == day(10) }, "the new rule applies from its known current period")
            try check(rulesStore.events.first { $0.id == joined.id }?.rounds == joined.rounds, "a midseason rule change never rewrites joined dates")
            var renamed = revised; renamed.cycleSettings?.seasonName = "紅葉大会"
            try rulesStore.saveOnlineSite(renamed)
            try check(rulesStore.onlineSites[0].cycleSettings?.seasonID == seasonID && rulesStore.onlineSites[0].ruleHistory.count == 1, "renaming an arbitrary season does not split its identity or add a timing revision")
            var nextSeason = rulesStore.onlineSites[0]
            nextSeason.cycleSettings?.seasonID = "another-season"; nextSeason.cycleSettings?.seasonName = "紅葉大会"
            nextSeason.cycleSettings?.anchorStart = day(30)
            try rulesStore.saveOnlineSite(nextSeason)
            try check(rulesStore.onlineSites[0].cycleSettings?.seasonID == "another-season" && rulesStore.events.first { $0.id == joined.id }?.siteSeasonID == seasonID, "seasons with the same display name remain distinct and retain historical results")
            try check(try GiriJSON.decode(rulesStore.exportBackup()) == rulesStore.document, "rule histories, explicit bounds and stable season identities roundtrip in schema one")

            var event = joined; event.id = "answer-stats"; event.siteSeasonID = "stats-season"; event.siteSeason = "秋の陣"
            var round = first.round; round.id = "stats-round"; event.rounds = [round]
            var result = ResultStage(roundId: round.id); result.points = 90; result.voterCount = 100
            event.tournamentResult = TournamentResult(stages: [result])
            var own = ThoughtNote(id: "own-stats", title: "お題", eventId: event.id, roundId: round.id)
            own.answerRecords = [AnswerRecord(text: "回答A", isSubmitted: true, points: 1, voterCount: 4), AnswerRecord(text: "回答B", isSubmitted: true, points: 75, voterCount: 100), AnswerRecord(text: "得票率未記録", isSubmitted: true), AnswerRecord(text: "没案", isSubmitted: false, points: 100, voterCount: 100)]
            own.usesAnswerRecords = true
            var others = own; others.id = "other-stats"; others.isOthersAnswer = true; others.answerer = "別の人"
            var canceled = event; canceled.id = "canceled-stats"; canceled.status = .canceled
            var canceledNote = own; canceledNote.id = "canceled-note"; canceledNote.eventId = canceled.id
            var future = event; future.id = "unjoined-stats"; future.isParticipating = false
            var futureNote = own; futureNote.id = "future-note"; futureNote.eventId = future.id
            var otherSeason = event; otherSeason.id = "other-season-stats"; otherSeason.siteSeasonID = "other-id"
            var otherSeasonNote = own; otherSeasonNote.id = "other-season-note"; otherSeasonNote.eventId = otherSeason.id
            let totals = giriSeasonTotals(siteID: site.id, seasonID: "stats-season", seasonName: "秋の陣", events: [event, canceled, future, otherSeason], notes: [own, others, canceledNote, futureNote, otherSeasonNote])
            try check(totals.submittedAnswerCount == 3 && totals.scoredAnswerCount == 2 && totals.legacyRoundResultCount == 0, "season totals count submitted own answers only and avoid double-counting their round result")
            try check(totals.averageVoteRate == 50, "each answer rate has equal weight regardless of its voter count and unknown scores are excluded")
            let legacyTotals = giriSeasonTotals(siteID: site.id, seasonID: "stats-season", seasonName: "秋の陣", events: [event], notes: [])
            try check(legacyTotals.submittedAnswerCount == 0 && legacyTotals.scoredAnswerCount == 0 && legacyTotals.legacyRoundResultCount == 1 && legacyTotals.averageVoteRate == 90, "legacy round rates are labelled separately without inventing an answer count")
            try check(legacyTotals.samples.count == 1 && legacyTotals.samples.first.map { !$0.isAnswer && $0.voteRate == 90 && $0.counted } == true
                      && totals.samples.count == totals.rateSampleCount && totals.samples.allSatisfy(\.isAnswer),
                      "the breakdown lists answer samples and old round scores separately, matching the counts")
            try check(totals.answeredCycleCount == 1 && legacyTotals.answeredCycleCount == 1, "a cycle with answers or an old round score counts once toward a league's required count")
            let emptyTotals = giriSeasonTotals(siteID: site.id, seasonID: "absent", seasonName: "別シーズン", events: [event], notes: [own])
            try check(emptyTotals.rateSampleCount == 0 && emptyTotals.averageVoteRate == nil, "unknown season rates remain unavailable rather than becoming zero")

            var chartCalendar = Calendar(identifier: .gregorian); chartCalendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
            var chartEvent = GiriEvent(title: "1件だけの月別")
            chartEvent.startsAt = anchor
            let chart = giriMonthlySeries(events: [chartEvent], year: 2026, calendar: chartCalendar, now: anchor)
            try check(chart.months.count == 12 && chart.values.count == 48 && chart.values.reduce(0, { $0 + $1.count }) == 1, "one-record charts still include twelve months and all four formats")
            try check(chart.maximum == 1 && chartCalendar.component(.year, from: chart.end) == 2027 && chartCalendar.component(.month, from: chart.end) == 1, "monthly chart bounds and integer maximum are stable for a single record")
            var secondChartEvent = chartEvent; secondChartEvent.id = "second-chart"; secondChartEvent.eventFormat = .onlineLong
            let mixedChart = giriMonthlySeries(events: [chartEvent, secondChartEvent], year: 2026, calendar: chartCalendar, now: anchor)
            try check(mixedChart.maximum == 2 && mixedChart.values.filter { $0.count > 0 }.count == 2, "monthly chart keeps distinct format series and a stacked integer total")

            // 会としての参加回数：会の中の大会は元の会と合わせて1件（集計・共有画像・プレイヤー詳細・会場詳細で同じ）。
            var meetingParent = GiriEvent(title: "元の会"); meetingParent.id = "meeting-parent"
            var firstInside = GiriEvent(title: "中の大会1"); firstInside.id = "meeting-child-1"; firstInside.parentEventId = meetingParent.id
            var secondInside = GiriEvent(title: "中の大会2"); secondInside.id = "meeting-child-2"; secondInside.parentEventId = meetingParent.id
            var otherMeeting = GiriEvent(title: "別の会"); otherMeeting.id = "meeting-other"
            try check(giriMeetingRecords([firstInside, meetingParent, secondInside, otherMeeting]).map(\.id) == [meetingParent.id, otherMeeting.id],
                      "tournaments inside a meeting count once together with the meeting, which represents them")
            try check(giriMeetingRecords([firstInside, secondInside]).map(\.id) == [firstInside.id],
                      "tournaments inside a meeting still count as one meeting when the meeting itself is filtered out")
            try check(giriMeetingRecords([otherMeeting, meetingParent]).map(\.id) == [otherMeeting.id, meetingParent.id] && giriMeetingRecords([]).isEmpty,
                      "separate meetings keep their order")
        }

        // 0.8 results, prompts with several people's answers, and self aliases.
        do {
            // A pre-0.8 "other person's answer" note reads as that person's answers.
            let legacyOther = try GiriJSON.decode(Data(#"""
            {"schemaVersion":1,"events":[],"notes":[{"id":"o","title":"お題","kind":"answers","createdAt":"2026-10-29T13:00:00Z","updatedAt":"2026-10-29T13:00:00Z","prompt":"お題","answers":["面白い回答"],"isOthersAnswer":true,"answerer":"仲間"}]}
            """#.utf8)).notes[0]
            try check(legacyOther.otherAnswerRecords.map(\.answerer) == ["仲間"] && legacyOther.ownAnswerRecords.isEmpty && legacyOther.submittedAnswers.isEmpty, "legacy other-person notes become that person's answers without counting as submitted")
            try check(legacyOther.referencedPeople == ["仲間"] && legacyOther.promptAuthor.isEmpty && legacyOther.format == nil && legacyOther.memo.isEmpty, "legacy notes keep empty author, format and memo")

            var prompt = ThoughtNote(title: "お題", kind: .answers)
            prompt.prompt = "お題"; prompt.promptAuthor = "作題者"; prompt.usesAnswerRecords = true
            prompt.answerRecords = [AnswerRecord(id: "mine", text: "自分", isSubmitted: true, points: 187, voterCount: 159),
                                    AnswerRecord(id: "draft", text: "ボツ"),
                                    AnswerRecord(id: "theirs", text: "ツボ", isSubmitted: true, answerer: "仲間")]
            try check(prompt.submittedAnswers.map(\.id) == ["mine"] && prompt.otherAnswerRecords.map(\.id) == ["theirs"], "only one's own marked answers count as submitted")
            try check(abs((prompt.answerRecords[0].pointsPerVoter ?? 0) - 187.0 / 159.0) < 0.000001 && giriScoreText(187.0 / 159.0) == "1.18", "points per voter match the site's bracketed value")
            try check(Set(prompt.referencedPeople) == ["作題者", "仲間"], "authors and answerers join the player directory")
            let promptRoundTrip = try GiriJSON.decode(GiriJSON.encode(GiriDocument(notes: [prompt]))).notes[0]
            try check(promptRoundTrip == prompt, "per-answer answerers and authors survive backup")

            // Stage text, elimination title and the final result choices.
            var tournament = GiriEvent(title: "大会")
            tournament.meetingType = .tournament
            var qualifier = ResultStage(); qualifier.name = "予選"; qualifier.outcome = .advanced; qualifier.placement = 1
            var main = ResultStage(); main.name = "本戦1回戦"; main.outcome = .eliminated
            var result = TournamentResult(); result.stages = [qualifier, main]; result.outcome = .eliminated
            tournament.tournamentResult = result
            try check(giriStageResultText(qualifier) == "予選1位通過" && tournament.eliminationTitle == "本戦1回戦敗退", "stage names make advancement and elimination labels")
            try check(tournament.resultProgressSummary == "予選1位通過・本戦1回戦敗退", "the card summary follows the stages")
            var ranked = qualifier; ranked.outcome = .eliminated; ranked.placement = 5; ranked.entrantCount = 12
            try check(giriStageResultText(ranked) == "予選敗退（12人中5位）", "an eliminated rank keeps the entrant count")
            var third = tournament; third.tournamentResult?.outcome = .placed; third.placement = 3
            var best = tournament; best.tournamentResult?.outcome = .placed; best.tournamentResult?.bestOf = 4; best.placement = nil
            try check(third.isThirdPlace && !third.isBest(4) && best.isBest(4) && !best.isThirdPlace, "third place and best four are counted separately")
            try check(third.finalResultTitle == "3位" && best.finalResultTitle == "ベスト4", "final result titles distinguish third place and best four")
            try check(GiriFinalResultChoice.current(outcome: .placed, placement: 3, bestOf: nil) == .third && GiriFinalResultChoice.current(outcome: .placed, placement: nil, bestOf: 8) == .best8, "stored outcomes map back to the final result choice")
            try check(!giriIsOtherPlacement(third) && !giriIsOtherPlacement(best), "third and best four are not counted as other placements")
            try reject(Data(#"{"schemaVersion":1,"events":[{"id":"e","title":"大会","kind":"live","meetingType":"tournament","createdAt":"2026-10-29T13:00:00Z","tournamentResult":{"stages":[{"id":"s","name":"予選","entrantCount":0}]}}],"notes":[]}"#.utf8), "zero entrants")

            // Long-format stage totals and the score needed for the border.
            var online = GiriEvent(title: "ネット大会")
            online.eventFormat = .onlineLong; online.meetingType = .tournament
            var first = EventRound(id: "r1"); first.stageId = "stage"
            var second = EventRound(id: "r2"); second.stageId = "stage"
            var third2 = EventRound(id: "r3"); third2.stageId = "stage"
            online.rounds = [first, second, third2]
            var stage = ResultStage(); stage.stageId = "stage"; stage.name = "予選"; stage.borderScore = 3.0
            func scored(_ round: String, _ values: [(Double, Int)]) -> ThoughtNote {
                var note = ThoughtNote(title: round, kind: .answers)
                note.eventId = online.id; note.roundId = round; note.usesAnswerRecords = true
                note.answerRecords = values.map { AnswerRecord(text: "回答", isSubmitted: true, points: $0.0, voterCount: $0.1) }
                return note
            }
            let notes = [scored("r1", [(100, 100), (50, 100)]), scored("r2", [(80, 100)])]
            let totalSummary = giriStageScoreSummary(event: online, stage: stage, notes: notes)
            try check(totalSummary.map { abs($0.total - 2.3) < 0.000001 && $0.scoredPrompts == 2 && $0.remainingPrompts == 1 } == true, "total scoring adds every submitted answer")
            try check(totalSummary.flatMap(\.neededPerPrompt).map { abs($0 - 0.7) < 0.000001 } == true, "the remaining prompt needs the border minus the total")
            stage.scoring = .bestPerPrompt
            let bestSummary = giriStageScoreSummary(event: online, stage: stage, notes: notes)
            try check(bestSummary.map { abs($0.total - 1.8) < 0.000001 } == true, "best-per-prompt scoring keeps the higher answer of each prompt")

            // Aliases are normalized and treated as oneself.
            var aliasPreferences = AppPreferences(); aliasPreferences.selfName = "本名"; aliasPreferences.selfAliases = ["別名", "ベツメイ"]
            try check(aliasPreferences.isSelf("べつめい") && aliasPreferences.isSelf("本名") && !aliasPreferences.isSelf("他人"), "aliases match by the player search key")
            let aliasDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("GiriAlias-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: aliasDirectory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: aliasDirectory) }
            let aliasStore = GiriStore(directory: aliasDirectory)
            var savedAliases = aliasPreferences; savedAliases.selfAliases = [" 別名 ", "本名", "", "別名"]
            try aliasStore.savePreferences(savedAliases)
            try check(aliasStore.preferences.selfAliases == ["別名"], "aliases are trimmed and never duplicate the main name")
            try aliasStore.saveNote(prompt)
            var renamed = GiriPlayer(name: "仲間")
            renamed = aliasStore.playerByName("仲間") ?? renamed
            renamed.name = "新しい仲間"
            try aliasStore.savePlayer(renamed)
            try check(aliasStore.notes[0].answerRecords.first { $0.id == "theirs" }?.answerer == "新しい仲間", "renaming a player renames their recorded answers")
        }

        // 0.9 simple recurring sites: one current deadline, a next-prompt choice,
        // skip / pause states, automatic season numbering and light reminders.
        do {
            let anchor = GiriDates.parse("2026-11-01T13:00:00Z") ?? Date()
            func day(_ offset: Int) -> Date { addCalendarDays(anchor, offset) }
            var simple = OnlineSite(id: "simple-site", name: "週替わりのサイト", recurrence: .weekly)
            simple.submissionDays = 7; simple.votingDays = 3
            applySiteTiming(.afterVoting, to: &simple, intervalDays: 1)
            try check(simple.cycleSettings?.pattern == .alternating && simple.cycleSettings?.intervalDays == 10 && SiteNextPromptTiming.current(simple) == .afterVoting, "a prompt after the vote waits for posting plus voting")
            applySiteTiming(.interval, to: &simple, intervalDays: 14)
            try check(simple.cycleSettings?.pattern == .overlapping && simple.cycleSettings?.intervalDays == 14 && SiteNextPromptTiming.current(simple) == .interval, "a fixed interval is stored as its own cadence")
            applySiteTiming(.irregular, to: &simple, intervalDays: 7)
            try check(simple.recurrence == .irregular && SiteNextPromptTiming.current(simple) == .irregular && simple.cycleSettings?.intervalDays == 14, "undecided timing keeps the weekly values for a later return")
            applySiteTiming(.withVoting, to: &simple, intervalDays: 14)
            try check(simple.recurrence == .weekly && simple.cycleSettings?.pattern == .overlapping && simple.cycleSettings?.intervalDays == 7 && SiteNextPromptTiming.current(simple) == .withVoting, "a prompt at the voting start overlaps on the posting length")
            try check(siteAnchorStart(posting: true, deadline: day(5), submissionDays: 7, votingDays: 3) == day(-2) && siteAnchorStart(posting: false, deadline: day(5), submissionDays: 7, votingDays: 3) == day(-5), "the current posting or voting deadline determines the prompt start")
            simple.cycleSettings?.anchorStart = siteAnchorStart(posting: true, deadline: day(5), submissionDays: 7, votingDays: 3)
            let posting = siteCycleDescriptors(simple, around: day(0)).filter { $0.round.isSubmissionOpen(day(0)) }
            try check(posting.count == 1 && posting[0].round.submissionEnd == day(5) && posting[0].round.votingStart == day(5) && posting[0].round.votingEnd == day(8), "the posting deadline is the voting start and the result follows the voting days")
            let votingPhase = siteCycleDescriptors(simple, around: day(6)).filter { $0.isActive(day(6)) }
            try check(votingPhase.contains { $0.round.isVotingOpen(day(6)) && $0.round.votingEnd == day(8) } && votingPhase.contains { $0.round.isSubmissionOpen(day(6)) && $0.round.submissionEnd == day(12) }, "the next prompt opens when the vote starts")
            try check(siteNextSeasonNumber(SiteCycleSettings(seasonName: "第１２シーズン")) == 13 && siteNextSeasonNumber(SiteCycleSettings(seasonName: "第2シーズン", seasonNumber: 7)) == 8 && siteNextSeasonNumber(SiteCycleSettings()) == 1, "season numbers continue from the saved number or the old name")

            let simpleDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("GiriSimpleSites-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: simpleDirectory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: simpleDirectory) }
            let simpleStore = GiriStore(directory: simpleDirectory)
            try simpleStore.saveOnlineSite(simple)
            guard let storedSimple = simpleStore.onlineSiteById(simple.id),
                  let skipDescriptor = siteCycleDescriptors(storedSimple, around: day(0)).first(where: { $0.round.isSubmissionOpen(day(0)) }) else { throw GiriDataError.invalid("Missing simple site fixture") }
            let skipped = try simpleStore.setSiteCycleSkipped(simple.id, descriptor: skipDescriptor, event: nil, skipped: true)
            try check(skipped?.siteSkipped == true && skipped?.isActualParticipant == false && simpleStore.events.contains { $0.id == skipped?.id && $0.siteSkipped }, "skipping keeps the prompt as a non-participation record")
            let refreshedSkip = try simpleStore.createSiteCycle(simple.id, descriptor: skipDescriptor, join: false)
            try check(refreshedSkip.siteSkipped && !refreshedSkip.isActualParticipant, "the automatic refresh keeps a skipped prompt skipped")
            let rejoined = try simpleStore.createSiteCycle(simple.id, descriptor: skipDescriptor, join: true)
            try check(rejoined.id == skipped?.id && rejoined.isActualParticipant && !rejoined.siteSkipped, "joining after skipping clears the skip on the same prompt")
            let reskipped = try simpleStore.setSiteCycleSkipped(simple.id, descriptor: nil, event: rejoined, skipped: true)
            let undone = try simpleStore.setSiteCycleSkipped(simple.id, descriptor: nil, event: reskipped, skipped: false)
            try check(reskipped?.isParticipating == false && undone?.siteSkipped == false && undone?.isActualParticipant == false, "undoing a skip returns to undecided rather than joined")

            try simpleStore.setSitePaused(simple.id, paused: true)
            let pausedCount = simpleStore.events.filter { $0.onlineSiteId == simple.id }.count
            try simpleStore.ensureCurrentSiteCycles(now: day(14))
            try check(simpleStore.onlineSiteById(simple.id)?.isPaused == true && simpleStore.events.filter { $0.onlineSiteId == simple.id }.count == pausedCount, "a paused site creates no new prompts")
            try simpleStore.setSitePaused(simple.id, paused: false)
            try simpleStore.ensureCurrentSiteCycles(now: day(14))
            try check(simpleStore.events.filter { $0.onlineSiteId == simple.id }.count > pausedCount && simpleStore.onlineSiteById(simple.id)?.cycleSettings == storedSimple.cycleSettings, "resuming creates the current prompts again without changing the schedule")

            var seasonal = simple
            seasonal.id = "simple-season"
            seasonal.cycleSettings?.anchorStart = day(0); seasonal.cycleSettings?.anchorCycleNumber = 1
            seasonal.cycleSettings?.seasonName = "第1シーズン"; seasonal.cycleSettings?.seasonNumber = 1
            seasonal.cycleSettings?.seasonStart = day(0); seasonal.cycleSettings?.regularCycleCount = 3
            seasonal.cycleSettings?.ruleRevisionID = nil
            try simpleStore.saveOnlineSite(seasonal)
            guard let firstSeason = simpleStore.onlineSiteById(seasonal.id) else { throw GiriDataError.invalid("Missing season site") }
            try check(siteSeasonLastCycleEnd(firstSeason) == day(24) && !siteCycleDescriptors(firstSeason, around: day(23)).contains { ($0.cycleNumber ?? 0) > 3 }, "the last regular prompt's vote ends the season without a fourth prompt")
            try simpleStore.startNextSiteSeason(seasonal.id, firstDeadline: day(35))
            guard let nextSeason = simpleStore.onlineSiteById(seasonal.id), let nextSettings = nextSeason.cycleSettings else { throw GiriDataError.invalid("Missing next season") }
            try check(nextSettings.seasonNumber == 2 && nextSettings.seasonName == "第2シーズン" && nextSettings.anchorCycleNumber == 1 && nextSettings.anchorStart == day(28) && nextSettings.regularCycleCount == 3 && nextSettings.seasonID != firstSeason.cycleSettings?.seasonID, "the next season starts from its first deadline with the next number and the same length")
            let newPrompt = siteCycleDescriptors(nextSeason, around: day(29)).filter { $0.round.isSubmissionOpen(day(29)) }
            try check(newPrompt.count == 1 && newPrompt[0].cycleNumber == 1 && newPrompt[0].seasonName == "第2シーズン" && newPrompt[0].round.submissionEnd == day(35), "the new season's first prompt uses the entered deadline")
            try check(siteCycleDescriptors(nextSeason, around: day(22)).first { $0.cycleNumber == 3 }?.seasonName == "第1シーズン", "the previous season's last prompt keeps its season")

            // 0.35: the site detail lists every prompt of the season; the list card shows the state and deadline.
            let seasonDescriptors = siteSeasonDescriptors(firstSeason, now: day(2))
            try check(seasonDescriptors.compactMap(\.cycleNumber) == [1, 2, 3] && seasonDescriptors.first?.round.submissionStart == day(0),
                      "the detail lists every regular prompt of the season")
            let undecidedCycles = siteSeasonCycles(firstSeason, events: [], now: day(2))
            try check(undecidedCycles.count == 3 && !undecidedCycles.contains(where: \.isJoined) && siteFeaturedCycle(undecidedCycles, now: day(2))?.descriptor?.cycleNumber == 1,
                      "undecided prompts are listed and the posting one is featured")
            let postingStatus = siteListStatus(firstSeason, cycles: undecidedCycles, now: day(2))
            try check(postingStatus.phase == "投稿中" && postingStatus.label == "投稿締切" && postingStatus.date == day(7), "the card shows the posting deadline")
            let endedCycles = siteSeasonCycles(firstSeason, events: [], now: day(30))
            try check(siteSeasonHasEnded(firstSeason, rounds: endedCycles.map(\.round), now: day(30)) && siteListStatus(firstSeason, cycles: endedCycles, now: day(30)).phase == "シーズン終了",
                      "after the last vote the card says the season ended")
            try check(siteSeasonDescriptors(nextSeason, now: day(29)).allSatisfy { $0.seasonName == "第2シーズン" }, "the new season lists only its own prompts")
            var statusRound = EventRound(id: "status"); statusRound.submissionStart = day(0)
            statusRound = completeRoundSchedule(statusRound, submissionDays: 7, votingDays: 7)
            try check(giriOnlineStatus([statusRound], now: day(3)) == GiriOnlineStatus(phase: "投稿中", label: "投稿締切", date: day(7), isActive: true)
                      && giriOnlineStatus([statusRound], now: day(9)) == GiriOnlineStatus(phase: "投票中", label: "投票締切", date: day(14), isActive: true)
                      && giriOnlineStatus([statusRound], now: day(-1))?.label == "投稿開始" && giriOnlineStatus([statusRound], now: day(20))?.phase == "終了",
                      "tournament cards show the state with its deadline")

            var irregularSite = OnlineSite(id: "simple-irregular", name: "不定期のサイト", recurrence: .irregular)
            irregularSite.votingDays = 3
            irregularSite.cycleSettings = SiteCycleSettings()
            try simpleStore.saveOnlineSite(irregularSite)
            let firstIrregular = siteIrregularPeriod(irregularSite, deadline: day(40), now: day(36))
            try check(firstIrregular.kind == .regular && firstIrregular.title == "第1回" && firstIrregular.round.submissionStart == day(36) && firstIrregular.round.votingStart == day(40) && firstIrregular.round.votingEnd == day(43), "an undecided site's prompt needs only its posting deadline")
            try simpleStore.addSiteIrregularCycle(irregularSite.id, deadline: day(40))
            guard let storedIrregular = simpleStore.onlineSiteById(irregularSite.id) else { throw GiriDataError.invalid("Missing irregular site") }
            let secondIrregular = siteIrregularPeriod(storedIrregular, deadline: day(50), now: day(45))
            try check(storedIrregular.cycleSettings?.specialPeriods.count == 1 && secondIrregular.title == "第2回" && secondIrregular.round.submissionStart == day(40) && secondIrregular.round.votingEnd == day(53), "the next undecided prompt continues the number after the previous deadline")
            try check(siteCycleDescriptors(storedIrregular, around: day(36)).filter { $0.kind == .regular }.count == 1, "an undecided site shows only the entered prompt")

            var reminderPreferences = AppPreferences(notificationsEnabled: true); reminderPreferences.reminderMinutes = 30
            let reminderSite = OnlineSite(id: "reminder-site", name: "週替わりのサイト", recurrence: .weekly)
            var undecided = GiriEvent(title: "週替わりのサイト")
            undecided.eventFormat = .onlineLong; undecided.onlineSiteId = reminderSite.id; undecided.isParticipating = false
            var undecidedRound = EventRound(id: "next")
            undecidedRound.submissionStart = day(1); undecidedRound.submissionEnd = day(8); undecidedRound.votingStart = day(8); undecidedRound.votingEnd = day(11)
            undecided.rounds = [undecidedRound]
            let undecidedReminders = planNativeReminders(events: [undecided], preferences: reminderPreferences, sites: [reminderSite], now: day(0))
            try check(undecidedReminders.count == 2 && undecidedReminders.contains { $0.id.hasSuffix(":site-open:next") && $0.date == day(1) } && undecidedReminders.contains { $0.id.hasSuffix(":site-submission:next") && $0.date == day(8).addingTimeInterval(-1800) }, "an undecided prompt announces the new prompt and the posting deadline but not the vote")
            try check(undecidedReminders[0].body == "投稿締切 " + GiriDateText.dateTime(day(8)) + "\n" + undecided.title
                      && undecidedReminders[1].body.contains("参加・見送りを選べます"), "new prompts show the deadline and undecided reminders retain the participation hint")
            try check(planNativeReminders(events: [undecided], preferences: reminderPreferences, now: day(0)).isEmpty, "undecided prompts of unknown sites are not announced")
            var pausedReminderSite = reminderSite; pausedReminderSite.isPaused = true
            try check(planNativeReminders(events: [undecided], preferences: reminderPreferences, sites: [pausedReminderSite], now: day(0)).isEmpty, "a paused site announces nothing")
            var skippedReminder = undecided; skippedReminder.siteSkipped = true
            try check(planNativeReminders(events: [skippedReminder], preferences: reminderPreferences, sites: [reminderSite], now: day(0)).isEmpty, "a skipped prompt announces nothing")
            var joinedReminder = undecided; joinedReminder.isParticipating = true
            let joinedReminders = planNativeReminders(events: [joinedReminder], preferences: reminderPreferences, sites: [reminderSite], now: day(0))
            try check(joinedReminders.count == 2 && joinedReminders.contains { $0.id.hasSuffix(":submission") } && joinedReminders.contains { $0.id.hasSuffix(":voting") } && !joinedReminders.contains { $0.id.contains(":site-open:") }, "a joined prompt reminds both posting and voting deadlines")

            var legacySiteJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(storedSimple)) as? [String: Any] ?? [:]
            legacySiteJSON.removeValue(forKey: "isPaused")
            if var legacySettings = legacySiteJSON["cycleSettings"] as? [String: Any] { legacySettings.removeValue(forKey: "seasonNumber"); legacySiteJSON["cycleSettings"] = legacySettings }
            var legacyEventJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(undecided)) as? [String: Any] ?? [:]
            legacyEventJSON.removeValue(forKey: "siteSkipped")
            let legacySite = try JSONDecoder().decode(OnlineSite.self, from: JSONSerialization.data(withJSONObject: legacySiteJSON))
            let legacyEvent = try JSONDecoder().decode(GiriEvent.self, from: JSONSerialization.data(withJSONObject: legacyEventJSON))
            try check(!legacySite.isPaused && legacySite.cycleSettings?.seasonNumber == nil && !legacyEvent.siteSkipped, "older sites and prompts decode as active, numbered by name and not skipped")
            // 0.39：日程から作っただけの回はバックアップに入れない（比べるのは保存する文書）。
            try check(try GiriJSON.decode(simpleStore.exportBackup()) == simpleStore.savedDocument, "skip, pause and season numbers roundtrip in schema one")
        }

        // 0.39 監視用の回（日程から作った、まだ何もしていない通常サイトの回）は保存しない。何かした回だけ保存する。
        do {
            let anchor = GiriDates.parse("2026-11-01T13:00:00Z") ?? Date()
            func day(_ offset: Int) -> Date { addCalendarDays(anchor, offset) }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("GiriMonitoringCycles-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            var site = OnlineSite(id: "monitor-site", name: "架空の週替わり", recurrence: .weekly)
            site.submissionDays = 7; site.votingDays = 3
            applySiteTiming(.withVoting, to: &site, intervalDays: 7)
            site.cycleSettings?.anchorStart = day(-2)
            let store = GiriStore(directory: directory)
            try store.saveOnlineSite(site)
            try store.ensureCurrentSiteCycles(now: day(0))
            let generated = store.events.filter { $0.onlineSiteId == site.id }
            try check(!generated.isEmpty && store.monitoringEventCount == generated.count, "the current rounds are shown but marked as monitoring only")
            func storedEvents() -> [GiriEvent] { GiriStore(directory: directory).events.filter { $0.onlineSiteId == site.id } }
            try check(storedEvents().isEmpty, "monitoring rounds are not written to the file")
            let backup = try GiriJSON.decode(try store.exportBackup())
            let account = try GiriJSON.decode(try store.accountSnapshot().data)
            try check(backup.events.isEmpty && account.events.isEmpty, "monitoring rounds stay out of backups and sync")

            // 作り直しても同じ回を重ねない。
            try store.ensureCurrentSiteCycles(now: day(0))
            try check(store.events.filter { $0.onlineSiteId == site.id }.count == generated.count, "regenerating keeps one record per round")

            // 参加・見送り・お題/回答・会の保存をした回は保存する。
            guard let stored = store.onlineSiteById(site.id) else { throw GiriDataError.invalid("Missing monitoring site") }
            let descriptors = siteCycleDescriptors(stored, around: day(0)).sorted { ($0.start ?? .distantPast) < ($1.start ?? .distantPast) }
            guard descriptors.count >= 2 else { throw GiriDataError.invalid("Missing monitoring rounds") }
            let joined = try store.createSiteCycle(site.id, descriptor: descriptors[0], join: true, now: day(0))
            let skipped = try store.setSiteCycleSkipped(site.id, descriptor: descriptors[1], event: nil, skipped: true)
            try check(Set(storedEvents().map(\.id)) == Set([joined.id, skipped?.id].compactMap { $0 }), "joined and skipped rounds are written")
            try store.setSiteCycleSkipped(site.id, descriptor: nil, event: skipped, skipped: false)
            try check(storedEvents().contains { $0.id == skipped?.id && !$0.siteSkipped }, "undoing a skip keeps the touched record")
            if let open = store.events.first(where: { $0.onlineSiteId == site.id && store.monitoringEventCount > 0 && $0.id != joined.id && $0.id != skipped?.id }) {
                var note = ThoughtNote(); note.kind = .answers; note.eventId = open.id; note.prompt = "架空のお題"
                try store.saveNote(note)
                try check(storedEvents().contains { $0.id == open.id }, "a round with a prompt or answer is written")
            }

            // 開き直すと、保存していない回は日程から作り直す（保存した回はそのまま）。
            let reopened = GiriStore(directory: directory)
            try reopened.ensureCurrentSiteCycles(now: day(0))
            let reopenedEvents = reopened.events.filter { $0.onlineSiteId == site.id }
            try check(reopenedEvents.contains { $0.id == joined.id && $0.isActualParticipant }
                      && Set(reopenedEvents.compactMap(\.cycleKey)).count == reopenedEvents.count, "reopening regenerates monitoring rounds without duplicating saved ones")

            // 以前の版で保存した、中身のない回はそのまま残す。
            var legacy = GiriEvent(title: "以前の監視用の回"); legacy.onlineSiteId = site.id; legacy.cycleKey = "legacy-key"; legacy.isParticipating = false
            try reopened.saveEvent(legacy)
            try reopened.ensureCurrentSiteCycles(now: day(0))
            try check(storedEvents().contains { $0.id == legacy.id }, "an empty round saved by an older version is kept")
            try check(giriIsMonitoringCycle(legacy) && !giriIsMonitoringCycle(joined), "only untouched site rounds count as monitoring")
        }

        // 0.10 tournaments: the registration's individual / team choice drives
        // result entry, and names already entered for the event come first.
        do {
            var formatEvent = GiriEvent(title: "チーム大会")
            formatEvent.meetingType = .tournament
            try check(giriTournamentFormatText(formatEvent) == "個人戦", "a tournament defaults to individual entry")
            formatEvent.tournamentFormat = .team
            try check(giriTournamentFormatText(formatEvent) == "チーム戦", "a team tournament without a size says only team")
            formatEvent.teamSize = 3
            try check(giriTournamentFormatText(formatEvent) == "チーム戦（3人）", "the team size follows the registration")
            formatEvent.tournamentFormat = .pair
            try check(giriTournamentFormatText(formatEvent) == "タッグ戦（2人）", "legacy pair tournaments stay readable")
            formatEvent.participants = ["やまだ", " 佐藤 ", ""]
            var mine = GiriTeam(); mine.name = "自分たち"; mine.members = ["自分", "ヤマダ"]; mine.isMine = true
            var rival = GiriTeam(); rival.name = "相手"; rival.members = ["鈴木", "佐藤"]
            formatEvent.teams = [mine, rival]
            var podium = TournamentStanding(); podium.playerNames = ["高橋", "鈴木"]
            formatEvent.standings = [podium]
            try check(formatEvent.enteredPlayerNames == ["やまだ", "佐藤", "自分", "鈴木", "高橋"], "entered names keep the event's order once each by reading")
        }

        // 0.10 result summary: stage kinds by depth, finalists without exact
        // ranks, rates, breakdowns, templates, head-to-head and brackets.
        do {
            let kinds: [(String, StageKind)] = [("予選", .qualifier), ("予選決勝", .qualifier), ("本戦1回戦", .main), ("2回戦", .main),
                ("決勝トーナメント1回戦", .main), ("準々決勝", .quarterfinal), ("準決勝", .semifinal), ("決勝", .final),
                ("グランドファイナル", .final), ("敗者復活戦", .repechage), ("3位決定戦", .other), ("", .other)]
            for (name, kind) in kinds { try check(giriInferredStageKind(name) == kind, "stage name \(name) infers \(kind.title)") }
            var chosen = ResultStage(); chosen.name = "ラストステージ"; chosen.kind = .final
            try check(chosen.effectiveKind == .final, "an explicitly chosen kind wins over the name")

            let base = GiriDates.parse("2026-06-01T10:00:00Z") ?? Date()
            let summaryNow = addCalendarDays(base, 30)
            func tournament(_ title: String, organizer: String = "", team: Bool = false, day: Int, _ build: (inout TournamentResult, inout GiriEvent) -> Void) -> GiriEvent {
                var event = GiriEvent(title: title)
                event.eventFormat = .live; event.meetingType = .tournament; event.organizer = organizer
                event.eventDate = addCalendarDays(base, day)
                if team { event.tournamentFormat = .team; event.teamSize = 3 }
                var result = TournamentResult()
                build(&result, &event)
                event.tournamentResult = result
                return event
            }
            func stage(_ name: String, _ outcome: TournamentOutcome, lineup: String = "", judging: String = "", opponents: [String] = [], placement: Int? = nil) -> ResultStage {
                var value = ResultStage(); value.name = name; value.outcome = outcome; value.lineup = lineup; value.judging = judging; value.opponents = opponents; value.placement = placement
                return value
            }
            // 横並び6人の決勝で6位：決勝進出（順位は添えるだけ）。
            let sixth = tournament("第3回テスト杯", organizer: "主催A", day: 1) { result, event in
                result.stages = [stage("予選", .advanced, lineup: "横並び5人", judging: "挙手（1人1票）", opponents: ["ライバル"]), stage("本戦", .advanced, lineup: "横並び5人", judging: "加点審査"), stage("決勝", .placed, lineup: "横並び6人", judging: "その他", placement: 6)]
                result.outcome = .placed; result.finalist = true; result.finalEntrants = 6
                event.placement = 6
            }
            try check(sixth.finalResultTitle == "決勝進出（6人中6位）" && sixth.reachedFinal && !giriIsOtherPlacement(sixth), "a sixth place in a six-player final reads as a finalist")
            try check(GiriFinalResultChoice.current(outcome: .placed, placement: 6, bestOf: nil, finalist: true) == .finalist && GiriFinalResultChoice.current(outcome: .placed, placement: 6, bestOf: nil) == .placed, "finalist maps back to its own choice")
            var thirdFinalist = sixth; thirdFinalist.placement = 3
            try check(thirdFinalist.finalResultTitle == "3位" && thirdFinalist.isThirdPlace, "a finalist in third place still counts as third")
            // トーナメント：準々決勝で敗退 → ベスト8 の候補。
            let quarter = tournament("タイマン杯", organizer: "主催B", day: 2) { result, _ in
                result.stages = [stage("1回戦", .advanced, lineup: "タイマン", judging: "拍手", opponents: ["ライバル"]), stage("準々決勝", .eliminated, lineup: "タイマン", judging: "拍手")]
                result.outcome = .eliminated
            }
            try check(giriSuggestedFinalChoice(quarter.tournamentResult?.stages ?? []) == .best8 && quarter.furthestStageKind == .quarterfinal && !quarter.reachedFinal, "a quarterfinal loss suggests best eight")
            var oneOnOneFinal = stage("決勝", .eliminated, lineup: "タイマン")
            try check(giriSuggestedFinalChoice([oneOnOneFinal]) == .runnerUp, "losing a one-on-one final suggests runner-up")
            oneOnOneFinal.lineup = "横並び6人"
            try check(giriSuggestedFinalChoice([oneOnOneFinal]) == .finalist, "losing a group final suggests finalist")
            // 予選敗退と、チーム戦の優勝。
            let qualifierOut = tournament("第4回テスト杯", organizer: "主催A", day: 3) { result, _ in
                result.stages = [stage("予選", .eliminated, lineup: "横並び5人", judging: "挙手（1人1票）")]
                result.outcome = .eliminated
            }
            let teamWin = tournament("チーム杯", team: true, day: 4) { result, event in
                result.outcome = .champion; event.placement = 1
            }
            try check(qualifierOut.qualifierPassed == false && qualifierOut.furthestStageKind == .qualifier, "a qualifier loss is counted as not passing")
            try check(quarter.qualifierPassed == true && sixth.qualifierPassed == true && teamWin.qualifierPassed == true, "reaching later stages or winning means the first stage was passed")
            let upcoming = tournament("未来の大会", day: 60) { result, _ in result.outcome = .unrecorded }
            // 0.39（Q17）：終わったのに最終結果が未入力の大会は、率の分母に入ったまま、未入力として別に数える。
            let blank = tournament("結果未入力の大会", day: 5) { result, _ in result.outcome = .unrecorded }
            let withBlank = giriTournamentSummary([sixth, quarter, qualifierOut, teamWin, upcoming, blank], now: summaryNow)
            try check(withBlank.completed == 5 && withBlank.unrecorded == 1 && withBlank.champions == 1
                      && giriTournamentSummaryEvents([sixth, quarter, qualifierOut, teamWin, upcoming, blank], metric: .unrecorded, now: summaryNow).map(\.id) == [blank.id],
                      "unrecorded finished tournaments stay in the rate denominator and are counted apart")
            let summary = giriTournamentSummary([sixth, quarter, qualifierOut, teamWin, upcoming], now: summaryNow)
            try check(summary.completed == 4 && summary.champions == 1 && summary.teamChampions == 1 && summary.individualChampions == 0 && summary.finalists == 2, "the summary counts finished tournaments, finalists and the team split")
            try check(summary.qualifierKnown == 4 && summary.qualifierPassed == 3 && giriRateText(summary.qualifierPassed, summary.qualifierKnown) == "75%" && giriRateText(0, 0) == "—", "qualifier pass rate uses tournaments whose first stage is known")
            try check(summary.furthest[.final] == 2 && summary.furthest[.quarterfinal] == 1 && summary.furthest[.qualifier] == 1, "furthest stage compares tournaments with different structures by depth")
            // まとめの数値から開く大会の一覧は、数値と同じ件数になる。
            let summarySource = [sixth, quarter, qualifierOut, teamWin, upcoming]
            func summaryEvents(_ metric: GiriSummaryMetric) -> [GiriEvent] { giriTournamentSummaryEvents(summarySource, metric: metric, now: summaryNow) }
            try check(summaryEvents(.completed).count == summary.completed && summaryEvents(.champions).count == summary.champions &&
                      summaryEvents(.runnersUp).count == summary.runnersUp && summaryEvents(.thirds).count == summary.thirds &&
                      summaryEvents(.bestFours).count == summary.bestFours && summaryEvents(.finalists).count == summary.finalists &&
                      summaryEvents(.qualifierPassed).count == summary.qualifierPassed && summaryEvents(.qualifierKnown).count == summary.qualifierKnown &&
                      summaryEvents(.unrecorded).count == summary.unrecorded && summary.unrecorded == 0,
                      "summary drill-down lists match the summary counts")
            try check(StageKind.allCases.allSatisfy { summaryEvents(.furthest($0)).count == (summary.furthest[$0] ?? 0) } &&
                      summaryEvents(.champions).map(\.id) == [teamWin.id] && !summaryEvents(.completed).contains { $0.id == upcoming.id } &&
                      summaryEvents(.otherPlaced).count == summarySource.filter { giriIsSummaryTournament($0, now: summaryNow) && giriIsOtherPlacement($0) }.count,
                      "drill-down lists contain the counted tournaments and never unfinished ones")
            let lineups = giriStagePassRates([sixth, quarter, qualifierOut], now: summaryNow) { $1.lineup }
            try check(lineups.first { $0.label == "横並び5人" }.map { $0.passed == 2 && $0.total == 3 } == true && lineups.first { $0.label == "タイマン" }.map { $0.passed == 1 && $0.total == 2 } == true, "stage pass rates group by lineup")
            let judgings = giriStagePassRates([sixth], now: summaryNow) { $1.judging }
            try check(judgings.contains { $0.label == "その他" && $0.total == 1 }, "the other judging method is counted as its own row")
            let organizers = giriOrganizerResults([sixth, quarter, qualifierOut, teamWin], now: summaryNow)
            try check(organizers.first.map { $0.name == "主催A" && $0.entries == 2 && $0.finals == 1 && $0.champions == 0 } == true && organizers.count == 2, "organizer rows count entries, finals and titles")
            // 前回の段階構成と対戦の記録。
            try check(giriSeriesKey("第3回テスト杯") == giriSeriesKey("第４回 テスト杯") && giriSeriesKey("テスト杯 vol.2") == giriSeriesKey("テスト杯"), "series keys ignore edition numbers")
            var nextEdition = GiriEvent(title: "第5回テスト杯"); nextEdition.eventFormat = .live; nextEdition.meetingType = .tournament
            let source = giriStageTemplateSource(for: nextEdition, in: [sixth, quarter, qualifierOut])
            try check(source?.id == qualifierOut.id, "the latest edition of the same series is the template")
            let template = giriStageTemplate(from: sixth)
            try check(template.map(\.name) == ["予選", "本戦", "決勝"] && template.allSatisfy { $0.outcome == .unrecorded && $0.placement == nil && $0.opponents.isEmpty } && template[0].judging == "挙手（1人1票）", "a template copies the structure without results")
            let meetings = giriOpponentMeetings([sixth, quarter, upcoming], playerKey: playerSearchKey("らいばる"), now: summaryNow)
            try check(meetings.count == 2 && meetings.filter { $0.stage.passed == true }.count == 2 && meetings.first?.event.id == quarter.id, "head-to-head counts meetings by reading, newest first")
            // トーナメント表：左右の山、回戦名、隣の山の候補。
            let lines = [GiriOCRLine(text: "1回戦", midX: 0.2, midY: 0.02), GiriOCRLine(text: "Aさん", midX: 0.1, midY: 0.1), GiriOCRLine(text: "Bさん", midX: 0.1, midY: 0.3),
                         GiriOCRLine(text: "自分", midX: 0.1, midY: 0.5), GiriOCRLine(text: "Dさん", midX: 0.1, midY: 0.7),
                         GiriOCRLine(text: "Eさん", midX: 0.9, midY: 0.1), GiriOCRLine(text: "Fさん", midX: 0.9, midY: 0.3),
                         GiriOCRLine(text: "Gさん", midX: 0.9, midY: 0.5), GiriOCRLine(text: "Hさん", midX: 0.9, midY: 0.7),
                         GiriOCRLine(text: "自分", midX: 0.3, midY: 0.6), GiriOCRLine(text: "3-1", midX: 0.3, midY: 0.55), GiriOCRLine(text: "決勝", midX: 0.5, midY: 0.02)]
            let bracket = giriBracketOrder(lines)
            try check(bracket == ["Aさん", "Bさん", "自分", "Dさん", "Eさん", "Fさん", "Gさん", "Hさん"], "a two-sided bracket reads left then right without labels, scores or repeated winners")
            try check(giriBracketStageNames(8) == ["準々決勝", "準決勝", "決勝"] && giriBracketStageNames(6) == ["準々決勝", "準決勝", "決勝"] && giriBracketStageNames(16) == ["1回戦", "準々決勝", "準決勝", "決勝"], "bracket rounds are named from the final backwards")
            let me: (String) -> Bool = { $0 == "自分" }
            try check(giriBracketOpponents(bracket, round: 1, isSelf: me) == ["Dさん"] && giriBracketOpponents(bracket, round: 2, isSelf: me) == ["Aさん", "Bさん"] && giriBracketOpponents(bracket, round: 3, isSelf: me) == ["Eさん", "Fさん", "Gさん", "Hさん"], "each round's candidates are the neighbouring half")
            try check(giriBracketOpponents(["自分", "Aさん", "Bさん"], round: 2, isSelf: me) == ["Bさん"] && giriBracketOpponents(["Aさん", "Bさん", "自分"], round: 1, isSelf: me).isEmpty, "a bye has no first-round opponent")
            // 旧データと新しい版の値。
            var legacyStage = try JSONSerialization.jsonObject(with: JSONEncoder().encode(chosen)) as? [String: Any] ?? [:]
            legacyStage.removeValue(forKey: "kind")
            try check(try JSONDecoder().decode(ResultStage.self, from: JSONSerialization.data(withJSONObject: legacyStage)).kind == nil, "older stages decode without a kind")
            legacyStage["kind"] = "a-future-kind"
            try check(try JSONDecoder().decode(ResultStage.self, from: JSONSerialization.data(withJSONObject: legacyStage)).kind == nil, "an unknown kind does not stop loading")
            var legacyResult = try JSONSerialization.jsonObject(with: JSONEncoder().encode(sixth.tournamentResult ?? TournamentResult())) as? [String: Any] ?? [:]
            for key in ["finalist", "finalEntrants"] { legacyResult.removeValue(forKey: key) }
            let decodedResult = try JSONDecoder().decode(TournamentResult.self, from: JSONSerialization.data(withJSONObject: legacyResult))
            try check(!decodedResult.finalist && decodedResult.finalEntrants == nil, "older results decode as not a finalist")
            let finalistResult = sixth.tournamentResult ?? TournamentResult()
            try check(try JSONDecoder().decode(TournamentResult.self, from: JSONEncoder().encode(finalistResult)) == finalistResult, "finalist and final size roundtrip")
        }

        // 0.10 live events: the basic info decides who plays. Team tournaments
        // list teams, impromptu teams assign participants later, and hosts,
        // MCs, judges, spectators and reserves are not counted as playing.
        do {
            var team = GiriEvent(title: "チーム大会")
            team.eventFormat = .live; team.meetingType = .tournament; team.tournamentFormat = .team; team.teamSize = 2
            team.impromptuTeams = true
            team.participants = ["自分", "やまだ", "すずき", "たなか"]
            var mine = GiriTeam(); mine.isMine = true; mine.members = ["自分", "ヤマダ"]
            var other = GiriTeam(); other.members = ["すずき", ""]
            team.teams = [mine, other]; team.myTeamId = mine.id
            try check(team.unassignedParticipants == ["たなか"], "impromptu participants not yet in a team are listed by reading")
            try check(team.everyone == ["自分", "やまだ", "すずき", "たなか"], "everyone merges participants and team members once each")
            var teamOnly = team; teamOnly.participants = []; teamOnly.impromptuTeams = false
            try check(teamOnly.everyone == ["自分", "ヤマダ", "すずき"] && teamOnly.unassignedParticipants.isEmpty, "a team tournament without participants still counts its members")

            var hosted = GiriEvent(title: "主催の会")
            hosted.eventFormat = .live; hosted.organizer = "大喜利団体"; hosted.organizerIsGroup = true
            hosted.coOrganizers = ["きょうさい"]; hosted.mcs = ["しかい"]; hosted.judges = ["しんさ"]
            try check(hosted.staffNames == ["きょうさい", "しかい", "しんさ"] && hosted.organizerText == "大喜利団体（団体）", "a group organizer is not a person among the staff")
            try check(hosted.isHosted(byKey: playerSearchKey("キョウサイ")) && !hosted.isHosted(byKey: playerSearchKey("大喜利団体")) && hosted.isMCOrJudge(byKey: playerSearchKey("シンサ")), "co-hosts count as hosting, and MCs and judges separately")
            try check(GiriSelfRole.choices(tournament: false) == [.player, .staff, .spectator] && GiriSelfRole.choices(tournament: true).contains(.reserve), "reserves exist only for tournaments")
            try check(GiriSelfRole.staff.title(tournament: false) == "主催（出ない）" && GiriSelfRole.staff.shortTitle(tournament: true) == "運営", "the staff role reads as host for casual events and operations for tournaments")

            let base = GiriDates.parse("2026-07-01T10:00:00Z") ?? Date()
            var played = GiriEvent(title: "出た大会"); played.eventFormat = .live; played.meetingType = .tournament; played.eventDate = base
            var playedResult = TournamentResult(); playedResult.outcome = .champion; played.tournamentResult = playedResult; played.placement = 1
            var watched = played; watched.id = UUID().uuidString; watched.selfRole = .spectator
            var reserve = played; reserve.id = UUID().uuidString; reserve.selfRole = .reserve
            let roleSummary = giriTournamentSummary([played, watched, reserve], now: addCalendarDays(base, 3))
            try check(roleSummary.completed == 1 && roleSummary.champions == 1 && played.countsForResults && !watched.countsForResults, "only tournaments where you played are counted as results")
            try check(!watched.isSelfPlayer && watched.endedRoundsNeedingResult(now: addCalendarDays(base, 3)).isEmpty, "non-players are not asked for their results")

            var legacyJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(hosted)) as? [String: Any] ?? [:]
            for key in ["impromptuTeams", "knockout", "judging", "coOrganizers", "mcs", "judges", "organizerIsGroup", "selfRole"] { legacyJSON.removeValue(forKey: key) }
            let legacy = try JSONDecoder().decode(GiriEvent.self, from: JSONSerialization.data(withJSONObject: legacyJSON))
            let legacyFlags = !legacy.impromptuTeams && !legacy.knockout && !legacy.organizerIsGroup
            let legacyStaff = legacy.coOrganizers.isEmpty && legacy.mcs.isEmpty && legacy.judges.isEmpty
            try check(legacyFlags && legacyStaff && legacy.judging.isEmpty, "older events decode without staff or tournament options")
            try check(legacy.selfRole == .player, "older events decode as a player")
            legacyJSON["selfRole"] = "a-future-role"
            try check(try JSONDecoder().decode(GiriEvent.self, from: JSONSerialization.data(withJSONObject: legacyJSON)).selfRole == .player, "an unknown role reads as a player")
            var knockout = hosted; knockout.createdAt = base; knockout.knockout = true; knockout.judging = "拍手"; knockout.selfRole = .reserve; knockout.impromptuTeams = true
            try check(try JSONDecoder().decode(GiriEvent.self, from: JSONEncoder().encode(knockout)) == knockout, "roles, staff, format and judging roundtrip")
        }

        // 0.10 host groups are kept apart from players: a group directory with
        // members and host history, renames, and converting an old organizer.
        do {
            let groupDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("GiriGroups-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: groupDirectory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: groupDirectory) }
            let groupStore = GiriStore(directory: groupDirectory)
            var byGroup = GiriEvent(title: "団体の会"); byGroup.eventFormat = .live; byGroup.organizer = "大喜利会"; byGroup.organizerIsGroup = true
            byGroup.participants = ["参加者A"]
            try groupStore.saveEvent(byGroup)
            try check(groupStore.groupDirectory.map(\.name) == ["大喜利会"] && groupStore.groupDirectory[0].id.hasPrefix("history:"), "a group organizer appears in the group directory")
            try check(!groupStore.playerDirectory.contains { $0.name == "大喜利会" } && groupStore.playerDirectory.contains { $0.name == "参加者A" }, "a group organizer stays out of the player list")
            guard var group = groupStore.groupByName("大喜利会") else { throw GiriDataError.invalid("Missing group") }
            group.members = ["メンバーB", " メンバーB ", ""]; group.furigana = "おおぎりかい"
            try groupStore.saveGroup(group)
            try check(groupStore.groups.count == 1 && groupStore.groups[0].members == ["メンバーB"] && !groupStore.groups[0].id.hasPrefix("history:"), "saving a group keeps one trimmed member list")
            try check(groupStore.playerDirectory.contains { $0.name == "メンバーB" }, "group members are players")
            var renamed = groupStore.groups[0]; renamed.name = "新しい大喜利会"
            try groupStore.saveGroup(renamed)
            try check(groupStore.events[0].organizer == "新しい大喜利会" && groupStore.eventsHosted(byGroup: "新しい大喜利会").count == 1, "renaming a group renames its hosted events")
            if var member = groupStore.playerByName("メンバーB") { member.name = "メンバーC"; try groupStore.savePlayer(member) }
            try check(groupStore.groups[0].members == ["メンバーC"] && groupStore.events[0].organizer == "新しい大喜利会", "renaming a player renames group members but not a group organizer")
            var duplicate = GiriGroup(name: "新しい大喜利会")
            var refused = false
            do { try groupStore.saveGroup(duplicate) } catch { refused = true }
            try check(refused, "group names stay unique")
            duplicate.name = "別の団体"; try groupStore.saveGroup(duplicate)
            // 以前プレイヤーとして主催者に入れた団体名を団体にする。
            try groupStore.savePlayer(GiriPlayer(name: "古い団体", furigana: "ふるいだんたい"))
            var oldStyle = GiriEvent(title: "昔の会"); oldStyle.eventFormat = .live; oldStyle.organizer = "古い団体"
            try groupStore.saveEvent(oldStyle)
            let converted = try groupStore.convertPlayerToGroup("古い団体")
            try check(converted.furigana == "ふるいだんたい" && groupStore.events.first { $0.id == oldStyle.id }?.organizerIsGroup == true && !groupStore.players.contains { $0.name == "古い団体" } && groupStore.groupByName("古い団体") != nil, "an old organizer becomes a group and leaves the player list")
            try check(try GiriJSON.decode(groupStore.exportBackup()) == groupStore.document, "groups roundtrip in schema one")
            var legacyDocument = try JSONSerialization.jsonObject(with: groupStore.exportBackup()) as? [String: Any] ?? [:]
            legacyDocument.removeValue(forKey: "groups")
            try check(try GiriJSON.decode(JSONSerialization.data(withJSONObject: legacyDocument)).groups.isEmpty, "older backups without groups decode")
        }

        // 0.10 participant lists read from a screen or pasted text: only the
        // participants column, icon misreads removed, registered names matched.
        do {
            let known = ["もちゅこ", "大川 太郎", "たまごサンドイッチ", "4321", "青空 カモメ"]
            try check(giriOCRNameKey("もちゆこ") == giriOCRNameKey("もちゅこ") && giriOCRNameKey("大川太郎") == giriOCRNameKey("大川 太郎"), "names compare without small kana or spaces")
            try check(giriMatchRegisteredName("Gもちゆこ", known: known) == "もちゅこ", "a letter read from an icon is dropped when the rest is registered")
            try check(giriMatchRegisteredName("欲たまごサンド", truncated: true, known: known) == "たまごサンドイッチ", "a cut-off name matches the registered name it starts")
            try check(giriMatchRegisteredName("青空カモノ", known: known) == "青空 カモメ", "one misread character still matches a long name")
            try check(giriMatchRegisteredName("大山", known: ["大川"]) == nil && giriMatchRegisteredName("4322", known: known) == nil, "short and numeric names need an exact match")
            try check(giriCleanParticipantText("1 4321").name == "4321" && giriCleanParticipantText("②麓").name == "麓" && giriCleanParticipantText("(新しい人").name == "新しい人", "leading icon marks are removed")
            let cut = giriCleanParticipantText("欲たまごサンド・・・")
            try check(cut.truncated && cut.name == "欲たまごサンド", "a trailing ellipsis marks a cut-off name")
            let pasted = """
            13:30
            •I1) 4G 26
            example.jp
            このイベントに参加しますか？
            まずxアカウントでログインする
            参加者（7人／定員
            7人）
            Gもちゆこ
            ・大川太郎
            欲たまごサンド・・・
            ②麓
            (新しい人
            1 4321
            ※青空カモメ
            凸参加者プロフィール
            興味あり（2人）
            見学さん
            もちゅこ
            """
            let fromText = giriParticipantCandidates(text: pasted, known: known)
            try check(fromText.filter(\.included).map(\.name) == ["もちゅこ", "大川 太郎", "たまごサンドイッチ", "麓", "新しい人", "4321", "青空 カモメ"], "pasted lists keep only the participants section with registered spellings")
            try check(fromText.first { $0.name == "見学さん" }.map { $0.section == .interested && !$0.included } == true && fromText.filter { $0.name == "もちゅこ" }.count == 1, "interested people are listed unselected and duplicates are dropped")
            try check(fromText.first { $0.name == "新しい人" }?.registered == nil && fromText.first { $0.name == "4321" }?.registered == "4321", "new and registered people are told apart")
            let screen = [GiriOCRLine(text: "13:30", midX: 0.15, midY: 0.02), GiriOCRLine(text: "example.jp", midX: 0.5, midY: 0.05),
                          GiriOCRLine(text: "参加者（3人／定員", midX: 0.18, midY: 0.30), GiriOCRLine(text: "興味あり（1人）", midX: 0.47, midY: 0.30),
                          GiriOCRLine(text: "不参加（0人）", midX: 0.77, midY: 0.30), GiriOCRLine(text: "3人）", midX: 0.08, midY: 0.33),
                          GiriOCRLine(text: "Gもちゆこ", midX: 0.15, midY: 0.36), GiriOCRLine(text: "見学さん", midX: 0.46, midY: 0.36),
                          GiriOCRLine(text: "・大川太郎", midX: 0.14, midY: 0.40), GiriOCRLine(text: "1 4321", midX: 0.12, midY: 0.44),
                          GiriOCRLine(text: "凸参加者プロフィール", midX: 0.17, midY: 0.60), GiriOCRLine(text: "コメント", midX: 0.1, midY: 0.70),
                          GiriOCRLine(text: "広告の文字", midX: 0.7, midY: 0.80)]
            let fromScreen = giriParticipantCandidates(lines: screen, known: known)
            try check(fromScreen.filter(\.included).map(\.name) == ["もちゅこ", "大川 太郎", "4321"], "a three-column screen keeps the participants column")
            try check(fromScreen.contains { $0.name == "見学さん" && $0.section == .interested } && !fromScreen.contains { $0.source == "広告の文字" }, "other columns are separated and text after the list is ignored")
            let plain = giriParticipantCandidates(text: "Aさん、Bさん\nCさん", known: [])
            try check(plain.map(\.name) == ["Aさん", "Bさん", "Cさん"] && plain.allSatisfy(\.included), "a list without headers is read as participants")
        }

        // 0.10 live series, venue rooms, doors-open time and groups found by name.
        do {
            try check(giriSeriesTitle("大喜利レート戦「三光芒」#5") == "大喜利レート戦「三光芒」" && giriSeriesTitle("第3回 ひかり杯") == "ひかり杯" && giriSeriesTitle("集まり vol.2") == "集まり", "series titles drop edition numbers")
            var fourth = GiriEvent(title: "大喜利レート戦「三光芒」#4"); fourth.eventFormat = .live
            var fifth = GiriEvent(title: "大喜利レート戦「三光芒」＃5"); fifth.eventFormat = .live
            var special = GiriEvent(title: "三光芒 番外編"); special.eventFormat = .live; special.series = "大喜利レート戦「三光芒」"
            var other = GiriEvent(title: "別の会 #5"); other.eventFormat = .live
            try check(giriSeriesEvents(of: fifth, in: [fourth, fifth, special, other]).count == 3 && fifth.seriesTitle == "大喜利レート戦「三光芒」", "editions and an explicitly named special share a series")
            try check(giriSeriesSuggestions(for: "三光芒 #6", in: [other, fourth]).first == "大喜利レート戦「三光芒」", "a series containing the new title is suggested first")
            var roomEvent = fifth; roomEvent.venue = "市民会館"; roomEvent.venueRoom = "第3会議室"
            roomEvent.opensAt = GiriDates.parse("2026-11-01T09:30:00Z"); roomEvent.createdAt = GiriDates.parse("2026-11-01T00:00:00Z") ?? Date()
            try check(try JSONDecoder().decode(GiriEvent.self, from: JSONEncoder().encode(roomEvent)) == roomEvent, "room, doors-open time and series roundtrip")
            var legacyJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(roomEvent)) as? [String: Any] ?? [:]
            for key in ["venueRoom", "opensAt", "series"] { legacyJSON.removeValue(forKey: key) }
            let legacy = try JSONDecoder().decode(GiriEvent.self, from: JSONSerialization.data(withJSONObject: legacyJSON))
            try check(legacy.venueRoom.isEmpty && legacy.opensAt == nil && legacy.series.isEmpty, "older events decode without a room, doors-open time or series")

            let flagDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("GiriGroupFlag-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: flagDirectory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: flagDirectory) }
            let flagStore = GiriStore(directory: flagDirectory)
            var hostedByCircle = GiriEvent(title: "サークルの会"); hostedByCircle.eventFormat = .live; hostedByCircle.organizer = "サークルX"
            try flagStore.saveEvent(hostedByCircle)
            try check(flagStore.playerDirectory.contains { $0.name == "サークルX" }, "an unregistered organizer starts as a player")
            try flagStore.saveGroup(GiriGroup(name: "サークルX"))
            try check(flagStore.events[0].organizerIsGroup && !flagStore.playerDirectory.contains { $0.name == "サークルX" }, "registering a group turns its hosted events into group hosting")
        }

        // 0.11 sites between seasons: no regular rounds while waiting, resume from the entered deadline.
        do {
            let anchor = GiriDates.parse("2026-10-01T22:00:00Z") ?? Date()
            func day(_ offset: Int) -> Date { addCalendarDays(anchor, offset) }
            var site = OnlineSite(id: "waiting-site", name: "合間のサイト", recurrence: .weekly)
            site.submissionDays = 7; site.votingDays = 3
            site.cycleSettings = SiteCycleSettings(pattern: .overlapping, anchorStart: anchor, intervalDays: 7)
            try check(siteCycleDescriptors(site, around: day(30)).contains { $0.kind == .regular && $0.isActive(day(30)) }, "a weekly site keeps generating rounds")
            var waiting = site
            waiting.cycleSettings?.waitingForNext = true
            try check(!siteCycleDescriptors(waiting, around: day(30)).contains { $0.kind == .regular }, "waiting between seasons creates no regular rounds")
            let roundtrip = try JSONDecoder().decode(SiteCycleSettings.self, from: JSONEncoder().encode(waiting.cycleSettings))
            try check(roundtrip.waitingForNext && roundtrip.notBefore == nil, "the waiting state roundtrips")
            var legacyJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(site.cycleSettings)) as? [String: Any] ?? [:]
            legacyJSON.removeValue(forKey: "waitingForNext"); legacyJSON.removeValue(forKey: "notBefore")
            let legacy = try JSONDecoder().decode(SiteCycleSettings.self, from: JSONSerialization.data(withJSONObject: legacyJSON))
            try check(!legacy.waitingForNext && legacy.notBefore == nil, "older settings decode as not waiting")
            var resumedSite = waiting
            resumedSite.cycleSettings = siteResumeSettings(waiting, firstDeadline: day(47), cycleNumber: 5)
            let resumedRows = siteCycleDescriptors(resumedSite, around: day(41))
            try check(resumedRows.contains { $0.cycleNumber == 5 && $0.round.isSubmissionOpen(day(41)) }, "resuming starts at the entered round")
            try check(!resumedRows.contains { $0.kind == .regular && ($0.start ?? anchor) < day(40) }, "resuming does not fabricate rounds in the gap")

            var joinedCycle = GiriEvent(title: "第3回"); joinedCycle.eventFormat = .onlineLong
            joinedCycle.onlineSiteId = site.id; joinedCycle.siteCycleNumber = 3
            var unjoined = joinedCycle; unjoined.id = UUID().uuidString; unjoined.siteCycleNumber = 6; unjoined.isParticipating = false
            try check(siteSuggestedResumeCycleNumber(site, events: [joinedCycle, unjoined]) == 4 && siteSuggestedResumeCycleNumber(site, events: []) == 1, "the next round follows the last recorded round")

            let waitDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("GiriWaiting-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: waitDirectory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: waitDirectory) }
            let waitStore = GiriStore(directory: waitDirectory)
            try waitStore.saveOnlineSite(site)
            guard var saved = waitStore.onlineSites.first, var settings = saved.cycleSettings else { throw GiriDataError.invalid("Missing waiting site") }
            // 設定画面と同じく、今の回より前で前の決まりを止めて次のお題待ちにする。
            let cutoff = siteCycleDescriptors(saved, around: day(30)).filter { $0.kind == .regular && $0.isActive(day(30)) }.compactMap(\.start).min() ?? day(30)
            settings.anchorStart = cutoff; settings.waitingForNext = true; settings.anchorCycleNumber = 5
            saved.cycleSettings = settings
            try waitStore.saveOnlineSite(saved)
            guard let paused = waitStore.onlineSites.first else { throw GiriDataError.invalid("Missing paused site") }
            try check(paused.ruleHistory.count == 1 && !siteCycleDescriptors(paused, around: day(30)).contains { $0.kind == .regular && $0.isActive(day(30)) }, "the previous rule stops before the current round while waiting")
            try waitStore.resumeSiteCycle(paused.id, firstDeadline: day(47), cycleNumber: 5)
            guard let back = waitStore.onlineSites.first else { throw GiriDataError.invalid("Missing resumed site") }
            try check(back.cycleSettings?.waitingForNext == false && siteCycleDescriptors(back, around: day(41)).contains { $0.cycleNumber == 5 && $0.round.isSubmissionOpen(day(41)) }, "resuming from the store continues at the entered round")
            try check(!siteCycleDescriptors(back, around: day(35)).contains { $0.kind == .regular && $0.isActive(day(35)) }, "nothing is open in the gap after resuming")
        }

        // 0.11 event pages: headers only from real section titles, description lines ignored,
        // basic info from the date line, labels and time notation (fictional names only).
        do {
            try check(giriParticipantHeader("キャンセル待ちはないので空きがありましたら自分で参") == nil && giriParticipantHeader("不参加 (0人)") == .other && giriParticipantHeader("興味あり (5人)") == .interested, "sentences in the description are not section headers")
            let noise = ["2025/11/18(水)18:00〜21:15", "《場所》", "500円", "みどり線「ひかり」駅 徒歩5分", ">今すぐ無料インストール", "15名(途中抜け、途中参加可能)", "[146 views]", "お題を一題お願いします。"]
            try check(noise.allSatisfy(giriIsParticipantNoise), "dates, prices, access, ads and sentences are not names")
            try check(!giriIsParticipantNoise("まな!") && !giriIsParticipantNoise("みかん星人") && !giriIsParticipantNoise("たまごサン…"), "short names are kept")
            func row(_ text: String, _ y: Double, x: Double = 0.2, h: Double = 0.007) -> GiriOCRLine { GiriOCRLine(text: text, midX: x, midY: y, height: h) }
            let page = [row("2026年11月18日[水] 夜", 0.05, h: 0.012), row("初参加歓迎", 0.08, x: 0.15, h: 0.006), row("途中参加OK", 0.08, x: 0.35, h: 0.006),
                        row("ふしぎな会", 0.10, h: 0.013), row("さくらもち", 0.13), row("[146 views]", 0.15), row("LINEで送る", 0.155, x: 0.5),
                        row("《内容》", 0.25), row("キャンセル待ちはないので空きがありましたら自分で参", 0.27), row("加に変更していただいて構いません。", 0.28),
                        row("《日時》", 0.30), row("2025/11/18(水)18:00〜21:15", 0.31), row("《場所》", 0.33), row("市民交流センター　和室", 0.34),
                        row("みどり線「ひかり」駅 徒歩5分", 0.35), row("《参加費》", 0.40), row("500円", 0.41), row("今夜は3.5秒で", 0.45),
                        row("このイベントは定員に達しました", 0.55), row("興味あり", 0.57, x: 0.35), row("不参加", 0.57, x: 0.55),
                        row("参加者 (3人／定員", 0.60, x: 0.15), row("興味あり (1人)", 0.60, x: 0.47), row("不参加 (0人)", 0.60, x: 0.77), row("3人)", 0.615, x: 0.08),
                        row("●まつぼっくり", 0.63, x: 0.15), row("●みかん星人", 0.63, x: 0.46), row("●たまごサンドイッチ", 0.65, x: 0.15), row("●新しい人", 0.67, x: 0.15),
                        row("参加者プロフィール", 0.70, x: 0.17), row("•名前をID表示に", 0.698, x: 0.5), row("コメント", 0.75, x: 0.1), row("19:30ごろ到着見込みです", 0.78)]
            let now = GiriDates.parse("2026-11-04T03:00:00Z") ?? Date()
            let draft = giriEventPageDraft(lines: page, known: ["たまごサンドイッチ"], venues: [], organizers: ["さくらもち"], now: now)
            try check(draft.participants.filter(\.included).map(\.name) == ["まつぼっくり", "たまごサンドイッチ", "新しい人"], "only the participants column is selected")
            try check(draft.participants.contains { $0.name == "みかん星人" && $0.section == .interested } && !draft.participants.contains { $0.section == .other }, "description text is not read as a cancelled list")
            try check(!draft.participants.contains { $0.name.contains("ID表示") || $0.name.contains("円") }, "buttons and prices are never names")
            let calendar = Calendar.current
            try check(draft.title == "ふしぎな会" && draft.organizer == "さくらもち", "the title is the large line after the date and the organizer is just below")
            let pageDay = draft.date.map { calendar.dateComponents([.year, .month, .day], from: $0) }
            try check(pageDay?.year == 2026 && pageDay?.month == 11 && pageDay?.day == 18, "the page date wins over a stale year in the description")
            try check(draft.start == GiriClock(hour: 18, minute: 0) && draft.end == GiriClock(hour: 21, minute: 15) && draft.opens == nil, "time ranges fill start and end")
            try check(draft.venue == "市民交流センター" && draft.venueRoom == "和室" && draft.fee == 500, "venue, room and fee come from labelled lines")
            let mixed = giriEventPageTimes("（18：15開場 21:15撤収予定）")
            try check(mixed.opens == GiriClock(hour: 18, minute: 15) && mixed.teardown == GiriClock(hour: 21, minute: 15) && mixed.start == nil, "time-first labels")
            let labelled = giriEventPageTimes("開場 18:00 / 開演 18:30")
            try check(labelled.opens == GiriClock(hour: 18, minute: 0) && labelled.start == GiriClock(hour: 18, minute: 30), "label-first times")
            try check(giriEventPageTimes("OPEN 13時半 START 14時").start == GiriClock(hour: 14, minute: 0) && giriEventPageTimes("OPEN 13時半").opens == GiriClock(hour: 13, minute: 30), "kanji clock notation")
            let numbered = giriSplitVenueRoom("みどり区民センター 306", venues: [])
            try check(numbered.venue == "みどり区民センター" && numbered.room == "306", "a room number after the facility")
            let parenthesised = giriSplitVenueRoom("ひかり市立公民館205会議室2（ひかりコラボセンター内2階）", venues: [])
            try check(parenthesised.venue == "ひかり市立公民館" && parenthesised.room == "205会議室2", "notes in brackets are dropped and the room follows the facility")
            let hall = giriSplitVenueRoom("さくらホール 小ホール", venues: [])
            let cafe = giriSplitVenueRoom("カフェ＆バー", venues: [])
            try check(hall.venue == "さくらホール" && hall.room == "小ホール" && cafe.venue == "カフェ＆バー" && cafe.room.isEmpty, "a venue is not cut inside its own name")
            let registeredVenue = giriSplitVenueRoom("つばさ会館 第2会議室", venues: ["つばさ会館"])
            try check(registeredVenue.venue == "つばさ会館" && registeredVenue.room == "第2会議室", "registered venues are matched first")
            try check(giriEventPageDate("10月18日(日)", now: now).map { calendar.component(.year, from: $0) } == 2026 && giriEventPageDate("1月5日(火)", now: now).map { calendar.component(.year, from: $0) } == 2027, "a date without a year is the nearest coming one")
            let marked = giriMarkingAlreadyAdded(draft.participants, existing: ["まつぼっくり"])
            try check(marked.first { $0.name == "まつぼっくり" }.map { $0.alreadyAdded && !$0.included } == true && giriSelectedParticipantNames(marked) == ["たまごサンドイッチ", "新しい人"], "people already in the list are not added twice")
            try check(giriJudgingCategory("挙手（1人1票）") == "印象審査" && giriJudgingCategory("超加点審査") == "超加点審査" && giriJudgingCategory("加点審査") == "加点審査", "judging categories")
            try check(giriJudgingCategory("審査員の採点") == "その他" && giriJudgingCategory("").isEmpty && giriJudgingChoices == ["印象審査", "拍手審査", "加点審査", "超加点審査", "ネット投票", "勝敗のみ", "その他"], "uncategorised judging is other")
            // 0.40：ネット投票・勝敗のみは選択肢の時だけ分け、文章の中の言い回しは今までどおり分類する。
            try check(giriJudgingCategory("ネット投票") == "ネット投票" && giriJudgingCategory("勝敗のみ") == "勝敗のみ"
                      && giriJudgingCategory("勝敗は挙手で決める") == "印象審査", "net votes and win-only judging are their own categories")
            try check(giriJudgingCategory("拍手") == "拍手審査" && giriJudgingCategory("印象（投票）") == "印象審査", "applause judging is separate from voted impressions")
        }

        // 0.12 roles from inputs, reserves, aliases shown together or separately, regions.
        do {
            func isMe(_ name: String) -> Bool { playerSearchKey(name) == playerSearchKey("わたし") }
            var live = GiriEvent(title: "大会"); live.eventFormat = .live; live.meetingType = .tournament
            live.participants = ["わたし", "Aさん"]
            try check(live.derivedSelfRole(isSelf: isMe) == .player, "listed participants play")
            var host = live; host.participants = ["Aさん"]; host.organizer = "わたし"
            try check(host.derivedSelfRole(isSelf: isMe) == .staff, "an organizer who is not listed does not play")
            var hostPlays = host; hostPlays.participants = ["わたし", "Aさん"]
            try check(hostPlays.derivedSelfRole(isSelf: isMe) == .player, "an organizer who is listed plays")
            var reserve = host; reserve.organizer = ""; reserve.hasReserves = true; reserve.reserves = ["わたし", " "]
            try check(reserve.derivedSelfRole(isSelf: isMe) == .reserve && reserve.reserveNames == ["わたし"], "the reserve list decides the reserve role")
            var casualReserve = reserve; casualReserve.meetingType = .casual
            try check(casualReserve.derivedSelfRole(isSelf: isMe) == .reserve && casualReserve.reserveNames == ["わたし"], "casual meetings can have reserves too")
            var watching = live; watching.selfRole = .spectator
            try check(watching.derivedSelfRole(isSelf: isMe) == .spectator, "spectating is chosen in the participation status")
            var online = live; online.eventFormat = .onlineLong; online.selfRole = .spectator
            try check(online.derivedSelfRole(isSelf: isMe) == .player, "online formats always play")
            var reserveJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(reserve)) as? [String: Any] ?? [:]
            try check(try JSONDecoder().decode(GiriEvent.self, from: JSONEncoder().encode(reserve)).reserves == reserve.reserves, "reserves roundtrip")
            reserveJSON.removeValue(forKey: "hasReserves"); reserveJSON.removeValue(forKey: "reserves")
            let olderEvent = try JSONDecoder().decode(GiriEvent.self, from: JSONSerialization.data(withJSONObject: reserveJSON))
            try check(!olderEvent.hasReserves && olderEvent.reserves.isEmpty, "older events decode without reserves")

            var player = GiriPlayer(name: "まるお"); player.aliases = ["マルオ2号"]; player.prefecture = "大阪府"; player.region = "近畿"
            var playerJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(player)) as? [String: Any] ?? [:]
            for key in ["aliases", "mergesAliases", "prefecture"] { playerJSON.removeValue(forKey: key) }
            let olderPlayer = try JSONDecoder().decode(GiriPlayer.self, from: JSONSerialization.data(withJSONObject: playerJSON))
            try check(olderPlayer.aliases.isEmpty && olderPlayer.mergesAliases && olderPlayer.prefecture.isEmpty && olderPlayer.region == "近畿", "older players decode without aliases or a prefecture")
            var preferencesJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(AppPreferences())) as? [String: Any] ?? [:]
            preferencesJSON.removeValue(forKey: "mergesSelfAliases")
            try check(!(try JSONDecoder().decode(AppPreferences.self, from: JSONSerialization.data(withJSONObject: preferencesJSON))).mergesSelfAliases, "older settings keep self aliases shown separately")

            try check(giriRegion(ofPrefecture: "大阪") == "近畿" && giriRegion(ofPrefecture: "北海道") == "北海道" && giriPrefectureName("東京") == "東京都" && giriPrefectureName("関西") == nil, "prefectures map to regions")
            try check(giriRegionText(region: "関東", prefecture: "東京都") == "関東・東京都" && giriRegionText(region: "関西", prefecture: "") == "関西", "regions show with the prefecture and keep older free text")

            let aliasDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("GiriAliases-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: aliasDirectory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: aliasDirectory) }
            let aliasStore = GiriStore(directory: aliasDirectory)
            var evening = GiriEvent(title: "夜の会"); evening.eventFormat = .live; evening.participants = ["マルオ2号", "Bさん"]
            try aliasStore.saveEvent(evening)
            var merged = GiriPlayer(name: "まるお"); merged.aliases = [" マルオ2号 ", "まるお", ""]
            try aliasStore.savePlayer(merged)
            guard let savedMerged = aliasStore.players.first(where: { $0.name == "まるお" }) else { throw GiriDataError.invalid("Missing alias player") }
            try check(savedMerged.aliases == ["マルオ2号"], "aliases are trimmed and never repeat the main name")
            try check(!aliasStore.playerDirectory.contains { $0.name == "マルオ2号" } && aliasStore.playerByName("マルオ2号")?.name == "まるお", "merged aliases are shown as the main player")
            try check(aliasStore.nameKeys(for: "まるお") == Set([playerSearchKey("まるお"), playerSearchKey("マルオ2号")]) && aliasStore.aliasOwner(of: "マルオ2号") == "まるお", "merged aliases count as the same person")
            // 0.13：「まとめて表示」は使わず、別名義はいつも本名義にまとめる。
            var separate = savedMerged; separate.mergesAliases = false
            try aliasStore.savePlayer(separate)
            try check(!aliasStore.playerDirectory.contains { $0.name == "マルオ2号" } && aliasStore.nameKeys(for: "まるお").contains(playerSearchKey("マルオ2号")) && aliasStore.aliasOwner(of: "マルオ2号") == "まるお", "aliases are always merged into the main name")
            var settings = aliasStore.preferences; settings.selfName = "わたし"
            try aliasStore.savePreferences(settings)
            var withSelfAlias = GiriEvent(title: "昼の会"); withSelfAlias.eventFormat = .live; withSelfAlias.participants = ["わたし別名"]
            try aliasStore.saveEvent(withSelfAlias)
            try check(aliasStore.playerDirectory.contains { $0.name == "わたし別名" }, "an unregistered name is listed")
            try aliasStore.saveSelfAliases(["わたし別名"], merges: false)
            try check(aliasStore.preferences.selfAliases == ["わたし別名"] && !aliasStore.playerDirectory.contains { $0.name == "わたし別名" } && aliasStore.nameKeys(for: "わたし").contains(playerSearchKey("わたし別名")), "self aliases are always merged into the user")
        }

        // 0.13 parallel prompts in a stage, next stage blocks, prompt styles, fill-in prompts and memo-style answers.
        do {
            var first = EventRound(); first.name = "予選1回戦"; first.block = "Bブロック"
            try check(giriRoundNumberText(first, in: [first]) == nil && !giriNextRoundIsParallel([first]), "a single prompt stage has no round number")
            var parallelFirst = first; parallelFirst.promptCount = 2
            try check(giriRoundNumberText(parallelFirst, in: [parallelFirst]) == "1回目" && giriNextRoundIsParallel([parallelFirst]), "1回目 with a total marks parallel prompts")
            let second = addNextRound(parallelFirst, sameStage: true, defaultStart: Date())
            try check(second.block == "Bブロック" && second.promptNumber == 2 && second.promptCount == nil && !giriNextRoundIsParallel([parallelFirst, second]), "the parallel round keeps the block until the total is reached")
            let nextStage = addNextRound(second, sameStage: false, defaultStart: Date())
            try check(nextStage.block.isEmpty && nextStage.promptNumber == 1 && nextStage.effectiveStageId != second.effectiveStageId, "a next stage starts with a new block")
            let casual = addNextRound(first, sameStage: false, tournament: false, defaultStart: Date())
            try check(casual.block == "Bブロック", "casual site rounds keep their block")
            try check(giriRoundNumberText(second, in: [parallelFirst, second]) == "2回目", "parallel rounds are numbered")
            var roundJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(parallelFirst)) as? [String: Any] ?? [:]
            roundJSON.removeValue(forKey: "promptCount")
            try check(try JSONDecoder().decode(EventRound.self, from: JSONSerialization.data(withJSONObject: roundJSON)).promptCount == nil, "older rounds decode without a prompt total")

            var note = ThoughtNote(); note.kind = .answers
            try check(note.effectivePromptStyle == .plain, "notes without an image are plain prompts")
            note.imageDataBase64 = "AAAA"
            try check(note.effectivePromptStyle == .image, "older notes with an image are image prompts")
            note.promptStyle = "fill"
            try check(note.effectivePromptStyle == .fill, "the chosen prompt style is kept")
            var noteJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(note)) as? [String: Any] ?? [:]
            noteJSON.removeValue(forKey: "promptStyle")
            try check(try JSONDecoder().decode(ThoughtNote.self, from: JSONSerialization.data(withJSONObject: noteJSON)).promptStyle.isEmpty, "older notes decode without a prompt style")
            var markJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(AnswerRecord(text: "案", mark: "△"))) as? [String: Any] ?? [:]
            try check(markJSON["mark"] as? String == "△", "answer marks are saved")
            markJSON.removeValue(forKey: "mark")
            try check(try JSONDecoder().decode(AnswerRecord.self, from: JSONSerialization.data(withJSONObject: markJSON)).mark.isEmpty, "older answers decode without a mark")

            let prompt = "明日転校する予定の女子「ちょっと男子！〇〇〇」"
            try check(giriPromptBlankCount(prompt) == 1 && giriPromptBlankCount("〇〇が××した") == 2 && giriPromptBlankCount("○を付ける") == 0, "blanks are two or more marks")
            try check(giriFilledPromptText(prompt: prompt, answer: "そのカバンの膨らみは？") == "明日転校する予定の女子「ちょっと男子！そのカバンの膨らみは？」", "a fill-in answer is shown inside the prompt")
            let twoBlanks = giriFilledPromptSegments(prompt: "〇〇が××した", answer: "犬／走")
            try check(twoBlanks.map { $0.text } == ["犬", "が", "走", "した"] && twoBlanks.map { $0.isFill } == [true, false, true, false], "two blanks are filled in order")
            try check(giriFilledPromptText(prompt: "〇〇が××した", answer: "犬") == "犬が××した", "missing parts keep the blank")

            let memo = "・そのカバンの膨らみは何を示してるんだろうね\n△・外国人がカタコトとかじゃなく水って言ってた\n\n3・一番動いたやつが次の柱になる\n○新聞紙を開いた瞬間に全員の嘘がバレた\n3人で行った"
            let lines = giriAnswerLines(memo)
            try check(lines.map(\.mark) == ["", "△", "3", "〇", ""] && lines[1].text == "外国人がカタコトとかじゃなく水って言ってた" && lines[4].text == "3人で行った", "memo lines keep marks and plain answers")
            var submitted = AnswerRecord(text: "一番動いたやつが次の柱になる", isSubmitted: true, points: 12)
            let kept = giriReconcileAnswers(lines, previous: [AnswerRecord(text: "そのカバンの膨らみは何を示してるんだろうね"), submitted])
            try check(kept.count == 5 && kept[2].id == submitted.id && kept[2].isSubmitted && kept[2].points == 12 && kept[2].mark == "3", "rewriting the memo keeps the submitted answer and its result")
            submitted.text = "古い文"
            let edited = giriReconcileAnswers([GiriAnswerLine(mark: "", text: "直した文")], previous: [submitted])
            try check(edited.first?.id == submitted.id && edited.first?.isSubmitted == true, "an edited line keeps its place")
            try check(giriAnswerMemo(kept).components(separatedBy: "\n")[1] == "△・外国人がカタコトとかじゃなく水って言ってた", "answers return to the memo with their marks")

            let tiled = giriMergeTileLines([GiriOCRLine(text: "参加者 (3人)", midX: 0.2, midY: 0.400, height: 0.004),
                                            GiriOCRLine(text: "参加者 (3人)", midX: 0.2, midY: 0.401, height: 0.004),
                                            GiriOCRLine(text: "参加者 (3人)", midX: 0.2, midY: 0.700, height: 0.004)])
            try check(tiled.count == 2, "lines read twice in overlapping parts are merged")
            func row(_ text: String, _ y: Double, h: Double = 0.006) -> GiriOCRLine { GiriOCRLine(text: text, midX: 0.3, midY: y, height: h) }
            let noHeader = giriEventPageDraft(lines: [row("2026年10月18日[日] 13:00", 0.02, h: 0.010), row("ひかり杯", 0.04, h: 0.010), row("詳細", 0.10),
                                                      row("印象形式の大会！", 0.12, h: 0.012), row("【参加費】", 0.20), row("1000円(中高生500円)", 0.21)],
                                              known: [], venues: [])
            try check(noHeader.participants.isEmpty && noHeader.title == "ひかり杯" && noHeader.fee == 1000, "without a participants header nothing is read as a participant")
            try check(giriIsEventPageSectionStart("【第一回優勝者】") && giriIsEventPageSectionStart("詳細") && !giriIsEventPageSectionStart("ひかり杯"), "description headings end the title search")
        }

        // 0.13.1 OCR names: icon letters removed automatically, cut-off names matched against frequent players,
        // groups turned back into players.
        do {
            let known = ["かにスープ", "たくめシャーマン", "たくみ", "守"]
            let screen = ["参加者（4人）", "2守", "2すり身", "すり身", "たくめシャー…", "Kou"].enumerated().map { index, text in
                GiriOCRLine(text: text, midX: 0.2, midY: 0.1 + Double(index) * 0.05, height: 0.01)
            }
            let read = giriParticipantCandidates(lines: screen, known: known)
            try check(read.map(\.name) == ["守", "すり身", "たくめシャーマン", "Kou"] && read.allSatisfy { $0.suspiciousPrefix == nil }, "icon letters are removed from a screen and duplicates merged")
            try check(giriParticipantCandidates(text: "Aさん\n2守", known: []).map(\.name) == ["Aさん", "2守"], "pasted text keeps names that start with a letter")
            try check(read.first { $0.name == "守" }?.registered == "守" && read.first { $0.name == "すり身" }?.registered == nil, "registered and new people are told apart after removing the icon")
            try check(giriMatchRegisteredName("たくめ", truncated: true, known: ["たくめシャーマン", "たくめ長い名前"]) == "たくめシャーマン", "a cut-off name picks the first (most frequent) match")
            try check(giriMatchRegisteredName("たくぬシャ", truncated: true, known: ["たくめシャーマン"]) == "たくめシャーマン", "a cut-off name with a misread still matches")

            let groupDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("GiriGroupBack-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: groupDirectory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: groupDirectory) }
            let groupStore = GiriStore(directory: groupDirectory)
            var hosted = GiriEvent(title: "まちがいの会"); hosted.eventFormat = .live; hosted.organizer = "さかなくん"
            try groupStore.saveEvent(hosted)
            let group = try groupStore.convertPlayerToGroup("さかなくん")
            try check(groupStore.events[0].organizerIsGroup && !groupStore.playerDirectory.contains { $0.name == "さかなくん" }, "a player can become a group")
            guard let saved = groupStore.groupDirectory.first(where: { $0.name == group.name }) else { throw GiriDataError.invalid("Missing group") }
            try groupStore.convertGroupToPlayer(saved.id)
            try check(!groupStore.events[0].organizerIsGroup && groupStore.groups.isEmpty && groupStore.playerDirectory.contains { $0.name == "さかなくん" }, "a group made by mistake goes back to a player")
        }

        // 0.13.1 企画 is stored as a casual meeting with a flag; optional application dates notify before the start.
        do {
            var project = GiriEvent(title: "企画の会"); project.eventFormat = .live; project.isProject = true
            try check(project.isProjectEvent && project.meetingTitle == "企画" && project.meetingFilterKey == "project" && project.meetingType == .casual, "企画 is a casual meeting with a flag")
            var tournamentProject = project; tournamentProject.meetingType = .tournament
            var onlineProject = project; onlineProject.eventFormat = .onlineLong
            try check(!tournamentProject.isProjectEvent && !onlineProject.isProjectEvent && EventFormat.hybrid.allowsProject, "企画 is only for casual live and spreadsheet events")
            var projectJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any] ?? [:]
            try check(projectJSON["meetingType"] as? String == "casual", "older readers still see a casual meeting")
            for key in ["isProject", "entryStart", "entryEnd"] { projectJSON.removeValue(forKey: key) }
            let olderProject = try JSONDecoder().decode(GiriEvent.self, from: JSONSerialization.data(withJSONObject: projectJSON))
            try check(!olderProject.isProject && olderProject.entryStart == nil && olderProject.entryEnd == nil, "older events decode without 企画 or application dates")
            let entryNow = GiriDates.parse("2026-11-05T00:00:00Z") ?? Date()
            var applying = GiriEvent(title: "応募のある会"); applying.eventFormat = .live; applying.isInterested = true
            applying.entryStart = entryNow.addingTimeInterval(86400); applying.entryEnd = entryNow.addingTimeInterval(3 * 86400)
            var entryPreferences = AppPreferences(notificationsEnabled: true); entryPreferences.reminderMinutes = 30
            let entryReminders = planNativeReminders(events: [applying], preferences: entryPreferences, now: entryNow)
            try check(entryReminders.contains { $0.id.hasSuffix(":entry-start") && $0.date == entryNow.addingTimeInterval(86400 - 1800) }, "the application start is notified before it opens")
            var canceledEntry = applying; canceledEntry.status = .canceled
            try check(!planNativeReminders(events: [canceledEntry], preferences: entryPreferences, now: entryNow).contains { $0.id.hasSuffix(":entry-start") }, "canceled events are not notified")
            let roundtrip = try JSONDecoder().decode(GiriEvent.self, from: JSONEncoder().encode(applying))
            try check(roundtrip.entryStart == applying.entryStart && roundtrip.entryEnd == applying.entryEnd, "application dates roundtrip")
        }

        // 0.14 break weeks announced by a site, past rounds added from the history, quick answers.
        do {
            let anchor = GiriDates.parse("2026-10-01T22:00:00Z") ?? Date()
            func day(_ offset: Int) -> Date { addCalendarDays(anchor, offset) }
            var site = OnlineSite(id: "break-site", name: "休みのあるサイト", recurrence: .weekly)
            site.submissionDays = 7; site.votingDays = 3
            site.cycleSettings = SiteCycleSettings(pattern: .overlapping, anchorStart: anchor, intervalDays: 7, anchorCycleNumber: 3)
            guard let plainSettings = site.cycleSettings else { throw GiriDataError.invalid("Missing break settings") }
            let settings = siteSettingsTogglingBreak(plainSettings, start: day(14), isBreak: true)
            var breakSite = site
            breakSite.cycleSettings = settings
            let rows = siteCycleDescriptors(breakSite, around: day(22)).filter { $0.kind == .regular }
            try check(!rows.contains { $0.start == day(14) }, "a break week creates no round")
            try check(rows.first { $0.start == day(21) }?.cycleNumber == 5 && rows.first { $0.start == day(7) }?.cycleNumber == 4, "rounds after a break are renumbered and earlier ones keep their numbers")
            try check(siteRegularCycleStart(settings, number: 5) == day(21) && siteRegularCycleStart(settings, number: 2) == day(-7), "a round number skips break weeks")
            let earlierBreak = siteSettingsTogglingBreak(settings, start: day(-7), isBreak: true)
            try check(siteRegularCycleStart(earlierBreak, number: 2) == day(-14) && siteRegularCycleNumber(earlierBreak, slotStart: day(-14), offset: -2) == 2, "breaks before the anchor are counted backwards")
            try check(siteSettingsTogglingBreak(settings, start: day(14), isBreak: false).breakStarts.isEmpty, "a break can be undone")
            try check(siteCurrentBreak(breakSite, now: day(15)) != nil && siteCurrentBreak(breakSite, now: day(22)) == nil, "the card shows a break only during its posting period")
            var capped = breakSite; capped.cycleSettings?.regularCycleCount = 5
            var lastRound = EventRound(); lastRound.submissionStart = day(21)
            lastRound = completeRoundSchedule(lastRound, submissionDays: 7, votingDays: 3)
            try check(siteSeasonLastCycleEnd(capped) == lastRound.votingEnd, "the season end moves back by a break week")
            let breakRoundtrip = try JSONDecoder().decode(SiteCycleSettings.self, from: JSONEncoder().encode(settings))
            try check(siteIsBreakStart(breakRoundtrip, day(14)) && breakRoundtrip.breakStarts.count == 1, "break weeks roundtrip")
            let plainJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(plainSettings)) as? [String: Any] ?? [:]
            try check(plainJSON["breakStarts"] == nil, "settings without breaks keep the older JSON shape")
            let plainDecoded = try JSONDecoder().decode(SiteCycleSettings.self, from: JSONSerialization.data(withJSONObject: plainJSON))
            try check(plainDecoded.breakStarts.isEmpty, "older settings decode without breaks")
            try check(siteNextSeasonSettings(breakSite, firstDeadline: day(70)).breakStarts.isEmpty, "a new season starts without breaks")

            let breakDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("GiriBreak-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: breakDirectory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: breakDirectory) }
            let breakStore = GiriStore(directory: breakDirectory)
            try breakStore.saveOnlineSite(site)
            guard let savedSite = breakStore.onlineSites.first else { throw GiriDataError.invalid("Missing break site") }
            let descriptors = siteCycleDescriptors(savedSite, around: day(22))
            guard let later = descriptors.first(where: { $0.start == day(21) }), let slot = descriptors.first(where: { $0.start == day(14) }) else {
                throw GiriDataError.invalid("Missing break descriptors")
            }
            try check(later.cycleNumber == 6, "without a break the later round is 6")
            let joined = try breakStore.createSiteCycle(savedSite.id, descriptor: later, join: true)
            try breakStore.createSiteCycle(savedSite.id, descriptor: slot, join: false)
            try breakStore.setSiteCycleBreak(savedSite.id, start: day(14), isBreak: true, now: day(22))
            let renumbered = breakStore.events.first { $0.id == joined.id }
            try check(renumbered?.siteCycleNumber == 5 && renumbered?.effectiveRounds.first?.name == "第5回", "a joined later round is renumbered after a break")
            try check(!breakStore.events.contains { $0.onlineSiteId == savedSite.id && $0.cycleKey == slot.cycleKey }, "the empty record of the break week is removed")
            try breakStore.setSiteCycleBreak(savedSite.id, start: day(14), isBreak: false, now: day(22))
            try check(breakStore.events.first { $0.id == joined.id }?.siteCycleNumber == 6, "undoing a break restores the numbers")

            var pastInput = SitePastCycleInput(deadline: day(-60))
            pastInput.cycleNumber = 1
            let past = try breakStore.addPastSiteCycle(savedSite.id, input: pastInput)
            try check(past.isActualParticipant && past.siteScheduleCustomized && past.siteCycleNumber == 1 && past.effectiveRounds.first?.submissionEnd == day(-60), "a past round is added from its deadline")
            var duplicateRejected = false
            do { _ = try breakStore.addPastSiteCycle(savedSite.id, input: pastInput) } catch { duplicateRejected = true }
            try check(duplicateRejected && breakStore.events.filter { $0.id == past.id }.count == 1, "the same past round is not added twice")
            try breakStore.ensureCurrentSiteCycles(now: day(22))
            try check(breakStore.events.contains { $0.id == past.id && $0.isActualParticipant }, "a past round survives the automatic rounds")

            var seasonSite = savedSite
            seasonSite.hasAffiliations = true
            seasonSite.cycleSettings?.seasonName = "第3シーズン"; seasonSite.cycleSettings?.seasonID = "s3"; seasonSite.cycleSettings?.ruleRevisionID = "r3"
            try check(siteHasComplexRules(seasonSite, events: []) && !siteHasComplexRules(site, events: []), "only league sites ask about rule changes")
            let current = sitePastSeasonIdentity(seasonSite, input: SitePastCycleInput(seasonName: "第3シーズン", deadline: day(0)), events: [])
            try check(current.isCurrent && current.seasonID == "s3" && current.ruleID == "r3", "the current season name joins the current season")
            var older = SitePastCycleInput(seasonName: "第2シーズン", deadline: day(-100))
            older.sameRulesAsCurrent = false
            let different = sitePastSeasonIdentity(seasonSite, input: older, events: [])
            try check(!different.isCurrent && different.seasonID?.hasPrefix("past-season:") == true && different.ruleID?.hasPrefix("past-rule:") == true, "a past season with different rules gets its own rule")
            older.sameRulesAsCurrent = true
            var recordedOlder = GiriEvent(title: "前のシーズン"); recordedOlder.onlineSiteId = seasonSite.id; recordedOlder.siteSeason = "第2シーズン"; recordedOlder.siteSeasonID = "s2"
            let same = sitePastSeasonIdentity(seasonSite, input: older, events: [recordedOlder])
            try check(same.seasonID == "s2" && same.ruleID == "r3", "a recorded past season is reused and the same rules keep the current rule")

            var note = ThoughtNote(title: "お題", kind: .answers)
            note.answerRecords = [AnswerRecord(id: "first", text: "最初の回答", isSubmitted: true)]
            note.usesAnswerRecords = true
            guard let added = giriNoteAddingAnswers(note, text: "〇 二つ目\n三つ目") else { throw GiriDataError.invalid("No answers added") }
            try check(added.answerRecords.map(\.text) == ["最初の回答", "二つ目", "三つ目"] && added.answerRecords[1].mark == "〇" && added.answerRecords[0].isSubmitted, "answers are added on the page without losing earlier ones")
            try check(giriNoteAddingAnswers(note, text: "  \n ") == nil, "blank input adds nothing")
            var round = EventRound(); round.submissionStart = day(0)
            round = completeRoundSchedule(round, submissionDays: 7, votingDays: 3)
            try check(giriThoughtCurrentDeadline(round, now: day(1)) == round.submissionEnd && giriThoughtCurrentDeadline(round, now: day(8)) == round.votingEnd, "the folded schedule shows the next deadline")
        }

        // 0.14 live tournament stages: laps in different blocks, prompts, automatic results, brackets, inner tournaments, furigana.
        do {
            try check(giriEditorNextStage("予選") == "本戦" && giriEditorNextStage("本戦") == "決勝" && giriEditorNextStage("本戦", live: false) == "準々決勝", "after the qualifier comes the main stage, then the final (live) or quarterfinal (net)")
            try check(nextStageName("予選") == "本戦" && nextStageName("準々決勝") == "準決勝" && nextStageName("2回戦") == "3回戦", "net tournaments use the same next stage names")
            try check(giriOpponentSlotCount("横並び5人") == 4 && giriOpponentSlotCount("横並び５人") == 4 && giriOpponentSlotCount("タイマン") == 1 && giriOpponentSlotCount("総当たり") == nil, "the lineup decides how many opponents there are")
            let candidates = giriOpponentCandidates(attendees: ["わたし", "はるか", "ゆう", "はるか", ""], chosen: ["ゆう"], isSelf: { $0 == "わたし" })
            try check(candidates == ["はるか"], "opponents come only from the attendees, without the user or people already chosen")

            var legacy = ResultStage(); legacy.name = "予選"; legacy.group = "Aブロック"; legacy.opponents = ["はるか"]; legacy.points = 7
            let migrated = giriNormalizedLaps(legacy, lapCount: 1)
            try check(migrated.count == 1 && migrated[0].group == "Aブロック" && migrated[0].opponents == ["はるか"] && migrated[0].points == [7], "an older stage becomes its first lap")
            var stage = legacy; stage.promptCount = 2; stage.votesPerPrompt = true; stage.judging = "印象審査"
            stage.laps = giriNormalizedLaps(stage, lapCount: 3)
            try check(stage.laps.count == 3 && stage.laps.allSatisfy { $0.points.count == 2 }, "three laps with a vote per prompt have two scores each")
            stage.laps[0].points = [3, 4]; stage.laps[1].points = [5, nil]; stage.laps[1].group = "Cブロック"; stage.laps[1].opponents = ["ゆう"]
            try check(giriStageTotal(stage) == 12 && giriLapTotal(stage.laps[1]) == 5, "lap and stage totals add the prompts")
            stage.borderScore = 10
            try check(giriSuggestedStageOutcome(stage) == nil, "nothing is decided before every lap has a score")
            stage.laps[2].points = [1, 0]
            try check(giriSuggestedStageOutcome(stage) == .advanced, "the total against the border decides advancement")
            let synced = giriStageSyncedFromLaps(stage)
            try check(synced.opponents == ["はるか", "ゆう"] && synced.group == "Aブロック・Cブロック" && synced.points == 13, "the stage keeps the union of opponents for player history")
            var single = stage; single.votesPerPrompt = false
            single.laps = giriNormalizedLaps(single, lapCount: 3)
            try check(single.laps[0].points == [7], "switching to one vote for all prompts keeps the lap total")
            var final = stage; final.name = "決勝"
            try check(giriSuggestedStageOutcome(final) == nil && giriStageOutcomeChoices(.final).contains(.champion) && !giriStageOutcomeChoices(.qualifier).contains(.champion), "finals are chosen by placement, other stages by advancement")
            var lap = StageLap(); lap.points = [6]; lap.others = [StageOtherScore(name: "はるか", points: 8), StageOtherScore(name: "ゆう", points: 2)]
            try check(giriLapPlacement(lap) == 2, "other people's scores give the block placement")
            var lost = ResultStage(); lost.name = "予選"; lost.outcome = .eliminated
            try check(giriSuggestedFinalChoice([lost]) == .eliminated, "a qualifier loss is the final result")

            let bracket = ["わたし", "はるか", "ゆう", "まこ"]
            var semi = ResultStage(); semi.name = "準決勝"; semi.lineup = "タイマン"; semi.outcome = .advanced
            let next = giriNextBracketStage([semi], bracket: bracket, isSelf: { $0 == "わたし" })
            try check(next?.name == "決勝" && next?.lineup == "タイマン" && next?.opponents.isEmpty == true, "winning a bracket round adds the next round")
            try check(giriNextBracketStage([semi, next ?? ResultStage()], bracket: bracket, isSelf: { $0 == "わたし" }) == nil, "the next round is added only once")

            func block(_ text: String, _ x: Double, _ y: Double) -> GiriOCRLine { GiriOCRLine(text: text, midX: x, midY: y, height: 0.01) }
            let table = giriBlockTable([block("Aブロック", 0.2, 0.1), block("Bブロック", 0.7, 0.1), block("わたし", 0.2, 0.2), block("はるか", 0.2, 0.25),
                                        block("ゆう", 0.7, 0.2), block("まこ", 0.7, 0.25)])
            try check(table == [GiriBlockEntry(name: "Aブロック", members: ["わたし", "はるか"]), GiriBlockEntry(name: "Bブロック", members: ["ゆう", "まこ"])], "a block table is read by headings and columns")
            try check(giriBlockHeading("第2組") != nil && giriBlockHeading("ブロックC") != nil && giriBlockHeading("はるか") == nil, "block headings")

            var lapStage = stage
            lapStage.advancedWith = ["はるか"]
            let stageJSON = try JSONEncoder().encode(lapStage)
            try check(try JSONDecoder().decode(ResultStage.self, from: stageJSON) == lapStage, "laps, prompts and advancing players roundtrip")
            let plainJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy)) as? [String: Any] ?? [:]
            try check(plainJSON["laps"] == nil && plainJSON["promptCount"] == nil && plainJSON["advancedWith"] == nil, "stages without laps keep the older JSON shape")
            try check(try JSONDecoder().decode(ResultStage.self, from: JSONSerialization.data(withJSONObject: plainJSON)).laps.isEmpty, "older stages decode without laps")

            let innerDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("GiriInner-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: innerDirectory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: innerDirectory) }
            let innerStore = GiriStore(directory: innerDirectory)
            var day = GiriEvent(title: "ひかりの会"); day.eventFormat = .live; day.venue = "ひかりホール"; day.participants = ["わたし", "はるか"]
            day.eventDate = GiriDates.parse("2026-11-01T00:00:00Z")
            try innerStore.saveEvent(day)
            let inner = try innerStore.addTournament(inside: day.id)
            try check(inner.parentEventId == day.id && inner.meetingType == .tournament && inner.venue == "ひかりホール" && inner.participants == day.participants && inner.eventDate == innerStore.events.first(where: { $0.id == day.id })?.eventDate, "a tournament inside the day copies its basics")
            let again = try innerStore.addTournament(inside: inner.id)
            try check(again.parentEventId == day.id && again.title == "ひかりの会 大会2", "more tournaments stay inside the same day")
            let eventJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(day)) as? [String: Any] ?? [:]
            try check(eventJSON["parentEventId"] == nil, "events without a parent keep the older JSON shape")
            try innerStore.deleteEvent(day.id)
            try check(innerStore.events.allSatisfy { $0.parentEventId == nil } && innerStore.events.count == 2, "deleting the day keeps its tournaments")

            try check(giriFuriganaCandidate("カタカナ") == "かたかな" && giriFuriganaCandidate("Kou") == "こう", "furigana candidates are hiragana and read latin as romaji")
            let reading = giriFuriganaCandidate("山田")
            try check(!reading.isEmpty && reading.range(of: #"^[\p{Hiragana}ー]+$"#, options: .regularExpression) != nil, "kanji names get a hiragana reading candidate")
            let player = innerStore.playerDirectory.first { $0.name == "はるか" }
            try innerStore.saveFurigana(players: [player?.id ?? "": "はるか"], venues: [innerStore.venueDirectory.first?.id ?? "": "ひかりほーる"])
            try check(innerStore.playerDirectory.first { $0.name == "はるか" }?.furigana == "はるか" && innerStore.venueDirectory.first?.furigana == "ひかりほーる", "furigana is saved in bulk, also for names only in records")
            var venue = GiriVenue(name: "古い会場")
            let venueJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(venue)) as? [String: Any] ?? [:]
            try check(venueJSON["furigana"] == nil, "venues without furigana keep the older JSON shape")
            venue.furigana = "ふるいかいじょう"
            try check(try JSONDecoder().decode(GiriVenue.self, from: JSONEncoder().encode(venue)).furigana == "ふるいかいじょう", "venue furigana roundtrips")
        }

        // 0.15 furigana keeps long marks and reads letters/numbers, OCR sections by position, posted answers, result screenshots, tournament skeletons.
        do {
            try check(giriFuriganaCandidate("スーパー") == "すーぱー" && giriFuriganaCandidate("ラーメン3") == "らーめんさん", "long marks stay as ー and numbers are read")
            try check(giriFuriganaCandidate("スーパー田中").hasPrefix("すーぱー"), "kana next to kanji keeps its long mark")
            try check(giriNumberReading(300) == "さんびゃく" && giriNumberReading(1800) == "せんはっぴゃく" && giriNumberReading(21) == "にじゅういち" && giriNumberReading(10) == "じゅう", "number readings")
            try check(giriFuriganaCandidate("ＡＢＣ１") .hasSuffix("いち"), "full-width digits are read too")

            try check(giriCleanParticipantText("?しゅにく").name == "しゅにく" && giriCleanParticipantText("？ みかん").name == "みかん", "a question-mark icon is not part of the name")
            func row(_ text: String, _ y: Double, x: Double = 0.2) -> GiriOCRLine { GiriOCRLine(text: text, midX: x, midY: y, height: 0.01) }
            let stacked = giriParticipantCandidates(lines: [row("参加者 (2人)", 0.1), row("はるか", 0.15), row("?ゆう", 0.2), row("興味あり (1人)", 0.3), row("まこ", 0.35)], known: [])
            try check(stacked.first { $0.name == "ゆう" }?.section == .participants && stacked.first { $0.name == "まこ" }?.section == .interested, "sections follow the position on the screen, not the icon")

            var note = ThoughtNote(title: "お題", kind: .answers)
            guard let posted = giriNoteAddingAnswer(note, text: "〇 一つ目の案\n二行目") else { throw GiriDataError.invalid("No posted answer") }
            try check(posted.answerRecords.count == 1 && posted.answerRecords[0].mark == "〇" && posted.answerRecords[0].text == "一つ目の案\n二行目", "a posted answer keeps its line break and reads the mark")
            note = posted
            note = giriNoteAddingAnswer(note, text: "二つ目") ?? note
            note = giriNoteAddingAnswer(note, text: "3・三つ目") ?? note
            let second = note.answerRecords[1].id
            note = giriNoteEditingAnswer(note, id: second, mark: "◎")
            try check(giriSortedAnswers(note.answerRecords, order: .mark).map(\.text) == ["二つ目", "三つ目", "一つ目の案\n二行目"], "marks sort ◎, points, then 〇")
            let original = note.answerRecords
            try check(giriSortedAnswers(original, order: .newest) == Array(original.reversed()) &&
                      giriSortedAnswers(original, order: .added) == original, "newest reverses only the displayed answer order")
            note = giriNoteEditingAnswer(note, id: second, text: "直した案")
            let newest = giriSortedAnswers(note.ownAnswerRecords, order: .newest)
            try check(newest.map(\.text) == ["三つ目", "直した案", "一つ目の案\n二行目"] &&
                      newest[1].id == second && newest[1].mark == "◎", "editing an older answer keeps its place, ID and mark")
            note = giriNoteEditingAnswer(note, id: note.answerRecords[0].id, delete: true)
            try check(note.answerRecords.map(\.text) == ["直した案", "三つ目"], "answers can be edited and deleted on the page")

            let page = [row("第12回 結果発表", 0.05), row("投票者数：25人", 0.08), row("1位", 0.2, x: 0.1), row("夜中に散歩する理由が", 0.2, x: 0.5), row("18点", 0.22, x: 0.9),
                        row("2位", 0.3, x: 0.1), row("別の人の回答です", 0.3, x: 0.5), row("12点", 0.32, x: 0.9)]
            let reading = giriAnswerResultReading(lines: page, answer: "夜中に散歩する理由がもう思い出せない")
            try check(reading == GiriAnswerResultReading(placement: 1, points: 18) && giriVoterCountReading(lines: page) == 25, "a result screenshot gives the rank, score and voters of the answer")
            try check(giriAnswerResultReading(lines: page, answer: "ここにない回答") == nil, "an answer not on the page is not read")

            let structure = [row("【大会の流れ】", 0.05), row("予選：5人1組の横並び、お題3問", 0.1), row("拍手審査で上位2名が通過", 0.13),
                             row("決勝：タイマン、お題1問", 0.2), row("決勝進出者には景品", 0.25)]
            let skeleton = giriTournamentSkeleton(lines: structure)
            try check(skeleton.map(\.name) == ["予選", "決勝"], "the tournament structure gives the stage names")
            try check(skeleton.first?.lineup == "横並び5人" && skeleton.first?.promptCount == 3 && skeleton.first?.judging == "拍手審査" && skeleton.first?.advanceCount == 2, "the qualifier skeleton reads lineup, prompts, judging and advancing count")
            try check(skeleton.last?.lineup == "タイマン" && skeleton.last?.promptCount == 1 && skeleton.allSatisfy { $0.outcome == .unrecorded }, "the final is a one-on-one with no result yet")
        }

        // 0.16 prompts are registered alone; participation, own/others modes and bulk prompts.
        do {
            var legacyPrompt = ThoughtNote(title: "以前のお題", kind: .answers)
            try check(legacyPrompt.isParticipatingPrompt, "older prompts count as participating")
            let legacyJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(legacyPrompt)) as? [String: Any] ?? [:]
            try check(legacyJSON["participates"] == nil, "prompts without the flag keep the older JSON shape")
            legacyPrompt.participates = false
            try check(try JSONDecoder().decode(ThoughtNote.self, from: JSONEncoder().encode(legacyPrompt)).participates == false, "the participation flag roundtrips")
            var joinedEvent = GiriEvent(title: "参加した会"); joinedEvent.eventFormat = .live
            var watchedEvent = joinedEvent; watchedEvent.isParticipating = false
            try check(giriDefaultPromptParticipation(event: joinedEvent) && !giriDefaultPromptParticipation(event: watchedEvent) && !giriDefaultPromptParticipation(event: nil), "new prompts join only when the user joined the event")
            var joinedPrompt = ThoughtNote(title: "参加したお題", kind: .answers); joinedPrompt.participates = true
            try check(giriParticipationOrdered([legacyPrompt, joinedPrompt]).map(\.title) == ["参加したお題", "以前のお題"], "prompts not joined go to the bottom")
            let withOther = giriNoteAddingOtherAnswer(joinedPrompt, answerer: "はるか", text: "ツボの回答")
            try check(withOther?.otherAnswerRecords.first?.answerer == "はるか" && withOther?.ownAnswerRecords.isEmpty == true, "others' answers keep their answerer")
            try check(giriNoteAddingOtherAnswer(joinedPrompt, answerer: " ", text: "回答") == nil, "others' answers need an answerer")
            let bulk = giriBulkPromptNotes(text: "1. 最初のお題\n・〇〇な先生\n\n3）三つ目", eventID: joinedEvent.id, format: .live, participates: true)
            try check(bulk.map(\.prompt) == ["最初のお題", "〇〇な先生", "三つ目"], "bulk prompts drop numbers and bullets")
            try check(bulk[1].effectivePromptStyle == .fill && bulk[0].effectivePromptStyle == .plain && bulk.allSatisfy { $0.eventId == joinedEvent.id && $0.participates == true }, "bulk prompts detect fill-in prompts and keep the event")
            try check(bulk[0].createdAt < bulk[1].createdAt && bulk[1].createdAt < bulk[2].createdAt, "bulk prompts keep their order")
        }

        // 0.17 answers wrap by characters.
        do {
            try check(giriCharacterWrapped("あいう") == "あ\u{200B}い\u{200B}う" && giriCharacterWrapped("あ\nい") == "あ\nい", "answers can wrap between any characters and keep line breaks")
        }

        // 0.19 組手, 募集期間 notifications and recently deleted meetings.
        do {
            var kumite = GiriEvent(title: "組手の会"); kumite.eventFormat = .live; kumite.meetingType = .casual
            let plainJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(kumite)) as? [String: Any] ?? [:]
            try check(plainJSON["isKumite"] == nil && plainJSON["kumiteMains"] == nil && plainJSON["kumiteBouts"] == nil, "events without 組手 keep the older JSON shape")
            kumite.isKumite = true; kumite.isProject = true
            kumite.kumiteMains = ["主役A", "主役B"]
            kumite.participants = ["相手1", "相手2", "わたし"]
            kumite.kumiteBouts = [
                KumiteBout(mains: [], opponents: ["相手1", "相手2"], outcome: "win"),
                KumiteBout(mains: ["主役A"], opponents: ["わたし"], outcome: "lose"),
                KumiteBout(mains: [], opponents: ["相手1"], outcome: "draw"),
                KumiteBout(mains: [], opponents: ["相手2"], outcome: "")
            ]
            try check(kumite.isKumiteEvent && kumite.meetingFilterKey == "kumite" && kumite.meetingTitle == "組手", "組手 is its own meeting kind for filters and titles")
            let record = giriKumiteRecord(kumite.kumiteBouts)
            try check(record.wins == 1 && record.losses == 1 && record.draws == 1 && record.text == "1勝1敗1分", "the day total counts wins, losses and draws from the main's side")
            try check(kumite.kumiteMains(of: kumite.kumiteBouts[0]) == ["主役A", "主役B"] && kumite.kumiteMains(of: kumite.kumiteBouts[1]) == ["主役A"], "a bout without its own mains uses every main (tag 組手)")
            try check(kumite.kumiteIncludesSelf(kumite.kumiteBouts[1]) { $0 == "わたし" } && !kumite.kumiteIncludesSelf(kumite.kumiteBouts[0]) { $0 == "わたし" }, "bouts the user fought are found")
            let kumiteJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(kumite)) as? [String: Any] ?? [:]
            try check(kumiteJSON["meetingType"] as? String == "casual" && kumiteJSON["isKumite"] as? Bool == true, "older readers still see a casual meeting")
            let roundtrip = try JSONDecoder().decode(GiriEvent.self, from: JSONEncoder().encode(kumite))
            try check(roundtrip.kumiteBouts == kumite.kumiteBouts && roundtrip.kumiteMains == kumite.kumiteMains, "組手 bouts roundtrip")
            var onlineKumite = kumite; onlineKumite.eventFormat = .onlineLong
            try check(!onlineKumite.isKumiteEvent, "組手 is only for the formats that allow 企画")

            var casualReserve = GiriEvent(title: "通常会のリザーバー"); casualReserve.eventFormat = .live; casualReserve.meetingType = .casual
            casualReserve.hasReserves = true; casualReserve.reserves = ["わたし"]
            try check(casualReserve.reserveNames == ["わたし"], "reserves can be set outside tournaments")

            let oldPreferences = try JSONDecoder().decode(AppPreferences.self, from: Data("{}".utf8))
            try check(oldPreferences.entryNotifyBefore && oldPreferences.entryLeadMinutes == nil && !oldPreferences.entryNotifyAtStart, "older preferences decode the 募集期間 notification defaults")
            let entryNow = GiriDates.parse("2026-11-05T00:00:00Z") ?? Date()
            var recruiting = GiriEvent(title: "募集のある会"); recruiting.eventFormat = .live; recruiting.isInterested = true
            recruiting.entryStart = entryNow.addingTimeInterval(86400)
            var both = AppPreferences(notificationsEnabled: true); both.entryLeadMinutes = 120; both.entryNotifyAtStart = true
            let bothReminders = planNativeReminders(events: [recruiting], preferences: both, now: entryNow)
            try check(bothReminders.contains { $0.id.hasSuffix(":entry-start") && $0.date == entryNow.addingTimeInterval(86400 - 7200) }, "the before-start notice uses its own lead time")
            try check(bothReminders.contains { $0.id.hasSuffix(":entry-open") && $0.date == entryNow.addingTimeInterval(86400) }, "the at-start notice is separate")
            try check(bothReminders.allSatisfy { $0.body == GiriDateText.dateTime(recruiting.entryStart) + "\n" + recruiting.title },
                      "both entry notices show the actual opening time, even when the advance notice falls on a different day")
            var startOnly = both; startOnly.entryNotifyBefore = false
            let startReminders = planNativeReminders(events: [recruiting], preferences: startOnly, now: entryNow)
            try check(!startReminders.contains { $0.id.hasSuffix(":entry-start") } && startReminders.contains { $0.id.hasSuffix(":entry-open") }, "turning off the before-start notice keeps only the at-start one")
            try check(giriLeadText(120) == "2時間" && giriLeadText(1440) == "1日" && giriLeadText(45) == "45分", "lead times read as days, hours or minutes")

            let trashDirectory = temp.appendingPathComponent("trash", isDirectory: true)
            let trashStore = GiriStore(directory: trashDirectory)
            var doomed = GiriEvent(title: "消す会"); doomed.eventFormat = .live
            try trashStore.saveEvent(doomed)
            var linkedNote = ThoughtNote(title: "消す会のお題", kind: .answers); linkedNote.eventId = doomed.id
            try trashStore.saveNote(linkedNote)
            let emptyTrashJSON = try JSONSerialization.jsonObject(with: trashStore.exportBackup()) as? [String: Any] ?? [:]
            try check(emptyTrashJSON["deletedEvents"] == nil, "documents without deleted meetings keep the older JSON shape")
            let deletedAt = entryNow
            try trashStore.deleteEvent(doomed.id, keepsInTrash: true, now: deletedAt)
            try check(trashStore.events.isEmpty && trashStore.document.deletedEvents.count == 1 && trashStore.notes[0].eventId == nil, "deleting keeps the meeting in recently deleted and unlinks its prompts")
            try check(giriDeletedEventRemainingDays(trashStore.document.deletedEvents[0], now: deletedAt.addingTimeInterval(86400)) == 29, "recently deleted meetings stay 30 days")
            try check(giriDeletedEventRemainingDays(trashStore.document.deletedEvents[0], now: deletedAt.addingTimeInterval(31 * 86400)) == 0, "expired meetings are no longer listed")
            let reopenedTrash = GiriStore(directory: trashDirectory)
            try check(reopenedTrash.document.deletedEvents.first?.event.title == "消す会", "recently deleted meetings survive restart")
            try reopenedTrash.restoreDeletedEvent(doomed.id)
            try check(reopenedTrash.events.map(\.id) == [doomed.id] && reopenedTrash.notes[0].eventId == doomed.id && reopenedTrash.document.deletedEvents.isEmpty, "restoring brings back the meeting and relinks its prompts")
            try reopenedTrash.deleteEvent(doomed.id, keepsInTrash: true, now: deletedAt)
            var other = GiriEvent(title: "あとで消す会"); other.eventFormat = .live
            try reopenedTrash.saveEvent(other)
            try reopenedTrash.deleteEvent(other.id, keepsInTrash: true, now: deletedAt.addingTimeInterval(31 * 86400))
            try check(reopenedTrash.document.deletedEvents.map(\.event.title) == ["あとで消す会"], "a later delete purges meetings older than 30 days")
            try reopenedTrash.purgeDeletedEvents()
            try check(reopenedTrash.document.deletedEvents.isEmpty, "recently deleted meetings can be emptied")
        }

        // 0.20 answers are edited in the posting field, including the answerer of others' answers.
        do {
            let prompt = ThoughtNote(title: "編集するお題", kind: .answers)
            guard let withOwn = giriNoteAddingAnswer(prompt, text: "最初の回答"),
                  let withOther = giriNoteAddingOtherAnswer(withOwn, answerer: "はるか", text: "ツボ") else { throw NSError(domain: "answers", code: 1) }
            let ownID = withOther.ownAnswerRecords[0].id
            let otherID = withOther.otherAnswerRecords[0].id
            let editedOwn = giriNoteEditingAnswer(withOther, id: ownID, text: "直した回答", answerer: "だれか")
            try check(editedOwn.ownAnswerRecords.map(\.text) == ["直した回答"] && editedOwn.ownAnswerRecords[0].isOwn, "editing one's own answer never gives it an answerer")
            let editedOther = giriNoteEditingAnswer(editedOwn, id: otherID, text: "直したツボ", answerer: "あおい")
            try check(editedOther.otherAnswerRecords.first?.answerer == "あおい" && editedOther.otherAnswerRecords.first?.text == "直したツボ", "others' answers can change text and answerer")
            let blank = giriNoteEditingAnswer(editedOther, id: otherID, text: " ", answerer: " ")
            try check(blank.otherAnswerRecords.first?.answerer == "あおい" && blank.otherAnswerRecords.first?.text == "直したツボ", "blank edits keep the answer and answerer")
        }

        // 0.23 notification kinds, history order, rules and the top-N season average.
        do {
            let base = GiriDates.parse("2026-11-20T00:00:00Z") ?? Date()
            func hour(_ value: Double) -> Date { base.addingTimeInterval(value * 3600) }
            let oldPreferences = try JSONDecoder().decode(AppPreferences.self, from: Data(#"{"reminderMinutes":30}"#.utf8))
            try check(oldPreferences.dayNotify && oldPreferences.beforeNotify && oldPreferences.beforeBase == "start" && oldPreferences.beforeMinutes == nil
                      && oldPreferences.deadlineBeforeNotify && oldPreferences.deadlineLeadMinutes == nil && !oldPreferences.deadlineAtNotify,
                      "older preferences decode the notification kinds with the previous behaviour")
            var preferences = AppPreferences(notificationsEnabled: true)
            preferences.reminderMinutes = 30
            preferences.reminderHour = 9; preferences.reminderMinute = 0
            var live = GiriEvent(title: "生の会"); live.eventFormat = .live
            live.eventDate = Calendar.current.startOfDay(for: hour(48)); live.startsAt = Calendar.current.date(bySettingHour: 19, minute: 0, second: 0, of: hour(48))
            live.opensAt = live.startsAt?.addingTimeInterval(-1800)
            live.endsAt = live.startsAt?.addingTimeInterval(7200)
            live.venue = "市民会館"; live.venueRoom = " 第2会議室 "
            let liveReminders = planNativeReminders(events: [live], preferences: preferences, now: base)
            try check(liveReminders.contains { $0.id.hasSuffix(":start") && $0.date == live.startsAt?.addingTimeInterval(-1800) }, "the before-meeting notice uses the start by default")
            try check(liveReminders.contains { $0.id.hasSuffix(":day") && Calendar.current.component(.hour, from: $0.date) == 9 }, "the day notice is sent on the meeting day even with a start time")
            try check(liveReminders.contains { $0.id == live.id + ":day" && $0.subtitle == "本日の大喜利　開場18:30 開始19:00" }
                      && liveReminders.contains { $0.subtitle == "開始30分前　開場18:30 開始19:00" },
                      "both notices put the real doors and start times ahead of the event name")
            try check(liveReminders.allSatisfy { $0.title == "GiriStair" && $0.eventID == live.id && $0.body == "生の会 / 市民会館 第2会議室\n終了21:00" },
                      "meeting notices include the name, venue, room and end time")
            var openFirst = preferences; openFirst.beforeBase = "open"; openFirst.beforeMinutes = 15; openFirst.dayNotify = false
            let openReminders = planNativeReminders(events: [live], preferences: openFirst, now: base)
            try check(openReminders.count == 1 && openReminders[0].date == live.opensAt?.addingTimeInterval(-900)
                      && openReminders[0].subtitle == "開場15分前　開場18:30 開始19:00", "the before-meeting notice can count from the doors opening")
            var shortMeeting = GiriEvent(title: "短考の会"); shortMeeting.eventFormat = .onlineShort; shortMeeting.eventDate = live.eventDate
            let timeUnknown = planNativeReminders(events: [shortMeeting], preferences: preferences, now: base)
            try check(timeUnknown.count == 1 && timeUnknown[0].subtitle == "本日の大喜利　時刻未定" && timeUnknown[0].body == shortMeeting.title,
                      "a date alone never shows midnight or an empty venue")
            shortMeeting.startsAt = shortMeeting.eventDate?.addingTimeInterval(300)
            let previousNight = planNativeReminders(events: [shortMeeting], preferences: openFirst, now: base)
            try check(previousNight.first?.subtitle == "開始15分前　開始" + GiriDateText.monthDay(shortMeeting.startsAt) + " 0:05",
                      "without doors the notice uses the start and identifies the day across midnight")
            var long = GiriEvent(title: "長考"); long.eventFormat = .onlineLong
            var longRound = EventRound(id: "long-round"); longRound.submissionEnd = hour(24); longRound.votingEnd = hour(72)
            long.meetingType = .tournament; longRound.name = "予選"; longRound.promptNumber = 2
            long.affiliation = "1部"; long.block = "A組"; longRound.block = "A組"
            long.rounds = [longRound]
            var deadlines = preferences; deadlines.deadlineLeadMinutes = 120; deadlines.deadlineAtNotify = true
            let longReminders = planNativeReminders(events: [long], preferences: deadlines, now: base)
            try check(longReminders.contains { $0.id.hasSuffix("submission") && $0.date == hour(22) } && longReminders.contains { $0.id.hasSuffix("submission-at") && $0.date == hour(24) }
                      && longReminders.contains { $0.id.hasSuffix("voting-at") && $0.date == hour(72) }, "long-think deadlines have separate before and on-time notices")
            try check(longReminders.count == 4 && longReminders.allSatisfy {
                let deadline = $0.subtitle.hasPrefix("投稿締切") ? hour(24) : hour(72)
                return $0.body == GiriDateText.dateTime(deadline) + "\n長考\n予選・2回目・1部・A組"
            }, "advance and exact notices show each deadline and preserve the stage, prompt, affiliation and block")
            var onlyAt = deadlines; onlyAt.deadlineBeforeNotify = false
            try check(!planNativeReminders(events: [long], preferences: onlyAt, now: base).contains { $0.id.hasSuffix(":submission") || $0.id.hasSuffix(":voting") }, "the before-deadline notice can be turned off alone")

            var older = ThoughtNote(id: "older", title: "古いお題", kind: .answers); older.answerRecords = [AnswerRecord(text: "a", isSubmitted: true, placement: 3, points: 50, voterCount: 100)]
            var newer = ThoughtNote(id: "newer", title: "新しいお題", kind: .answers); newer.answerRecords = [AnswerRecord(text: "b", isSubmitted: true, placement: 1, points: 20, voterCount: 100)]
            var unranked = ThoughtNote(id: "unranked", title: "記録なし", kind: .answers); unranked.answerRecords = [AnswerRecord(text: "c", isSubmitted: true)]
            let dates: [String: Date] = ["older": hour(0), "newer": hour(10), "unranked": hour(5)]
            func order(_ value: GiriThoughtHistoryOrder) -> [String] { giriSortedThoughtHistory([older, newer, unranked], order: value) { dates[$0.id] ?? .distantPast }.map(\.id) }
            try check(order(.newest) == ["newer", "unranked", "older"] && order(.oldest) == ["older", "unranked", "newer"], "history sorts by date both ways")
            try check(order(.rank) == ["newer", "older", "unranked"] && order(.voteRate) == ["older", "newer", "unranked"], "history sorts by best rank and vote rate with unrecorded prompts last")

            // Rules: JSON shape, applying to a site, playoff plans and the top-N average.
            let plainDocument = GiriDocument()
            let plainJSON = try JSONSerialization.jsonObject(with: GiriJSON.encode(plainDocument)) as? [String: Any] ?? [:]
            try check(plainJSON["rules"] == nil, "documents without rules keep the older JSON shape")
            let plainSite = try JSONSerialization.jsonObject(with: JSONEncoder().encode(OnlineSite(name: "サイト"))) as? [String: Any] ?? [:]
            try check(plainSite["seasonRuleIDs"] == nil, "sites without rules keep the older JSON shape")
            let plainEvent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(GiriEvent(title: "会"))) as? [String: Any] ?? [:]
            try check(plainEvent["ruleID"] == nil, "events without a rule keep the older JSON shape")

            var rule = GiriRule(name: "規定8回答", kind: .online)
            rule.scoring = .topRequired; rule.requiredAnswerCount = 2
            rule.submissionDays = 7; rule.votingDays = 3; rule.nextPrompt = SiteNextPromptTiming.withVoting.rawValue
            rule.regularCycleCount = 4; rule.leagues = ["1部", "2部"]
            rule.specialPlans = [GiriRuleSpecialPlan(kind: .playoff, title: "プレーオフ", startOffsetDays: 2, submissionDays: 3, votingDays: 2, count: 2)]
            try check(try JSONDecoder().decode(GiriRule.self, from: JSONEncoder().encode(rule)) == rule, "rules roundtrip")
            let anchor = base
            var site = OnlineSite(id: "rule-site", name: "ルールのサイト", recurrence: .weekly)
            site.submissionDays = 5; site.votingDays = 5
            site.cycleSettings = SiteCycleSettings(pattern: .overlapping, anchorStart: anchor, intervalDays: 5, anchorCycleNumber: 1)
            site.cycleSettings?.seasonID = "season-a"
            giriApplyRule(rule, to: &site)
            try check(site.submissionDays == 7 && site.votingDays == 3 && site.cycleSettings?.intervalDays == 7 && site.cycleSettings?.regularCycleCount == 4
                      && site.hasAffiliations && site.cycleSettings?.leagues == ["1部", "2部"] && site.ruleID(forSeason: "season-a") == rule.id, "a rule fills the schedule, count and leagues and is linked to the season")
            let lastEnd = siteSeasonLastCycleEnd(site)
            let plans = (site.cycleSettings?.specialPeriods ?? []).filter { $0.id.hasPrefix("rule-plan:") }
            try check(lastEnd != nil && plans.count == 2 && plans[0].round.submissionStart == lastEnd.map { addCalendarDays($0, 2) }
                      && plans[1].round.submissionStart == plans[0].round.submissionEnd && plans[0].kind == .playoff, "playoffs are scheduled from the last regular round's vote end")
            giriApplyRule(rule, to: &site)
            try check((site.cycleSettings?.specialPeriods ?? []).filter { $0.id.hasPrefix("rule-plan:") }.count == 2, "applying a rule again replaces its generated periods")

            var event = GiriEvent(id: "rule-event", title: "規定のある回"); event.eventFormat = .onlineLong
            event.onlineSiteId = site.id; event.siteSeasonID = "season-a"
            var note = ThoughtNote(id: "rule-note", title: "お題", kind: .answers); note.eventId = event.id
            note.answerRecords = [AnswerRecord(text: "高い", isSubmitted: true, points: 80, voterCount: 100), AnswerRecord(text: "低い", isSubmitted: true, points: 10, voterCount: 100),
                                  AnswerRecord(text: "中", isSubmitted: true, points: 40, voterCount: 100)]
            note.usesAnswerRecords = true
            let all = giriSeasonTotals(siteID: site.id, seasonID: "season-a", seasonName: "", events: [event], notes: [note])
            let top = giriSeasonTotals(siteID: site.id, seasonID: "season-a", seasonName: "", events: [event], notes: [note], requiredAnswerCount: 2)
            try check(all.averageVoteRate.map { abs($0 - 130.0 / 3.0) < 0.001 } == true && top.averageVoteRate == 60 && top.countedSampleCount == 2 && top.droppedLowerSamples,
                      "with a required answer count only the highest rates are averaged")
            let short = giriSeasonTotals(siteID: site.id, seasonID: "season-a", seasonName: "", events: [event], notes: [note], requiredAnswerCount: 5)
            try check(short.averageVoteRate == all.averageVoteRate && !short.droppedLowerSamples, "below the required count every answer is averaged")
            // 内訳：平均の元にした回答をすべて残し、上位に入らなかった回答は「平均に入れていない」にする。
            let countedTexts = top.samples.filter(\.counted).compactMap { sample in note.answerRecords.first { $0.id == sample.answerID }?.text }
            try check(top.samples.count == 3 && top.samples.filter(\.counted).count == top.countedSampleCount && Set(countedTexts) == ["高い", "中"]
                      && top.samples.allSatisfy { $0.noteID == note.id && $0.eventID == event.id && $0.isAnswer },
                      "the breakdown keeps every sample and marks the ones left out of the top average")
            try check(all.samples.count == 3 && all.samples.allSatisfy(\.counted) && all.countedSampleCount == 3, "without a required count every sample is counted")

            let ruleDirectory = temp.appendingPathComponent("rules", isDirectory: true)
            let ruleStore = GiriStore(directory: ruleDirectory)
            try ruleStore.saveRule(rule)
            var storedSite = OnlineSite(id: "stored-rule-site", name: "保存するサイト", recurrence: .weekly)
            storedSite.cycleSettings = SiteCycleSettings(pattern: .overlapping, anchorStart: anchor, intervalDays: 7, anchorCycleNumber: 1)
            storedSite.cycleSettings?.seasonID = "first"; storedSite.cycleSettings?.seasonNumber = 1
            try ruleStore.saveOnlineSite(storedSite)
            try ruleStore.setSiteSeasonRule(storedSite.id, ruleID: rule.id)
            try ruleStore.startNextSiteSeason(storedSite.id, firstDeadline: addCalendarDays(anchor, 60), ruleID: nil)
            let nextSeasonSite = ruleStore.onlineSiteById(storedSite.id)
            let nextSeasonID = nextSeasonSite?.cycleSettings?.seasonID
            try check(nextSeasonID != "first" && nextSeasonSite?.ruleID(forSeason: nextSeasonID) == rule.id && nextSeasonSite?.ruleID(forSeason: "first") == rule.id,
                      "a new season keeps the previous season's rule unless another is chosen")
            try check(nextSeasonSite?.cycleSettings?.specialPeriods.contains { $0.id.hasPrefix("rule-plan:") } == true, "a new season with a rule gets its playoff schedule")

            // 0.37：ルールの写し。ルール一覧の内容を直しても、適用した大会・シーズンは選んだ時の内容のまま（反映を選んだ時だけ変わる）。
            try check(nextSeasonSite?.seasonRules["first"]?.name == rule.name && nextSeasonSite?.seasonRules[giriSeasonRuleKey(nextSeasonID)]?.id == rule.id,
                      "each season keeps a copy of the rule it used")
            var copiedRule = GiriRule(); copiedRule.id = "snapshot-live-rule"; copiedRule.name = "写しの確認"; copiedRule.kind = .live; copiedRule.scope = .tournament; copiedRule.judging = "印象審査"
            try ruleStore.saveRule(copiedRule)
            var snapshotEvent = GiriEvent(id: "snapshot-event", title: "写しの大会"); snapshotEvent.eventFormat = .live; snapshotEvent.meetingType = .tournament
            giriApplyRule(copiedRule, to: &snapshotEvent)
            try check(snapshotEvent.ruleID == copiedRule.id && snapshotEvent.appliedRule?.judging == "印象審査", "applying a rule to a tournament keeps a copy of it")
            var legacyRuleEvent = GiriEvent(id: "legacy-rule-event", title: "写しのない大会"); legacyRuleEvent.eventFormat = .live; legacyRuleEvent.meetingType = .tournament
            legacyRuleEvent.ruleID = copiedRule.id
            try ruleStore.saveEvent(snapshotEvent)
            try check(ruleStore.events.first { $0.id == legacyRuleEvent.id } == nil && ruleStore.appliedRule(for: legacyRuleEvent)?.judging == "印象審査",
                      "an older record without a copy reads the rule list")
            try ruleStore.saveEvent(legacyRuleEvent)
            try check(ruleStore.events.first { $0.id == legacyRuleEvent.id }?.appliedRule?.id == copiedRule.id, "saving an older record with a rule copies the rule once")
            var editedRule = copiedRule; editedRule.judging = "加点審査"
            try check(!giriRuleContentEquals(copiedRule, editedRule) && giriRuleContentEquals(copiedRule, { () -> GiriRule in var copy = copiedRule; copy.updatedAt = Date.distantPast; return copy }()),
                      "rule content comparison ignores only the update time")
            try check(ruleStore.ruleUsageCount(copiedRule.id) == 2 && ruleStore.ruleUsageCount(copiedRule.id, excludingEventID: snapshotEvent.id) == 1,
                      "rule usage counts tournaments, excluding the one being edited from")
            try ruleStore.saveRule(editedRule)
            let keptEvent = ruleStore.events.first { $0.id == snapshotEvent.id }
            try check(ruleStore.rule(copiedRule.id)?.judging == "加点審査" && keptEvent.flatMap { ruleStore.appliedRule(for: $0) }?.judging == "印象審査",
                      "editing a rule for future use leaves tournaments that used it unchanged")
            try ruleStore.saveRule(editedRule, reflectingToUsers: true)
            try check(ruleStore.events.filter { $0.ruleID == copiedRule.id }.allSatisfy { $0.appliedRule?.judging == "加点審査" },
                      "choosing to reflect the change updates every tournament that uses the rule")
            try ruleStore.deleteRule(copiedRule.id)
            let afterDelete = ruleStore.events.first { $0.id == snapshotEvent.id }
            try check(afterDelete?.ruleID == nil && afterDelete.flatMap { ruleStore.appliedRule(for: $0) }?.judging == "加点審査",
                      "deleting a rule detaches it but tournaments keep the rule they used")
            var siteRuleCopy = OnlineSite(id: "season-rule-copy", name: "写しのサイト", recurrence: .weekly)
            siteRuleCopy.seasonRuleIDs["site"] = rule.id; siteRuleCopy.seasonRules["site"] = copiedRule
            siteRuleCopy.removeSeasonRule(forSeason: nil)
            try check(siteRuleCopy.seasonRuleIDs.isEmpty && siteRuleCopy.seasonRules.isEmpty, "removing a season rule removes its copy too")
            siteRuleCopy.seasonRuleIDs["site"] = rule.id; siteRuleCopy.seasonRules["site"] = rule
            siteRuleCopy.moveSeasonRule(from: "site", to: "season-x")
            try check(siteRuleCopy.seasonRuleIDs == ["season-x": rule.id] && siteRuleCopy.seasonRules["season-x"]?.id == rule.id && siteRuleCopy.seasonRules["site"] == nil,
                      "moving a season rule moves its copy too")
            let roundTrip = try GiriJSON.decode(GiriJSON.encode(ruleStore.document))
            try check(roundTrip.events.first { $0.id == snapshotEvent.id }?.appliedRule?.judging == "加点審査"
                      && roundTrip.onlineSites.first { $0.id == storedSite.id }?.seasonRules["first"]?.id == rule.id,
                      "rule copies survive saving and loading")

            // 0.30: every new season confirms its schedule; the confirmed values win over the previous season and the rule.
            var seasonal = OnlineSite(id: "season-check", name: "シーズンのサイト", recurrence: .weekly)
            seasonal.submissionDays = 7; seasonal.votingDays = 3
            seasonal.cycleSettings = SiteCycleSettings(pattern: .overlapping, anchorStart: anchor, intervalDays: 7, anchorCycleNumber: 1)
            seasonal.cycleSettings?.seasonID = "s1"; seasonal.cycleSettings?.seasonNumber = 1; seasonal.cycleSettings?.regularCycleCount = 8
            let firstDeadline = addCalendarDays(anchor, 80)
            let carried = siteSeasonSchedule(seasonal, rule: nil, firstDeadline: firstDeadline)
            try check(carried.submissionDays == 7 && carried.votingDays == 3 && carried.timing == .withVoting && carried.regularCycleCount == 8
                      && carried.firstStart() == addCalendarDays(anchor, 73), "the next season starts from the previous season's schedule")
            let fromRule = siteSeasonSchedule(seasonal, rule: rule, firstDeadline: firstDeadline)
            try check(fromRule.submissionDays == 7 && fromRule.votingDays == 3 && fromRule.regularCycleCount == 4, "choosing a rule fills the season's schedule from it")
            var adjusted = carried
            adjusted.submissionDays = 5; adjusted.votingDays = 2; adjusted.timing = .afterVoting; adjusted.regularCycleCount = 6
            let started = siteStartingNextSeason(seasonal, schedule: adjusted, rule: nil)
            try check(started.submissionDays == 5 && started.votingDays == 2 && started.cycleSettings?.pattern == .alternating && started.cycleSettings?.intervalDays == 7
                      && started.cycleSettings?.anchorStart == addCalendarDays(anchor, 75) && started.cycleSettings?.seasonStart == addCalendarDays(anchor, 75)
                      && started.cycleSettings?.seasonNumber == 2 && started.cycleSettings?.seasonID != "s1" && started.cycleSettings?.anchorCycleNumber == 1
                      && started.cycleSettings?.regularCycleCount == 6, "the confirmed start, days, timing and count are used for the new season")
            try check(siteSeasonLastCycleEnd(started) == addCalendarDays(anchor, 75 + 5 * 7 + 7), "the last round follows the confirmed schedule")
            var ruled = fromRule; ruled.submissionDays = 6
            let startedWithRule = siteStartingNextSeason(seasonal, schedule: ruled, rule: rule)
            try check(startedWithRule.submissionDays == 6 && startedWithRule.ruleID(forSeason: startedWithRule.cycleSettings?.seasonID) == rule.id
                      && startedWithRule.cycleSettings?.leagues == ["1部", "2部"]
                      && startedWithRule.cycleSettings?.specialPeriods.filter({ $0.id.hasPrefix("rule-plan:") }).first?.round.submissionStart
                         == siteSeasonLastCycleEnd(startedWithRule).map { addCalendarDays($0, 2) }, "a rule still brings leagues and playoffs while the confirmed days win")
            var irregular = carried; irregular.timing = .irregular
            let startedIrregular = siteStartingNextSeason(seasonal, schedule: irregular, rule: nil)
            try check(startedIrregular.recurrence == .irregular && startedIrregular.cycleSettings?.regularCycleCount == nil
                      && startedIrregular.cycleSettings?.specialPeriods.filter({ $0.kind == .regular }).map(\.round.submissionEnd) == [firstDeadline],
                      "an irregular season starts with its first round")
            try ruleStore.saveOnlineSite(seasonal)
            try ruleStore.startNextSiteSeason(seasonal.id, schedule: adjusted, ruleID: nil)
            let storedSeasonal = ruleStore.onlineSiteById(seasonal.id)
            try check(storedSeasonal?.cycleSettings?.seasonNumber == 2 && storedSeasonal?.submissionDays == 5 && storedSeasonal?.cycleSettings?.regularCycleCount == 6
                      && storedSeasonal?.ruleHistory.isEmpty == false, "starting a confirmed season saves it and keeps the previous season's schedule")
            let reopenedRules = GiriStore(directory: ruleDirectory)
            try check(reopenedRules.rules == ruleStore.rules && reopenedRules.onlineSiteById(storedSite.id)?.seasonRuleIDs == nextSeasonSite?.seasonRuleIDs, "rules and season links survive restart")
            try reopenedRules.deleteRule(rule.id)
            try check(reopenedRules.rules.isEmpty && reopenedRules.onlineSiteById(storedSite.id)?.seasonRuleIDs.isEmpty == true, "deleting a rule unlinks it from seasons")

            var tournament = GiriEvent(title: "生の大会"); tournament.eventFormat = .live; tournament.meetingType = .tournament
            var qualifier = ResultStage(); qualifier.name = "予選"; qualifier.kind = .qualifier; qualifier.lineup = "横並び5人"; qualifier.promptCount = 3; qualifier.advanceCount = 2
            tournament.tournamentResult = TournamentResult(stages: [qualifier]); tournament.judging = "拍手"; tournament.knockout = false
            let liveRule = giriRule(from: tournament)
            try check(liveRule.kind == .live && liveRule.stages.count == 1 && liveRule.stages[0].stageKind == .qualifier && liveRule.judging == "拍手", "a live tournament's form becomes a rule")
            var nextTournament = GiriEvent(title: "次の大会"); nextTournament.eventFormat = .live; nextTournament.meetingType = .tournament
            giriApplyRule(liveRule, to: &nextTournament)
            let stages = giriRuleStageResults(liveRule)
            try check(nextTournament.ruleID == liveRule.id && nextTournament.judging == "拍手" && stages.count == 1 && stages[0].name == "予選" && stages[0].advanceCount == 2 && stages[0].placement == nil,
                      "a live rule fills the tournament and its stages without results")
            try check(giriSeasonRuleKey(nil) == "site" && giriSeasonRuleKey(" ") == "site", "sites without seasons keep one rule")
        }

        // 0.24 kumite order, rule templates, duplication and the tournament flow.
        do {
            var kumite = GiriEvent(title: "組手の出順"); kumite.eventFormat = .live; kumite.isKumite = true; kumite.isProject = true
            kumite.kumiteMains = ["主役"]
            kumite.participants = ["相手A", "主役", "相手B", "相手C", "相手A"]
            try check(kumite.kumiteBoutSize == 1 && kumite.kumiteOpponents == ["相手A", "相手B", "相手C"], "opponents exclude the main and duplicates")
            kumite.kumiteBouts = [KumiteBout(id: "bout-c", opponents: ["相手C"], outcome: "win", memo: "メモ")]
            try check(kumite.kumiteOpponentOrder == ["相手C", "相手A", "相手B"], "recorded bouts come first in the running order")
            let single = giriKumiteBouts(order: ["相手C", "相手A", "相手B"], size: 1, outcomes: [playerSearchKey("相手C"): "win", playerSearchKey("相手B"): "lose"], previous: kumite.kumiteBouts)
            try check(single.map(\.opponents) == [["相手C"], ["相手A"], ["相手B"]] && single[0].id == "bout-c" && single[0].memo == "メモ" && single.map(\.outcome) == ["win", "", "lose"],
                      "one opponent per bout keeps each result with its opponent")
            let tag = giriKumiteBouts(order: ["a", "b", "c", "d", "e"], size: 2, outcomes: [playerSearchKey("c"): "draw"], previous: [])
            try check(tag.map(\.opponents) == [["a", "b"], ["c", "d"], ["e"]] && tag[1].outcome == "draw" && giriKumiteRecord(tag).text == "0勝0敗1分", "tag kumite pairs opponents by the number of mains")
            var tagEvent = kumite; tagEvent.kumiteMains = ["主役", "相棒", " "]
            try check(tagEvent.kumiteBoutSize == 2, "the bout size follows the number of mains")

            try check(giriInferredStageKind("敗者復活戦") == .repechage && StageKind.repechage.depth == nil, "repechage is its own stage kind without a depth")
            try check(Set(giriRuleTemplates.map(\.id)).count == giriRuleTemplates.count && giriRuleTemplates.allSatisfy { (try? $0.validate()) != nil }
                      && giriRuleTemplates.contains { $0.kind == .online } && giriRuleTemplates.contains { $0.kind == .live }, "rule templates are valid for both kinds")
            let template = giriRuleTemplates.first { $0.stages.count >= 2 } ?? GiriRule()
            let fromTemplate = giriRuleFromTemplate(template)
            try check(fromTemplate.id != template.id && fromTemplate.name == template.name && fromTemplate.stages.map(\.name) == template.stages.map(\.name)
                      && Set(fromTemplate.stages.map(\.id)).isDisjoint(with: template.stages.map(\.id)), "a template becomes a new rule with new IDs")
            let copy = fromTemplate.duplicated()
            try check(copy.id != fromTemplate.id && copy.name.hasSuffix("のコピー") && copy.kind == fromTemplate.kind, "rules can be duplicated")
            var withAdvance = GiriRule(name: "勝ち抜け"); withAdvance.advanceCount = 12
            try check(try JSONDecoder().decode(GiriRule.self, from: JSONEncoder().encode(withAdvance)).advanceCount == 12, "the advancing count roundtrips")
            var olderRuleJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(withAdvance)) as? [String: Any] ?? [:]
            olderRuleJSON.removeValue(forKey: "advanceCount")
            try check(try JSONDecoder().decode(GiriRule.self, from: JSONSerialization.data(withJSONObject: olderRuleJSON)).advanceCount == nil, "older rules decode without an advancing count")

            func names(_ stages: [GiriRuleStage]) -> [String] { stages.map(\.name) }
            var flow = [giriRuleStage(.qualifier), giriRuleStage(.final)]
            flow = giriRuleInsertingStage(giriRuleStage(.main), into: flow)
            try check(names(flow) == ["予選", "本戦", "決勝"], "a main stage goes before the final")
            flow = giriRuleInsertingStage(giriRuleStage(.semifinal), into: flow)
            try check(names(flow) == ["予選", "本戦", "準決勝", "決勝"], "a semifinal goes after the main stage and before the final")
            flow = giriRuleInsertingStage(giriRuleStage(.repechage, name: "敗者復活戦"), into: flow)
            try check(names(flow) == ["予選", "本戦", "準決勝", "敗者復活戦", "決勝"], "repechage goes just before the final")
            flow = giriRuleInsertingStage(giriRuleStage(.qualifier, name: "予選2"), into: flow)
            try check(names(flow).firstIndex(of: "予選2") == 1, "another qualifier goes after the first qualifier")
            var hybrid = GiriEvent(title: "スプシの大会"); hybrid.eventFormat = .hybrid; hybrid.meetingType = .tournament
            var knockoutRule = GiriRule(name: "トーナメント", kind: .live); knockoutRule.knockout = true
            giriApplyRule(knockoutRule, to: &hybrid)
            try check(hybrid.ruleID == knockoutRule.id && !hybrid.knockout, "spreadsheet tournaments share live rules without the one-on-one format")
        }

        // 0.25 OCR columns by left edge and listed counts, tournament boards, side results.
        do {
            func line(_ text: String, x: Double, y: Double, left: Double) -> GiriOCRLine { GiriOCRLine(text: text, midX: x, midY: y, height: 0.01, minX: left) }
            // 参加者の列（左端0.05）に、長い名前と「？」のアイコンの人。中央は興味ありの見出しに近いが、左端は参加者の列。
            let columns = [line("参加者（3人）", x: 0.18, y: 0.10, left: 0.05), line("興味あり（1人）", x: 0.47, y: 0.10, left: 0.36),
                           line("はるか", x: 0.12, y: 0.15, left: 0.06), line("?とても長い名前の参加者さん", x: 0.36, y: 0.20, left: 0.05),
                           line("みどり", x: 0.12, y: 0.25, left: 0.06), line("見学さん", x: 0.45, y: 0.15, left: 0.37)]
            let read = giriParticipantCandidates(lines: columns, known: [])
            try check(read.first { $0.name == "とても長い名前の参加者さん" }?.section == .participants && read.first { $0.name == "見学さん" }?.section == .interested,
                      "a long name with a question-mark icon stays in the participants column")
            try check(giriListedParticipantCount(["イベント", "参加者（30人／定員30人）"]) == 30 && giriListedParticipantCount(["参加者", "12人)"]) == 12
                      && giriListedParticipantCount(["興味あり（3人）"]) == nil, "the participant count written on the page is read")

            let members = ["a", "b", "c", "d", "e", "f", "g"]
            let blocks = giriBoardBlocks(members: members, size: 3)
            try check(blocks.map(\.members) == [["a", "b", "c"], ["d", "e", "f"], ["g"]] && blocks.map(\.name) == ["Aブロック", "Bブロック", "Cブロック"], "members are split into blocks in order")
            try check(giriBoardBlocks(members: ["a", "b", "c", "d"], size: 2).map(\.name) == ["第1試合", "第2試合"], "two-person blocks are named as matches")
            var first = blocks[0]; first.winners = ["b"]
            var board = GiriStageBoard(id: "stage-1", blocks: [first, blocks[1], blocks[2]])
            var rows = giriBoardRows(board.blocks)
            // b を Bブロックの先頭へ、d を Aブロックへ入れ替える。
            rows.removeAll { $0 == .member("b") }
            if let header = rows.firstIndex(of: .header(blocks[1].id)) { rows.insert(.member("b"), at: header + 1) }
            rows.removeAll { $0 == .member("d") }
            if let header = rows.firstIndex(of: .header(blocks[0].id)) { rows.insert(.member("d"), at: header + 1) }
            board.blocks = giriBoardBlocks(rows: rows, previous: board.blocks)
            try check(board.blocks[0].members == ["d", "a", "c"] && board.blocks[1].members == ["b", "e", "f"] && board.blocks[0].winners.isEmpty && board.blocks[1].winners.isEmpty,
                      "moving people between blocks keeps the order and drops winners who left the block")
            board.blocks[0] = giriBoardTogglingWinner(board.blocks[0], name: "a")
            board.blocks[1] = giriBoardTogglingWinner(board.blocks[1], name: "f")
            board.blocks[1] = giriBoardTogglingWinner(board.blocks[1], name: "b")
            try check(giriBoardWinners(board) == ["a", "b", "f"], "winners follow the block order")
            var match = GiriBoardBlock(name: "第1試合", members: ["x", "y"])
            match = giriBoardTogglingWinner(match, name: "x")
            match = giriBoardTogglingWinner(match, name: "y")
            try check(match.winners == ["y"], "a match keeps only one winner")
            try check(giriBoardHeader("Aブロック") == "Aブロック" && giriBoardHeader("Ｂ ブロック：") == "Bブロック" && giriBoardHeader("第2試合") == "第2試合"
                      && giriBoardHeader("グループC") == "グループC" && giriBoardHeader("ブロック") == nil && giriBoardHeader("参加者") == nil, "block headers are recognized")
            let image = [line("Aブロック", x: 0.2, y: 0.1, left: 0.1), line("Bブロック", x: 0.7, y: 0.1, left: 0.6),
                         line("はるか", x: 0.2, y: 0.15, left: 0.1), line("みどり", x: 0.7, y: 0.15, left: 0.6),
                         line("あおい", x: 0.2, y: 0.2, left: 0.1), line("そら", x: 0.7, y: 0.2, left: 0.6)]
            let fromImage = giriBoardBlocks(lines: image, known: [], size: 4)
            try check(fromImage.map(\.name) == ["Aブロック", "Bブロック"] && fromImage.map(\.members) == [["はるか", "あおい"], ["みどり", "そら"]], "a block sheet image is read into blocks by column")
            let noHeaders = giriBoardBlocks(lines: [line("いち", x: 0.2, y: 0.1, left: 0.1), line("に", x: 0.2, y: 0.2, left: 0.1), line("さん", x: 0.2, y: 0.3, left: 0.1), line("よん", x: 0.2, y: 0.4, left: 0.1)], known: [], size: 2)
            try check(noHeaders.map(\.members) == [["いち", "に"], ["さん", "よん"]], "a bracket without headers is split into matches in order")

            var stage = ResultStage(); stage.name = "予選"; stage.laps = [StageLap()]
            let selfBoard = GiriStageBoard(id: stage.id, blocks: [GiriBoardBlock(name: "Aブロック", members: ["わたし", "はるか", "みどり"], winners: ["わたし"])])
            let applied = giriApplyingBoard(selfBoard, to: stage) { $0 == "わたし" }
            try check(applied.laps[0].group == "Aブロック" && applied.laps[0].opponents == ["はるか", "みどり"] && applied.outcome == .advanced, "the board fills one's block, opponents and advancement")
            var finalStage = ResultStage(); finalStage.name = "決勝"
            let finalBoard = GiriStageBoard(id: finalStage.id, blocks: [GiriBoardBlock(name: "決勝", members: ["わたし", "はるか"], winners: ["はるか"])])
            try check(giriApplyingBoard(finalBoard, to: finalStage) { $0 == "わたし" }.outcome == .runnerUp, "losing a final match is runner-up")
            var manual = stage; manual.outcome = .other
            try check(giriApplyingBoard(selfBoard, to: manual) { $0 == "わたし" }.outcome == .other, "a manual result is kept")

            var plain = GiriEvent(title: "組み合わせのない会")
            let plainJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(plain)) as? [String: Any] ?? [:]
            try check(plainJSON["stageBoards"] == nil && plainJSON["sideResults"] == nil, "events without boards or side results keep the older JSON shape")
            plain.stageBoards = [board]
            plain.sideResults = [GiriSideResult(kind: "tournament", title: "ミニトナメ", result: "優勝", members: ["はるか"])]
            let roundtrip = try JSONDecoder().decode(GiriEvent.self, from: JSONEncoder().encode(plain))
            try check(roundtrip.stageBoards == plain.stageBoards && roundtrip.sideResults == plain.sideResults && roundtrip.sideResults[0].kindTitle == "ミニトナメ", "boards and side results roundtrip")
        }

        // 0.38 大会全体の記録（組み合わせの点・結果）・通過の条件・ルールの段階の ID（架空の名前だけ）。
        do {
            func keys(_ value: some Encodable) throws -> Set<String> {
                Set((try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any] ?? [:]).keys)
            }
            // 以前の版の組み合わせ・段階・ルールの段階はそのまま読め、新しいキーを書かない。
            let legacyBlock = try JSONDecoder().decode(GiriBoardBlock.self, from: Data(#"{"id":"b1","name":"Aブロック","members":["いぬ","ねこ"],"winners":["いぬ"]}"#.utf8))
            try check(legacyBlock.entries.isEmpty && legacyBlock.roundID == nil && legacyBlock.winners == ["いぬ"], "an old block reads without points or laps")
            try check(try keys(legacyBlock) == ["id", "name", "members", "winners"], "an old block is written with the same keys")
            try check(try keys(GiriStageBoard(id: "s1", blocks: [legacyBlock])) == ["id", "blocks"], "a board without the automatic mark has no origin key")
            let legacyStage = try JSONDecoder().decode(ResultStage.self, from: Data(#"{"id":"st","name":"予選"}"#.utf8))
            let legacyStageKeys = try keys(legacyStage)
            let plainRuleStageKeys = try keys(GiriRuleStage(name: "予選"))
            try check(legacyStage.ruleStageID == nil && !legacyStageKeys.contains("ruleStageID"), "an old stage has no rule stage link")
            try check(!plainRuleStageKeys.contains("advanceClauses"), "a rule stage without detailed conditions keeps its keys")

            // 往復で同じになる。
            var entry = GiriBoardEntry(name: "いぬ"); entry.points = [3, nil]; entry.total = 9; entry.placement = 1
            entry.result = GiriBoardEntryResult.advanced.rawValue; entry.advanceReason = GiriAdvanceReason.block.rawValue; entry.memo = "めも"
            var lapBlock = legacyBlock; lapBlock.roundID = "lap2"; lapBlock.entries = [entry]
            let autoBoard = GiriStageBoard(id: "s1", blocks: [lapBlock], origin: "auto")
            try check(try JSONDecoder().decode(GiriStageBoard.self, from: JSONEncoder().encode(autoBoard)) == autoBoard, "board points, laps and the automatic mark round-trip")
            var linked = legacyStage; linked.ruleStageID = "rs1"
            try check(try JSONDecoder().decode(ResultStage.self, from: JSONEncoder().encode(linked)) == linked, "the rule stage link round-trips")
            var clauseStage = GiriRuleStage(name: "予選")
            clauseStage.advanceClauses = [GiriAdvanceClause(pick: GiriAdvancePick.top.rawValue, count: 1),
                                          GiriAdvanceClause(scope: GiriAdvanceScope.overall.rawValue, pick: GiriAdvancePick.topFraction.rawValue, fraction: "1/3",
                                                            rounding: "floor", threshold: 5, excludeAlreadyAdvanced: true, destination: "repechage", tieBreak: "再投票")]
            try check(try JSONDecoder().decode(GiriRuleStage.self, from: JSONEncoder().encode(clauseStage)) == clauseStage, "detailed advance conditions round-trip")
            let blankEntryKeys = try keys(GiriBoardEntry(name: "ねこ"))
            try check(blankEntryKeys == ["id", "name"], "an entry writes only what was entered")

            // 合計・組の順位（同点は同じ順位、点が欠けていれば暫定、公式の順位を優先）。
            var pointsOnly = GiriBoardEntry(name: "x"); pointsOnly.points = [3, 4]
            var partial = pointsOnly; partial.points = [3, nil]
            var manualTotal = partial; manualTotal.total = 10
            try check(pointsOnly.effectiveTotal == 7 && partial.effectiveTotal == nil && manualTotal.effectiveTotal == 10, "a total comes from every prompt's points or the typed total")
            func scored(_ name: String, _ total: Double?) -> GiriBoardEntry { var value = GiriBoardEntry(name: name); value.total = total; return value }
            var block = GiriBoardBlock(name: "Aブロック", members: ["あ", "い", "う"])
            block.entries = [scored("あ", 10), scored("い", 12), scored("う", 10)]
            let ranking = giriBoardBlockRanking(block)
            try check(ranking.isComplete && ranking.standings.map(\.name) == ["い", "あ", "う"] && ranking.standings.map(\.rank) == [1, 2, 2], "ties share a rank")
            var missing = block; missing.members.append("え")
            let provisional = giriBoardBlockRanking(missing)
            try check(!provisional.isComplete && provisional.standings.last?.name == "え" && provisional.standings.last?.rank == nil, "a missing score makes the ranking provisional")
            var official = block; official.entries[0].placement = 1
            try check(giriBoardBlockRanking(official).standings.first { $0.name == "あ" }?.isOfficial == true, "an official placement is kept")

            // 例5：各組の上位1人と、それ以外の全体の上位2人が通過。
            var blockA = GiriBoardBlock(name: "A", members: ["a1", "a2", "a3"]); blockA.entries = [scored("a1", 10), scored("a2", 8), scored("a3", 5)]
            var blockB = GiriBoardBlock(name: "B", members: ["b1", "b2", "b3"]); blockB.entries = [scored("b1", 9), scored("b2", 7), scored("b3", 6)]
            let twoBlocks = GiriStageBoard(id: "q", blocks: [blockA, blockB])
            let mixed = [GiriAdvanceClause(pick: GiriAdvancePick.top.rawValue, count: 1),
                         GiriAdvanceClause(scope: GiriAdvanceScope.overall.rawValue, pick: GiriAdvancePick.top.rawValue, count: 2, excludeAlreadyAdvanced: true)]
            let evaluation = giriAdvanceCandidates(twoBlocks, clauses: mixed)
            try check(evaluation.isComplete && evaluation.candidates.filter { $0.result == .advanced }.map(\.name) == ["a1", "b1", "a2", "b2"]
                      && evaluation.candidates.filter { $0.result == .eliminated }.map(\.name).sorted() == ["a3", "b3"]
                      && evaluation.candidate(for: "a2")?.reason == .overall && evaluation.candidate(for: "b1")?.reason == .block,
                      "block winners plus the best of the rest advance")
            try check(giriAdvanceClausesText(mixed) == "各組の上位1人＋それ以外の全体の上位2人", "advance conditions are described in order")
            var ruleWithClauses = GiriRuleStage(name: "予選"); ruleWithClauses.advanceClauses = mixed; ruleWithClauses.advanceCount = 3
            try check(ruleWithClauses.advanceText == "各組の上位1人＋それ以外の全体の上位2人", "detailed conditions replace the simple text")

            // 割合の端数・同点・点の欠け・主催の発表・点のライン。
            let half = GiriAdvanceClause(pick: GiriAdvancePick.topFraction.rawValue, fraction: "1/2")
            var halfDown = half; halfDown.rounding = "floor"
            var halfRound = half; halfRound.rounding = "round"
            try check(half.fractionCount(of: 11) == 6 && halfDown.fractionCount(of: 11) == 5 && halfRound.fractionCount(of: 11) == 6, "fractions round up unless chosen otherwise")
            var tied = blockA; tied.entries[1].total = 10
            let tie = giriAdvanceCandidates(GiriStageBoard(id: "t", blocks: [tied]), clauses: [GiriAdvanceClause(pick: GiriAdvancePick.top.rawValue, count: 1)])
            try check(!tie.isComplete && tie.candidates.isEmpty && tie.notes.contains { $0.contains("同点") }, "a tie at the border is left to the user")
            var gap = blockB; gap.entries.removeLast()
            let incomplete = giriAdvanceCandidates(GiriStageBoard(id: "g", blocks: [blockA, gap]), clauses: [GiriAdvanceClause(scope: GiriAdvanceScope.overall.rawValue, pick: GiriAdvancePick.top.rawValue, count: 2)])
            try check(!incomplete.isComplete && !incomplete.candidates.contains { $0.result == .eliminated }, "missing points never eliminate anyone")
            let announced = giriAdvanceCandidates(twoBlocks, clauses: [GiriAdvanceClause(pick: GiriAdvancePick.top.rawValue, count: 1), GiriAdvanceClause(pick: GiriAdvancePick.manual.rawValue)])
            try check(!announced.isComplete && announced.candidates.count == 2 && announced.candidates.allSatisfy { $0.result == .advanced }, "an organizer's decision leaves the rest undecided")
            let line = giriAdvanceCandidates(twoBlocks, clauses: [GiriAdvanceClause(pick: GiriAdvancePick.atLeast.rawValue, threshold: 8)])
            try check(line.isComplete && line.candidates.filter { $0.result == .advanced }.map(\.name) == ["a1", "a2", "b1"] && line.candidate(for: "a1")?.reason == .threshold,
                      "a score line advances everyone above it")
            let toRepechage = giriAdvanceCandidates(GiriStageBoard(id: "r", blocks: [blockA]), clauses: [GiriAdvanceClause(pick: GiriAdvancePick.top.rawValue, count: 1),
                                                                                                     GiriAdvanceClause(pick: GiriAdvancePick.top.rawValue, count: 2, excludeAlreadyAdvanced: true, destination: "repechage")])
            try check(toRepechage.candidate(for: "a2")?.result == .repechage && toRepechage.candidate(for: "a3")?.result == .repechage, "a repechage condition sends people to the repechage")

            // 以前の上位○人：組が1つなら使い、2つ以上は推測しない。タイマンの対戦だけなら勝った人。
            var simpleStage = ResultStage(); simpleStage.advanceCount = 2
            try check(giriEffectiveAdvanceClauses(nil, stage: simpleStage, board: GiriStageBoard(id: "one", blocks: [blockA])).first?.count == 2, "a single block uses the old advance count")
            try check(giriEffectiveAdvanceClauses(nil, stage: simpleStage, board: twoBlocks).isEmpty, "the scope of an old advance count is not guessed")
            var match1 = GiriBoardBlock(name: "第1試合", members: ["m1", "m2"]); match1.entries = [scored("m1", 3), scored("m2", 5)]
            let matches = GiriStageBoard(id: "m", blocks: [match1, GiriBoardBlock(name: "第2試合", members: ["m3", "m4"])])
            let matchClauses = giriEffectiveAdvanceClauses(nil, stage: ResultStage(), board: matches)
            let matchEvaluation = giriAdvanceCandidates(matches, clauses: matchClauses)
            try check(matchClauses.first?.scopeValue == .match && matchEvaluation.candidate(for: "m2")?.result == .advanced && !matchEvaluation.isComplete,
                      "one-on-one matches advance the winner of each scored match")

            // 候補は結果が空の人にだけ入れ、勝ち上がりも合わせる。
            var handled = twoBlocks; handled.blocks[0].entries[2].result = GiriBoardEntryResult.advanced.rawValue
            let applied = giriBoardApplyingCandidates(handled, evaluation)
            try check(applied.blocks[0].entries.map(\.result) == ["advanced", "advanced", "advanced"] && applied.blocks[0].winners == ["a1", "a2", "a3"]
                      && applied.blocks[1].winners == ["b1", "b2"] && applied.blocks[1].entries[2].result == "eliminated",
                      "candidates fill only empty results and update the winners")
            let toggled = giriBoardTogglingWinner(applied.blocks[1], name: "b2")
            try check(toggled.winners == ["b1"] && toggled.entries[1].result == "eliminated", "removing a crown turns an entered result into elimination")

            // 動かした人の点は人について動き、組の中の順位・結果は外す。
            let rows = giriBoardRows(applied.blocks)
            var moved = rows; moved.removeAll { $0 == .member("a3") }; moved.append(.member("a3"))
            let rebuilt = giriBoardBlocks(rows: moved, previous: applied.blocks)
            let movedEntry = rebuilt[1].entries.first { $0.name == "a3" }
            try check(rebuilt[1].members.last == "a3" && movedEntry?.total == 5 && movedEntry?.result == "" && !rebuilt[0].entries.contains { $0.name == "a3" },
                      "a moved person keeps points but not the old block's result")

            // 自分の記録は組の点から空欄にだけ入れる。周ごとの組はその周に入れる。違う時は印を出す。
            let isSelf: (String) -> Bool = { $0 == "わたし" }
            var mine = GiriBoardBlock(name: "Cブロック", members: ["わたし", "は", "ひ"])
            var own = scored("わたし", nil); own.points = [6]; own.result = GiriBoardEntryResult.advanced.rawValue
            mine.entries = [own, scored("は", 4), scored("ひ", 8)]
            var second = GiriBoardBlock(name: "Dブロック", members: ["わたし", "ふ"]); second.roundID = "lap-2"
            var lapStage = ResultStage(); lapStage.name = "予選"; lapStage.laps = [StageLap(id: "lap-1", points: [nil]), StageLap(id: "lap-2", points: [nil])]
            let filled = giriApplyingBoardRecords(GiriStageBoard(id: lapStage.id, blocks: [mine, second]), to: lapStage, isSelf: isSelf)
            try check(filled.laps[0].points == [6] && filled.laps[0].placement == 2 && filled.laps[0].others.map(\.name) == ["は", "ひ"] && filled.outcome == .advanced
                      && filled.laps[1].group == "Dブロック" && filled.laps[1].opponents == ["ふ"], "the board fills one's points, placement, opponents per lap and advancement")
            var typed = lapStage; typed.laps[0].points = [4]; typed.laps[0].placement = 3
            let kept = giriApplyingBoardRecords(GiriStageBoard(id: lapStage.id, blocks: [mine]), to: typed, isSelf: isSelf)
            try check(kept.laps[0].points == [4] && kept.laps[0].placement == 3, "typed points and placements are not overwritten")
            try check(giriBoardSelfMismatches(GiriStageBoard(id: lapStage.id, blocks: [mine]), stage: typed, isSelf: isSelf) == ["点", "順位"], "differences from one's own record are listed")
            var flatStage = ResultStage(); flatStage.name = "予選"
            let flat = giriApplyingBoardRecords(GiriStageBoard(id: flatStage.id, blocks: [mine]), to: flatStage, isSelf: isSelf)
            try check(flat.points == 6 && flat.placement == 2 && flat.group == "Cブロック", "a stage without laps gets the total and placement")

            // ルールの段階は ID で結ぶ（名前を変えても同じ段階）。ID がない旧データは名前で探す。
            var renamedRule = GiriRule(kind: .live, scope: .tournament)
            renamedRule.stages = [GiriRuleStage(id: "rs-q", name: "一次予選", advanceCount: 2), GiriRuleStage(id: "rs-f", name: "決勝")]
            var byID = ResultStage(); byID.name = "予選"; byID.ruleStageID = "rs-q"
            var byName = ResultStage(); byName.name = "決勝"
            var stale = ResultStage(); stale.name = "決勝"; stale.ruleStageID = "old-rule-stage"
            try check(giriRuleStage(for: byID, in: renamedRule)?.id == "rs-q" && giriRuleStage(for: byName, in: renamedRule)?.id == "rs-f"
                      && giriRuleStage(for: stale, in: renamedRule)?.id == "rs-f", "rule stages are found by link first and by name otherwise")
            let relinked = giriLinkingRuleStages([byID, byName, stale], rule: renamedRule)
            try check(relinked.map(\.ruleStageID) == ["rs-q", "rs-f", "rs-f"], "unlinked and stale stages are linked by name")
            try check(giriRuleStageResults(renamedRule).map(\.ruleStageID) == ["rs-q", "rs-f"] && giriAddingRuleStages(renamedRule, to: []).map(\.ruleStageID) == ["rs-q", "rs-f"],
                      "stages made from a rule carry the link")
            try check(giriFillingStage(byName, from: renamedRule.stages[1]).ruleStageID == "rs-f", "filling a stage from the rule links it")
            byID.placement = 2
            try check(giriAutoOutcome(byID, rule: renamedRule) == .advanced, "the linked rule stage decides the outcome even when renamed")
            var clauseRule = renamedRule; clauseRule.stages[0].advanceClauses = [GiriAdvanceClause(pick: GiriAdvancePick.top.rawValue, count: 1)]
            try check(giriAutoOutcome(byID, rule: clauseRule) == .eliminated, "a single block condition decides from one's placement")
            clauseRule.stages[0].advanceClauses = mixed
            try check(giriAutoOutcome(byID, rule: clauseRule) == nil, "conditions across blocks need the board")
            var badRule = renamedRule; badRule.stages[0].advanceClauses = [GiriAdvanceClause(pick: GiriAdvancePick.top.rawValue, count: 0)]
            try check((try? badRule.validate()) == nil, "an advance condition needs at least one person")
        }

        // 0.39 作題・提供・回答の集計（期間は作った日・使った日・提供日・回の締切。1つのお題を何度使っても作ったお題は1）。
        do {
            let base = GiriDates.parse("2026-11-10T12:00:00Z") ?? Date()
            func day(_ offset: Int) -> Date { addCalendarDays(base, offset) }
            let november = GiriAnalyticsPeriod(year: Calendar.current.component(.year, from: base), month: Calendar.current.component(.month, from: base))
            var hostedMeeting = GiriEvent(id: "analytics-meeting", title: "架空の主催会"); hostedMeeting.eventFormat = .live; hostedMeeting.eventDate = day(5)
            var promptA = ThoughtNote(id: "analytics-a", title: "お題A", kind: .prompts); promptA.createdAt = day(0)
            promptA.draftState = GiriPromptDraftState.complete.rawValue; promptA.isStarred = true; promptA.promptTags = ["季節"]
            promptA.answerRecords = [AnswerRecord(id: "expected-1", text: "想定1"), AnswerRecord(id: "expected-2", text: "想定2"), AnswerRecord(id: "theirs", text: "他人", answerer: "だれか")]
            var atMeeting = GiriPromptUse(); atMeeting.id = "use-meeting"; atMeeting.state = GiriPromptUseState.used.rawValue; atMeeting.eventID = hostedMeeting.id
            atMeeting.actualPlayers = ["はる"]
            var later = GiriPromptUse(); later.id = "use-later"; later.state = GiriPromptUseState.used.rawValue; later.date = day(30)
            var plan = GiriPromptUse(); plan.id = "use-plan"; plan.state = GiriPromptUseState.planned.rawValue
            promptA.uses = [atMeeting, later, plan]
            var adopted = GiriPromptProvision(); adopted.id = "prov-adopted"; adopted.recipientName = "架空の大会"; adopted.providedAt = day(1)
            adopted.adoption = GiriPromptAdoption.adopted.rawValue; adopted.usage = GiriPromptProvisionUsage.used.rawValue
            var undated = GiriPromptProvision(); undated.id = "prov-undated"; undated.recipientName = "架空の会"
            promptA.provisions = [adopted, undated]
            var promptB = ThoughtNote(id: "analytics-b", title: "お題B", kind: .prompts); promptB.createdAt = day(-30); promptB.used = true
            var promptC = ThoughtNote(id: "analytics-c", title: "お題C", kind: .prompts); promptC.createdAt = day(2)
            let prompts = [promptA, promptB, promptC]

            let month = giriPromptActivity(prompts, events: [hostedMeeting], period: november)
            try check(month.created.noteIDs == ["analytics-a", "analytics-c"] && month.completed.count == 1 && month.unsetState.noteIDs == ["analytics-c"]
                      && month.starred.count == 1 && month.unused.noteIDs == ["analytics-c"] && month.planned.count == 1, "prompts made in the month and their states")
            try check(month.uses.count == 1 && month.usedPrompts.noteIDs == ["analytics-a"] && month.legacyUsedOnly.count == 0, "only uses dated in the month are counted")
            try check(month.provisions.count == 1 && month.adopted.count == 1 && month.adoptionKnown == 1 && month.adoptionRate == 1
                      && month.usedByRecipients.count == 1 && month.recipients.map(\.name) == ["架空の大会"], "provisions are counted by the day they were given")
            try check(month.expectedAnswers.count == 2 && month.averageDaysToFirstUse == 5 && month.players.map(\.name) == ["はる"]
                      && month.tags.map(\.name) == ["季節"], "expected answers, days to first use, players and tags")

            let all = giriPromptActivity(prompts, events: [hostedMeeting], period: GiriAnalyticsPeriod())
            try check(all.created.count == 3 && all.uses.count == 2 && all.usedPrompts.count == 2 && all.legacyUsedOnly.noteIDs == ["analytics-b"]
                      && all.provisions.count == 2 && all.adoptionKnown == 1, "one prompt used twice is one used prompt and two uses; an old mark is counted apart")

            // 回答：形式・期間（回の締切）で分け、自分の案・提出・×・他人を分ける。
            var site = GiriEvent(id: "analytics-site", title: "架空のサイト"); site.eventFormat = .onlineLong
            var round = EventRound(); round.id = "analytics-round"; round.submissionStart = day(3); round.submissionEnd = day(7); round.votingEnd = day(10)
            site.rounds = [round]
            var answered = ThoughtNote(id: "analytics-answer", title: "回答", kind: .answers); answered.eventId = site.id; answered.roundId = round.id; answered.createdAt = day(-60)
            answered.answerRecords = [AnswerRecord(id: "a1", text: "案1", isSubmitted: true, points: 12, voterCount: 10), AnswerRecord(id: "a2", text: "案2", mark: "×"),
                                      AnswerRecord(id: "a3", text: " "), AnswerRecord(id: "a4", text: "ほかの人の案", answerer: "ほか")]
            var standalone = ThoughtNote(id: "analytics-standalone", title: "生の回答", kind: .answers); standalone.createdAt = day(3)
            standalone.answerRecords = [AnswerRecord(id: "s1", text: "生の案")]
            let notes = [answered, standalone]
            let online = giriAnswerActivity(notes, events: [site], period: november, format: .onlineLong)
            try check(online.thoughtPrompts.count == 1 && online.drafts.count == 2 && online.submitted.count == 1 && online.crossed.count == 1
                      && online.withResult.count == 1 && online.others.count == 1 && online.averageDrafts == 2, "answers are counted by the round deadline and split by kind")
            let live = giriAnswerActivity(notes, events: [site], period: november, format: .live)
            try check(live.drafts.noteIDs == ["analytics-standalone"] && live.submitted.count == 0, "answers without a meeting follow their own format and creation day")
            let october = giriAnswerActivity(notes, events: [site], period: GiriAnalyticsPeriod(year: november.year, month: november.month - 1), format: .onlineLong)
            try check(october.drafts.count == 0, "an answer is not counted by when the note was made when its round has a deadline")
        }

        // 0.40（Q18）以前の版が保存した、何もしていない終わった回の整理と、過去の回を日程から選ぶ（架空のサイトだけ）。
        do {
            let anchor = GiriDates.parse("2026-11-01T13:00:00Z") ?? Date()
            func day(_ offset: Int) -> Date { addCalendarDays(anchor, offset) }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("GiriCleanupCycles-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            var site = OnlineSite(id: "cleanup-site", name: "架空の毎週", recurrence: .weekly)
            site.submissionDays = 7; site.votingDays = 3
            applySiteTiming(.withVoting, to: &site, intervalDays: 7)
            site.cycleSettings?.anchorStart = day(-30)
            let store = GiriStore(directory: directory)
            try store.saveOnlineSite(site)
            guard let stored = store.onlineSiteById(site.id) else { throw GiriDataError.invalid("Missing cleanup site") }
            func ended(_ descriptor: SiteCycleDescriptor) -> Bool { (descriptor.round.votingEnd ?? descriptor.round.submissionEnd ?? .distantFuture) <= day(0) }

            // 以前の版と同じく、何もしていない回を保存しておく（終わった回と、まだ終わっていない回）。
            func saveLegacy(_ descriptor: SiteCycleDescriptor) throws -> String {
                var event = GiriEvent(title: site.name); event.onlineSiteId = site.id; event.cycleKey = descriptor.cycleKey
                event.rounds = [descriptor.round]; event.isParticipating = false; event.sitePeriodKind = descriptor.kind
                try store.saveEvent(event)
                return event.id
            }
            let past = siteCycleDescriptors(stored, around: day(-23)).filter(ended)
            let future = siteCycleDescriptors(stored, around: day(14)).filter { !ended($0) }
            guard past.count >= 2, let upcoming = future.first else { throw GiriDataError.invalid("Missing cleanup rounds") }
            let pastIDs = try past.map(saveLegacy)
            let futureID = try saveLegacy(upcoming)
            var noted = ThoughtNote(id: "cleanup-note", title: "お題", kind: .answers); noted.eventId = pastIDs[0]
            try store.saveNote(noted)
            if var memoEvent = store.events.first(where: { $0.id == pastIDs[1] }) { memoEvent.memo = "手で書いたメモ"; try store.saveEvent(memoEvent) }

            let removed = try store.removeEmptyPastSiteCycles(now: day(0))
            let kept = Set(GiriStore(directory: directory).events.map(\.id))
            try check(removed == pastIDs.count - 2 && kept.contains(pastIDs[0]) && kept.contains(pastIDs[1]) && kept.contains(futureID)
                      && pastIDs.dropFirst(2).allSatisfy { !kept.contains($0) }, "only empty ended rounds are removed; prompts, memos and upcoming rounds stay")
            try store.setSitePaused(site.id, paused: true)
            if past.count > 2 { _ = try saveLegacy(past[2]) }
            try check(try store.removeEmptyPastSiteCycles(now: day(0)) == 0, "a paused site's rounds are left alone")
            try store.setSitePaused(site.id, paused: false)
            try store.ensureCurrentSiteCycles(now: day(0))
            try check(past.count <= 2 || !GiriStore(directory: directory).events.contains { $0.cycleKey == past[2].cycleKey }, "opening the app tidies empty ended rounds")

            // 日程から、まだ記録していない終わった回を新しい順に出す。参加すると候補から消える。
            let choices = sitePastCycleChoices(stored, events: store.events, now: day(0))
            try check(!choices.isEmpty && choices.allSatisfy(ended) && zip(choices, choices.dropFirst()).allSatisfy { ($0.start ?? .distantPast) >= ($1.start ?? .distantPast) },
                      "past rounds are offered newest first and only when they have ended")
            let joined = try store.createSiteCycle(site.id, descriptor: choices[0], join: true, now: day(0))
            let after = sitePastCycleChoices(stored, events: store.events, now: day(0))
            try check(joined.isActualParticipant, "a past round chosen from the schedule is joined")
            try check(!after.contains { $0.cycleKey == choices[0].cycleKey || $0.start == choices[0].start },
                      "a joined past round leaves the choices; choices \(choices.map(\.cycleKey)) after \(after.map(\.cycleKey))")
            // 候補は12件までで、1件参加すると前の回が代わりに入る。参加した回以外の候補は、参加した後も残る。
            let remaining = Set(choices.dropFirst().map(\.cycleKey))
            let afterKeys = Set(after.map(\.cycleKey))
            try check(remaining.isSubset(of: afterKeys) && after.count <= 12, "only the joined round leaves the choices: \(remaining.subtracting(afterKeys).sorted()) missing")
            try check(Set(choices.compactMap(\.start)).count == choices.count, "the same round is offered once")
            try check(sitePastCycleChoices(stored, events: store.events, now: day(0), limit: 1).count <= 1, "the number of choices is limited")
        }

        // 0.40 保存した絞り込みの条件（端末の設定に JSON で持つ）。
        do {
            var seasonal = GiriPromptFilter(); seasonal.tags = ["季節"]; seasonal.usage = ["unused"]
            var starredOnly = GiriPromptFilter(); starredOnly.includesShelved = true
            var saved = giriSavingPromptFilter(seasonal, name: " 未使用の季節もの ", into: [])
            saved = giriSavingPromptFilter(starredOnly, name: "", into: saved)
            try check(saved.map(\.name) == ["未使用の季節もの", "条件2"] && saved[0].filter == seasonal, "filters are saved with trimmed or numbered names")
            saved = giriSavingPromptFilter(starredOnly, name: "未使用の季節もの", into: saved)
            try check(saved.count == 2 && saved[0].filter == starredOnly, "saving under the same name replaces the filter")
            let text = giriSavedPromptFiltersText(saved)
            try check(giriSavedPromptFilters(text) == saved && giriSavedPromptFilters("").isEmpty && giriSavedPromptFilters("{broken").isEmpty
                      && giriSavedPromptFiltersText([]).isEmpty, "saved filters round-trip and unreadable settings read as none")
        }

        // 0.40 大会・ルールの残り：組み合わせ表の画像の点、シーズンの計算の手順、周の合計での通過、進む先の段階（架空の名前だけ）。
        do {
            try check(giriBoardScoredLine("たろう 23pt")?.name == "たろう" && giriBoardScoredLine("はるか　5+0+4=9票").map { $0.scores == [5, 0, 4] && $0.total == 9 } == true
                      && giriBoardScoredLine("第2試合") == nil && giriBoardScoredLine("12点") == nil && giriBoardScoredLine("チーム3") == nil,
                      "a board line gives a name and points only with a unit or a sum")
            let sheet = [GiriOCRLine(text: "Aブロック", midX: 0.2, midY: 0.1, height: 0.01, minX: 0.1),
                         GiriOCRLine(text: "たろう 23pt", midX: 0.2, midY: 0.15, height: 0.01, minX: 0.1),
                         GiriOCRLine(text: "はるか 9pt", midX: 0.2, midY: 0.2, height: 0.01, minX: 0.1)]
            let readBlocks = giriBoardBlocks(lines: sheet, known: [], size: 4)
            try check(readBlocks.first?.members == ["たろう", "はるか"] && readBlocks.first?.entries.map(\.effectiveTotal) == [23, 9], "points next to names in a board image go into the board")

            // シーズンの計算の手順：回ごとに最高の1人あたりの点を合計（今の平均はそのまま）。
            var first = GiriEvent(id: "season-steps-1", title: "架空のサイト"); first.onlineSiteId = "season-steps"; first.siteSeason = "S1"
            var firstRound = EventRound(); firstRound.id = "season-r1"; first.rounds = [firstRound]
            var second = first; second.id = "season-steps-2"; var secondRound = EventRound(); secondRound.id = "season-r2"; second.rounds = [secondRound]
            var noteA = ThoughtNote(id: "season-note-1", title: "お題", kind: .answers); noteA.eventId = first.id; noteA.roundId = firstRound.id
            noteA.answerRecords = [AnswerRecord(id: "s-a", text: "案A", isSubmitted: true, points: 10, voterCount: 10), AnswerRecord(id: "s-b", text: "案B", isSubmitted: true, points: 5, voterCount: 10)]
            var noteB = ThoughtNote(id: "season-note-2", title: "お題", kind: .answers); noteB.eventId = second.id; noteB.roundId = secondRound.id
            noteB.answerRecords = [AnswerRecord(id: "s-c", text: "案C", isSubmitted: true, points: 4, voterCount: 5)]
            let bestPerRound = GiriScoring(.bestPerPrompt)
            let plain = giriSeasonTotals(siteID: "season-steps", seasonID: nil, seasonName: "S1", events: [first, second], notes: [noteA, noteB])
            let stepped = giriSeasonTotals(siteID: "season-steps", seasonID: nil, seasonName: "S1", events: [first, second], notes: [noteA, noteB], scoring: bestPerRound)
            try check(plain.ruleScore == nil && stepped.averageVoteRate == plain.averageVoteRate && stepped.ruleScoreCount == 2
                      && stepped.ruleScore.map { abs($0 - 1.8) < 0.000001 } == true, "season steps add a rule score without changing the average")
            try check(giriScoringValueText(55.26, GiriScoring(value: GiriScoreValue.voteRate.rawValue)) == "55.3%" && giriScoringValueText(1.5, GiriScoring()) == giriScoreText(1.5),
                      "rule scores are shown as a rate or points per voter")
            var rule = GiriRule(kind: .online)
            let plainRuleKeys = Set((try JSONSerialization.jsonObject(with: JSONEncoder().encode(rule)) as? [String: Any] ?? [:]).keys)
            rule.scoringSteps = bestPerRound
            let decodedRule = try JSONDecoder().decode(GiriRule.self, from: JSONEncoder().encode(rule))
            try check(!plainRuleKeys.contains("scoringSteps") && decodedRule.scoringSteps == bestPerRound, "season steps are written only when chosen")

            // 周ごとの組：人ごとの周の合計（または平均）で、段階全体から決める。
            func lapEntry(_ name: String, _ total: Double) -> GiriBoardEntry { var entry = GiriBoardEntry(name: name); entry.total = total; return entry }
            let lap1 = GiriBoardBlock(name: "1周目", members: ["甲", "乙", "丙"], roundID: "lap-1", entries: [lapEntry("甲", 5), lapEntry("乙", 7), lapEntry("丙", 3)])
            let lap2 = GiriBoardBlock(name: "2周目", members: ["甲", "乙", "丙"], roundID: "lap-2", entries: [lapEntry("甲", 6), lapEntry("乙", 7), lapEntry("丙", 4)])
            let lapBoard = GiriStageBoard(id: "laps", blocks: [lap1, lap2])
            var lapStage = ResultStage(); lapStage.advanceCount = 1
            let lapClauses = giriEffectiveAdvanceClauses(nil, stage: lapStage, board: lapBoard)
            let lapEvaluation = giriAdvanceCandidates(lapBoard, clauses: lapClauses)
            try check(lapClauses.first?.scopeValue == .overall && lapEvaluation.isComplete && lapEvaluation.candidate(for: "乙")?.result == .advanced
                      && lapEvaluation.candidate(for: "甲")?.result == .eliminated && lapEvaluation.notes.first == "周の合計で決めています。", "laps are summed per person before deciding")
            try check(giriLapTotalBoard(lapBoard, average: true).blocks[0].entries.first { $0.name == "甲" }?.total == 5.5
                      && giriAdvanceCandidates(lapBoard, clauses: lapClauses, lapRanking: "average").notes.first == "周の平均で決めています。", "laps can be averaged")
            var gapLap = lap2; gapLap.entries.removeLast()
            try check(!giriAdvanceCandidates(GiriStageBoard(id: "gap", blocks: [lap1, gapLap]), clauses: lapClauses).isComplete, "a missing lap leaves the stage undecided")

            // 進む先の段階は説明に名前を付ける（敗者復活・次の段階は今までどおり）。
            var toFinal = GiriAdvanceClause(scope: GiriAdvanceScope.block.rawValue, pick: GiriAdvancePick.winner.rawValue); toFinal.destination = "rs-final"
            var toRepechage = toFinal; toRepechage.destination = "repechage"
            try check(toFinal.destinationStageID == "rs-final" && toRepechage.destinationStageID == nil
                      && giriAdvanceClausesText([toFinal], stageNames: ["rs-final": "決勝"]) == "各組の1位（決勝へ）", "a chosen destination stage is named")
        }

        // 0.25.1 the same person in both the participants and interested columns stays a participant.
        do {
            func cell(_ text: String, column: Int, row: Int) -> GiriOCRLine {
                let left = [0.03, 0.36, 0.66][column]
                return GiriOCRLine(text: text, midX: left + 0.1, midY: 0.30 + Double(row) * 0.03, height: 0.01, minX: left)
            }
            let page = [cell("参加者 (10人／定員10人)", column: 0, row: 0), cell("興味あり (7人)", column: 1, row: 0), cell("不参加 (1人)", column: 2, row: 0),
                        cell("五能ファイア", column: 0, row: 1), cell("ジャストワン", column: 1, row: 1), cell("貯蓄", column: 2, row: 1),
                        cell("しゅにく", column: 0, row: 2), cell("捕鯨船", column: 1, row: 2),
                        cell("カタン", column: 0, row: 3), cell("櫻宮D", column: 1, row: 3),
                        cell("?捕鯨船", column: 0, row: 4), cell("かくれどり", column: 1, row: 4),
                        cell("?櫻宮D", column: 0, row: 5), cell("良さげ", column: 1, row: 5),
                        cell("?かくれどり", column: 0, row: 6)]
            let read = giriParticipantCandidates(lines: page, known: [])
            let participants = read.filter { $0.section == .participants }.map(\.name)
            try check(participants == ["五能ファイア", "しゅにく", "カタン", "捕鯨船", "櫻宮D", "かくれどり"], "people in both columns are read as participants in the participants order")
            try check(read.filter { $0.section == .interested }.map(\.name) == ["ジャストワン", "良さげ"] && Set(read.map(\.id)).count == read.count,
                      "they are not listed again as interested and IDs stay unique")
            try check(giriListedParticipantCount(page.map(\.text)) == 10 && read.filter(\.included).count == 6, "the page count can be compared with the selected people")
        }

        // 0.40 得点の計算の手順（今の競い方はプリセット）と審査の分け方（配点のメモ・お題ごとの投票）。
        do {
            func near(_ value: Double?, _ expected: Double) -> Bool { value.map { abs($0 - expected) < 0.000001 } ?? false }
            func answer(_ points: Double, _ voters: Int) -> AnswerRecord { AnswerRecord(text: "案", isSubmitted: true, points: points, voterCount: voters) }
            // 1人あたりの点：お題1 = 1.0・2.0、お題2 = 0.5、お題3 = 3.0・0.2。
            let prompts = [[answer(10, 10), answer(20, 10)], [answer(5, 10)], [answer(30, 10), answer(2, 10)]]
            try check(GiriScoring(.total).preset == .total && GiriScoring(.bestPerPrompt).preset == .bestPerPrompt, "the current scorings are presets of the steps")
            try check(near(giriScore(prompts, scoring: GiriScoring(.total)).total, 6.7) && near(giriScore(prompts, scoring: GiriScoring(.bestPerPrompt)).total, 5.5)
                      && giriScore(prompts, scoring: GiriScoring(.total)).scoredPrompts == 3, "presets give the same totals as before")
            var topThree = GiriScoring(); topThree.select = GiriScoreSelect.top.rawValue; topThree.selectCount = 3
            var meanAll = GiriScoring(); meanAll.combine = GiriScoreCombine.mean.rawValue
            var bestMean = GiriScoring(.bestPerPrompt); bestMean.combine = GiriScoreCombine.mean.rawValue
            var dropLowest = GiriScoring(.bestPerPrompt); dropLowest.select = GiriScoreSelect.dropLowest.rawValue; dropLowest.selectCount = 1
            var withBonus = GiriScoring(.bestPerPrompt); withBonus.bonus = 0.5
            try check(near(giriScore(prompts, scoring: topThree).total, 6.0) && near(giriScore(prompts, scoring: meanAll).total, 1.34)
                      && near(giriScore(prompts, scoring: bestMean).total, 5.5 / 3) && near(giriScore(prompts, scoring: dropLowest).total, 5.0)
                      && near(giriScore(prompts, scoring: withBonus).total, 6.0), "the order of steps makes different rules")
            var weighted = GiriScoring(); weighted.combine = GiriScoreCombine.weightedMean.rawValue
            let uneven = [[answer(10, 10)], [answer(4, 2)]]
            try check(near(giriScore(uneven, scoring: weighted).total, 14.0 / 12.0) && near(giriScore(uneven, scoring: meanAll).total, 1.5), "a weighted mean uses the voter counts")
            var rates = GiriScoring(); rates.value = GiriScoreValue.voteRate.rawValue; rates.combine = GiriScoreCombine.mean.rawValue
            try check(near(giriScore(uneven, scoring: rates).total, 150) && giriScore([[AnswerRecord(text: "点なし", isSubmitted: true)]], scoring: GiriScoring()).total == nil,
                      "vote rates can be averaged and prompts without values count nothing")
            try check(topThree.text == "1人あたりの点・上位3つの合計" && !meanAll.addsUp && topThree.addsUp, "steps are described in order")

            // 保存：空の手順・空のメモは書かず、詳しい手順は往復で同じ。
            let plainKeys = Set((try JSONSerialization.jsonObject(with: JSONEncoder().encode(GiriScoring())) as? [String: Any] ?? [:]).keys)
            let decodedBonus = try JSONDecoder().decode(GiriScoring.self, from: JSONEncoder().encode(withBonus))
            try check(plainKeys.isEmpty && decodedBonus == withBonus, "scoring steps write only what differs")
            var plainStage = ResultStage(); plainStage.name = "予選"
            let plainStageKeys = Set((try JSONSerialization.jsonObject(with: JSONEncoder().encode(plainStage)) as? [String: Any] ?? [:]).keys)
            try check(!plainStageKeys.contains("judgingNote") && !plainStageKeys.contains("scoringSteps"), "a stage without the new values keeps its keys")
            var noted = plainStage; noted.judgingNote = "3票振り分け"; noted.scoringSteps = topThree
            try check(try JSONDecoder().decode(ResultStage.self, from: JSONEncoder().encode(noted)) == noted, "judging notes and scoring steps round-trip")
            var bestStage = plainStage; bestStage.scoring = .bestPerPrompt
            try check(bestStage.effectiveScoring == GiriScoring(.bestPerPrompt) && noted.effectiveScoring == topThree, "a stage uses its steps or its current scoring")

            // ルールの段階から、配点・お題ごとの投票・手順を写す（入れていない欄だけ）。
            var ruleStage = GiriRuleStage(name: "予選"); ruleStage.judgingNote = "3票振り分け"; ruleStage.votesPerPrompt = true; ruleStage.scoringSteps = topThree
            let filled = giriFillingStage(plainStage, from: ruleStage)
            try check(filled.judgingNote == "3票振り分け" && filled.votesPerPrompt && filled.scoringSteps == topThree, "a rule stage fills the judging note, unit and steps")
            var chosen = plainStage; chosen.scoring = .total; chosen.judgingNote = "自分で入れた"
            let kept = giriFillingStage(chosen, from: ruleStage)
            try check(kept.judgingNote == "自分で入れた" && kept.scoringSteps == nil && kept.scoring == .total, "values already entered are not replaced")
            var bestRuleStage = ruleStage; bestRuleStage.scoringSteps = GiriScoring(.bestPerPrompt)
            try check(giriRuleStageResults(GiriRule(kind: .online, scope: .tournament, stages: [bestRuleStage])).first.map { $0.scoring == .bestPerPrompt && $0.scoringSteps == nil } == true,
                      "a preset from the rule is saved as the current scoring")
            let roundTripRuleStage = try JSONDecoder().decode(GiriRuleStage.self, from: JSONEncoder().encode(ruleStage))
            let plainRuleKeys = Set((try JSONSerialization.jsonObject(with: JSONEncoder().encode(GiriRuleStage(name: "決勝"))) as? [String: Any] ?? [:]).keys)
            try check(roundTripRuleStage == ruleStage && !plainRuleKeys.contains("votesPerPrompt"), "rule stage judging and steps round-trip and stay out of plain stages")

            // ネットの段階の集計は手順で出す。平均の手順は通過ラインまでの残りを出さない。
            var event = GiriEvent(id: "scoring-event", title: "架空のネット大会"); event.eventFormat = .onlineShort; event.meetingType = .tournament
            event.rounds = ["p1", "p2", "p3"].map { id -> EventRound in var round = EventRound(); round.id = id; round.name = "予選"; round.stageId = "s"; return round }
            let notes = [("p1", [answer(10, 10), answer(20, 10)]), ("p2", [answer(5, 10)])].map { item -> ThoughtNote in
                var note = ThoughtNote(id: "scoring-" + item.0, title: "お題", kind: .answers); note.eventId = event.id; note.roundId = item.0; note.answerRecords = item.1
                return note
            }
            var netStage = ResultStage(); netStage.name = "予選"; netStage.stageId = "s"; netStage.borderScore = 4; netStage.scoringSteps = topThree
            let summary = giriStageScoreSummary(event: event, stage: netStage, notes: notes)
            try check(near(summary?.total, 3.5) && summary?.scoredPrompts == 2 && summary?.remainingPrompts == 1 && near(summary?.neededTotal, 0.5), "a net stage total follows its steps")
            netStage.scoringSteps = meanAll
            try check(giriStageScoreSummary(event: event, stage: netStage, notes: notes)?.neededTotal == nil, "an average does not promise the points still needed")
        }

        // 0.40 集計の条件（主催者・サイト・個人／チーム）と前の期間との差。
        do {
            try check(GiriAnalyticsPeriod(year: 2026, month: 0).previous == GiriAnalyticsPeriod(year: 2025, month: 0)
                      && GiriAnalyticsPeriod(year: 2026, month: 1).previous == GiriAnalyticsPeriod(year: 2025, month: 12)
                      && GiriAnalyticsPeriod(year: 2026, month: 7).previous == GiriAnalyticsPeriod(year: 2026, month: 6)
                      && GiriAnalyticsPeriod().previous == nil && GiriAnalyticsPeriod(year: 0, month: 5).previous == nil, "the previous period is the year or month before")
            try check(GiriAnalyticsPeriod(year: 2026, month: 0).previousLabel == "前年" && GiriAnalyticsPeriod(year: 2026, month: 3).previousLabel == "前月", "previous period labels")
            try check(giriDeltaText(5, 3) == "+2" && giriDeltaText(3, 5) == "−2" && giriDeltaText(4, 4) == "±0", "differences are signed")
            var hosted = GiriEvent(title: "架空の会A"); hosted.organizer = "主催の人"; hosted.coOrganizers = ["共催の人"]
            var site = GiriEvent(title: "架空のサイトの回"); site.onlineSiteId = "conditions-site"; site.organizer = "主催の人"
            var team = GiriEvent(title: "架空のチーム杯"); team.meetingType = .tournament; team.tournamentFormat = .team; team.organizer = "別の主催"
            let events = [hosted, site, team]
            try check(events.filter(GiriAnalyticsConditions(organizer: "共催の人").matches).map(\.title) == ["架空の会A"]
                      && events.filter(GiriAnalyticsConditions(organizer: "主催の人").matches).count == 2, "the organizer condition includes co-organizers")
            try check(events.filter(GiriAnalyticsConditions(siteID: "conditions-site").matches).map(\.title) == ["架空のサイトの回"]
                      && events.filter(GiriAnalyticsConditions(entry: "team").matches).map(\.title) == ["架空のチーム杯"]
                      && events.filter(GiriAnalyticsConditions(entry: "individual").matches).count == 2 && GiriAnalyticsConditions().isEmpty, "site and team conditions")
            try check(giriAnalyticsOrganizers(events) == ["主催の人", "共催の人", "別の主催"], "organizers are offered by how often they appear")
        }

        // 0.40 お題・回答の月別（種類ごとに並べる。年を選ぶとその年の12か月）。
        do {
            var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC") ?? .current
            func date(_ text: String) -> Date { GiriDates.parse(text) ?? Date() }
            let series = giriMonthlyDateSeries([("作ったお題", [date("2026-03-05T12:00:00Z"), date("2026-03-20T12:00:00Z"), date("2025-12-01T12:00:00Z")]),
                                                ("提出", [date("2026-04-01T12:00:00Z")])], year: 2026, calendar: utc)
            let march = series.values.filter { utc.component(.month, from: $0.date) == 3 }
            try check(series.months.count == 12 && series.values.count == 24 && series.maximum == 2
                      && march.first { $0.name == "作ったお題" }?.count == 2 && march.first { $0.name == "提出" }?.count == 0, "a year shows twelve months for each kind")
            let all = giriMonthlyDateSeries([("作ったお題", [date("2025-12-01T12:00:00Z"), date("2026-03-05T12:00:00Z")])], calendar: utc)
            try check(all.months.count == 24 && !all.isEmpty && giriMonthlyDateSeries([("提出", [])], year: 2026, calendar: utc).isEmpty, "the whole period spans the recorded years")

            var prompt = ThoughtNote(id: "chart-prompt", title: "お題", kind: .prompts); prompt.createdAt = date("2026-05-01T12:00:00Z")
            var used = GiriPromptUse(); used.state = GiriPromptUseState.used.rawValue; used.date = date("2026-06-01T12:00:00Z"); prompt.uses = [used]
            var answer = ThoughtNote(id: "chart-answer", title: "回答", kind: .answers); answer.createdAt = date("2026-07-01T12:00:00Z")
            answer.answerRecords = [AnswerRecord(id: "c1", text: "案", isSubmitted: true), AnswerRecord(id: "c2", text: "没案")]
            let groups = giriPromptAnswerMonthlyGroups([prompt, answer], events: [], format: .live)
            try check(groups.map { $0.name } == ["作ったお題", "使用", "提出"] && groups.map { $0.dates.count } == [1, 1, 1]
                      && giriPromptAnswerMonthlyGroups([prompt, answer], events: [], format: .onlineLong)[2].dates.isEmpty, "monthly kinds count prompts, uses and submitted answers of the format")
        }

        // 0.26 OCR names with @/bracket notes and 一/ー, merging two records of the same player.
        do {
            try check(giriCleanParticipantText("しゅにく@大喜利垢").name == "しゅにく" && giriCleanParticipantText("しゅにく ＠告知").name == "しゅにく"
                      && giriCleanParticipantText("@handle").name == "@handle", "an @ note after an X name is removed")
            try check(giriMatchRegisteredName("しゅにく(大喜利)", known: ["しゅにく"]) == "しゅにく" && giriMatchRegisteredName("しゅにく【告知】", known: ["しゅにく"]) == "しゅにく",
                      "a bracket note after a name still matches the registered name")
            try check(giriMatchRegisteredName("新しい(仮)", known: ["しゅにく"]) == nil && giriNameWithoutTrailingNote("(仮)") == "(仮)", "unknown names keep their brackets")
            try check(giriMatchRegisteredName("金田ー", known: ["金田一"]) == "金田一" && giriMatchRegisteredName("一ノ瀬", known: ["ー之瀬", "一ノ瀬"]) == "一ノ瀬",
                      "the kanji one and the long mark are read as the same letter")
            let read = giriParticipantCandidates(text: "参加者（2人）\n金田ー\nたろう@大喜利", known: ["金田一", "たろう"])
            try check(read.map(\.name) == ["金田一", "たろう"] && read.allSatisfy { $0.registered != nil }, "pasted lists link misread and annotated names to registered players")

            let mergeDirectory = temp.appendingPathComponent("merge", isDirectory: true)
            let mergeStore = GiriStore(directory: mergeDirectory)
            var kana = GiriPlayer(name: "たろう"); kana.furigana = "たろう"; kana.memo = "ひらがなの記録"; kana.aliases = ["タロ"]
            var kanji = GiriPlayer(name: "太郎"); kanji.memo = "漢字の記録"; kanji.region = "関西"
            try mergeStore.savePlayer(kana)
            try mergeStore.savePlayer(kanji)
            var meeting = GiriEvent(title: "統合の会"); meeting.eventFormat = .live; meeting.participants = ["たろう", "はなこ"]
            meeting.stageBoards = [GiriStageBoard(id: "s", blocks: [GiriBoardBlock(name: "A", members: ["たろう"], winners: ["たろう"])])]
            try mergeStore.saveEvent(meeting)
            var note = ThoughtNote(title: "お題", kind: .answers); note.answerRecords = [AnswerRecord(text: "ツボ", answerer: "たろう")]
            try mergeStore.saveNote(note)
            var renamed = kana; renamed.name = "太郎"
            try mergeStore.mergePlayer(renamed, into: "太郎")
            let merged = mergeStore.players.filter { playerSearchKey($0.name) == playerSearchKey("太郎") || playerSearchKey($0.name) == playerSearchKey("たろう") }
            try check(merged.count == 1 && merged[0].name == "太郎" && merged[0].furigana == "たろう" && merged[0].region == "関西"
                      && merged[0].memo.contains("漢字の記録") && merged[0].memo.contains("ひらがなの記録") && merged[0].aliases == ["タロ"],
                      "merging keeps one player with the target's fields and fills the empty ones")
            let event = mergeStore.events.first { $0.title == "統合の会" }
            try check(event?.participants == ["太郎", "はなこ"] && event?.stageBoards.first?.blocks.first?.winners == ["太郎"]
                      && mergeStore.notes.first?.answerRecords.first?.answerer == "太郎", "records under the old name move to the merged player")
        }

        // 0.40（Phase S）文書の段階：新しい版で保存した文書は表示だけにして、保存・同期・復元・バックアップで上書きしない。同期で取り込む前に退避する。
        do {
            let encoded = try GiriJSON.encode(GiriDocument())
            var configured = GiriDocument()
            configured.preferences.scheduleURLs = ["https://sample.example/users/me"]
            let protected = try GiriJSON.encode(configured)
            let reopened = try GiriJSON.decode(protected)
            try check(giriDocumentFeatureLevel(encoded) == 1 && giriDocumentFeatureLevel(Data("{}".utf8)) == 0 &&
                      giriDocumentFeatureLevel(protected) == giriSupportedFeatureLevel &&
                      reopened.preferences.scheduleURLs == configured.preferences.scheduleURLs,
                      "only documents with schedule sources require the new editor")
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("GiriFeatureLevel-\(UUID().uuidString)")
            let newerDirectory = root.appendingPathComponent("newer"), localDirectory = root.appendingPathComponent("local")
            try FileManager.default.createDirectory(at: newerDirectory, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: localDirectory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            var newer = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] ?? [:]
            newer["requiredFeatureLevel"] = giriSupportedFeatureLevel + 1
            newer["futureKey"] = ["keep": true]
            let newerData = try JSONSerialization.data(withJSONObject: newer)
            try newerData.write(to: newerDirectory.appendingPathComponent("giristair.json"))

            let readOnly = GiriStore(directory: newerDirectory)
            try check(readOnly.loaded && readOnly.isReadOnly && readOnly.errorMessage == GiriStore.readOnlyMessage, "a newer document opens for viewing only")
            var refusedSave = false
            do { try readOnly.saveNote(ThoughtNote(title: "保存しない")) } catch { refusedSave = true }
            let fileAfterRefusal = try Data(contentsOf: readOnly.fileURL)
            try check(refusedSave && fileAfterRefusal == newerData && readOnly.notes.isEmpty, "a newer document is never rewritten")
            let readOnlyBackup = try readOnly.exportBackup()
            var refusedUpload = false
            do { _ = try readOnly.accountSnapshot() } catch { refusedUpload = true }
            try readOnly.ensureCurrentSiteCycles()
            try readOnly.mergeDuplicateTournamentRounds()
            try check(readOnlyBackup == newerData && refusedUpload, "a newer document is backed up as is and not uploaded")

            let local = GiriStore(directory: localDirectory)
            try local.saveNote(ThoughtNote(title: "この端末のメモ"))
            let beforePull = try Data(contentsOf: local.fileURL)
            var refusedPull = false, refusedRestore = false
            do { try local.applyAccountSnapshot(newerData) } catch { refusedPull = true }
            do { try local.restoreBackup(newerData) } catch { refusedRestore = true }
            try check(refusedPull && refusedRestore && local.notes.map(\.title) == ["この端末のメモ"], "a newer document is not pulled or restored over local records")
            var incoming = GiriDocument(); incoming.notes = [ThoughtNote(title: "同期で来たメモ")]
            try local.applyAccountSnapshot(try GiriJSON.encode(incoming))
            let savedBeforeSync = try Data(contentsOf: local.beforeSyncBackupURL)
            try check(local.notes.map(\.title) == ["同期で来たメモ"] && savedBeforeSync == beforePull, "the local file is kept aside before a sync pull replaces it")
            try local.deleteAllData(notifyAccount: false)
            try check(!FileManager.default.fileExists(atPath: local.beforeSyncBackupURL.path), "deleting all data also removes the copy kept before a sync")
        }

        // 0.27 multiple tournaments in one meeting, battles in casual meetings, separate regular/tournament rules and rule reading.
        do {
            try check(giriNumberedTournamentTitle(rootTitle: "架空杯1", rootIsTournament: true, groupCount: 2, number: 3) == "架空杯3"
                      && giriNumberedTournamentTitle(rootTitle: "架空の会", rootIsTournament: false, groupCount: 1, number: 1) == "架空の会 大会1",
                      "tournaments in the same meeting are numbered after the original name")
            try check(giriTournamentGroupBase(["架空杯1", "架空杯2", "架空杯3"]) == "架空杯" && giriTournamentGroupBase(["架空杯1", "別の大会"]) == nil
                      && giriTournamentGroupBase(["M-11", "M-12"]) == "M-1", "only names that differ by their number go back to the original name")

            let splitDirectory = temp.appendingPathComponent("split", isDirectory: true)
            let splitStore = GiriStore(directory: splitDirectory)
            var cup = GiriEvent(title: "架空杯"); cup.eventFormat = .live; cup.meetingType = .tournament; cup.participants = ["はるか"]
            try splitStore.saveEvent(cup)
            let renamedTitle = try splitStore.splitTournament(cup.id)
            let group = splitStore.tournamentGroup(of: cup.id)
            try check(renamedTitle == "架空杯1" && group.map(\.title) == ["架空杯1", "架空杯2"] && group[1].parentEventId == cup.id && group[1].participants == ["はるか"],
                      "turning on multiple tournaments renames the original to 1 and adds 2")
            try splitStore.addTournament(inside: cup.id)
            try check(splitStore.tournamentGroup(of: cup.id).map(\.title) == ["架空杯1", "架空杯2", "架空杯3"], "more tournaments continue the numbering")
            let restored = try splitStore.mergeTournamentGroup(keeping: cup.id)
            try check(restored == "架空杯" && splitStore.events.count == 1 && splitStore.events[0].title == "架空杯" && splitStore.deletedEvents.count == 2,
                      "turning it off keeps this tournament with its original name and moves the others to recently deleted")

            var casual = GiriEvent(title: "対戦のある会"); casual.eventFormat = .live; casual.meetingType = .casual
            let plainCasual = try JSONSerialization.jsonObject(with: JSONEncoder().encode(casual)) as? [String: Any]
            try check(plainCasual?["battleKind"] == nil, "meetings without battles keep the older JSON shape")
            casual.battleKind = "roundRobin"
            let battle = try JSONDecoder().decode(GiriEvent.self, from: JSONEncoder().encode(casual))
            try check(battle.battleKind == "roundRobin", "the battle format in basic info roundtrips")

            let oldRule = try JSONDecoder().decode(GiriRule.self, from: Data(#"{"id":"old","name":"昔のルール","kind":"live","leagues":[],"specialPlans":[],"stages":[{"id":"s","name":"予選"}]}"#.utf8))
            let oldOnline = try JSONDecoder().decode(GiriRule.self, from: Data(#"{"id":"old2","kind":"online","leagues":["1部","2部"]}"#.utf8))
            try check(oldRule.effectiveScope == .tournament && oldOnline.scope == .regular && oldOnline.leagueDetails.isEmpty && oldOnline.leagueDetail("2部").name == "2部",
                      "rules saved before 0.27 read as live tournaments and online regular seasons")
            let plainRuleJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(oldOnline)) as? [String: Any]
            try check(plainRuleJSON?["leagueDetails"] == nil && plainRuleJSON?["voteBonusPoints"] == nil && plainRuleJSON?["tieBreak"] == nil, "empty new rule fields are not written")

            guard let league = giriRuleTemplates.first(where: { $0.id == "template:two-league-promotion" }) else { throw GiriDataError.invalid("Missing league template") }
            let upper = league.leagueDetail("1部"), lower = league.leagueDetail("2部")
            try check(league.effectiveScope == .regular && league.regularCycleCount == 8 && league.submissionDays == 7 && league.votingDays == 4 && league.voteBonusPoints == 3,
                      "the two-league template has eight cycles, 7/4 day periods and a voting bonus")
            try check(upper.requiredAnswers(cycleCount: 8) == 4 && lower.requiredAnswers(cycleCount: 8) == 1 && upper.relegationCount == 15 && lower.promotionCount == 15
                      && upper.unqualifiedRanksLast && upper.promptChoices == 2 && lower.promptChoices == 4, "league requirements, choices and the 15-person exchange are kept per league")
            try check(league.specialPlans.allSatisfy { !$0.countsInSeason } && league.specialPlans.first?.entrantCount == 7 && league.specialPlans.first?.ranking == GiriRuleScoring.total.rawValue,
                      "playoffs and exhibitions do not count toward the season")
            let roundtripLeague = try JSONDecoder().decode(GiriRule.self, from: JSONEncoder().encode(league))
            try check(roundtripLeague == league, "rules with league details roundtrip")
            try check(giriRuleTemplates.allSatisfy { !$0.name.isEmpty } && giriRuleTemplates.contains { $0.kind == .online && $0.effectiveScope == .tournament }
                      && league.usesScoring, "online tournament templates exist and seasons with leagues use scoring")
            var noSeason = GiriRule(kind: .online)
            try check(!noSeason.usesScoring, "regular rules without leagues or seasons do not ask for scoring")
            noSeason.scope = .tournament
            try check(noSeason.usesScoring, "tournament rules always use scoring")
            try check(giriAdvanceText(count: 8, fraction: nil) == "上位8人" && giriAdvanceText(count: nil, fraction: "1/2") == "上位半数" && giriFractionCount("2/3", of: 10) == 7,
                      "advancement can be a number or a fraction of the field")
            var halfStage = GiriRuleStage(name: "1回戦", advanceFraction: "1/2")
            halfStage.advanceNote = "同点は再投票"
            try check(giriRuleStageResults(GiriRule(kind: .online, scope: .tournament, stages: [halfStage])).first?.memo == "上位半数が勝ち抜け。同点は再投票",
                      "fractional advancement is kept in the stage memo when stages are created from a rule")

            let regularText = """
            架空リーグ ルール
            1部・2部の昇格制です。全8回で1シーズンです。
            規定数以上（1部：結果お題数の1/2以上、2部：8分の1以上）回答した人の得票率で集計します。
            シーズン終了後、1部下位15名と2部上位15名が入れ替えです。
            同率の場合は投稿数が多い方が上位です。1部の集計対象外の人は最下位です。
            プレーオフ：1部上位7名、合計得点順、シーズン成績に含まない
            エキシビションはシーズン成績に含みません。
            投稿期間7日、投票期間4日。1部は2題から1題、2部は4題から1題を選んで回答。
            投票ボーナス3点
            """
            let read = giriRuleReadingText(regularText, into: GiriRule(kind: .online))
            let readUpper = read.rule.leagueDetail("1部"), readLower = read.rule.leagueDetail("2部")
            try check(read.rule.submissionDays == 7 && read.rule.votingDays == 4 && read.rule.regularCycleCount == 8 && read.rule.leagues == ["1部", "2部"] && read.rule.voteBonusPoints == 3,
                      "reading a rule page fills periods, cycles, leagues and the voting bonus")
            try check(readUpper.requiredFraction == "1/2" && readLower.requiredFraction == "1/8" && readUpper.relegationCount == 15 && readLower.promotionCount == 15
                      && readUpper.promptChoices == 2 && readLower.promptChoices == 4 && readUpper.unqualifiedRanksLast && !readLower.unqualifiedRanksLast,
                      "per-league requirements, exchanges and prompt choices are read separately")
            let playoff = read.rule.specialPlans.first { $0.kind == .playoff }
            try check(playoff?.entrantCount == 7 && playoff?.entrantLeague == "1部" && playoff?.ranking == GiriRuleScoring.total.rawValue && playoff?.countsInSeason == false
                      && read.rule.specialPlans.contains { $0.kind == .exhibition } && read.rule.tieBreak.contains("投稿数"), "playoffs, exhibitions and tie breaks are read")

            let tournamentText = """
            架空グランプリ
            お題毎に上位半数が勝ち抜けです。
            1〜4回戦、準決勝、決勝の順に進みます。準決勝だけタイマン。
            """
            let cupRead = giriRuleReadingText(tournamentText, into: GiriRule(kind: .online, scope: .tournament))
            try check(cupRead.rule.stages.map(\.name) == ["1回戦", "2回戦", "3回戦", "4回戦", "準決勝", "決勝"], "reading a tournament page expands the round range in order")
            try check(cupRead.rule.stages.dropLast().allSatisfy { $0.advanceFraction == "1/2" } && cupRead.rule.stages.last?.advanceFraction == nil
                      && cupRead.rule.stages.first { $0.name == "準決勝" }?.lineup == "タイマン（1対1）", "half advancement applies before the final and the semifinal format is read")
            let unreadable = giriRuleReadingText("こんにちは", into: GiriRule(kind: .online))
            try check(unreadable.found.isEmpty && unreadable.rule == GiriRule(id: unreadable.rule.id, kind: .online, updatedAt: unreadable.rule.updatedAt), "text without rules changes nothing")
        }

        // 0.28 participation from the roster, the live-show meeting type and reading the meeting type.
        do {
            let me: (String) -> Bool = { $0 == "わたし" }
            var meeting = GiriEvent(title: "名簿のある会"); meeting.eventFormat = .live; meeting.organizer = "はるか"
            try check(!meeting.hasEnteredRoster && meeting.listedSelfRole(isSelf: me) == nil, "meetings without a roster keep choosing participation")
            meeting.participants = ["わたし", "たろう"]
            try check(meeting.hasEnteredRoster && meeting.listedParticipationTitle(isSelf: me) == "参加", "being in the participants means taking part")
            meeting.participants = ["たろう"]; meeting.coOrganizers = ["わたし"]
            try check(meeting.listedSelfRole(isSelf: me) == .staff && meeting.listedParticipationTitle(isSelf: me) == "主催", "being a co-host means hosting")
            meeting.coOrganizers = []; meeting.mcs = ["わたし"]
            try check(meeting.listedParticipationTitle(isSelf: me) == "運営", "an MC who is not a host is staff")
            meeting.mcs = []; meeting.hasReserves = true; meeting.reserves = ["わたし"]
            try check(meeting.listedParticipationTitle(isSelf: me) == "リザーバー", "being a reserve comes from the reserve list")
            meeting.reserves = []
            try check(meeting.hasEnteredRoster && meeting.listedSelfRole(isSelf: me) == nil, "not being in any list leaves spectating, interested or not attending")

            var show = GiriEvent(title: "架空ライブ"); show.eventFormat = .live; show.meetingType = .casual
            let plainShow = try JSONSerialization.jsonObject(with: JSONEncoder().encode(show)) as? [String: Any] ?? [:]
            try check(plainShow["isLiveShow"] == nil, "meetings that are not live shows keep the older JSON shape")
            show.isLiveShow = true
            let decodedShow = try JSONDecoder().decode(GiriEvent.self, from: JSONEncoder().encode(show))
            try check(decodedShow.isLiveShowEvent && decodedShow.meetingTitle == "ライブ" && decodedShow.meetingFilterKey == "show", "a live show roundtrips and is listed as ライブ")
            var onlineShow = show; onlineShow.eventFormat = .onlineLong
            try check(!onlineShow.isLiveShowEvent && onlineShow.meetingTitle == "通常", "live shows are only for in-person meetings")

            try check(giriInferredMeetingKind(title: "第3回 架空組手", text: "") == "kumite", "kumite comes from the title")
            try check(giriInferredMeetingKind(title: "架空杯", text: "") == "tournament" && giriInferredMeetingKind(title: "架空カップ2026", text: "") == "tournament",
                      "cup-style titles are tournaments")
            try check(giriInferredMeetingKind(title: "夜の大喜利会", text: "予選のあと決勝を行います\n前回優勝：はるか") == "tournament", "finals and previous winners mean a tournament")
            try check(giriInferredMeetingKind(title: "架空大喜利ライブ", text: "前売チケット 2000円\n当日券あり") == "show"
                      && giriInferredMeetingKind(title: "夜の会", text: "チケット販売中\n前売2000円\n客席は自由席です") == "show", "tickets and seats mean a live show")
            try check(giriInferredMeetingKind(title: "夜の会", text: "今回のテーマは春\nコンセプトは「縛り」\n特別ルールあり") == "project", "many concept words mean a project")
            try check(giriInferredMeetingKind(title: "夜の大喜利会", text: "参加費500円\n初心者歓迎") == nil, "a plain meeting keeps the current choice")
            try check(giriRuleTemplates.contains { $0.id == "template:two-league-promotion" && $0.name == "大喜利天文台(S28～S29)" }, "the two-league template carries the requested name")
        }

        // 0.28 seasons with single and tag divisions, per-league schedules and entry periods.
        do {
            guard let s30 = giriRuleTemplates.first(where: { $0.id == "template:two-league-tag-s30" }) else { throw GiriDataError.invalid("Missing S30 template") }
            let upper = s30.leagueDetail("1部"), lower = s30.leagueDetail("2部")
            try check(s30.name == "大喜利天文台(S30～)" && upper.topAnswerCount == 8 && lower.topAnswerCount == 4 && upper.stayCount == 35
                      && upper.unqualifiedRanksLast && lower.unqualifiedExcluded && lower.entryDays == 1 && lower.submissionDays == 6 && upper.answersPerPrompt == 2,
                      "the S30 template keeps top-N averages, stays, shortfall handling and per-league schedules")
            let tagUpper = s30.leagueDetail("1部", tag: true), tagLower = s30.leagueDetail("2部", tag: true)
            try check(tagUpper.relegationCount == 8 && tagUpper.stayCount == 17 && tagLower.promotionCount == 8 && s30.tagDivision?.playoffEntrants == 4
                      && s30.tagDivision?.memberShortfallZero == true && s30.tagDivision?.teamScoring == "sum", "the tag division has its own exchange counts and playoff size")
            try check(try JSONDecoder().decode(GiriRule.self, from: JSONEncoder().encode(s30)) == s30, "rules with a tag division roundtrip")
            let plainS28 = try JSONSerialization.jsonObject(with: JSONEncoder().encode(GiriRule(name: "タッグなし", kind: .online))) as? [String: Any] ?? [:]
            try check(plainS28["tagDivision"] == nil && plainS28["entryDays"] == nil && plainS28["entryNote"] == nil, "rules without tags or entry keep the older JSON shape")

            var site = OnlineSite(name: "架空リーグ")
            let plainSite = try JSONSerialization.jsonObject(with: JSONEncoder().encode(site)) as? [String: Any] ?? [:]
            try check(plainSite["division"] == nil && plainSite["tagPartner"] == nil, "single-division sites keep the older JSON shape")
            site.division = "tag"; site.tagPartner = "はるか"
            let decodedSite = try JSONDecoder().decode(OnlineSite.self, from: JSONEncoder().encode(site))
            try check(decodedSite.division == "tag" && decodedSite.tagPartner == "はるか", "the tag division and partner roundtrip")
            site.affiliation = "2部"
            giriApplyRule(s30, to: &site)
            try check(site.submissionDays == 6 && site.votingDays == 4 && site.cycleSettings?.intervalDays == 7,
                      "a league's own posting days are used for that league and the entry day keeps the weekly cadence")
            site.affiliation = "1部"
            giriApplyRule(s30, to: &site)
            try check(site.submissionDays == 7, "the first league uses the rule's posting days")

            var cup = GiriEvent(title: "架空グランプリ"); cup.eventFormat = .live; cup.meetingType = .tournament
            let start = Date(timeIntervalSince1970: 1_800_000_000); cup.startsAt = start
            var entryRule = GiriRule(name: "エントリーあり", kind: .live, scope: .tournament); entryRule.entryDays = 7; entryRule.capacity = 32
            giriApplyRule(entryRule, to: &cup)
            try check(cup.entryEnd == start && cup.entryStart == Calendar.current.date(byAdding: .day, value: -7, to: start), "a tournament rule's entry period is placed before the start")

            let singlePage = """
            ルール
            昇格・降格
            1シーズンの成績で、1部の下位15名と2部の上位15名が入れ替わります。
            H得票率
            シーズン中投稿したボケのうち、得票率が高いもの（1部は上から8ボケ、2部は上から4ボケ）を平均した値です。
            1部 NIGHT
            成績順に上からの8ボケの得票率を平均
            上位35名が残留
            下位15名が降格
            2部 DAY
            成績順に上からの4ボケの得票率を平均
            上位15名が昇格
            それ以外は残留
            1部は、投稿数が8ボケに満たない場合は最下位扱いとなります。
            2部は、投稿数が4ボケに満たない場合は集計対象外となります。
            同率の場合は、投稿数が多い人を上位とします。
            シーズン中のランキングは、1部は結果お題のうち1/2以上の投稿数がある方・2部は結果お題のうち1/4以上の投稿数がある方を対象に集計されます。
            エントリー・投稿・投票
            自分が投稿したお題に投票すると、投票ボーナス3点が加算されます。1シーズンに8回お題が出題されます。
            1部は1題につき2投稿、2部は1題につき1投稿可能です。
            1部 NIGHT
            2題から1題
            投稿7日間（水曜23:00〜翌水曜23:00）
            投票4日間（水曜23:00〜日曜23:00）
            2部 DAY
            4題から1題
            エントリー1日間（水曜23:00〜木曜23:00）
            投稿6日間（木曜23:00〜水曜23:00）
            投票4日間（水曜23:00〜日曜23:00）
            エントリーについて
            エントリーは先着順です。エントリーは取り下げられません。
            プレーオフ
            各シーズンの予選終了後、1部の成績上位者で優勝を決定するプレーオフを行います。
            """
            let single = giriRuleReadingText(singlePage, into: GiriRule(kind: .online)).rule
            let one = single.leagueDetail("1部"), two = single.leagueDetail("2部")
            try check(single.leagues == ["1部", "2部"] && single.regularCycleCount == 8 && single.submissionDays == 7 && single.votingDays == 4 && single.voteBonusPoints == 3,
                      "the single page fills periods, cycles and the voting bonus")
            try check(one.topAnswerCount == 8 && two.topAnswerCount == 4 && one.stayCount == 35 && one.relegationCount == 15 && two.promotionCount == 15,
                      "league headings carry the top-N average and stay/exchange counts")
            try check(one.unqualifiedRanksLast && two.unqualifiedExcluded && one.requiredFraction == "1/2" && two.requiredFraction == "1/4",
                      "shortfall handling and ranking requirements are read per league")
            try check(one.subtitle == "NIGHT" && two.subtitle == "DAY" && one.promptChoices == 2 && two.promptChoices == 4 && one.answersPerPrompt == 2 && two.answersPerPrompt == 1,
                      "league names, prompt choices and answers per prompt are read")
            try check(two.entryDays == 1 && two.submissionDays == 6 && one.submissionDays == nil && two.votingDays == nil && single.entryNote.contains("先着"),
                      "per-league entry and posting days are read and equal days stay on the rule")
            try check(single.tagDivision == nil, "a single page does not create a tag division")

            let tagPage = """
            昇格・降格
            1シーズンの成績で、1部の下位8タッグと2部の上位8タッグが入れ替わります。
            1部 NIGHT
            成績順に上からの8ボケの得票率を平均
            2人のH得票率を合計
            上位17タッグが残留
            下位8タッグが降格
            2部 DAY
            成績順に上からの4ボケの得票率を平均
            2人のH得票率を合計
            上位8タッグが昇格
            1部は、タッグを組んでいない人は最下位扱いとなります。
            2部は、タッグを組んでいない人は集計対象外となります。
            同率の場合は、投稿数が多いタッグを上位とします。
            投稿数が満たない人は、H得票率0として扱われます。
            タッグの結成は、シーズン中いつでも可能です。
            プレーオフ
            各シーズンの予選終了後、1部の成績上位4タッグで優勝を決定するプレーオフを行います。
            """
            let tagged = giriRuleReadingText(tagPage, into: single).rule
            let tagOne = tagged.leagueDetail("1部", tag: true), tagTwo = tagged.leagueDetail("2部", tag: true)
            try check(tagged.tagDivision != nil && tagOne.relegationCount == 8 && tagOne.stayCount == 17 && tagTwo.promotionCount == 8 && tagOne.topAnswerCount == 8,
                      "the tag page fills the tag division's counts")
            try check(tagOne.unqualifiedRanksLast && tagTwo.unqualifiedExcluded && tagged.tagDivision?.memberShortfallZero == true
                      && tagged.tagDivision?.playoffEntrants == 4 && tagged.tagDivision?.tieBreak.contains("タッグ") == true && !(tagged.tagDivision?.formationNote.isEmpty ?? true),
                      "unpaired players, zero for short members, tie breaks and the playoff size are read")
            try check(tagged.leagueDetail("1部").stayCount == 35 && tagged.leagueDetail("1部").relegationCount == 15, "reading the tag page keeps the single division as it was")
        }

        // 0.28 team answers credited to the drafter, tag partner rates and entry deadline notices.
        do {
            let me: (String) -> Bool = { $0 == "わたし" }
            var plainRecord = AnswerRecord(text: "回答")
            let plainJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(plainRecord)) as? [String: Any] ?? [:]
            try check(plainJSON["drafter"] == nil && plainJSON["isTeammate"] == nil && plainJSON["answerer"] as? String == "", "answers without team data keep the older JSON shape")
            plainRecord.drafter = "はるか"; plainRecord.isTeammate = false
            let decodedRecord = try JSONDecoder().decode(AnswerRecord.self, from: JSONEncoder().encode(plainRecord))
            try check(decodedRecord.drafter == "はるか" && decodedRecord.isOwn && !decodedRecord.countsForSelf && decodedRecord.creditedName == "はるか" && decodedRecord.isTeamCredit,
                      "a team answer drafted by a teammate is credited to the teammate")
            var teammateRecord = AnswerRecord(text: "メンバーの回答", answerer: "たろう"); teammateRecord.isTeammate = true
            try check(!teammateRecord.isOwn && teammateRecord.creditedName == "たろう" && teammateRecord.isTeamCredit && AnswerRecord(text: "自分").countsForSelf,
                      "teammates' answers are credited to them and own answers stay mine")

            var teamCup = GiriEvent(title: "架空チーム杯"); teamCup.meetingType = .tournament; teamCup.tournamentFormat = .team; teamCup.eventFormat = .onlineLong
            teamCup.teams = [GiriTeam(name: "自分のチーム", members: ["わたし", "はるか", "たろう"], isMine: true), GiriTeam(name: "相手", members: ["じろう"])]
            try check(teamCup.teammates(isSelf: me) == ["はるか", "たろう"], "teammates are the other members of my team")
            var single = teamCup; single.tournamentFormat = .individual
            try check(single.teammates(isSelf: me).isEmpty, "individual tournaments have no teammates")

            var cycle = GiriEvent(title: "架空サイト 第1回"); cycle.eventFormat = .onlineLong; cycle.onlineSiteId = "site-x"; cycle.siteSeasonID = "s1"
            var mine = ThoughtNote(title: "お題", kind: .answers); mine.eventId = cycle.id; mine.usesAnswerRecords = true
            var drafted = AnswerRecord(text: "相手が原案", isSubmitted: true, points: 30, voterCount: 100); drafted.drafter = "はるか"
            var partnerAnswer = AnswerRecord(text: "相手の回答", points: 10, voterCount: 100, answerer: "はるか")
            partnerAnswer.isTeammate = false
            mine.answerRecords = [AnswerRecord(text: "自分の回答", isSubmitted: true, points: 20, voterCount: 100), drafted, partnerAnswer]
            let own = giriSeasonTotals(siteID: "site-x", seasonID: "s1", seasonName: "", events: [cycle], notes: [mine])
            try check(own.submittedAnswerCount == 1 && own.averageVoteRate == 20, "answers drafted by someone else do not count in my season")
            let partner = giriPersonSeasonRate(name: "はるか", siteID: "site-x", seasonID: "s1", seasonName: "", events: [cycle], notes: [mine], topCount: 1)
            try check(partner.sampleCount == 2 && partner.countedSampleCount == 1 && partner.averageVoteRate == 30, "the partner's rate uses their recorded answers and keeps the top ones")
            try check(giriTagSeasonRate(own: 20, ownCount: 4, partner: 30, partnerCount: 4, topCount: 4, scoring: "sum", shortfallZero: true) == 50
                      && giriTagSeasonRate(own: 20, ownCount: 4, partner: 30, partnerCount: 2, topCount: 4, scoring: "sum", shortfallZero: true) == 20
                      && giriTagSeasonRate(own: 20, ownCount: 4, partner: 30, partnerCount: 4, topCount: 4, scoring: "average", shortfallZero: false) == 25
                      && giriTagSeasonRate(own: 20, ownCount: 4, partner: nil, partnerCount: nil, topCount: 4, scoring: "sum", shortfallZero: false) == nil,
                      "tag totals add or average the two and count a short member as zero when the rule says so")

            var tagSite = OnlineSite(name: "架空サイト")
            let plainTagSite = try JSONSerialization.jsonObject(with: JSONEncoder().encode(tagSite)) as? [String: Any] ?? [:]
            try check(plainTagSite["tagPartnerRates"] == nil, "sites without typed partner rates keep the older JSON shape")
            tagSite.tagPartnerRates = ["s1": 12.5]
            try check(try JSONDecoder().decode(OnlineSite.self, from: JSONEncoder().encode(tagSite)).tagPartnerRates == ["s1": 12.5], "typed partner rates roundtrip")

            let base = GiriDates.parse("2026-11-05T00:00:00Z") ?? Date()
            var entryCup = GiriEvent(title: "エントリーのある大会"); entryCup.eventFormat = .onlineLong; entryCup.meetingType = .tournament
            entryCup.entryStart = base.addingTimeInterval(86400); entryCup.entryEnd = base.addingTimeInterval(4 * 86400)
            var prefs = AppPreferences(notificationsEnabled: true); prefs.entryLeadMinutes = 60
            let reminders = planNativeReminders(events: [entryCup], preferences: prefs, now: base)
            try check(reminders.contains { $0.id.hasSuffix(":entry-end") && $0.date == base.addingTimeInterval(4 * 86400 - 3600) }
                      && reminders.contains { $0.id.hasSuffix(":entry-start") }, "entry start and deadline notices are both planned")
            try check(reminders.contains { $0.subtitle == "エントリー締切の1時間前" && $0.body.hasPrefix(GiriDateText.dateTime(entryCup.entryEnd)) },
                      "the entry deadline notice displays the closing time")
            var noEnd = prefs; noEnd.entryEndNotify = false
            try check(!planNativeReminders(events: [entryCup], preferences: noEnd, now: base).contains { $0.id.hasSuffix(":entry-end") }, "the deadline notice can be turned off")
            let oldPrefs = try JSONDecoder().decode(AppPreferences.self, from: Data("{}".utf8))
            try check(oldPrefs.entryEndNotify, "older preferences turn the entry deadline notice on")
        }

        // 0.28 team-born answers, per-stage members and per-cycle tag partners.
        do {
            let me: (String) -> Bool = { $0 == "わたし" }
            var teamBorn = AnswerRecord(text: "チームの回答", isSubmitted: true, points: 40, voterCount: 100); teamBorn.isTeamAnswer = true
            try check(teamBorn.isTeamBorn && !teamBorn.countsForSelf && teamBorn.creditedName.isEmpty && !teamBorn.isTeamCredit,
                      "a team answer without a drafter belongs to nobody")
            var selfDrafted = teamBorn; selfDrafted.drafter = giriSelfDrafter
            try check(selfDrafted.countsForSelf && selfDrafted.creditedName.isEmpty && !selfDrafted.isTeamCredit, "choosing myself as the drafter counts it for me")

            var teamCup = GiriEvent(title: "架空チーム杯"); teamCup.meetingType = .tournament; teamCup.tournamentFormat = .team; teamCup.eventFormat = .onlineLong
            teamCup.teams = [GiriTeam(name: "自分のチーム", members: ["わたし", "はるか", "たろう"], isMine: true)]
            var note = ThoughtNote(title: "お題", kind: .answers); note.eventId = teamCup.id; note.usesAnswerRecords = true
            note.answerRecords = [AnswerRecord(text: "出した回答", isSubmitted: true)]
            try check(giriMarkingTeamAnswers(note, event: teamCup).answerRecords.allSatisfy(\.isTeamAnswer), "answers in team tournaments are marked as team answers")
            var soloCup = teamCup; soloCup.tournamentFormat = .individual
            try check(giriMarkingTeamAnswers(note, event: soloCup).answerRecords.allSatisfy { !$0.isTeamAnswer }, "individual tournaments keep answers as mine")

            var wide = ResultStage(); wide.name = "予選"; wide.stageId = "stage-a"
            wide.members = ["わたし", "はるか", "たろう", "じろう"]; wide.absentMembers = ["たろう"]
            var round = ResultStage(); round.roundId = "round-a"; round.stageId = "stage-a"
            teamCup.tournamentResult = TournamentResult(stages: [wide, round])
            try check(teamCup.teammates(isSelf: me, stageID: wide.id) == ["はるか", "たろう"], "without member changes the team stays the same")
            teamCup.hasMemberChanges = true
            try check(teamCup.teammates(isSelf: me, stageID: wide.id) == ["はるか", "じろう"] && teamCup.teammates(isSelf: me, stageID: "round-a") == ["はるか", "じろう"],
                      "member changes add and drop members for the stage and its rounds")
            let stageJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ResultStage())) as? [String: Any] ?? [:]
            try check(stageJSON["members"] == nil && stageJSON["absentMembers"] == nil, "stages without member changes keep the older JSON shape")
            try check(try JSONDecoder().decode(ResultStage.self, from: JSONEncoder().encode(wide)).absentMembers == ["たろう"], "stage members roundtrip")

            var ruleStage = GiriRuleStage(name: "予選2試合目"); ruleStage.memberChange = "add"; ruleStage.memberChangeCount = 1
            try check(ruleStage.memberChangeText == "1人まで増やせる", "a stage can allow adding a member")
            var memberRule = GiriRule(name: "途中で増える", kind: .online, scope: .tournament, tournamentFormat: .team, stages: [ruleStage])
            memberRule.hasMemberChanges = true
            var ruled = GiriEvent(title: "架空の大会"); ruled.eventFormat = .onlineLong; ruled.meetingType = .tournament
            giriApplyRule(memberRule, to: &ruled)
            try check(ruled.hasMemberChanges && ruled.tournamentFormat == .team && giriRuleStageResults(memberRule).first?.memo.contains("1人まで増やせる") == true,
                      "a rule with member changes turns them on for the tournament and notes each stage")
            let plainEvent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(GiriEvent(title: "会"))) as? [String: Any] ?? [:]
            try check(plainEvent["tagPartner"] == nil && plainEvent["hasMemberChanges"] == nil, "events without tags or member changes keep the older JSON shape")

            var site = OnlineSite(name: "架空サイト"); site.id = "tag-site"
            func cycle(_ partner: String, day: Double) -> GiriEvent {
                var event = GiriEvent(title: "架空サイト"); event.onlineSiteId = site.id; event.siteSeasonID = "s30"; event.tagPartner = partner
                var round = EventRound(); round.submissionStart = Date(timeIntervalSince1970: day * 86400); event.rounds = [round]
                return event
            }
            let cycles = [cycle("はるか", day: 1), cycle("はるか", day: 8), cycle("たろう", day: 15), cycle("", day: 22)]
            let partners = giriSeasonTagPartners(site: site, seasonID: "s30", events: cycles)
            try check(partners.map(\.name) == ["はるか", "たろう"] && partners.map(\.cycles) == [2, 1], "season partners come from each cycle, most frequent first")
            try check(giriLastTagPartner(site: site, events: cycles) == "たろう", "the next cycle suggests the latest partner")
            try check(giriSeasonTagPartners(site: site, seasonID: "other", events: cycles).isEmpty, "single-only seasons have no partners")
        }

        // 0.29 rules from numbered stages, teams from comments and the meeting type on event pages.
        do {
            let ruleText = [
                "【ルール】",
                "①ウォーミングアップ（8人4ブロック 3分）",
                "ここでも各組ごとに印象審査（3票振り分け）を行う。",
                "②予選（8人2ブロック）",
                "各組上位4名が本戦へ",
                "③本戦（8人1ブロック）",
                "④決勝（4人）",
                "⑤ひとしきりの祝福と撤収",
            ]
            let numbered = giriNumberedRuleStages(ruleText)
            try check(numbered.map(\.name) == ["ウォーミングアップ", "予選", "本戦", "決勝"], "numbered items become stages and closing items are skipped")
            try check(numbered.map(\.stageKind) == [.other, .qualifier, .main, .final] && numbered[0].lineup == "8人4ブロック 3分"
                      && numbered[0].judging == "印象審査（3票振り分け）" && numbered[1].advanceCount == 4 && numbered[1].advanceNote == "各組上位4",
                      "stage kinds, formats, judging and per-group advancement are read from the lines under each item")
            let read = giriRuleReadingText(ruleText.joined(separator: "\n"), into: GiriRule(kind: .live, scope: .tournament))
            try check(read.rule.stages.count == 4 && read.rule.judging == "印象審査（3票振り分け）" && !read.found.isEmpty, "rule reading uses the numbered stages")
            let knockout = giriRuleReadingText("第6回架空タイマントーナメント（タッグ）\n1回戦\n準決勝\n決勝", into: GiriRule(kind: .live, scope: .tournament)).rule
            try check(knockout.knockout && knockout.tournamentFormat == .pair, "a one-on-one tag tournament is read as a knockout for pairs")

            try check(giriInferredTournamentFormat(title: "第6回架空タイマントーナメント（タッグ）", lines: []) == .pair
                      && giriInferredTournamentFormat(title: "架空チーム対抗戦", lines: []) == .team
                      && giriInferredTournamentFormat(title: "架空杯", lines: ["個人で参加"]) == nil, "tag and team tournaments come from the title")
            let teams = giriEventPageTeams(["チーム名：架空ズ", "メンバー：はるか・たろう", "【ねこ組】じろう＆さぶろう", "架空団（しろう・ごろう）",
                                            "②予選（8人2ブロック 3名×16）", "日時：8/30(日)"], known: [])
            try check(teams.map(\.name) == ["架空ズ", "ねこ組", "架空団"] && teams.map(\.members) == [["はるか", "たろう"], ["じろう", "さぶろう"], ["しろう", "ごろう"]],
                      "team names and members are read from descriptions and comments, but counts are not names")

            func line(_ text: String, _ y: Double, height: Double = 0.01) -> GiriOCRLine { GiriOCRLine(text: text, midX: 0.5, midY: y, height: height, minX: 0.05) }
            let page = [line("2026年8月15日(土) 13:00", 0.05, height: 0.02), line("架空の鳩時計杯", 0.08, height: 0.02)]
                + ruleText.enumerated().map { line($0.element, 0.12 + Double($0.offset) * 0.02) }
            let draft = giriEventPageDraft(lines: page, known: [], venues: [], now: GiriDates.parse("2026-07-01T00:00:00Z") ?? Date())
            try check(draft.meetingKind == "tournament" && draft.rule?.stages.count == 4 && draft.rule?.kind == .live, "an event page with a cup title and numbered rules gives the type and the rule")
        }

        // 0.29 stronger name/venue matching, venue rooms and X accounts.
        do {
            try check(giriMatchRegisteredName("はるか★大喜利垢", known: ["はるか"]) == "はるか" && giriMatchRegisteredName("🍣たろうさん", known: ["たろう"]) == "たろう",
                      "a registered name inside decorations is matched")
            try check(giriSplitVenueRoom("架空市 架空会館 第2会議室", venues: ["架空会館"]) == ("架空会館", "第2会議室"), "a registered venue in the middle is used")
            try check(giriRegisteredVenue(in: ["第3回 架空杯", "場所：架空会館（2F）"], venues: ["架空会館", "架空"]) == "架空会館", "the longest registered venue on the page is used")
            try check(giriRegisteredVenue(in: ["会場：架空ホール", "東京都架空区架空町1-2-3"], venues: ["別の名前の会館"],
                                          addresses: ["別の名前の会館": "東京都架空区架空町1丁目2"]) == "別の名前の会館", "a venue written differently is matched by address")
            try check(giriAddressKey("東京都架空区架空町1丁目2") == "架空区架空町" && giriAddressKey("東京都1") == nil, "address keys drop the prefecture and street numbers")
            try check(giriRegisteredRoom(in: ["場所：架空会館 第２会議室"], rooms: ["第2会議室", "大会議室"]) == "第2会議室", "registered rooms are found on the page")

            var venue = GiriVenue(name: "架空会館")
            let plainVenue = try JSONSerialization.jsonObject(with: JSONEncoder().encode(venue)) as? [String: Any] ?? [:]
            try check(plainVenue["rooms"] == nil, "venues without rooms keep the older JSON shape")
            venue.rooms = ["第2会議室"]
            try check(try JSONDecoder().decode(GiriVenue.self, from: JSONEncoder().encode(venue)).rooms == ["第2会議室"], "venue rooms roundtrip")

            var player = GiriPlayer(name: "はるか")
            let plainPlayer = try JSONSerialization.jsonObject(with: JSONEncoder().encode(player)) as? [String: Any] ?? [:]
            try check(plainPlayer["xAccounts"] == nil, "players without X accounts keep the older JSON shape")
            player.xAccounts = [GiriXAccount(handle: "https://x.com/haruka_ogiri?s=20", displayName: "はるか＠大喜利の鬼")]
            try check(player.xAccounts[0].cleanHandle == "haruka_ogiri" && GiriXAccount(handle: "@@abc").cleanHandle == "abc", "X handles drop @ and URLs")
            try check(try JSONDecoder().decode(GiriPlayer.self, from: JSONEncoder().encode(player)).xAccounts == player.xAccounts, "X accounts roundtrip")

            let xDirectory = temp.appendingPathComponent("x-accounts", isDirectory: true)
            let xStore = GiriStore(directory: xDirectory)
            try xStore.savePlayer(player)
            try check(xStore.xAccountOwners[playerSearchKey("はるか＠大喜利の鬼")] == "はるか" && xStore.xAccountOwners[playerSearchKey("haruka_ogiri")] == "はるか"
                      && xStore.players.first?.xAccounts.first?.handle == "haruka_ogiri", "X names and IDs point to the player and handles are saved clean")
            var roomVenue = GiriVenue(name: "架空会館"); roomVenue.rooms = ["第2会議室"]
            try xStore.saveVenue(roomVenue)
            var used = GiriEvent(title: "部屋の会"); used.eventFormat = .live; used.venue = "架空会館"; used.venueRoom = "和室"
            try xStore.saveEvent(used)
            try check(xStore.rooms(forVenue: "架空会館") == ["第2会議室", "和室"], "room suggestions list registered rooms first, then used ones")
        }

        // 0.30 event pages: wrapped titles, the page owner as organizer, co-organizers, cut-off names, X names and team options.
        do {
            func row(_ text: String, _ y: Double, x: Double = 0.3, h: Double = 0.006) -> GiriOCRLine { GiriOCRLine(text: text, midX: x, midY: y, height: h) }
            let page = [row("2026年8月30日(日)", 0.02, h: 0.010), row("途中参加OK", 0.035, x: 0.15),
                        row("8/30(日) 午後13時〜 みどり区民", 0.05, h: 0.010), row("センター　夏の会「えんどれす」", 0.065, h: 0.010),
                        row("第2部　ひかりタイマン杯", 0.08, h: 0.010), row("（タッグ）", 0.095, h: 0.010),
                        row("さくらD", 0.12), row("[14 views]", 0.135), row("詳細", 0.16),
                        row("共催：みかん星人・なつめさん", 0.18), row("会場：みどり区民センター 301", 0.20), row("第2部は主催のさくらDです！！", 0.22)]
            let draft = giriEventPageDraft(lines: page, known: [], venues: [], now: GiriDates.parse("2026-07-01T00:00:00Z") ?? Date())
            try check(draft.title == "夏の会「えんどれす」第2部　ひかりタイマン杯（タッグ）", "a wrapped title is joined without its leading date and venue")
            try check(draft.organizer == "さくらD", "the page owner below the title is the organizer, not a line of the title")
            try check(draft.coOrganizers == ["みかん星人", "なつめ"] && draft.venue == "みどり区民センター" && draft.venueRoom == "301", "co-organizers are read from the description")
            try check(giriTrimmedEventPageTitle("2026/8/30(日) 19:00〜21:00 架空の会") == "架空の会" && giriTrimmedEventPageTitle("8月の会") == "8月の会", "only a leading date and time are removed from titles")
            try check(giriEventPageCoOrganizers(["今回はひかり会さんとの共催です"], known: ["ひかり会"]) == ["ひかり会"]
                      && giriEventPageCoOrganizers(["今回は知らない会との共催です"], known: []).isEmpty, "co-organizers in sentences need a registered name")

            let cut = giriCleanParticipantText("pode crer.......")
            try check(cut.name == "pode crer" && cut.truncated && giriCleanParticipantText("みかん星人．．．").truncated && giriCleanParticipantText("なつめ. . .").name == "なつめ",
                      "names cut with dots of any kind are marked as cut off")
            let cutCandidates = giriParticipantCandidates(entries: [(text: "ポジクル", section: .participants), (text: "pode crer.......", section: .participants)], known: ["ポジクル", "pode crer(ポジクル)"])
            try check(cutCandidates.count == 2 && cutCandidates[1].registered == "pode crer(ポジクル)", "a cut-off name is matched to a registered alias")

            var xPlayer = GiriPlayer(name: "ポジクル")
            let plainX = try JSONSerialization.jsonObject(with: JSONEncoder().encode(xPlayer)) as? [String: Any] ?? [:]
            try check(plainX["twitterName"] == nil, "players without an X name keep the older JSON shape")
            xPlayer.twitterUrl = "https://x.com/pozikuru"; xPlayer.twitterName = "ぽじ@ネタ帳"
            try check(xPlayer.twitterHandle == "pozikuru" && xPlayer.xMatchNames == ["ぽじ@ネタ帳", "pozikuru"] && GiriPlayer(name: "a", twitterUrl: "https://example.com/a").twitterHandle.isEmpty,
                      "the link's X name and ID are used for matching")
            try check(try JSONDecoder().decode(GiriPlayer.self, from: JSONEncoder().encode(xPlayer)).twitterName == "ぽじ@ネタ帳", "X names roundtrip")
            let xNameStore = GiriStore(directory: temp.appendingPathComponent("x-names", isDirectory: true))
            try xNameStore.savePlayer(xPlayer)
            try check(xNameStore.xAccountOwners[playerSearchKey("ぽじ@ネタ帳")] == "ポジクル" && xNameStore.xAccountOwners[playerSearchKey("@pozikuru")] == "ポジクル", "the link's X name points to the player")

            var teamEvent = GiriEvent(title: "タッグの会")
            let plainTeam = try JSONSerialization.jsonObject(with: JSONEncoder().encode(teamEvent)) as? [String: Any] ?? [:]
            try check(plainTeam["noTeamNames"] == nil, "events with team names keep the older JSON shape")
            teamEvent.noTeamNames = true
            try check(try JSONDecoder().decode(GiriEvent.self, from: JSONEncoder().encode(teamEvent)).noTeamNames, "the no-team-names choice roundtrips")
        }

        // 0.30.1 tall pages and entry lists (fictional names only).
        do {
            // 縦に長い画面では行の間が 0.004 より狭い。高さの半分で行を分けるので、左右の位置で入れ替わらない。
            let tallRows = [GiriOCRLine(text: "一行目", midX: 0.8, midY: 0.0100, height: 0.0012), GiriOCRLine(text: "二行目", midX: 0.2, midY: 0.0125, height: 0.0012),
                            GiriOCRLine(text: "右", midX: 0.7, midY: 0.0126, height: 0.0012)]
            try check(giriReadingOrder(tallRows).map(\.text) == ["一行目", "二行目", "右"], "rows on tall pages keep their top-to-bottom order")
            func tall(_ text: String, _ y: Double, h: Double = 0.0008) -> GiriOCRLine { GiriOCRLine(text: text, midX: 0.4, midY: y, height: h) }
            let tallPage = [tall("2026年9月6日(日)", 0.0100, h: 0.0012), tall("9/6(日) 午後2時〜 みどり", 0.0125, h: 0.0012),
                            tall("会館　秋の会「ながい", 0.0140, h: 0.0012), tall("なまえ」第1部", 0.0155, h: 0.0012),
                            tall("かえでP", 0.0175), tall("[3 views]", 0.0185), tall("詳細", 0.0200), tall("場所：みどり会館", 0.0215)]
            let tallDraft = giriEventPageDraft(lines: tallPage, known: [], venues: [], now: GiriDates.parse("2026-07-01T00:00:00Z") ?? Date())
            try check(tallDraft.title == "秋の会「ながいなまえ」第1部" && tallDraft.organizer == "かえでP", "titles and owners are read on tall pages")

            let entryLines = ["【出場者】", "1. かえで・もみじ", "2. つばき、さざんか（架空大学）", "3. はるか、たろう（架空ズ）", "4. ゆり",
                              "【架空ズ】はるか・たろう", "【ねこ組】おちあい・じろう", "①予選（8人2ブロック）", "②決勝（4人）"]
            let entryTeams = giriEventPageTeams(entryLines, known: [], roster: ["おちあいはるみ", "じろう"])
            try check(entryTeams.map(\.name) == ["", "架空大学", "架空ズ", "", "ねこ組"]
                      && entryTeams.map(\.members) == [["かえで", "もみじ"], ["つばき", "さざんか"], ["はるか", "たろう"], ["ゆり"], ["おちあいはるみ", "じろう"]],
                      "numbered entry lists become teams, the same team in comments is merged and short names follow the page participants")
            try check(giriNumberedRuleStages(entryLines).map(\.name) == ["予選", "決勝"], "entry lists are not read as tournament stages")
        }

        // 0.30.1 team sizes, wrapped entries, description before comments, one team per listed participant (fictional names).
        do {
            try check(giriInferredTeamSize(title: "第6回架空タイマントーナメント（タッグ）", body: "") == 2 && giriInferredTeamSize(title: "架空杯 3人1組のチーム戦", body: "") == 3
                      && giriInferredTeamSize(title: "架空杯", body: "4人チームで参加") == 4 && giriInferredTeamSize(title: "架空杯", body: "予選は5人1組の横並び") == nil,
                      "team sizes come from tag titles and N-person team wording")
            let wrapped = giriEventPageTeams(["1. かえで、もみじ（架空", "大学）", "2. つばき、さ", "ざんか（ねこ組）", "3. はるか・たろう"], known: [])
            try check(wrapped.map(\.name) == ["架空大学", "ねこ組", ""] && wrapped.map(\.members) == [["かえで", "もみじ"], ["つばき", "さざんか"], ["はるか", "たろう"]],
                      "entries wrapped onto the next line are joined")
            let fitted = giriFittingTeamSize([GiriEventPageTeam(name: "", members: ["あ1", "い2", "う3", "え4"]), GiriEventPageTeam(name: "", members: ["かえで", "もみじ", "架空ズ"]),
                                              GiriEventPageTeam(name: "美人", members: ["あると", "粉", "粉末"])], teamSize: 2, roster: ["かえで", "もみじ"])
            try check(fitted.map(\.members) == [["あ1", "い2"], ["う3", "え4"], ["かえで", "もみじ"], ["あると", "粉末"]] && fitted[2].name == "架空ズ",
                      "too many members are split by the team size, a leftover non-participant becomes the team name and name fragments are dropped")
            let withComments = giriEventPageTeams(["1. かえで、もみじ（架空大学）", "2. はるか、たろう", "コメント", "【ねこ組】じろう・さぶろう",
                                                   "【架空大学】かえで・もみじ・ゆり", "【いぬ組】ごろう・しろう"], known: [], roster: ["かえで", "はるか", "ごろう"], teamSize: 2)
            try check(withComments.map(\.name) == ["架空大学", "", "いぬ組"] && withComments[0].members == ["かえで", "もみじ"],
                      "comment teams only fill in participants missing from the listed teams")

            func row(_ text: String, _ y: Double, x: Double = 0.3, h: Double = 0.006) -> GiriOCRLine { GiriOCRLine(text: text, midX: x, midY: y, height: h) }
            let teamPage = [row("2026年8月30日(日)", 0.02, h: 0.010), row("架空タイマン杯（タッグ）", 0.04, h: 0.010), row("かえでP", 0.06), row("詳細", 0.08),
                            row("1. かえで、もみじ（架空大学）", 0.10), row("2. はるか、たろう", 0.12), row("参加者 (3人)", 0.20, x: 0.15),
                            row("かえで", 0.22, x: 0.15), row("はるか", 0.24, x: 0.15), row("ごろう", 0.26, x: 0.15)]
            let teamDraft = giriEventPageDraft(lines: teamPage, known: [], venues: [], now: GiriDates.parse("2026-07-01T00:00:00Z") ?? Date())
            try check(teamDraft.teamSize == 2 && teamDraft.teams.count == 3 && teamDraft.teams.last?.members == ["ごろう"] && teamDraft.organizer == "かえでP",
                      "every listed participant gets a team, so the team count matches the participants")
        }

        // 0.31 result reading: net result screens, live result articles, tools and point breakdowns (fictional names only).
        do {
            func at(_ text: String, x: Double, y: Double, left: Double) -> GiriOCRLine { GiriOCRLine(text: text, midX: x, midY: y, height: 0.01, minX: left) }
            let listPage = [at("投稿数：3", x: 0.2, y: 0.05, left: 0.1), at("投票数：20", x: 0.2, y: 0.07, left: 0.1), at("お題", x: 0.1, y: 0.12, left: 0.05),
                            at("架空のお題です", x: 0.3, y: 0.15, left: 0.1),
                            at("1位", x: 0.06, y: 0.30, left: 0.02), at("はるかさんの作品", x: 0.4, y: 0.30, left: 0.1), at("最初の回答です", x: 0.4, y: 0.32, left: 0.1),
                            at("50点 (2.5) 4点 5 3点 10", x: 0.4, y: 0.34, left: 0.1),
                            at("2位", x: 0.06, y: 0.40, left: 0.02), at("たろうさんの作品", x: 0.4, y: 0.40, left: 0.1), at("二番目の回答", x: 0.4, y: 0.42, left: 0.1),
                            at("30点 (1.5) 4点 2 3点 4 2点 5", x: 0.4, y: 0.44, left: 0.1),
                            at("3位", x: 0.06, y: 0.50, left: 0.02), at("じろうさんの作品", x: 0.4, y: 0.50, left: 0.1), at("三番目の回答", x: 0.4, y: 0.52, left: 0.1),
                            at("10点 (0.5) 2点 5", x: 0.4, y: 0.54, left: 0.1)]
            let net = giriNetResultPage(lines: listPage)
            try check(net.submissionCount == 3 && net.voterCount == 20 && net.prompt == "架空のお題です" && net.entries.count == 3, "a net result page gives its counts, prompt and every answer")
            try check(net.entries.map(\.placement) == [1, 2, 3] && net.entries.map(\.points) == [50, 30, 10] && net.entries.map(\.author) == ["はるか", "たろう", "じろう"]
                      && net.entries.map(\.text) == ["最初の回答です", "二番目の回答", "三番目の回答"]
                      && net.entries[0].pointCounts == [GiriPointCount(points: 4, count: 5), GiriPointCount(points: 3, count: 10)],
                      "each answer has its rank, points, author, text and point breakdown")
            try check(giriNetResultOwnEntry(net, answers: ["二番目の回答"], isSelf: { _ in false }) == 1 && giriNetResultOwnEntry(net, answers: [], isSelf: { $0 == "じろう" }) == 2,
                      "the own answer is found by its text or by the author")
            let tablePage = [at("1", x: 0.05, y: 0.30, left: 0.04), at("39", x: 0.12, y: 0.30, left: 0.10), at("[No.0] 4点1 3点3 2点8 はるかさんの作品", x: 0.5, y: 0.295, left: 0.2),
                             at("最初の回答", x: 0.4, y: 0.31, left: 0.2),
                             at("2", x: 0.05, y: 0.35, left: 0.04), at("36", x: 0.12, y: 0.35, left: 0.10), at("[No.11] 4点0 3点4 2点7 たろうさんの作品", x: 0.5, y: 0.345, left: 0.2),
                             at("二番目の回答", x: 0.4, y: 0.36, left: 0.2)]
            let table = giriNetResultPage(lines: tablePage)
            try check(table.entries.map(\.placement) == [1, 2] && table.entries.map(\.points) == [39, 36] && table.entries.map(\.author) == ["はるか", "たろう"]
                      && table.entries[0].text == "最初の回答" && table.entries[0].pointCounts == [GiriPointCount(points: 4, count: 1), GiriPointCount(points: 3, count: 3), GiriPointCount(points: 2, count: 8)],
                      "table-shaped results read rank and points from the left columns")
            // 0.35: the author alone on the right, breakdowns split into pieces, a ratio line and a page footer (fictional site).
            let splitPage = [at("1", x: 0.05, y: 0.30, left: 0.04), at("168", x: 0.12, y: 0.30, left: 0.10), at("(1.06)", x: 0.12, y: 0.315, left: 0.10),
                             at("[No.12]", x: 0.25, y: 0.30, left: 0.2), at("4点5", x: 0.35, y: 0.30, left: 0.32), at("3点16", x: 0.43, y: 0.30, left: 0.40),
                             at("2点50", x: 0.51, y: 0.30, left: 0.48), at("はるかさんの作品", x: 0.75, y: 0.30, left: 0.6),
                             at("架空の長い回答の一行目", x: 0.45, y: 0.32, left: 0.2), at("二行目です", x: 0.3, y: 0.335, left: 0.2),
                             at("2", x: 0.05, y: 0.40, left: 0.04), at("120", x: 0.12, y: 0.40, left: 0.10),
                             at("4点3", x: 0.35, y: 0.40, left: 0.32), at("たろうさんの作品", x: 0.75, y: 0.40, left: 0.6),
                             at("別の回答", x: 0.3, y: 0.42, left: 0.2), at("129名", x: 0.5, y: 0.47, left: 0.45),
                             at("架空の広告キャンペーン中！", x: 0.5, y: 0.55, left: 0.2),
                             at("プライバシーポリシー", x: 0.5, y: 0.60, left: 0.3), at("© 2026 架空サイト", x: 0.5, y: 0.62, left: 0.3)]
            let split = giriNetResultPage(lines: splitPage)
            try check(split.entries.map(\.text) == ["架空の長い回答の一行目二行目です", "別の回答"] && split.entries.map(\.author) == ["はるか", "たろう"],
                      "answers are read even when the author is on the right, and the footer and ads are left out")
            try check(split.entries.map(\.placement) == [1, 2] && split.entries.map(\.points) == [168, 120]
                      && split.entries[0].pointCounts == [GiriPointCount(points: 4, count: 5), GiriPointCount(points: 3, count: 16), GiriPointCount(points: 2, count: 50)],
                      "split breakdowns and ratios are numbers, not answer text")
            try check(giriNetResultResidue("(0.33) 4点0 3点2 2点9").isEmpty && giriNetResultResidue("129名").isEmpty && !giriNetResultResidue("3点セット").isEmpty
                      && giriIsResultPageFooter("© 2026 架空サイト") && !giriIsResultPageFooter("架空の回答"), "only number lines and footers are dropped")

            var record = AnswerRecord(text: "回答")
            let plainRecord = try JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any] ?? [:]
            try check(plainRecord["pointCounts"] == nil, "answers without a breakdown keep the older JSON shape")
            record.pointCounts = [GiriPointCount(points: 4, count: 3)]
            try check(try JSONDecoder().decode(AnswerRecord.self, from: JSONEncoder().encode(record)).pointCounts == record.pointCounts && giriPointCountsText(record.pointCounts) == "4点×3人",
                      "point breakdowns roundtrip")

            let article = """
            架空の大会 結果まとめ
            予選
            予選Aブロック
            画像提供：はるか
            架空のお題その一（３）
            画像提供：たろう
            架空のお題その二（家）
            はるか
            4+7+1=12pt
            たろう 10+2+11=23pt
            じろう
            1+0+8=9pt
            予選Bブロック
            架空のお題その三
            （お題提供：はるか）
            さぶろう
            しろう
            4+0+6=10pt
            5+0+1=6pt
            本戦
            本戦Aブロック
            架空の本戦のお題（３）
            たろう
            9+4=13pt
            さぶろう 2+1=3pt
            決勝
            架空の決勝のお題（家）
            たろう
            10pt
            優勝
            たろう
            """
            let live = giriLiveResultReading(text: article)
            try check(live.blocks.map(\.title) == ["予選 Aブロック", "予選 Bブロック", "本戦 Aブロック", "決勝"], "stages and blocks come from headings")
            try check(live.blocks[0].prompts.map(\.text) == ["架空のお題その一", "架空のお題その二"] && live.blocks[1].prompts.first?.author == "はるか",
                      "prompts are split by image credits and short marks, and prompt credits give the author")
            try check(live.blocks[0].entries.map(\.name) == ["はるか", "たろう", "じろう"] && live.blocks[0].entries[1].scores == [10, 2, 11] && live.blocks[0].entries[1].total == 23
                      && live.blocks[1].entries.map(\.name) == ["さぶろう", "しろう"] && live.blocks[1].entries.map(\.total) == [10, 6],
                      "score lines with names before, on the line or in a column are read in order")
            try check(live.standings == [GiriLiveStanding(placement: 1, name: "たろう")], "the winner is read")
            let mine = giriLiveSelfResults(live, isSelf: { $0 == "たろう" })
            try check(mine.map(\.outcome) == [.advanced, .advanced, .champion] && mine.map(\.placement) == [1, 1, 1] && mine[0].opponents == ["はるか", "じろう"],
                      "own results advance when the player appears in a later stage and the final follows the winner")
            let liveBoards = giriLiveResultBoards(live)
            try check(liveBoards.first?.stage == "予選" && liveBoards.first?.blocks.map(\.winners) == [["たろう"], ["さぶろう"]], "boards mark the players who appear later as winners")
            // 0.40：読んだ点も組み合わせに入る（お題ごとの点、合計だけの時は合計）。
            let readBlocks = liveBoards.first?.blocks ?? []
            let readTaro = readBlocks.first?.entries.first { $0.name == "たろう" }
            try check(readTaro?.points == [10, 2, 11] && readTaro?.total == nil && readTaro?.effectiveTotal == 23
                      && readBlocks.dropFirst().first?.entries.map(\.effectiveTotal) == [10, 6], "read points go into the board entries")
            if let firstRead = readBlocks.first {
                var typed = GiriBoardBlock(name: firstRead.name, members: firstRead.members)
                var typedEntry = GiriBoardEntry(name: "はるか"); typedEntry.total = 99
                typed.entries = [typedEntry]
                let filledBlock = giriBoardFillingEntries([typed], from: readBlocks)[0]
                try check(filledBlock.entries.first { $0.name == "はるか" }?.total == 99 && filledBlock.entries.first { $0.name == "たろう" }?.effectiveTotal == 23,
                          "read points fill only empty entries of an existing board")
            }
            var bonus = GiriLiveResultEntry(name: "ボーナスの人"); bonus.scores = [3, 4]; bonus.total = 9
            try check(giriBoardEntry(from: bonus)?.total == 9 && giriBoardEntry(from: GiriLiveResultEntry(name: "点なし")) == nil, "a total different from the sum is kept and a name without points adds nothing")
            let teamName = giriLiveResultName("架空団（ねこ）（はるか、たろう）")
            try check(teamName.name == "架空団（ねこ）" && teamName.members == ["はるか", "たろう"] && giriLiveResultName("じろう（架空団）").members.isEmpty,
                      "team names keep their own brackets and members come from the last brackets")

            // 記事の「ルール」から段階ごとの形式・お題の数・審査方法・通過枠を読む。
            let ruled = """
            予選
            ・ルール
            （3タッグ + 架空枠）×6ブロック
            3分3題（残り10秒で指名を止めタッグで一答）
            1題終了ごとに審査員によるタッグ単位での1票
            振り分け審査
            3題合計が最も高かったタッグが本戦進出
            Aブロック
            架空のお題
            （お題提供：はるか）
            架空団（はるか、たろう）
            0+1+2=3票
            ねこ組（じろう、さぶろう）
            1+0+0=1票
            決勝
            ・ルール
            3タッグ
            3分2題（残り10秒で指名を止めタッグで一答）
            2題終了後、観客全員によるタッグ単位での拍手
            投票
            架空の決勝のお題
            （お題作成：たろう）
            架空団（はるか、たろう）
            ねこ組（じろう、さぶろう）
            優勝
            ：架空団（はるか、たろう）
            """
            let ruledReading = giriLiveResultReading(text: ruled)
            let ruledRule = giriLiveResultRule(ruledReading, name: "架空杯")
            try check(ruledRule?.stages.map(\.name) == ["予選", "決勝"] && ruledRule?.stages[0].lineup == "（3タッグ + 架空枠）×6ブロック"
                      && ruledRule?.stages[0].promptCount == 3 && ruledRule?.stages[0].advanceCount == 1 && ruledRule?.stages[0].advanceNote == "各組上位1"
                      && ruledRule?.stages[0].judging == "票の振り分け" && ruledRule?.stages[1].lineup == "3タッグ" && ruledRule?.stages[1].promptCount == 2
                      && ruledRule?.stages[1].judging == "拍手", "stage rules come from the rule lines of each stage")
            try check(ruledReading.blocks.last?.prompts.map(\.text) == ["架空の決勝のお題"] && ruledReading.blocks.last?.prompts.first?.author == "たろう"
                      && ruledReading.blocks.last?.entries.map(\.name) == ["架空団", "ねこ組"],
                      "rule lines are not read as prompts and finals without points keep their teams")
            try check(giriLiveSelfResults(ruledReading, isSelf: { $0 == "たろう" }).map(\.outcome) == [.advanced, .champion], "team members count as the player")

            try check(giriEventPageNeedsTools(["持ち物：ペン、スケッチブック"]) == true && giriEventPageNeedsTools(["スケッチブックとペンをご持参ください"]) == true
                      && giriEventPageNeedsTools(["持ち物：なし"]) == false && giriEventPageNeedsTools(["架空の会"]) == nil, "the tools needed are read from the page")
            var toolEvent = GiriEvent(title: "道具の会")
            let plainTools = try JSONSerialization.jsonObject(with: JSONEncoder().encode(toolEvent)) as? [String: Any] ?? [:]
            try check(plainTools["needsTools"] == nil, "events without tools keep the older JSON shape")
            toolEvent.needsTools = true
            try check(try JSONDecoder().decode(GiriEvent.self, from: JSONEncoder().encode(toolEvent)).needsTools, "the tools choice roundtrips")
            try check(!giriStageOutcomeChoices(giriInferredStageKind("予選3回戦")).contains(.champion) && giriStageOutcomeChoices(giriInferredStageKind("決勝")).contains(.champion),
                      "only finals offer a championship")
        }

        // 0.32 tournament flow from rules: stages with rounds, missing rounds in order, automatic pass/elimination and final results.
        do {
            var flowRule = GiriRule(kind: .online, scope: .tournament)
            flowRule.name = "架空の名人戦"
            flowRule.submissionDays = 2; flowRule.votingDays = 1
            flowRule.stages = [GiriRuleStage(name: "予選", kind: StageKind.qualifier.rawValue, advanceFraction: "1/2", roundCount: 3),
                               GiriRuleStage(name: "準決勝", kind: StageKind.semifinal.rawValue, advanceCount: 2), GiriRuleStage(name: "決勝", kind: StageKind.final.rawValue)]
            try check(giriRuleFlowNames(flowRule).map(\.name) == ["予選1回戦", "予選2回戦", "予選3回戦", "準決勝", "決勝"], "stages with several rounds are named by round")
            try check(giriRuleStage(for: "予選2回戦", in: flowRule)?.name == "予選" && giriRuleStage(for: "予選", in: flowRule)?.name == "予選"
                      && giriRuleStage(for: "準決勝", in: flowRule)?.name == "準決勝" && giriRuleStage(for: "エキシビション", in: flowRule) == nil, "rounds find their rule stage")
            let plainStage = try JSONSerialization.jsonObject(with: JSONEncoder().encode(GiriRuleStage(name: "決勝"))) as? [String: Any] ?? [:]
            try check(plainStage["roundCount"] == nil && plainStage["rankBy"] == nil, "single-round stages keep the older JSON shape")
            try check(try JSONDecoder().decode(GiriRuleStage.self, from: JSONEncoder().encode(flowRule.stages[0])).roundCount == 3, "round counts roundtrip")

            let base = GiriDates.parse("2026-11-10T12:00:00Z") ?? Date()
            func dayAt(_ offset: Int) -> Date { addCalendarDays(base, offset) }
            let second = EventRound(id: "r2", name: "予選2回戦", submissionStart: dayAt(10), submissionEnd: dayAt(12), votingStart: dayAt(12), votingEnd: dayAt(13), stageId: "r2")
            let third = EventRound(id: "r3", name: "予選3回戦", submissionStart: dayAt(13), submissionEnd: dayAt(15), votingStart: dayAt(15), votingEnd: dayAt(16), stageId: "r3")

            // 0.33: a net tournament only gets the first round of the flow; later stages are added once the player advances.
            var netEvent = GiriEvent(title: "架空の名人戦")
            netEvent.eventFormat = .onlineLong; netEvent.meetingType = .tournament
            giriApplyRule(flowRule, to: &netEvent, flowStart: base)
            try check(netEvent.ruleID == flowRule.id && netEvent.rounds.map(\.name) == ["予選1回戦"] && netEvent.rounds.first?.submissionStart == base
                      && netEvent.rounds.first?.submissionEnd == dayAt(2) && netEvent.rounds.first?.votingEnd == dayAt(3), "choosing a rule makes only the first round of a net tournament")
            var namedEvent = netEvent
            namedEvent.rounds = [EventRound(id: "q1", name: "1回戦", submissionStart: dayAt(0), submissionEnd: dayAt(2), votingStart: dayAt(2), votingEnd: dayAt(3), stageId: "q1")]
            giriApplyRule(flowRule, to: &namedEvent)
            try check(namedEvent.rounds.map(\.name) == ["1回戦"], "rounds whose names differ from the rule are never filled in")

            try check(giriNextStageCandidates(after: "予選1回戦", rule: flowRule, existing: ["予選1回戦"], live: false) == ["予選2回戦", "準々決勝", "準決勝", "決勝"],
                      "the next round of the flow comes first, then later stages")
            try check(giriNextStageCandidates(after: "予選3回戦", rule: flowRule, existing: ["予選1回戦", "予選2回戦", "予選3回戦"], live: false) == ["準決勝", "予選4回戦", "準々決勝", "決勝"],
                      "after the last round of a stage the next stage comes first and an extra round stays possible")
            try check(giriNextStageCandidates(after: "予選4回戦", rule: flowRule, existing: [], live: false) == ["予選5回戦", "準々決勝", "準決勝", "決勝"],
                      "names that differ from the rule continue and offer the later rule stages")
            try check(giriNextStageCandidates(after: "準決勝", rule: nil, existing: [], live: false) == ["決勝"], "without a rule the stage names continue")

            var reached = ResultStage(); reached.name = "予選1回戦"; reached.stageId = "a"; reached.outcome = .advanced
            var lost = ResultStage(); lost.name = "予選2回戦"; lost.stageId = "b"; lost.outcome = .eliminated
            var unreached = ResultStage(); unreached.name = "準決勝"; unreached.stageId = "c"; unreached.lineup = "横並び"
            try check(giriReachedStages([reached, lost, unreached], rounds: []).map(\.name) == ["予選1回戦", "予選2回戦"], "stages after an elimination are hidden")
            unreached.memo = "メモ"
            try check(giriReachedStages([reached, lost, unreached], rounds: []).count == 3, "a stage with an entry after an elimination stays visible")
            var lostRecord = ResultStage(); lostRecord.roundId = "rb"; lostRecord.stageId = "b"; lostRecord.outcome = .eliminated
            lost.outcome = .unrecorded; unreached.memo = ""
            try check(giriReachedStages([reached, lost, unreached], rounds: [lostRecord]).count == 2, "a lost round hides the later stages")

            var advanceEvent = GiriEvent(title: "架空の名人戦")
            advanceEvent.eventFormat = .onlineLong; advanceEvent.meetingType = .tournament
            advanceEvent.rounds = [second, third]
            try check(giriAdvanceQuestionRound(advanceEvent, now: dayAt(14)) == nil, "no question before the last round has finished voting")
            try check(giriAdvanceQuestionRound(advanceEvent, now: dayAt(17))?.id == "r3", "the finished last round asks whether the player advanced")
            let advanced = giriRecordingAdvance(advanceEvent, roundID: "r3", advanced: true)
            try check(advanced.tournamentResult?.stages.filter { $0.stageId == "r3" }.allSatisfy { $0.outcome == .advanced } == true
                      && advanced.tournamentResult?.stages.count == 2 && !advanced.hasFinalResult && giriAdvanceQuestionRound(advanced, now: dayAt(17)) == nil,
                      "advancing records the round and its stage without a final result")
            let eliminated = giriRecordingAdvance(advanceEvent, roundID: "r3", advanced: false)
            try check(eliminated.tournamentResult?.outcome == .eliminated && eliminated.hasFinalResult, "an elimination also fills the final result")
            try check(giriReachedRounds(eliminated, notedRoundIDs: []).map(\.id) == ["r2", "r3"], "rounds up to the elimination stay visible")
            var junk = eliminated
            junk.rounds.append(EventRound(id: "r4", name: "準決勝", submissionStart: dayAt(16), submissionEnd: dayAt(18), votingStart: dayAt(18), votingEnd: dayAt(19), stageId: "r4"))
            try check(giriReachedRounds(junk, notedRoundIDs: []).map(\.id) == ["r2", "r3"] && giriReachedRounds(junk, notedRoundIDs: ["r4"]).count == 3,
                      "rounds after an elimination are hidden unless they have prompts or answers")
            var finalEvent = advanceEvent
            finalEvent.rounds.append(EventRound(id: "f", name: "決勝", submissionStart: dayAt(16), submissionEnd: dayAt(18), votingStart: dayAt(18), votingEnd: dayAt(19), stageId: "f"))
            try check(giriAdvanceQuestionRound(finalEvent, now: dayAt(20)) == nil, "finals do not ask about advancing")
            var watching = advanceEvent; watching.selfRole = .spectator
            try check(giriAdvanceQuestionRound(watching, now: dayAt(17)) == nil, "only players are asked about advancing")

            var round = ResultStage(); round.name = "予選3回戦"; round.roundId = "r3"; round.placement = 6; round.entrantCount = 11
            try check(giriAutoOutcome(round, rule: flowRule) == .advanced, "the top half rounds up (6th of 11 advances)")
            round.placement = 7
            try check(giriAutoOutcome(round, rule: flowRule) == .eliminated, "below the top half is eliminated")
            round.entrantCount = nil
            try check(giriAutoOutcome(round, rule: flowRule) == nil, "without the entrant count a fraction cannot be judged")
            var semi = ResultStage(); semi.name = "準決勝"; semi.placement = 3
            try check(giriAutoOutcome(semi, rule: flowRule) == .eliminated, "a fixed number of advancing players needs no entrant count")
            var finalStage = ResultStage(); finalStage.name = "決勝"; finalStage.placement = 1
            try check(giriAutoOutcome(finalStage, rule: flowRule) == nil, "finals are not judged automatically")
            var totalRule = flowRule; totalRule.stages[0].rankBy = "total"
            round.entrantCount = 11
            try check(giriAutoOutcome(round, rule: totalRule) == nil, "stages ranked by the total of their rounds are not judged per round")

            var wideRound = ResultStage(); wideRound.name = "予選3回戦"; wideRound.stageId = "r3"
            var lostRound = ResultStage(); lostRound.name = "予選3回戦"; lostRound.roundId = "r3"; lostRound.outcome = .eliminated
            try check(giriSuggestedFinalChoice([wideRound, lostRound]) == .eliminated, "a lost round gives the final result when its stage has no record")
            var bigSemi = ResultStage(); bigSemi.name = "準決勝"; bigSemi.outcome = .eliminated; bigSemi.entrantCount = 8
            try check(giriSuggestedFinalChoice([bigSemi]) == .best8, "the best-of number follows the entrants of the stage")

            var liveRule = GiriRule(kind: .live, scope: .tournament)
            liveRule.stages = [GiriRuleStage(name: "予選", lineup: "横並び5人", advanceCount: 2), GiriRuleStage(name: "決勝")]
            var recorded = ResultStage(); recorded.name = "決勝"; recorded.outcome = .champion
            let liveStages = giriAddingRuleStages(liveRule, to: [recorded])
            try check(giriNextStageCandidates(after: "予選", rule: liveRule, existing: ["予選"], live: true).first == "決勝", "live results offer the next rule stage")
            try check(liveStages.map(\.name) == ["予選", "決勝"] && liveStages[0].lineup == "横並び5人" && liveStages[0].advanceCount == 2 && liveStages[1].outcome == .champion,
                      "live results get the missing rule stages before the recorded ones")
        }

        // 0.33 follow-up: corrected site cycles are not duplicated, self-hosted fees, page footers on event pages (fictional names only).
        do {
            let base = GiriDates.parse("2026-11-11T14:00:00Z") ?? Date()
            func day(_ offset: Int) -> Date { addCalendarDays(base, offset) }
            var corrected = OnlineSite(id: "corrected-site", name: "架空の天文台", recurrence: .weekly)
            corrected.submissionDays = 7; corrected.votingDays = 7
            var oldSettings = SiteCycleSettings(pattern: .overlapping, anchorStart: day(-7), intervalDays: 7, anchorCycleNumber: 1, seasonName: "第30シーズン")
            oldSettings.seasonID = "s30"; oldSettings.ruleRevisionID = "old-rule"; oldSettings.regularCycleCount = 8
            var newSettings = oldSettings; newSettings.anchorStart = day(0); newSettings.ruleRevisionID = "new-rule"
            corrected.cycleSettings = newSettings
            corrected.ruleHistory = [SiteRuleRevision(id: "old-rule", settings: oldSettings, submissionDays: 7, votingDays: 7, recurrence: .weekly)]
            let rows = siteCycleDescriptors(corrected, around: day(3)).filter { $0.kind == .regular }
            try check(rows.filter { $0.cycleNumber == 1 }.count == 1 && rows.first { $0.cycleNumber == 1 }?.start == day(0),
                      "correcting the current number leaves no second first round from the previous dates")
            guard let first = rows.first(where: { $0.cycleNumber == 1 }) else { throw GiriDataError.invalid("Missing corrected round") }
            var oldJoined = GiriEvent(title: "架空の天文台"); oldJoined.eventFormat = .onlineLong; oldJoined.onlineSiteId = corrected.id
            oldJoined.cycleKey = cycleKeyFor(day(-7)); oldJoined.siteCycleNumber = 1; oldJoined.siteSeason = "第30シーズン"; oldJoined.siteSeasonID = "s30"
            var oldRound = EventRound(id: "old-round"); oldRound.submissionStart = day(-7)
            oldJoined.rounds = [completeRoundSchedule(oldRound, submissionDays: 7, votingDays: 7)]
            let keys = Set(rows.map(\.cycleKey))
            try check(siteRelinkCandidate(first, events: [oldJoined], currentKeys: keys, now: day(3))?.id == oldJoined.id,
                      "the record of the same numbered round in the same season is linked to the corrected round")
            try check(siteRelinkCandidate(first, events: [oldJoined], currentKeys: keys, now: day(20)) == nil, "finished records are never moved")
            var nearby = oldJoined; nearby.id = "nearby"; nearby.siteCycleNumber = 5; nearby.cycleKey = "other-key"
            nearby.rounds[0].submissionStart = day(0).addingTimeInterval(1800)
            try check(siteRelinkCandidate(first, events: [nearby], currentKeys: keys, now: day(3))?.id == "nearby", "a record starting within an hour is the same round")

            let dupDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("GiriDuplicates-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dupDirectory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dupDirectory) }
            let dupStore = GiriStore(directory: dupDirectory)
            var dupSite = OnlineSite(id: "dup-site", name: "架空の半分", recurrence: .weekly)
            dupSite.submissionDays = 7; dupSite.votingDays = 7
            dupSite.cycleSettings = SiteCycleSettings(pattern: .alternating, anchorStart: day(0), intervalDays: 14)
            try dupStore.saveOnlineSite(dupSite)
            guard let storedDup = dupStore.onlineSiteById(dupSite.id),
                  let current = siteCycleDescriptors(storedDup, around: day(3)).first(where: { $0.start == day(0) }) else { throw GiriDataError.invalid("Missing duplicate fixture") }
            let preview = try dupStore.createSiteCycle(dupSite.id, descriptor: current, join: false, now: day(3))
            var orphan = preview; orphan.id = UUID().uuidString; orphan.cycleKey = "older-key"; orphan.isParticipating = true
            try dupStore.saveEvent(orphan)
            try dupStore.ensureCurrentSiteCycles(now: day(3))
            let remaining = dupStore.events.filter { $0.onlineSiteId == dupSite.id && $0.effectiveRounds.first?.submissionStart == day(0) }
            try check(remaining.count == 1 && remaining.first?.id == orphan.id && remaining.first?.cycleKey == current.cycleKey && remaining.first?.isActualParticipant == true,
                      "an empty duplicate of a joined round is removed and the joined record follows the current schedule")

            var hosted = GiriEvent(title: "架空の会"); hosted.entryFee = 1000; hosted.organizer = "わたし"
            try check(hosted.countedEntryFee(isSelf: { $0 == "わたし" }) == nil, "fees of meetings I host are not counted")
            hosted.organizer = "だれか"; hosted.coOrganizers = ["わたし"]
            try check(hosted.countedEntryFee(isSelf: { $0 == "わたし" }) == nil, "fees of meetings I co-host are not counted")
            hosted.coOrganizers = []
            try check(hosted.countedEntryFee(isSelf: { $0 == "わたし" }) == 1000, "fees of other meetings are counted")

            func row(_ text: String, _ y: Double, x: Double = 0.3, h: Double = 0.006) -> GiriOCRLine { GiriOCRLine(text: text, midX: x, midY: y, height: h) }
            let pageTop = [row("2027年1月10日[日] 13:00", 0.02, h: 0.010), row("架空を知る会", 0.04, h: 0.010), row("かくれ", 0.06), row("[9 views]", 0.07),
                           row("Xでシェアする", 0.075, x: 0.5), row("詳細", 0.10), row("8人横並びの大喜利会です", 0.12)]
            let pageList = [row("参加者 (2人)", 0.30, x: 0.15), row("ねこ", 0.32, x: 0.15), row("いぬ", 0.34, x: 0.15)]
            let footer = [row("近日開催のイベント", 0.60), row("2026/11/23 00:00", 0.62), row("架空タッグ戦（はるか・たろう）", 0.64),
                          row("やまださんが主催", 0.66), row("たなか", 0.68, x: 0.15)]
            let pageNow = GiriDates.parse("2026-11-01T00:00:00Z") ?? Date()
            let footerDraft = giriEventPageDraft(lines: pageTop + pageList + footer, known: [], venues: [], now: pageNow)
            try check(footerDraft.meetingKind == nil && footerDraft.tournamentFormat == nil && footerDraft.teams.isEmpty
                      && footerDraft.participants.filter(\.included).map(\.name) == ["ねこ", "いぬ"]
                      && footerDraft.title == "架空を知る会" && footerDraft.organizer == "かくれ",
                      "other events listed below the page are not read into the meeting")
            try check(giriIsEventPageFooter("近日開催のイベント") && giriIsEventPageFooter("イベント告知・出欠管理サービス「TwiPla」について")
                      && !giriIsEventPageFooter("その他のイベント情報はこちら") && !giriIsEventPageFooter("「ルール」について"), "only the site's own footer ends the page")
            let bodyTeam = giriEventPageDraft(lines: pageTop + [row("後半はチーム戦もあります", 0.14)] + pageList, known: [], venues: [], now: pageNow)
            try check(bodyTeam.meetingKind == nil && bodyTeam.tournamentFormat == .team, "team wording in the description alone does not make a meeting a tournament")
        }

        // 0.34 stage names across rules and results, round cleanup and net result screens without answers (fictional names only).
        do {
            try check(giriSameStageName("2回戦", "予選2回戦") && giriSameStageName("予選2回戦", "予選2回戦") && !giriSameStageName("準決勝", "決勝")
                      && !giriSameStageName("予選2回戦", "本戦2回戦") && !giriSameStageName("予選2回戦", "予選3回戦"), "numbered rounds match with or without the stage name")
            try check(giriAdaptedRoundName("3回戦", like: "予選2回戦") == "予選3回戦" && giriAdaptedRoundName("準決勝", like: "予選2回戦") == "準決勝",
                      "rule round names follow the tournament's naming")
            var knockoutRule = GiriRule(kind: .online, scope: .tournament)
            knockoutRule.stages = ["1回戦", "2回戦", "3回戦", "4回戦", "準決勝", "決勝"].map { GiriRuleStage(name: $0) }
            knockoutRule.stages[1].advanceCount = 16
            try check(giriRuleStage(for: "予選2回戦", in: knockoutRule)?.name == "2回戦", "a prefixed round finds the rule's numbered round")
            try check(giriNextStageCandidates(after: "予選4回戦", rule: knockoutRule, existing: ["予選2回戦", "予選3回戦", "予選4回戦"], live: false)
                      == ["準決勝", "予選5回戦", "準々決勝", "決勝"], "after the rule's last numbered round its next stage comes first")
            var filled = ResultStage(); filled.name = "予選2回戦"
            try check(giriFillingStage(filled, from: knockoutRule.stages[1]).advanceCount == 16, "rule fields fill the matching result stage")
            try check(giriRuleFlowSummary(knockoutRule).hasPrefix("1回戦 → 2回戦（上位16"), "the rule flow is summarized with advancing counts")

            let base = GiriDates.parse("2026-11-01T14:00:00Z") ?? Date()
            func day(_ offset: Int) -> Date { addCalendarDays(base, offset) }
            func round(_ id: String, _ name: String, _ start: Int) -> EventRound {
                EventRound(id: id, name: name, submissionStart: day(start), submissionEnd: day(start + 2), votingStart: day(start + 2), votingEnd: day(start + 3), stageId: id)
            }
            var messy = GiriEvent(title: "架空の長考杯")
            messy.eventFormat = .onlineLong; messy.meetingType = .tournament
            messy.rounds = [round("r1", "1回戦", 0), round("r2", "2回戦", 2), round("q2", "予選2回戦", 3), round("r3", "3回戦", 5), round("q3", "予選3回戦", 6),
                            round("r4", "4回戦", 8), round("q4", "予選4回戦", 9), round("s", "準決勝", 20), round("f", "決勝", 23)]
            var passed2 = ResultStage(); passed2.name = "予選2回戦"; passed2.roundId = "q2"; passed2.stageId = "q2"; passed2.placement = 8; passed2.outcome = .advanced
            var passed3 = ResultStage(); passed3.name = "予選3回戦"; passed3.roundId = "q3"; passed3.stageId = "q3"; passed3.placement = 6; passed3.outcome = .advanced
            var emptyRecord = ResultStage(); emptyRecord.name = "2回戦"; emptyRecord.roundId = "r2"; emptyRecord.stageId = "r2"
            messy.tournamentResult = TournamentResult(); messy.tournamentResult?.stages = [passed2, passed3, emptyRecord]
            let cleanup = giriRoundCleanup(messy, results: messy.tournamentResult?.stages ?? [], notedRoundIDs: ["q4"], now: day(11))
            try check(cleanup.map(\.title) == ["「1回戦」を「予選1回戦」にする", "「2回戦」を「予選2回戦」にまとめる", "「3回戦」を「予選3回戦」にまとめる",
                                                "「4回戦」を「予選4回戦」にまとめる", "「準決勝」を消す", "「決勝」を消す"],
                      "duplicated rounds are merged, names follow the tournament and unreached empty rounds can be removed")
            let tidy = giriApplyingRoundCleanup(cleanup, to: messy)
            try check(tidy.rounds.map(\.name) == ["予選1回戦", "予選2回戦", "予選3回戦", "予選4回戦"]
                      && tidy.tournamentResult?.stages.map(\.roundId) == ["q2", "q3"], "the cleanup keeps every recorded round and result")
            var both = messy; both.rounds = [round("a", "2回戦", 0), round("b", "予選2回戦", 1)]
            var recorded = ResultStage(); recorded.roundId = "a"; recorded.placement = 3
            var recordedToo = ResultStage(); recordedToo.roundId = "b"; recordedToo.placement = 5
            try check(giriRoundCleanup(both, results: [recorded, recordedToo], notedRoundIDs: []).isEmpty, "rounds that both have results are never merged")

            // 0.34.1: a duplicate with prompts or results is merged into the tournament's round, moving them.
            var moving = messy
            moving.rounds = [round("j", "3回戦", 5), round("k", "予選3回戦", 6)]
            var junkResult = ResultStage(); junkResult.name = "3回戦"; junkResult.roundId = "j"; junkResult.stageId = "j"; junkResult.placement = 4
            var emptyKept = ResultStage(); emptyKept.name = "予選3回戦"; emptyKept.roundId = "k"; emptyKept.stageId = "k"
            moving.tournamentResult = TournamentResult(); moving.tournamentResult?.stages = [junkResult, emptyKept]
            let movingItems = giriRoundCleanup(moving, results: moving.tournamentResult?.stages ?? [], notedRoundIDs: ["j"], now: day(0))
            try check(movingItems.count == 1 && movingItems.first?.removeID == "j" && movingItems.first?.keepID == "k", "a duplicate with records is merged into the tournament's round")
            let moved = giriApplyingRoundCleanup(movingItems, to: moving)
            try check(moved.rounds.map(\.id) == ["k"] && moved.tournamentResult?.stages.count == 1 && moved.tournamentResult?.stages.first?.roundId == "k"
                      && moved.tournamentResult?.stages.first?.placement == 4 && moved.tournamentResult?.stages.first?.name == "予選3回戦", "the result moves to the kept round")
            var junkNote = ThoughtNote(); junkNote.kind = .answers; junkNote.title = "架空のお題"; junkNote.prompt = "架空のお題"
            junkNote.eventId = moving.id; junkNote.roundId = "j"
            try check(giriMovingRoundNotes([junkNote], eventID: moving.id, items: movingItems).first?.roundId == "k", "prompts move to the kept round")
            let mergeDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("GiriMergeRounds-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: mergeDirectory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: mergeDirectory) }
            let mergeStore = GiriStore(directory: mergeDirectory)
            try mergeStore.saveEvent(moving)
            try mergeStore.saveNote(junkNote)
            try mergeStore.mergeDuplicateTournamentRounds(now: day(0))
            try mergeStore.mergeDuplicateTournamentRounds(now: day(0))
            try check(mergeStore.events.first { $0.id == moving.id }?.rounds.map(\.id) == ["k"] && mergeStore.notes.first { $0.id == junkNote.id }?.roundId == "k"
                      && mergeStore.events.first { $0.id == moving.id }?.tournamentResult?.stages.first?.placement == 4,
                      "opening the app merges the same rounds once, with their prompts and results")
            var cleanEvent = messy; cleanEvent.rounds = [round("q2", "予選2回戦", 3), round("q3", "予選3回戦", 6)]
            try check(giriRoundCleanup(cleanEvent, results: [], notedRoundIDs: [], now: day(0)).isEmpty, "tidy tournaments show no cleanup")

            let page = GiriNetResultPage(prompt: "架空のお題です", submissionCount: 12, voterCount: 30,
                                         entries: [GiriNetResultEntry(placement: 1, points: 50, author: "はるか", text: "ぜんぜん違うトップの答えだよ"),
                                                   GiriNetResultEntry(placement: 6, points: 20, author: "わたし", text: "自分の架空の回答")])
            var roundRecord = ResultStage(); roundRecord.name = "予選4回戦"; roundRecord.roundId = "q4"; roundRecord.stageId = "q4"
            let fresh = giriApplyingNetResult(page, stage: roundRecord, notes: [], eventID: messy.id, roundID: "q4", format: .onlineLong,
                                              fallbackTitle: "予選4回戦", isSelf: { $0 == "わたし" })
            try check(fresh.foundOwn && fresh.createdNote && fresh.stage.placement == 6 && fresh.stage.points == 20 && fresh.stage.voterCount == 30 && fresh.stage.entrantCount == 12,
                      "a result screen fills the round without registered answers")
            try check(fresh.notes.count == 1 && fresh.notes[0].prompt == "架空のお題です" && fresh.notes[0].roundId == "q4"
                      && fresh.notes[0].answerRecords.filter(\.isOwn).map(\.text) == ["自分の架空の回答"] && fresh.notes[0].answerRecords.filter(\.isOwn).first?.isSubmitted == true
                      && !fresh.notes[0].answerRecords.contains { !$0.isOwn }, "the prompt and my answer are added; other answers only when chosen")
            let withOthers = giriApplyingNetResult(page, stage: roundRecord, notes: [], eventID: messy.id, roundID: "q4", format: .onlineLong,
                                                   fallbackTitle: "予選4回戦", isSelf: { $0 == "わたし" }, includeOthers: true)
            try check(withOthers.notes[0].answerRecords.contains { $0.answerer == "はるか" && $0.placement == 1 }, "other answers are added when chosen")

            // 0.35: a prompt's page URL is written only when set.
            var linked = ThoughtNote(); linked.title = "架空のお題"; linked.prompt = "架空のお題"
            let plainNote = try JSONSerialization.jsonObject(with: JSONEncoder().encode(linked)) as? [String: Any] ?? [:]
            try check(plainNote["url"] == nil, "prompts without a page keep the older JSON shape")
            linked.url = "https://example.com/odai/1"
            try check(try JSONDecoder().decode(ThoughtNote.self, from: JSONEncoder().encode(linked)).url == linked.url, "a prompt's page roundtrips")
            var existingNote = fresh.notes[0]; existingNote.answerRecords = [AnswerRecord(text: "自分の架空の回答", isSubmitted: true)]
            let again = giriApplyingNetResult(page, stage: roundRecord, notes: [existingNote], eventID: messy.id, roundID: "q4", format: .onlineLong,
                                              fallbackTitle: "予選4回戦", isSelf: { _ in false })
            try check(!again.createdNote && again.notes.count == 1 && again.notes[0].answerRecords.filter(\.isOwn).count == 1
                      && again.notes[0].answerRecords.first?.placement == 6, "a registered answer is matched by its text")
            try check(giriNetResultRound(page, event: messy, notes: [existingNote], results: [])?.id == "q4", "the round is found from the prompt")
        }

        // 0.37：お題の管理（完成状態・優先・タグ・使用予定と使用履歴・提供・振り返り）。
        do {
            // 以前の版の作ったお題（使用済みの印だけ）は、そのまま読めて「使用済み（回数不明）」になる。
            let legacyPrompt = try GiriJSON.decode(Data(#"""
            {"schemaVersion":1,"events":[],"notes":[{"id":"legacy-prompt","title":"昔のお題","kind":"prompts","createdAt":"2026-01-01T00:00:00.000000Z","updatedAt":"2026-01-01T00:00:00.000000Z","prompt":"昔のお題","used":true}]}
            """#.utf8)).notes[0]
            try check(legacyPrompt.isOwnPrompt && legacyPrompt.isPromptUsed && legacyPrompt.hasLegacyUseOnly && legacyPrompt.uses.isEmpty
                      && legacyPrompt.promptDraftState == nil && !legacyPrompt.isStarred && legacyPrompt.promptUsageText == "使用済み",
                      "an older used prompt reads as used without inventing a use record")

            let fixedTime = Date(timeIntervalSince1970: 1_700_000_000)
            var prompt = ThoughtNote(id: "library-prompt", title: "お題", kind: .prompts); prompt.prompt = "こんな〇〇は嫌だ"
            prompt.createdAt = fixedTime; prompt.updatedAt = fixedTime
            prompt.isStarred = true; prompt.draftState = GiriPromptDraftState.complete.rawValue; prompt.promptTags = ["季節", "定番"]
            prompt.promptStyle = GiriPromptStyle.fill.rawValue
            var hosted = GiriEvent(id: "library-host", title: "主催会A"); hosted.eventFormat = .live; hosted.eventDate = Date(timeIntervalSince1970: 1_800_000_000)
            for (index, name) in ["A", "B", "C"].enumerated() {
                var use = GiriPromptUse(); use.id = "use-\(name)"; use.state = GiriPromptUseState.used.rawValue
                use.eventName = "会" + name; use.date = Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 86400)
                use.createdAt = fixedTime; use.updatedAt = fixedTime
                prompt.uses.append(use)
            }
            prompt = giriNoteAddingUse(prompt, eventID: hosted.id, order: 0, now: fixedTime)
            prompt = giriNoteAddingUse(prompt, eventID: hosted.id, order: 1, now: fixedTime)
            var provision = GiriPromptProvision(); provision.id = "prov-1"; provision.recipientName = "大会D"; provision.adoption = GiriPromptAdoption.adopted.rawValue
            provision.createdAt = fixedTime
            var unknownProvision = GiriPromptProvision(); unknownProvision.id = "prov-2"; unknownProvision.recipientName = "会F"
            unknownProvision.createdAt = fixedTime
            prompt.provisions = [provision, unknownProvision]
            try check(prompt.usedPromptUses.count == 3 && prompt.plannedPromptUses.count == 1 && prompt.isPromptUsed && prompt.isPromptPlanned
                      && prompt.promptUsageText == "使用済み 3回・使用予定", "one prompt keeps several uses and a single plan for the same meeting")
            try check(prompt.promptProvisionText == "提供 2回・採用1・未確認1" && giriPromptProvisionKeys(prompt) == ["provided", "adopted", "unknown"],
                      "provisions keep adoption separate from unknown results")
            let roundTrip = try GiriJSON.decode(GiriJSON.encode(GiriDocument(events: [hosted], notes: [prompt, legacyPrompt])))
            try check(roundTrip.notes.first { $0.id == prompt.id } == prompt, "prompt management fields survive saving and loading")
            let plain = try JSONSerialization.jsonObject(with: GiriJSON.encode(GiriDocument(notes: [legacyPrompt]))) as? [String: Any]
            let plainNote = (plain?["notes"] as? [[String: Any]])?.first
            try check(plainNote.map { $0["uses"] == nil && $0["provisions"] == nil && $0["promptTags"] == nil && $0["isStarred"] == nil && $0["draftState"] == nil } == true,
                      "unused management keys are not written, keeping older files unchanged")

            let statistics = giriPromptStatistics([prompt, legacyPrompt])
            try check(statistics.created == 2 && statistics.usedPrompts == 2 && statistics.useCount == 3 && statistics.legacyUsedOnly == 1
                      && statistics.planned == 1 && statistics.providedPrompts == 1 && statistics.provisionCount == 2 && statistics.adopted == 1 && statistics.adoptionKnown == 1,
                      "one prompt used three times counts once as created and three times as uses; unknown adoption is not in the rate")

            var draft = ThoughtNote(id: "library-draft", title: "下書き", kind: .prompts); draft.draftState = GiriPromptDraftState.draft.rawValue
            draft.imageDataBase64 = "aW1hZ2U="
            var rejected = ThoughtNote(id: "library-rejected", title: "没", kind: .prompts); rejected.draftState = GiriPromptDraftState.rejected.rawValue
            let library = [prompt, draft, rejected, legacyPrompt]
            func ids(_ quick: GiriPromptQuickFilter, _ filter: GiriPromptFilter = GiriPromptFilter()) -> [String] {
                library.filter { giriPromptMatches($0, quick: quick) && giriPromptMatches($0, filter: filter) }.map(\.id)
            }
            try check(ids(.all) == [prompt.id, draft.id, legacyPrompt.id] && ids(.starred) == [prompt.id] && ids(.unused) == [draft.id]
                      && ids(.planned) == [prompt.id] && ids(.provided) == [prompt.id], "quick filters and hiding rejected prompts by default")
            try check(ids(.all, GiriPromptFilter(includesShelved: true)).contains(rejected.id) && ids(.all, GiriPromptFilter(draftStates: [GiriPromptDraftState.rejected.rawValue])) == [rejected.id],
                      "shelved prompts appear when asked for")
            try check(ids(.all, GiriPromptFilter(styles: [GiriPromptStyle.fill.rawValue, GiriPromptStyle.image.rawValue])) == [prompt.id, draft.id]
                      && ids(.all, GiriPromptFilter(styles: [GiriPromptStyle.image.rawValue], usage: ["unused"])) == [draft.id]
                      && ids(.all, GiriPromptFilter(tags: ["定番"], hasImage: false)) == [prompt.id],
                      "options in one group match any, groups combine with all")
            try check(GiriPromptFilter(styles: ["fill"], tags: ["季節"], includesShelved: true).activeCount == 3, "the filter counts its active groups")
            try check(giriPromptSearchMatches(prompt, query: "定番", events: []) && giriPromptSearchMatches(prompt, query: "大会D", events: [])
                      && !giriPromptSearchMatches(draft, query: "大会D", events: []), "search covers tags and where a prompt was provided")
            let byUse = giriSortedPrompts(library, sort: .useCount, events: [hosted]).map(\.id)
            let byPlan = giriSortedPrompts(library, sort: .nextPlanned, events: [hosted]).map(\.id)
            try check(byUse.first == prompt.id && byPlan.first == prompt.id && giriSortedPrompts(library, sort: .starred, events: []).first?.id == prompt.id,
                      "prompts sort by use count, next plan and priority")

            let set = giriPromptSet(eventID: hosted.id, notes: [prompt, draft])
            try check(set.count == 1 && set.first?.noteID == prompt.id && set.first?.use.useState == .planned, "a meeting's prompt list collects the prompts planned for it")
            var spare = giriNoteAddingUse(draft, eventID: hosted.id, order: 0)
            spare.uses[0].isSpare = true
            try check(giriPromptSet(eventID: hosted.id, notes: [spare, prompt]).map(\.noteID) == [prompt.id, draft.id], "spare prompts come after the main list")
            try check(giriNormalizedPromptTags([" #季節 ", "季節", "", "＃新作"]) == ["季節", "新作"] && giriPromptTags(library) == ["季節", "定番"],
                      "tags drop hash marks and duplicates")
            try check(giriPromptUsePlace(prompt.uses[0], events: []) == "会A" && giriPromptUsePlace(prompt.plannedPromptUses[0], events: [hosted]) == "主催会A"
                      && giriPromptUsePlace(prompt.plannedPromptUses[0], events: []) == "削除された会",
                      "a use names its registered or unregistered meeting, and a deleted one")
            try check(giriPromptRecordsDeleteNote(prompt) == "使用・提供の記録（6件）も消えます。" && giriPromptRecordsDeleteNote(draft).isEmpty,
                      "deleting a prompt warns about its use and provision records")
            var invalidReview = prompt; invalidReview.uses[0].review = GiriPromptReview(rating: 5)
            try check((try? invalidReview.validate()) == nil, "review ratings stay between one and three")
        }

        // 0.36: an event page read from its URL (TwiPla-like HTML with fictional names) uses the same reading as screenshots.
        // The title comes from the page title, X IDs from the links, and the waiting list becomes reserves.
        do {
            let html = """
            <!DOCTYPE html><html lang="ja"><head><meta charset="UTF-8" /><title>架空ローテ会vol.3 - TwiPla</title>
            <meta property='og:title' content='架空ローテ会vol.3 - TwiPla' /><script>var x = "<div>参加者 (9人)</div>";</script><style>.a{}</style></head>
            <body><div id="header"><a href="/"><div class="header_logo"></div></a></div>
            <table id="container"><tr><td class="left_col">
            <div class='arrow_box'><span class='largetext'>2027<span class='size24'>年</span>2<span class='size24'>月</span>14<span class='size24'>日</span><span class='size24'>[日]</span> 昼</span><br/><h1 class='largetext2'><a href='/events/search/x'><span class='tag_red'>大喜利会</span></a><a href='/events/search/y'><span class='tag_red'>会議室の大喜利</span></a><br class='clear_both' />架空ローテ会vol.3</h1></div>
            <p><a href="/users/kakuu_host" title="kakuu_host"><img src="/img/a.png" alt="" />かくうの主</a></p><p class='clear_both' /><div class="shares">[12 views]</div>
            <div class="shares"><a href="https://x.com/intent/tweet?text=a" class="x-share-button">𝕏でシェアする</a></div>
            <br/><div class='bluetext'>詳細</div><div class='desc content_width' id='desc'><span>はじめての会です！</span><div><strong><span>◎日時</span></strong></div><div><span>　2027年2月14日</span></div><div><span>　開場：13:00</span></div><div><span>　開始：13:15</span></div><div><span>　終了：16:40(予定)</span></div><div><br /></div><div><strong>◎参加費</strong></div><div>　1,000円</div><div><strong>◎場所</strong></div><div>　架空市民センター 会議室A</div><div>ルールは当日説明します&amp;お楽しみに</div></div>
            <div class="round_border join_div"><strong>このイベントに参加しますか？</strong><br />まず<a href="/accounts/login/events/1"> 𝕏アカウントでログイン</a>する</div>
            <div class='float_left member_list round_border'>参加者 (4人／定員4人) <br/><ul>
            <li><img src="/img/egg.png" />&nbsp;<a href="/users/neko_odai" class="card namelist" title="@neko_odai">ねこ@告知用</a></li>
            <li><img src="/img/egg.png" />&nbsp;<a href="/users/inu_123" title="@inu_123">いぬ&amp;わん</a></li>
            <li><img src="/img/egg.png" />&nbsp;<a href="https://x.com/tori_tori">とり</a></li>
            <li><img src="/img/hatena_avatar.gif" />&nbsp;手書きさん</li>
            </ul></div>
            <div class='float_left member_list round_border'>キャンセル待ち (2人) <br/><ul><li><a href="/users/machi_1" title="@machi_1">まちびと一号</a></li><li><a href="/users/machi_2" title="@machi_2">まちびと二号</a></li></ul></div>
            <div class='float_left member_list round_border'>興味あり (1人) <br/><ul><li><a href="/users/kyomi" title="@kyomi">きょうみさん</a></li></ul></div>
            <div class='float_left member_list round_border'>不参加 (1人) <br/><ul><li><a href="/users/fusanka" title="@fusanka">ふさんか</a></li></ul></div>
            <div class='clear_both'></div><a href="/x">参加者プロフィール</a> <a href="/y">名前をID表示に</a>
            <div class='bluetext' id='commentHeader'>コメント</div><ol id='comment_list'><li><div>遅れます</div><div>ねこ@告知用　3日前</div></li></ol>
            <div>みんなのイベント</div><div>近日開催のイベント</div><div>2027/03/01 01:00</div><div>別の架空の会</div>
            </td></tr></table></body></html>
            """
            let web = giriWebDocument(html: html)
            try check(web.title == "架空ローテ会vol.3 - TwiPla" && !web.text.contains("参加者 (9人)") && !web.text.contains(".a{}"),
                      "the page title is read and scripts and styles are not page text")
            try check(web.lines.contains { $0.text == "いぬ&わん" && $0.handle == "inu_123" } && web.lines.contains { $0.text == "とり" && $0.handle == "tori_tori" }
                      && web.lines.contains { $0.text == "大喜利会 会議室の大喜利" && $0.level == 1 } && web.lines.contains { $0.text == "架空ローテ会vol.3" && $0.level == 1 && $0.continuesBlock },
                      "entities, X links, headings and line breaks are kept")
            try check(!giriWebDocumentNeedsRendering(web) && giriWebHandles(web)[playerSearchKey("ねこ@告知用")] == "neko_odai", "a page with a participant list is read without rendering")
            let spa = giriWebDocument(html: "<html><head><title>App</title></head><body><div id=\"root\"></div><script src=\"/app.js\"></script></body></html>")
            try check(giriWebDocumentNeedsRendering(spa), "a page that builds itself with scripts is rendered before reading")
            let read = giriEventPageDraft(web: web, url: "https://twipla.jp/events/1", known: [], venues: [],
                                          now: Date(timeIntervalSince1970: 1_790_000_000))
            let calendar = Calendar.current
            try check(read.title == "架空ローテ会vol.3" && read.organizer == "かくうの主" && read.sourceURL == "https://twipla.jp/events/1",
                      "the title is the page title without the site name and the creator is the organizer")
            try check(read.date.map { calendar.component(.year, from: $0) == 2027 && calendar.component(.month, from: $0) == 2 && calendar.component(.day, from: $0) == 14 } == true
                      && read.opens == GiriClock(hour: 13, minute: 0) && read.start == GiriClock(hour: 13, minute: 15) && read.end == GiriClock(hour: 16, minute: 40),
                      "the date and times are read from the description")
            try check(read.fee == 1000 && read.venue.hasPrefix("架空市民センター"), "labels after a symbol (◎参加費・◎場所) are read")
            let entrants = read.participants.filter { $0.section == .participants }
            try check(entrants.map(\.name) == ["ねこ", "いぬ&わん", "とり", "手書きさん"] && entrants.map(\.handle) == ["neko_odai", "inu_123", "tori_tori", ""]
                      && entrants.allSatisfy(\.included) && read.listedParticipantCount == 4,
                      "participants come from the list with their X IDs, including a name added by the organizer")
            try check(read.participants.filter { $0.section == .reserve }.map(\.name) == ["まちびと一号", "まちびと二号"]
                      && giriSelectedReserveNames(read.participants) == ["まちびと一号", "まちびと二号"]
                      && !giriSelectedParticipantNames(read.participants).contains("まちびと一号"),
                      "the waiting list is selected as reserves, not participants")
            try check(read.participants.first { $0.name == "きょうみさん" }.map { $0.section == .interested && !$0.included } == true
                      && read.participants.first { $0.name == "ふさんか" }.map { $0.section == .other && !$0.included } == true
                      && !read.participants.contains { $0.name == "遅れます" || $0.name == "別の架空の会" },
                      "interested and declined people are not selected, and comments and other events are not read")
            try check(giriDemotingReserves(read.participants).filter { $0.section == .reserve }.isEmpty
                      && giriSelectedReserveNames(giriDemotingReserves(read.participants)).isEmpty, "formats without reserves leave the waiting list unselected")
            try check(giriParticipantHeader("キャンセル待ち (2人)") == .reserve && giriParticipantHeader("補欠") == .reserve && giriParticipantHeader("不参加 (1人)") == .other,
                      "waiting lists are reserves and declines stay apart")
            let owned = giriResolvingHandles(entrants, owners: [playerSearchKey("inu_123"): "いぬ"])
            try check(owned.first { $0.handle == "inu_123" }.map { $0.name == "いぬ" && $0.registered == "いぬ" } == true, "an X ID registered to a player becomes that player")
            let page = giriParticipantPage(read, includesReserves: true)
            try check(page.participants.map(\.name) == ["ねこ", "いぬ&わん", "とり", "手書きさん"] && page.reserves.map(\.handle) == ["machi_1", "machi_2"]
                      && giriParticipantPage(read, includesReserves: false).reserves.isEmpty && page.listedCount == 4, "the page roster keeps names and X IDs")

            try check(giriDecodeHTMLEntities("A&amp;B&#12354;&#x3044;&nbsp;&unknown;") == "A&Bあい &unknown;", "character references are decoded")
            try check(giriEventPageURL(from: "参加はこちら https://twipla.jp/events/123456 です")?.absoluteString == "https://twipla.jp/events/123456"
                      && giriEventPageURL(from: "twipla.jp/events/1")?.absoluteString == "https://twipla.jp/events/1"
                      && giriEventPageURL(from: "https://twipla.jp/events/2。")?.absoluteString == "https://twipla.jp/events/2"
                      && giriEventPageURL(from: "javascript:alert(1)") == nil && giriEventPageURL(from: "") == nil, "page URLs are taken from pasted text")
            try check(giriWebXHandle(href: "https://x.com/intent/tweet?text=a", title: "") == "" && giriWebXHandle(href: "https://twitter.com/someone", title: "") == "someone"
                      && giriWebXHandle(href: "/users/a", title: "@abc_1") == "abc_1", "X IDs come from profile links only")

            // Changes are compared with the page when the user last decided, so names added or removed by hand stay.
            func entry(_ name: String, _ handle: String) -> GiriPageEntry { GiriPageEntry(name: name, handle: handle) }
            let firstRead = Date(timeIntervalSince1970: 1_800_000_000)
            var sync = GiriParticipantSync(url: "https://twipla.jp/events/1")
            sync.record(GiriParticipantPage(participants: [entry("はる", "h1"), entry("なつ", "n1"), entry("あき", "a1")], reserves: [entry("ふゆ", "f1")]), at: firstRead)
            sync.markDecided()
            var event = GiriEvent(title: "架空の会"); event.eventFormat = .live
            event.participants = ["はる", "なつ", "あき", "手で足した人"]; event.hasReserves = true; event.reserves = ["ふゆ"]
            try check(giriRosterChanges(sync, participants: event.participants, reserves: event.reserveNames).isEmpty, "no changes right after reading")
            sync.record(GiriParticipantPage(participants: [entry("はる", "h1"), entry("あきの別名", "a1"), entry("ふゆ", "f1"), entry("ゆき", "y1")],
                                            reserves: [entry("みぞれ", "m1")], listedCount: 4), at: firstRead.addingTimeInterval(3600))
            let changes = giriRosterChanges(sync, participants: event.participants, reserves: event.reserveNames)
            try check(changes.joined.map(\.name) == ["ふゆ", "ゆき"] && changes.left == ["なつ"] && changes.reservesJoined.map(\.name) == ["みぞれ"] && changes.reservesLeft == ["ふゆ"],
                      "joined, left, promoted and waiting people are found; a changed display name with the same X ID is the same person")
            let applied = giriApplyingRosterChanges(event, changes, isSelf: { $0 == "わたし" })
            try check(applied.participants == ["はる", "あき", "手で足した人", "ふゆ", "ゆき"] && applied.reserves == ["みぞれ"] && applied.hasReserves,
                      "chosen changes are applied and a name added by hand stays")
            var decided = sync; decided.markDecided()
            try check(giriRosterChanges(decided, participants: event.participants, reserves: event.reserveNames).isEmpty, "changes that were not applied are not asked again")
            var withSelf = GiriEvent(title: "架空の会"); withSelf.eventFormat = .live; withSelf.participants = ["わたし", "はる"]
            var selfLeft = GiriRosterChanges(); selfLeft.left = ["わたし"]
            try check(giriApplyingRosterChanges(withSelf, selfLeft, isSelf: { $0 == "わたし" }).selfRole == .spectator, "leaving the list by choice makes me a spectator, as in the editor")

            // JSON: written only when used; unreadable values do not stop the event from loading.
            let plainEvent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(GiriEvent(title: "架空"))) as? [String: Any] ?? [:]
            try check(plainEvent["participantSync"] == nil, "events without a page keep the older JSON shape")
            var watched = GiriEvent(title: "架空"); watched.participantSync = sync
            try check(try JSONDecoder().decode(GiriEvent.self, from: JSONEncoder().encode(watched)).participantSync == sync, "the page check roundtrips")
            var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(watched)) as? [String: Any] ?? [:]
            object["participantSync"] = "壊れた値"
            let broken = try JSONDecoder().decode(GiriEvent.self, from: JSONSerialization.data(withJSONObject: object))
            try check(broken.participantSync == nil && broken.title == "架空", "a broken page check is dropped without losing the event")
            object["participantSync"] = ["url": "https://twipla.jp/events/1", "state": "future"]
            let future = try JSONDecoder().decode(GiriEvent.self, from: JSONSerialization.data(withJSONObject: object))
            try check(future.participantSync?.state == .stopped && future.participantSync?.url == "https://twipla.jp/events/1", "an unknown state is read as stopped")

            // Store: reading the page again changes nothing until the user decides; new people keep their X IDs.
            let syncDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("GiriPageSync-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: syncDirectory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: syncDirectory) }
            let syncStore = GiriStore(directory: syncDirectory)
            var registered = GiriEvent(title: "架空の会"); registered.eventFormat = .live; registered.participants = ["はるか"]
            var start = GiriParticipantSync(url: "https://twipla.jp/events/1")
            start.record(GiriParticipantPage(participants: [entry("はるか", "haruka_x")]), at: firstRead)
            start.markDecided()
            registered.participantSync = start
            try syncStore.saveEvent(registered)
            try check(syncStore.players.first { $0.name == "はるか" }?.xAccounts.first?.handle == "haruka_x", "a new person from the page keeps the X ID")
            try syncStore.recordParticipantPage(eventID: registered.id, page: GiriParticipantPage(participants: [entry("はるか", "haruka_x"), entry("あらた", "arata_x")]),
                                                at: firstRead.addingTimeInterval(60))
            let stored = syncStore.events.first { $0.id == registered.id }
            try check(stored?.participants == ["はるか"] && !syncStore.players.contains { $0.name == "あらた" }
                      && stored.map { giriRosterChanges($0.participantSync!, participants: $0.participants, reserves: $0.reserveNames).joined.map(\.name) } == ["あらた"],
                      "reading the page again only records it")
            if let stored, let storedSync = stored.participantSync {
                let next = giriApplyingRosterChanges(stored, giriRosterChanges(storedSync, participants: stored.participants, reserves: stored.reserveNames), isSelf: { _ in false })
                try syncStore.saveParticipantDecision(next)
            }
            let decidedEvent = syncStore.events.first { $0.id == registered.id }
            try check(decidedEvent?.participants == ["はるか", "あらた"] && syncStore.players.first { $0.name == "あらた" }?.xAccounts.first?.handle == "arata_x"
                      && decidedEvent.map { giriRosterChanges($0.participantSync!, participants: $0.participants, reserves: $0.reserveNames).isEmpty } == true,
                      "applying the changes saves them and the page becomes the new base")
            try syncStore.setParticipantWatchState(.confirmed, eventIDs: [registered.id])
            try check(syncStore.events.first { $0.id == registered.id }?.participantSync?.state == .confirmed, "confirming stops reading the page")
        }

        // 人の名前の欄：文書の文字の欄はすべて「人の名前」か「それ以外」に分けてあり、
        // 人の名前の欄は名前の変更・統合（giriMapPersonNames）で書き換わる。
        // 新しい文字の欄を足してここで失敗したら、人の名前なら giriMapPersonNames と personFields に、
        // そうでなければ otherTextFields に足す。
        do {
            let oldName = "旧名の人"
            var event = GiriEvent(title: "名前欄の確認")
            event.organizer = oldName; event.coOrganizers = [oldName]; event.mcs = [oldName]; event.judges = [oldName]
            event.reserves = [oldName]; event.participants = [oldName]; event.tagPartner = oldName; event.kumiteMains = [oldName]
            event.rounds = [EventRound()]
            var team = GiriTeam(); team.members = [oldName]; event.teams = [team]
            var standing = TournamentStanding(); standing.playerNames = [oldName]; event.standings = [standing]
            var otherScore = StageOtherScore(); otherScore.name = oldName
            var lap = StageLap(); lap.opponents = [oldName]; lap.others = [otherScore]
            var stage = ResultStage(); stage.opponents = [oldName]; stage.advancedWith = [oldName]; stage.members = [oldName]; stage.absentMembers = [oldName]; stage.laps = [lap]
            stage.scoringSteps = GiriScoring()
            var result = TournamentResult(); result.members = [oldName]; result.stages = [stage]
            event.tournamentResult = result
            var bout = KumiteBout(); bout.mains = [oldName]; bout.opponents = [oldName]; event.kumiteBouts = [bout]
            var block = GiriBoardBlock(); block.members = [oldName]; block.winners = [oldName]
            block.entries = [GiriBoardEntry(name: oldName, members: [oldName])]
            event.stageBoards = [GiriStageBoard(id: stage.id, blocks: [block])]
            var side = GiriSideResult(); side.members = [oldName]; event.sideResults = [side]
            var pageSync = GiriParticipantSync()
            pageSync.pageParticipants = [GiriPageEntry()]; pageSync.pageReserves = [GiriPageEntry()]
            pageSync.decidedParticipants = [GiriPageEntry()]; pageSync.decidedReserves = [GiriPageEntry()]
            event.participantSync = pageSync

            var answer = AnswerRecord(text: "回答", answerer: oldName)
            answer.drafter = oldName; answer.pointCounts = [GiriPointCount(points: 1, count: 1)]
            var note = ThoughtNote(); note.isOthersAnswer = true; note.answerer = oldName; note.promptAuthor = oldName; note.answerRecords = [answer]
            note.coAuthors = [oldName]
            var promptUse = GiriPromptUse(); promptUse.intendedPlayers = [oldName]; promptUse.actualPlayers = [oldName]
            var promptReview = GiriPromptReview(); promptReview.notablePlayers = [oldName]; promptUse.review = promptReview
            note.uses = [promptUse]
            var promptProvision = GiriPromptProvision(); promptProvision.organizer = oldName
            note.provisions = [promptProvision]

            var player = GiriPlayer(name: "登録した人"); player.xAccounts = [GiriXAccount()]
            var group = GiriGroup(name: "団体"); group.members = [oldName]
            var settings = SiteCycleSettings(); settings.specialPeriods = [SiteSpecialPeriod()]
            var site = OnlineSite(); site.tagPartner = oldName; site.cycleSettings = settings
            site.leagueChanges = [SiteLeagueChange(sourceEventID: event.id, fromLeague: "1部", toLeague: "2部", effectiveFrom: Date())]
            site.ruleHistory = [SiteRuleRevision(id: "revision", settings: settings, submissionDays: 7, votingDays: 7, recurrence: .weekly)]
            var tagDivision = GiriRuleTagDivision(); tagDivision.leagueDetails = [GiriRuleLeague()]
            var rule = GiriRule(); rule.stages = [GiriRuleStage()]; rule.leagueDetails = [GiriRuleLeague()]; rule.specialPlans = [GiriRuleSpecialPlan()]; rule.tagDivision = tagDivision
            rule.stages[0].advanceClauses = [GiriAdvanceClause()]

            var document = GiriDocument()
            document.events = [event]; document.notes = [note]; document.players = [player]; document.onlineSites = [site]
            document.venues = [GiriVenue()]; document.groups = [group]; document.rules = [rule]
            var deleted = event; deleted.id = "deleted-event"
            document.deletedEvents = [GiriDeletedEvent(event: deleted, deletedAt: Date(), noteLinks: [GiriDeletedNoteLink(noteID: note.id, roundID: nil)])]
            document.preferences.selfName = oldName; document.preferences.selfAliases = [oldName]

            // 文字の欄（String・String?・[String]・String をキーにした辞書）を「型名.欄の名前」で列挙する。
            let skippedTypes: Set<String> = ["Date", "Data", "UUID", "URL"]
            func isModel(_ value: Any) -> Bool {
                Mirror(reflecting: value).displayStyle == .struct && !skippedTypes.contains(String(describing: type(of: value)))
            }
            func walkTextFields(_ value: Any, _ visit: (String, [String]) -> Void) {
                let owner = String(describing: type(of: value))
                for child in Mirror(reflecting: value).children {
                    guard let label = child.label else { continue }
                    let typeName = String(describing: type(of: child.value))
                    if ["String", "Optional<String>", "Array<String>"].contains(typeName) || typeName.hasPrefix("Dictionary<String,") {
                        var texts: [String] = []
                        if let text = child.value as? String { texts = [text] } else if let list = child.value as? [String] { texts = list }
                        visit(owner + "." + label, texts)
                        continue
                    }
                    let mirror = Mirror(reflecting: child.value)
                    switch mirror.displayStyle {
                    case .struct?:
                        if isModel(child.value) { walkTextFields(child.value, visit) }
                    case .collection?:
                        for element in mirror.children where isModel(element.value) { walkTextFields(element.value, visit) }
                    case .optional?:
                        if let wrapped = mirror.children.first?.value, isModel(wrapped) { walkTextFields(wrapped, visit) }
                    default:
                        break
                    }
                }
            }

            let personFields: Set<String> = [
                "GiriEvent.organizer", "GiriEvent.coOrganizers", "GiriEvent.mcs", "GiriEvent.judges", "GiriEvent.reserves",
                "GiriEvent.participants", "GiriEvent.tagPartner", "GiriEvent.kumiteMains",
                "GiriTeam.members", "TournamentStanding.playerNames", "TournamentResult.members",
                "ResultStage.opponents", "ResultStage.advancedWith", "ResultStage.members", "ResultStage.absentMembers",
                "StageLap.opponents", "StageOtherScore.name", "KumiteBout.mains", "KumiteBout.opponents",
                "GiriBoardBlock.members", "GiriBoardBlock.winners", "GiriSideResult.members", "GiriGroup.members",
                "GiriBoardEntry.name", "GiriBoardEntry.members",
                "ThoughtNote.answerer", "ThoughtNote.promptAuthor", "AnswerRecord.answerer", "AnswerRecord.drafter",
                "OnlineSite.tagPartner", "AppPreferences.selfName", "AppPreferences.selfAliases",
                "ThoughtNote.coAuthors", "GiriPromptUse.intendedPlayers", "GiriPromptUse.actualPlayers", "GiriPromptReview.notablePlayers",
                "GiriPromptProvision.organizer"
            ]
            let otherTextFields: Set<String> = [
                // ID・キー
                "GiriEvent.id", "GiriEvent.onlineSiteId", "GiriEvent.cycleKey", "GiriEvent.myTeamId", "GiriEvent.venueId",
                "GiriEvent.siteSeasonID", "GiriEvent.siteRuleRevisionID", "GiriEvent.parentEventId", "GiriEvent.ruleID", "GiriEvent.promptedResultKeys",
                "EventRound.id", "EventRound.stageId", "ResultStage.id", "ResultStage.roundId", "ResultStage.stageId", "StageLap.id", "StageOtherScore.id",
                "GiriTeam.id", "TournamentStanding.id", "KumiteBout.id", "GiriStageBoard.id", "GiriBoardBlock.id", "GiriSideResult.id",
                "GiriDeletedNoteLink.noteID", "GiriDeletedNoteLink.roundID",
                "ThoughtNote.id", "ThoughtNote.eventId", "ThoughtNote.roundId", "ThoughtNote.resultStageId", "AnswerRecord.id",
                "GiriPlayer.id", "GiriXAccount.id", "GiriGroup.id", "GiriVenue.id",
                "OnlineSite.id", "OnlineSite.seasonRuleIDs", "OnlineSite.seasonRules", "OnlineSite.tagPartnerRates",
                "SiteCycleSettings.seasonID", "SiteCycleSettings.ruleRevisionID", "SiteSpecialPeriod.id", "SiteRuleRevision.id",
                "SiteLeagueChange.id", "SiteLeagueChange.sourceEventID",
                "GiriRule.id", "GiriRuleStage.id", "GiriRuleLeague.id", "GiriRuleSpecialPlan.id",
                // 会・段階・組・チーム・リーグなどの名前と文章（人の名前ではない）
                "GiriEvent.title", "GiriEvent.venue", "GiriEvent.siteUrl", "GiriEvent.memo", "GiriEvent.resultText", "GiriEvent.affiliation",
                "GiriEvent.block", "GiriEvent.cycleResult", "GiriEvent.nextAffiliation", "GiriEvent.siteSeason", "GiriEvent.hashtag",
                "GiriEvent.judging", "GiriEvent.venueRoom", "GiriEvent.battleKind", "GiriEvent.series",
                "EventRound.name", "EventRound.block", "TournamentResult.teamName", "TournamentResult.memo",
                "ResultStage.name", "ResultStage.memo", "ResultStage.group", "ResultStage.lineup", "ResultStage.judging", "StageLap.group",
                "GiriTeam.name", "TournamentStanding.teamName", "TournamentStanding.memo", "KumiteBout.outcome", "KumiteBout.memo",
                "GiriBoardBlock.name", "GiriSideResult.kind", "GiriSideResult.title", "GiriSideResult.result", "GiriSideResult.memo",
                "ResultStage.ruleStageID", "GiriStageBoard.origin", "GiriBoardBlock.roundID",
                "ResultStage.judgingNote", "GiriRuleStage.judgingNote",
                "GiriScoring.value", "GiriScoring.perPrompt", "GiriScoring.select", "GiriScoring.combine",
                "GiriBoardEntry.id", "GiriBoardEntry.result", "GiriBoardEntry.advanceReason", "GiriBoardEntry.memo",
                "GiriAdvanceClause.id", "GiriAdvanceClause.scope", "GiriAdvanceClause.pick", "GiriAdvanceClause.fraction",
                "GiriAdvanceClause.rounding", "GiriAdvanceClause.destination", "GiriAdvanceClause.tieBreak",
                "ThoughtNote.title", "ThoughtNote.body", "ThoughtNote.prompt", "ThoughtNote.answers", "ThoughtNote.imageDataBase64",
                "ThoughtNote.answerCategory", "ThoughtNote.memo", "ThoughtNote.promptStyle", "ThoughtNote.url",
                "AnswerRecord.text", "AnswerRecord.memo", "AnswerRecord.mark",
                // プレイヤー自身の名前・別名義・X（プレイヤーの保存で変える）、団体・会場
                "GiriPlayer.name", "GiriPlayer.furigana", "GiriPlayer.region", "GiriPlayer.iconDataBase64", "GiriPlayer.twitterUrl",
                "GiriPlayer.memo", "GiriPlayer.prefecture", "GiriPlayer.aliases", "GiriPlayer.twitterName",
                "GiriXAccount.handle", "GiriXAccount.displayName",
                "GiriGroup.name", "GiriGroup.furigana", "GiriGroup.url", "GiriGroup.memo",
                "GiriVenue.name", "GiriVenue.prefecture", "GiriVenue.mapUrl", "GiriVenue.memo", "GiriVenue.mapAddress", "GiriVenue.furigana", "GiriVenue.rooms",
                "AppPreferences.theme", "AppPreferences.scheduleURLs", "AppPreferences.playerIconMode", "AppPreferences.beforeBase",
                "OnlineSite.name", "OnlineSite.url", "OnlineSite.affiliation", "OnlineSite.block", "OnlineSite.memo", "OnlineSite.leagueBaseline", "OnlineSite.division",
                "SiteCycleSettings.seasonName", "SiteCycleSettings.leagues", "SiteSpecialPeriod.title", "SiteSpecialPeriod.seasonName",
                "SiteLeagueChange.fromLeague", "SiteLeagueChange.toLeague", "SiteLeagueChange.seasonName",
                "GiriRule.name", "GiriRule.memo", "GiriRule.nextPrompt", "GiriRule.leagues", "GiriRule.advanceFraction", "GiriRule.tieBreak",
                "GiriRule.teamAnswerStyle", "GiriRule.entryNote", "GiriRule.judging",
                "GiriRuleStage.name", "GiriRuleStage.kind", "GiriRuleStage.lineup", "GiriRuleStage.judging", "GiriRuleStage.advanceFraction",
                "GiriRuleStage.advanceNote", "GiriRuleStage.memberChange", "GiriRuleStage.rankBy",
                "GiriRuleLeague.name", "GiriRuleLeague.requiredFraction", "GiriRuleLeague.subtitle",
                "GiriRuleSpecialPlan.title", "GiriRuleSpecialPlan.entrantLeague", "GiriRuleSpecialPlan.ranking",
                "GiriRuleTagDivision.name", "GiriRuleTagDivision.teamScoring", "GiriRuleTagDivision.tieBreak", "GiriRuleTagDivision.formationNote",
                // 参加者ページの読み取りの写し（その時のページの名前のまま残す）
                "GiriParticipantSync.url", "GiriPageEntry.name", "GiriPageEntry.handle",
                // 0.37：お題の管理（タグ・状態・意図、使用・提供の場所や状態）
                "ThoughtNote.promptTags", "ThoughtNote.draftState", "ThoughtNote.intent", "ThoughtNote.answerDirection", "ThoughtNote.sourceNote",
                "ThoughtNote.derivedFromID",
                "GiriPromptUse.id", "GiriPromptUse.state", "GiriPromptUse.eventID", "GiriPromptUse.eventName", "GiriPromptUse.stageID",
                "GiriPromptUse.roundID", "GiriPromptUse.block", "GiriPromptUse.intendedTeams", "GiriPromptUse.intendedBlock",
                "GiriPromptUse.intentNote", "GiriPromptUse.actualTeams",
                "GiriPromptReview.gapNote", "GiriPromptReview.revisionNote", "GiriPromptReview.notableAnswerIDs", "GiriPromptReview.memo",
                "GiriPromptProvision.id", "GiriPromptProvision.recipientName", "GiriPromptProvision.eventID", "GiriPromptProvision.textSnapshot",
                "GiriPromptProvision.adoption", "GiriPromptProvision.usage", "GiriPromptProvision.usedContext", "GiriPromptProvision.feedback",
                "GiriPromptProvision.url", "GiriPromptProvision.memo", "GiriPromptProvision.batchID"
            ]

            var textFields = Set<String>(), filledFields = Set<String>()
            walkTextFields(document) { path, texts in
                textFields.insert(path)
                if texts.contains(oldName) { filledFields.insert(path) }
            }
            let unclassified = textFields.subtracting(personFields).subtracting(otherTextFields)
            try check(unclassified.isEmpty, "every text field is classified as a person name or not; unclassified: \(unclassified.sorted())")
            let missing = personFields.union(otherTextFields).subtracting(textFields)
            try check(missing.isEmpty && personFields.isDisjoint(with: otherTextFields), "classified fields exist and are not listed twice; missing: \(missing.sorted())")
            try check(filledFields == personFields, "the fixture fills every person-name field; difference: \(filledFields.symmetricDifference(personFields).sorted())")

            let oldKey = playerSearchKey(oldName)
            giriMapPersonNames(in: &document) { playerSearchKey($0) == oldKey ? "新名の人" : $0 }
            var leftBehind = Set<String>()
            walkTextFields(document) { path, texts in if texts.contains(oldName) { leftBehind.insert(path) } }
            try check(leftBehind.isEmpty, "renaming reaches every person-name field, including recently deleted events; left: \(leftBehind.sorted())")
            try check(document.events[0].participants == ["新名の人"] && document.deletedEvents[0].event.participants == ["新名の人"]
                      && document.players[0].name == "登録した人" && document.notes[0].answerRecords[0].text == "回答",
                      "renaming changes only person names")
            // 団体が主催の会の主催者名は、プレイヤーの名前変更で変えない（以前と同じ）。
            var hosted = GiriEvent(title: "団体の会"); hosted.organizer = oldName; hosted.organizerIsGroup = true
            giriMapPersonNames(in: &hosted) { playerSearchKey($0) == oldKey ? "新名の人" : $0 }
            try check(hosted.organizer == oldName, "a group organizer keeps its name when a player is renamed")
        }

        // 0.37：提出した回答が1つだけの回は、回の結果と回答の結果を同じにする。回答の結果があれば回の結果を入力済みとして扱う。
        do {
            var one = ThoughtNote(id: "single-round-note", title: "お題", kind: .answers); one.eventId = "single-event"; one.roundId = "round-1"
            one.answerRecords = [AnswerRecord(text: "案", isSubmitted: false), AnswerRecord(text: "出した", isSubmitted: true, placement: 3, points: 40, voterCount: 100),
                                 AnswerRecord(text: "ツボ", isSubmitted: true, answerer: "別の人")]
            var other = ThoughtNote(id: "other-round-note", title: "別の回", kind: .answers); other.eventId = "single-event"; other.roundId = "round-2"
            other.answerRecords = [AnswerRecord(text: "一", isSubmitted: true), AnswerRecord(text: "二", isSubmitted: true)]
            let notes = [other, one]
            let single = giriSingleSubmittedAnswer(in: notes, eventID: "single-event", roundID: "round-1")
            try check(single.map { $0.note == 1 && $0.record == 1 } == true, "the only submitted own answer of a round is found, ignoring drafts and other people's answers")
            try check(giriSingleSubmittedAnswer(in: notes, eventID: "single-event", roundID: "round-2") == nil
                      && giriSingleSubmittedAnswer(in: notes, eventID: "other-event", roundID: "round-1") == nil,
                      "rounds with several submitted answers or another event are not treated as one answer")
            try check(giriRoundOwnAnswerResults(in: notes, eventID: "single-event", roundID: "round-1").map(\.text) == ["出した"]
                      && giriRoundOwnAnswerResults(in: notes, eventID: "single-event", roundID: "round-2").isEmpty,
                      "only submitted own answers with a rank or score count as a round's answer results")
            var legacyRound = ThoughtNote(id: "legacy-round-note", title: "旧", kind: .answers); legacyRound.eventId = "single-event"
            legacyRound.answerRecords = [AnswerRecord(text: "旧回答", isSubmitted: true, placement: 1)]
            try check(giriSingleSubmittedAnswer(in: [legacyRound], eventID: "single-event", roundID: "legacy") != nil
                      && giriRoundOwnAnswerResults(in: [legacyRound], eventID: "single-event", roundID: "legacy").count == 1,
                      "an answer without a round belongs to the legacy single round")
        }

        print("Native domain regressions passed: \(passed)")
    }
}
