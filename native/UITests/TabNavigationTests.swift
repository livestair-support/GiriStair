import XCTest

/// Exercise real SwiftUI tab and segmented-control transitions without taking
/// screenshots. A main-thread hang/crash prevents the next control from being
/// hittable and fails this regression instead of passing a compile-only check.
final class TabNavigationTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testAddSecondPromptFromSiteHistoryAndOpenFirst() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest-tab-navigation", "--uitest-minimal-navigation", "--uitest-site-prompts"]
        app.launch()
        let formats = app.segmentedControls["format-tabs"].firstMatch
        XCTAssertTrue(formats.waitForExistence(timeout: 15))
        formats.buttons.matching(NSPredicate(format: "label == '長考' OR label == 'ネット大喜利（長考）'")).firstMatch.tap()
        let site = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'list.site.'")).firstMatch
        XCTAssertTrue(site.waitForExistence(timeout: 6))
        site.tap()
        let history = app.segmentedControls.buttons["参加履歴"]
        XCTAssertTrue(history.waitForExistence(timeout: 6))
        history.tap()
        let add = app.buttons["thought.add.history.site-history"]
        XCTAssertTrue(add.waitForExistence(timeout: 6))
        add.tap()
        let input = app.descendants(matching: .any).matching(identifier: "thought.prompt.input").firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 6))
        input.tap()
        input.typeText("Second")
        app.navigationBars.buttons["保存"].tap()
        XCTAssertTrue(app.buttons["thought.open.site-history"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.tabBars.buttons["お題/回答"].isSelected)
        app.buttons["thought.open.site-history"].tap()
        let first = app.buttons["round.prompt.first-prompt"]
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'round.prompt.'")).count, 2)
        first.tap()
        let pin = app.buttons["お題を上に固定"]
        XCTAssertTrue(pin.waitForExistence(timeout: 6))
        let copy = app.buttons["お題をコピー"]
        XCTAssertTrue(copy.waitForExistence(timeout: 6))
        copy.tap()
        pin.tap()
        XCTAssertTrue(app.buttons["お題の固定を外す"].waitForExistence(timeout: 6))
        XCTAssertTrue(copy.waitForExistence(timeout: 6))
        copy.tap()

        let order = app.buttons["answers.order.own"]
        let addedFirst = app.buttons["answer.submit.older"]
        let addedLast = app.buttons["answer.submit.newer"]
        XCTAssertTrue(order.waitForExistence(timeout: 6))
        order.tap()
        app.buttons["新しい順"].tap()
        XCTAssertTrue(addedFirst.waitForExistence(timeout: 6))
        XCTAssertTrue(addedLast.waitForExistence(timeout: 6))
        XCTAssertLessThan(addedLast.frame.minY, addedFirst.frame.minY)
        order.tap()
        app.buttons["追加順"].tap()
        XCTAssertLessThan(addedFirst.frame.minY, addedLast.frame.minY)

        try editAnswer(in: app, row: app.staticTexts["answer.text.newer"], fieldID: "answer.input.own", text: "後に追加した回答")
        app.buttons["キャンセル"].tap()
        XCTAssertTrue(app.buttons["投稿"].waitForExistence(timeout: 6))

        app.segmentedControls.buttons["他人の回答"].tap()
        let last = app.staticTexts["回答者24"]
        for _ in 0..<6 {
            if last.exists && last.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(last.isHittable)
        let other = app.descendants(matching: .any).matching(identifier: "answer.input.others").firstMatch
        XCTAssertFalse(other.exists && other.isHittable)
        try editAnswer(in: app, row: last, fieldID: "answer.input.others", text: "回答24")
        app.buttons["更新"].tap()
        XCTAssertTrue(app.buttons["投稿"].waitForExistence(timeout: 6))
    }

    private func editAnswer(in app: XCUIApplication, row: XCUIElement, fieldID: String, text: String) throws {
        row.press(forDuration: 1)
        // ナビゲーションバーにも同名のボタンがあるので、長押し中に押せる項目を選ぶ。
        let edit = try XCTUnwrap(app.buttons.matching(identifier: "編集").allElementsBoundByIndex.first { $0.isHittable })
        edit.tap()
        let field = app.descendants(matching: .any).matching(identifier: fieldID).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        XCTAssertTrue(field.isHittable)
        XCTAssertEqual(field.value as? String, text)
        // タップや手動スクロールで移動漏れを補わない。
        field.typeText("X")
        XCTAssertTrue((field.value as? String)?.contains("X") == true)
        XCTAssertTrue(app.buttons["更新"].isHittable)
    }

    func testSettingsShowsBothSupportLinks() {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest-tab-navigation"]
        app.launch()
        let settings = app.tabBars.buttons["設定"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        XCTAssertTrue(app.staticTexts["プロフィールと同期"].waitForExistence(timeout: 5))

        let items = app.descendants(matching: .any)
        app.buttons["自分の名前・別名義"].tap()
        let add = app.buttons["schedule.source.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 6))
        add.tap()
        let field = items.matching(identifier: "schedule.source.0").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.tap()
        field.typeText("https://sample.example/users/me")
        app.navigationBars.buttons["保存"].tap()
        XCTAssertTrue(app.staticTexts["プロフィールと同期"].waitForExistence(timeout: 6))
        app.tabBars.buttons["登録"].tap()
        XCTAssertTrue(items.matching(identifier: "schedule.import").firstMatch.waitForExistence(timeout: 6))
        settings.tap()
        let policy = items.matching(identifier: "support.policy").firstMatch
        let contact = items.matching(identifier: "support.contact").firstMatch
        for _ in 0..<5 {
            if contact.exists && contact.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(policy.isHittable)
        XCTAssertTrue(contact.isHittable)
        XCTAssertLessThan(policy.frame.minY, contact.frame.minY)
    }

    func testFormatsWithoutSiteCardsRemainResponsive() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest-tab-navigation", "--uitest-minimal-navigation", "--uitest-without-sites"]
        app.launch()
        let list = app.tabBars.buttons["一覧"]
        XCTAssertTrue(list.waitForExistence(timeout: 15))
        list.tap()
        let formats = app.segmentedControls["format-tabs"].firstMatch
        XCTAssertTrue(formats.waitForExistence(timeout: 5))
        for labels in [("ネット大喜利（長考）", "長考"), ("ネット大喜利（短考）", "短考"), ("スプシ系", "スプシ系"), ("生大喜利", "生")] {
            let button = formats.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", labels.0, labels.1)).firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            button.tap()
            XCTAssertTrue(button.isSelected)
        }
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testSharingPreviewSettingsAndReturnToListRemainResponsive() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest-tab-navigation"]
        app.launch()
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 15))
        for mode in [("Giri Summary", "sharing.summary.preview"), ("Giri List", "sharing.list.preview")] {
            tabBar.buttons["設定"].tap()
            XCTAssertTrue(app.staticTexts["プロフィールと同期"].waitForExistence(timeout: 5))
            let syncNotice = app.staticTexts["account-sync.unavailable"]
            XCTAssertTrue(syncNotice.waitForExistence(timeout: 5))
            XCTAssertTrue(syncNotice.label.contains("使えません"))
            let link = app.buttons[mode.0]
            XCTAssertTrue(link.waitForExistence(timeout: 5))
            link.tap()
            let preview = app.descendants(matching: .any).matching(identifier: mode.1).firstMatch
            XCTAssertTrue(preview.waitForExistence(timeout: 15))
            let rendered = app.images[mode.1.replacingOccurrences(of: ".preview", with: ".image")]
            XCTAssertTrue(rendered.waitForExistence(timeout: 25), "The preview must finish rendering before settings open")
            let palette = app.descendants(matching: .any).matching(identifier: "sharing.settings").firstMatch
            if !palette.waitForExistence(timeout: 5) { print(app.debugDescription) }
            XCTAssertTrue(palette.waitForExistence(timeout: 5))
            palette.tap()
            XCTAssertEqual(app.state, .runningForeground)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(preview.waitForExistence(timeout: 5))
            app.navigationBars.buttons.element(boundBy: 0).tap()
            tabBar.buttons["一覧"].tap()
            XCTAssertTrue(app.segmentedControls["format-tabs"].firstMatch.waitForExistence(timeout: 5))
            XCTAssertEqual(app.state, .runningForeground)
        }
    }

    func testTopFormatSwitchesWithOnlyOneLiveRecordAndOneSite() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest-tab-navigation", "--uitest-minimal-navigation"]
        app.launch()
        let list = app.tabBars.buttons["一覧"]
        XCTAssertTrue(list.waitForExistence(timeout: 15))
        list.tap()
        let formats = app.segmentedControls["format-tabs"].firstMatch
        XCTAssertTrue(formats.waitForExistence(timeout: 5))
        let expand = app.buttons["条件を広げる"].firstMatch
        XCTAssertTrue(expand.waitForExistence(timeout: 5))
        expand.tap()
        let collapse = app.buttons["条件を畳む"].firstMatch
        XCTAssertTrue(collapse.waitForExistence(timeout: 5))
        collapse.tap()
        XCTAssertTrue(expand.waitForExistence(timeout: 5))
        // Switching into empty categories removes all event rows. This differs
        // from the populated-format test and matches the user's stored data.
        for _ in 0..<3 {
            for labels in [("ネット大喜利（長考）", "長考"), ("ネット大喜利（短考）", "短考"), ("スプシ系", "スプシ系"), ("生大喜利", "生")] {
                let button = formats.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", labels.0, labels.1)).firstMatch
                XCTAssertTrue(button.waitForExistence(timeout: 5))
                XCTAssertTrue(button.isHittable)
                button.tap()
                XCTAssertTrue(button.isSelected)
                XCTAssertEqual(app.state, .runningForeground)
            }
        }
    }

    func testListCanSwitchFormatsAndVisitEveryTabRepeatedly() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest-tab-navigation"]
        app.launch()
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 15))
        let list = tabBar.buttons["一覧"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        for _ in 0..<3 {
            list.tap()
            let formats = app.segmentedControls["format-tabs"].firstMatch
            XCTAssertTrue(formats.waitForExistence(timeout: 5))
            for labels in [("生大喜利", "生"), ("ネット大喜利（長考）", "長考"), ("ネット大喜利（短考）", "短考"), ("スプシ系", "スプシ系")] {
                let button = formats.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", labels.0, labels.1)).firstMatch
                XCTAssertTrue(button.waitForExistence(timeout: 5))
                XCTAssertTrue(button.isHittable)
                button.tap()
                XCTAssertTrue(button.isSelected)
                XCTAssertEqual(app.state, .runningForeground)
            }
            for title in ["登録", "戦績", "お題/回答", "設定"] {
                list.tap()
                let destination = tabBar.buttons[title]
                XCTAssertTrue(destination.waitForExistence(timeout: 5))
                XCTAssertTrue(destination.isHittable)
                destination.tap()
                XCTAssertEqual(app.state, .runningForeground)
                XCTAssertTrue(list.isHittable)
            }
        }
    }
}
