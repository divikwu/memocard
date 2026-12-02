import XCTest

final class SidebarPerformanceTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private var options: XCTMeasureOptions {
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        return options
    }

    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private var navigation: XCUIElement { app.buttons[phone ? "tab-destinations" : "导航"] }

    private func selectPhoneDestination(_ id: String) {
        navigation.tap()
        app.buttons["destination-" + id].tap()
    }

    private func launchToNavigation() {
        app.launch()
        XCTAssertTrue(navigation.waitForExistence(timeout: 20))
    }

    private func openRegisteredQAVault() throws {
        app.buttons["笔记库菜单"].tap()
        app.buttons["切换笔记库"].tap()
        let vault = app.buttons["Native QA"]
        try XCTSkipUnless(vault.waitForExistence(timeout:5),"Open the disposable Native QA folder in Files before running this scenario.")
        vault.tap()
        XCTAssertTrue(app.buttons["关闭"].waitForNonExistence(timeout:8))
        if phone {
            XCTAssertTrue(app.buttons["quick-capture"].wait(for: \.isEnabled, toEqual: true, timeout: 15))
        }
    }

    func testOpenFolderGuideOpensFilesFromEmptyHome() {
        app.launchArguments = ["-vaultBookmark", "NO"]
        launchToNavigation()
        XCTAssertTrue(app.staticTexts["选择笔记库"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["仅访问所选文件夹"].exists)
        XCTAssertEqual(app.buttons["新建笔记库"].frame.height, 44, accuracy: 1)
        let button = app.buttons["打开笔记库"]
        XCTAssertEqual(button.frame.height, 44, accuracy: 1)
        button.tap()
        XCTAssertTrue(app.buttons["DOCPicker.actionButton"].waitForExistence(timeout: 8))
    }

    func testPhoneEmptyPagesAlignWithSegments() throws {
        try XCTSkipUnless(phone, "Checks the iPhone page margins.")
        app.launchArguments = ["-vaultBookmark", "NO"]
        launchToNavigation()

        func checkEdges(_ element: XCUIElement, inset: CGFloat) {
            XCTAssertTrue(element.waitForExistence(timeout: 5))
            XCTAssertEqual(element.frame.minX, inset, accuracy: 0.5)
            XCTAssertEqual(app.frame.width - element.frame.maxX, inset, accuracy: 0.5)
        }
        for tab in ["tab-home", "tab-notes", "tags"] {
            if tab == "tags" { selectPhoneDestination(tab) }
            else { app.buttons[tab].tap() }
            if tab == "tags" { checkEdges(app.segmentedControls.firstMatch, inset: 12) }
            else { XCTAssertFalse(app.segmentedControls.firstMatch.exists) }
            // The action sits 24 pt inside the empty-state card on either side.
            checkEdges(app.buttons["打开笔记库"], inset: 36)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = tab
            shot.lifetime = .keepAlways
            add(shot)
        }
    }

    func testEmptyHomeKeepsItsSpacingWhenSwitchingLayout() throws {
        try XCTSkipUnless(phone, "Uses the iPhone home screen.")
        app.launchArguments = ["-vaultBookmark", "NO"]
        launchToNavigation()
        app.buttons["tab-home"].tap()
        let guide = app.buttons["新建笔记库"]
        XCTAssertTrue(guide.waitForExistence(timeout: 5))
        let elements = [app.buttons["home-mascot"], guide]
        let initialFrames = elements.map(\.frame)
        let menu = app.buttons["页面操作"]
        menu.tap()
        let list = app.buttons["列表"]
        let grid = app.buttons["网格"]
        let (target, restore) = app.buttons["网格列数"].exists ? (list, grid) : (grid, list)
        target.tap()
        XCTAssertTrue(target.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.segmentedControls.firstMatch.exists)
        XCTAssertEqual(elements.map(\.frame), initialFrames)
        menu.tap()
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        restore.tap()
    }

    private func openNewNoteEditor() {
        let capture = app.buttons.matching(NSPredicate(format: "label IN %@", ["记下此刻的想法…", "继续未完成的记录…"])).firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: 5))
        let action = capture.label == "继续未完成的记录…" ? "另建笔记" : "切换为页面"
        capture.tap()
        app.buttons["更多记录操作"].tap()
        app.buttons[action].tap()
    }

    private func chooseQAFolder(_ name: String, using action: String) throws {
        app.buttons[action].tap()
        let confirm = app.buttons["DOCPicker.actionButton"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 15))
        let files = app.collectionViews.descendants(matching: .cell)
        func folder(_ name: String) -> XCUIElement {
            files.matching(NSPredicate(format: "label BEGINSWITH %@", name + ",")).firstMatch
        }
        let root = folder("Vault creation QA")
        let marker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Vault creation QA,")).firstMatch
        if !marker.exists && !root.exists {
            let pathMenu = app.navigationBars.buttons.matching(NSPredicate(format: "label ENDSWITH %@ OR label ENDSWITH %@", "操作菜单", "Actions Menu")).firstMatch
            try XCTSkipUnless(pathMenu.exists, "Open a folder inside MemoCard’s Files location on the QA simulator.")
            pathMenu.tap()
            let parent = app.buttons["Vault creation QA"]
            let documents = app.buttons.matching(NSPredicate(format: "label IN %@", ["记忆卡", "MemoCard"])).firstMatch
            try XCTSkipUnless(parent.exists || documents.exists, "Requires the disposable Vault creation QA folder.")
            (parent.exists ? parent : documents).tap()
        }
        if !marker.exists && root.waitForExistence(timeout: 4) { root.tap() }
        try XCTSkipUnless(marker.waitForExistence(timeout: 4), "Requires the disposable Vault creation QA folder.")
        let target = folder(name)
        XCTAssertTrue(target.waitForExistence(timeout: 4))
        target.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name + ",")).firstMatch.waitForExistence(timeout: 3))
        confirm.tap()
    }

    // The QA simulator has Documents/Vault creation QA/{Occupied,Fresh}.
    // Occupied contains a sentinel file. Fresh may be a previously created QA vault.
    func testCreateVaultRefusesOccupiedFolderAndRestoresSavedNote() throws {
        app.launchArguments = ["-vaultBookmark", "NO"]
        launchToNavigation()

        try chooseQAFolder("Occupied", using: "新建笔记库")
        XCTAssertTrue(app.staticTexts["请在空目录中创建笔记库。"].waitForExistence(timeout: 6))
        app.buttons["好"].tap()
        try chooseQAFolder("Fresh", using: "新建笔记库")
        XCTAssertTrue(app.buttons["新建笔记库"].waitForNonExistence(timeout: 8))
        openNewNoteEditor()
        let title = "Creation QA " + String(UUID().uuidString.prefix(8))
        let heading = app.descendants(matching: .any)["editor-title"].firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        heading.tap()
        heading.typeText(title)
        let body = app.textViews["editor-body"]
        body.tap()
        body.typeText("New vault Markdown")
        app.buttons["返回"].tap()
        app.terminate()
        app.launchArguments = []
        launchToNavigation()
        let note = app.buttons["打开 " + title]
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        note.tap()
        XCTAssertEqual(body.value as? String, "New vault Markdown")
    }

    // The disposable Unlink QA folder contains one Markdown note.
    func testUnlinkVaultPreservesFilesAndClearsStartupBookmark() throws {
        app.launchArguments = ["-vaultBookmark", "NO"]
        launchToNavigation()
        func vaultList() {
            app.buttons["笔记库菜单"].tap()
            app.buttons["切换笔记库"].tap()
        }
        let fixture = "Unlink QA"
        let open = "打开笔记库"
        let menu = app.buttons["笔记库操作 " + fixture]
        let note = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 ")).firstMatch
        try chooseQAFolder(fixture, using: open)
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        let noteLabel = note.label
        try openRegisteredQAVault()
        vaultList()
        XCTAssertTrue(app.buttons["Native QA"].isSelected)
        XCTAssertFalse(app.buttons[fixture].isSelected)
        func requestRemoval() {
            XCTAssertFalse(app.buttons["移除"].exists)
            menu.tap()
            app.buttons["移除"].tap()
        }
        func confirmRemoval() {
            requestRemoval()
            app.alerts.buttons["移除"].tap()
            XCTAssertTrue(menu.waitForNonExistence(timeout: 5))
        }
        requestRemoval()
        app.alerts.buttons["取消"].tap()
        XCTAssertTrue(menu.exists)
        confirmRemoval()
        XCTAssertTrue(app.buttons["Native QA"].exists)
        app.buttons["关闭"].tap()
        app.terminate()
        app.launchArguments = []
        launchToNavigation()
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        XCTAssertNotEqual(note.label, noteLabel)
        vaultList()
        XCTAssertFalse(menu.exists)
        try chooseQAFolder(fixture, using: open)
        XCTAssertTrue(app.buttons[noteLabel].waitForExistence(timeout: 8))
        vaultList()
        confirmRemoval()
        XCTAssertTrue(app.staticTexts["选择笔记库"].waitForExistence(timeout: 5))
        app.terminate()
        launchToNavigation()
        XCTAssertTrue(app.staticTexts["选择笔记库"].waitForExistence(timeout: 5))
        vaultList()
        XCTAssertFalse(menu.exists)
        XCTAssertTrue(app.buttons["Native QA"].exists)
        app.buttons["关闭"].tap()
        try chooseQAFolder(fixture, using: open)
        XCTAssertTrue(app.buttons[noteLabel].waitForExistence(timeout: 8))
        vaultList()
        confirmRemoval()
        try openRegisteredQAVault()
    }

    // Run against the disposable “Native QA” folder in Files on the QA simulator.
    func testOpenNativeQAVault() throws {
        launchToNavigation()
        if app.buttons["打开笔记库"].exists { app.buttons["打开笔记库"].tap() }
        else {
            app.buttons["笔记库菜单"].tap()
            app.buttons["切换笔记库"].tap()
            app.buttons["打开笔记库"].tap()
        }
        let open = app.buttons["DOCPicker.actionButton"]
        XCTAssertTrue(open.waitForExistence(timeout:8),app.debugDescription)
        let picker = app.collectionViews
        let folder = picker.descendants(matching:.cell).matching(NSPredicate(format:"label BEGINSWITH %@", "Native QA")).firstMatch
        let fixtureFile = picker.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH %@", "Field note")).firstMatch
        let current = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "Native QA")).allElementsBoundByIndex
        if !(open.isEnabled && (fixtureFile.exists || current.contains(where:{ $0.frame.midY < 150 }))) {
            let container = picker.descendants(matching:.cell).matching(NSPredicate(format:"label BEGINSWITH %@ OR label BEGINSWITH %@", "记忆卡","MemoCard")).firstMatch
            let places = app.descendants(matching:.any).matching(NSPredicate(format:"label IN %@",["On My iPhone","我的 iPhone","我的iPhone"])).firstMatch
            let browse = app.buttons.matching(NSPredicate(format:"label IN %@", ["浏览","Browse"])).firstMatch
            if !folder.exists && !container.exists && !places.exists && browse.exists { browse.tap() }
            if !folder.exists && !container.exists && places.waitForExistence(timeout:2) { places.tap() }
            if !folder.exists && container.waitForExistence(timeout:2) { container.tap() }
            if !fixtureFile.exists {
                XCTAssertTrue(folder.waitForExistence(timeout:4),app.debugDescription)
                folder.tap()
            }
        }
        XCTAssertTrue(open.isEnabled,app.debugDescription)
        open.tap()
        XCTAssertTrue(open.waitForNonExistence(timeout:8))
        selectPhoneDestination("tags")
        let searchTab = app.tabBars.buttons["搜索"]
        XCTAssertTrue(searchTab.waitForExistence(timeout: 5))
        searchTab.tap()
        let search = app.textFields["搜索标签"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap(); search.typeText("topic17")
        XCTAssertTrue(app.buttons["标签 topic17"].waitForExistence(timeout:6))
        XCTAssertEqual(app.webViews.count, 0)
    }

    func testNativeEditSearchAndRelaunch() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        let title = "Native workflow " + String(UUID().uuidString.prefix(8))
        openNewNoteEditor()
        let heading = app.descendants(matching:.any)["editor-title"].firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout:5)); heading.tap(); heading.typeText(title)
        let body = app.textViews["editor-body"]
        body.tap(); body.typeText("Persisted Markdown #nativeqa")
        app.buttons["返回"].tap()
        app.terminate(); launchToNavigation()
        app.buttons["tab-search"].tap()
        let query = app.textFields["搜索笔记或标签"]
        XCTAssertTrue(query.waitForExistence(timeout:8), app.debugDescription)
        query.tap(); query.typeText(title)
        let result = app.buttons[title]
        XCTAssertTrue(result.waitForExistence(timeout:6)); result.tap()
        XCTAssertEqual(body.value as? String, "Persisted Markdown #nativeqa")
        XCTAssertFalse(app.webViews.firstMatch.exists)
    }

    func testSearchRecentGroupsAndRankedTitle() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        app.buttons["tab-search"].tap()
        let groups = app.staticTexts.matching(NSPredicate(format: "label IN %@", ["今天", "昨天", "过去 7 天", "更早"]))
        XCTAssertTrue(groups.firstMatch.waitForExistence(timeout: 5))
        let query = app.textFields["搜索笔记或标签"]
        query.tap(); query.typeText("missing-note-empty-qa")
        XCTAssertTrue(app.staticTexts["没有找到相关笔记或标签"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["清空搜索"].exists)
        query.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            .withOffset(CGVector(dx: -16, dy: 0)).tap()
        XCTAssertTrue(groups.firstMatch.waitForExistence(timeout: 5))
        query.tap()
        query.typeText(" Field note 17 ")
        let result = app.buttons["Field note 17"]
        XCTAssertTrue(result.waitForExistence(timeout: 6))
        XCTAssertTrue(result.isSelected)
        XCTAssertFalse(groups.firstMatch.exists)
        result.tap()
        XCTAssertTrue(app.textViews["editor-body"].waitForExistence(timeout: 5))
    }

    func testNewPageFromTagInheritsSelection() throws {
        try XCTSkipUnless(phone, "Uses the iPhone search and capture buttons.")
        launchToNavigation()
        try openRegisteredQAVault()
        app.buttons["tab-search"].tap()
        let query = app.textFields["搜索笔记或标签"]
        XCTAssertTrue(query.waitForExistence(timeout: 8))
        query.tap()
        query.typeText("topic17")
        app.buttons["标签 topic17"].tap()
        let capture = app.buttons["quick-capture"]
        let initialCaptureLabel = capture.label
        openNewNoteEditor()
        let title = "Tag inheritance " + String(UUID().uuidString.prefix(8))
        let heading = app.descendants(matching: .any)["editor-title"].firstMatch
        heading.tap()
        heading.typeText(title)
        app.buttons["返回"].tap()
        let row = app.buttons["打开 " + title]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons["筛选笔记"].value as? String, "已选 1 个标签")
        row.tap()
        app.buttons["页面操作"].tap()
        app.buttons["删除笔记"].tap()
        app.alerts.buttons["移入回收站"].tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        XCTAssertEqual(capture.label, initialCaptureLabel)
    }

    func testInlineTypeKeepsTagAndRecoversFromEmptyResults() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        app.buttons["tab-search"].tap()
        let query = app.textFields["搜索笔记或标签"]
        query.tap()
        query.typeText("topic17")
        let tag = app.buttons["标签 topic17"]
        XCTAssertTrue(tag.waitForExistence(timeout: 6))
        tag.tap()
        let chip = app.buttons["有图片"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        chip.tap()
        XCTAssertTrue(app.staticTexts["没有找到相关笔记"].waitForExistence(timeout: 5))
        XCTAssertTrue(chip.isSelected)
        app.buttons["筛选笔记"].tap()
        XCTAssertTrue(app.scrollViews["collection-filter-options"].buttons["有图片"].isSelected)
        app.buttons["完成"].tap()
        app.buttons["查看所有笔记"].tap()
        XCTAssertTrue(app.buttons["全部类型"].isSelected)
        XCTAssertEqual(app.buttons["筛选笔记"].value as? String, "已选 0 项")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 ")).firstMatch.waitForExistence(timeout: 6))
    }

    func testPhoneQuickFiltersScrollIndependentlyOfFilterButton() throws {
        try XCTSkipUnless(phone, "Checks the compact horizontal filter bar.")
        launchToNavigation()
        app.buttons["tab-notes"].tap()
        let all = app.buttons["全部类型"]
        try XCTSkipUnless(all.waitForExistence(timeout: 6), "Requires a connected QA library.")
        all.tap()
        let filter = app.navigationBars.buttons["筛选笔记"]
        let menu = app.navigationBars.buttons["页面操作"]
        let strip = app.scrollViews["quick-filter-strip"]
        let initialFrame = filter.frame
        XCTAssertEqual(all.frame.height, 40, accuracy: 0.5)
        XCTAssertEqual(app.buttons["无标签"].frame.height, 40, accuracy: 0.5)
        XCTAssertEqual(app.buttons["无标签"].frame.minX - all.frame.maxX, 8, accuracy: 0.5)
        XCTAssertEqual(all.frame.minX, 12, accuracy: 0.5)
        XCTAssertEqual(app.frame.width - strip.frame.maxX, 12, accuracy: 0.5)
        XCTAssertEqual(menu.frame.midX - initialFrame.midX, 44, accuracy: 0.5)
        XCTAssertEqual(initialFrame.maxX, menu.frame.minX, accuracy: 0.5)
        XCTAssertEqual(initialFrame.midY, menu.frame.midY, accuracy: 1)
        XCTAssertLessThanOrEqual(initialFrame.maxY, strip.frame.minY)
        XCTAssertGreaterThanOrEqual(initialFrame.height, 44)
        let untagged = app.buttons["无标签"]
        for _ in 0..<3 {
            untagged.tap()
            XCTAssertTrue(untagged.isSelected)
            all.tap()
            XCTAssertTrue(all.isSelected)
        }
        let start = app.buttons["有图片"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: all.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)))
        let links = app.buttons["有链接"]
        XCTAssertTrue(links.isHittable)
        links.tap()
        XCTAssertTrue(links.isSelected)
        XCTAssertFalse(all.isSelected)
        XCTAssertEqual(filter.frame, initialFrame)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "所有笔记玻璃筛选栏"
        shot.lifetime = .keepAlways
        add(shot)
        filter.tap()
        XCTAssertTrue(app.scrollViews["collection-filter-options"].buttons["有链接"].isSelected)
        app.buttons["完成"].tap()
    }

    func testPhoneNoteGridMarginsAndGaps() throws {
        try XCTSkipUnless(phone, "Checks the two-column iPhone grid.")
        app.launchArguments = ["-ios.collection.layout", "cards", "-ios.collection.gridColumns", "2", "-ios.collection.adaptiveGridHeight", "NO"]
        launchToNavigation()
        try XCTSkipIf(app.staticTexts["选择笔记库"].exists, "Requires a connected QA library.")
        for tab in ["tab-home", "tab-notes"] {
            app.buttons[tab].tap()
            if tab == "tab-home" { app.segmentedControls.buttons["最近更新"].tap() }
            let cards = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 "))
            try XCTSkipUnless(cards.element(boundBy: 2).waitForExistence(timeout: 5), "Requires a populated QA library.")
            let left = cards.element(boundBy: 0).frame
            let right = cards.element(boundBy: 1).frame
            let next = cards.element(boundBy: 2).frame
            XCTAssertEqual(left.minX, 12, accuracy: 0.5)
            XCTAssertEqual(app.frame.width - right.maxX, 12, accuracy: 0.5)
            XCTAssertEqual(right.minX - left.maxX, 6, accuracy: 0.5)
            XCTAssertEqual(next.minY - left.minY - left.width, 6, accuracy: 0.5)
            if tab == "tab-notes" {
                XCTAssertEqual(app.buttons["全部类型"].frame.minX, left.minX, accuracy: 0.5)
                XCTAssertEqual(app.scrollViews["quick-filter-strip"].frame.maxX, right.maxX, accuracy: 0.5)
                let shot = XCTAttachment(screenshot: app.screenshot())
                shot.name = "所有笔记筛选栏与卡片对齐"
                shot.lifetime = .keepAlways
                add(shot)
            }
        }
    }

    func testHomeAndNotesRestoreIndependentScrollPositions() throws {
        try checkTabScrollPositions(layout: "cards", adaptive: true)
    }

    func testAdaptiveWaterfallFlingPerformance() throws {
        try XCTSkipUnless(phone, "Uses the iPhone two-column library.")
        app.launchArguments = ["-ios.collection.layout", "cards", "-ios.collection.gridColumns", "2",
                               "-ios.collection.adaptiveGridHeight", "YES"]
        launchToNavigation()
        app.buttons["tab-notes"].tap()
        let cards = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 "))
        try XCTSkipUnless(cards.element(boundBy: 3).waitForExistence(timeout: 6), "Requires a populated library.")
        XCTAssertTrue(app.collectionViews["library-collection"].exists)
        measure(metrics: [XCTOSSignpostMetric.scrollingAndDecelerationMetric], options: options) {
            app.swipeUp(velocity: .fast)
            app.swipeDown(velocity: .fast)
        }
    }

    func testAdaptiveWaterfallRepeatedSelections() throws {
        try XCTSkipUnless(phone, "Uses the iPhone tab bar and type strip.")
        app.launchArguments = ["-ios.collection.layout", "cards", "-ios.collection.gridColumns", "2",
                               "-ios.collection.adaptiveGridHeight", "YES"]
        launchToNavigation()
        let home = app.buttons["tab-home"], notes = app.buttons["tab-notes"]
        notes.tap()
        let all = app.buttons["全部类型"], images = app.buttons["有图片"]
        try XCTSkipUnless(images.waitForExistence(timeout: 6), "Requires a populated library.")
        XCTAssertTrue(app.collectionViews["library-collection"].exists)
        let cards = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 "))
        for button in [images, all] {
            button.tap()
            XCTAssertTrue(button.isSelected)
            XCTAssertTrue(cards.firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 5))
        }
        for _ in 0..<10 {
            images.tap()
            all.tap()
        }
        for _ in 0..<4 {
            home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            notes.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(all.isSelected)
        XCTAssertTrue(cards.firstMatch.isHittable)
    }

    func testConsecutiveTabChangesFinishOnLastCollection() throws {
        try XCTSkipUnless(phone, "Uses the bottom tab bar.")
        app.launchArguments = ["-ios.collection.layout", "cards", "-ios.collection.gridColumns", "2",
                               "-ios.collection.adaptiveGridHeight", "YES"]
        launchToNavigation()
        let cards = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 "))
        try XCTSkipUnless(cards.element(boundBy: 3).waitForExistence(timeout: 6), "Requires a populated QA library.")
        let center = CGVector(dx: 0.5, dy: 0.5)
        let home = app.buttons["tab-home"].coordinate(withNormalizedOffset: center)
        let notes = app.buttons["tab-notes"].coordinate(withNormalizedOffset: center)
        for tab in [notes, home, notes, home, notes] { tab.tap() }
        XCTAssertTrue(app.buttons["全部类型"].isHittable)
        XCTAssertFalse(app.buttons["home-mascot"].exists)
        XCTAssertTrue(cards.firstMatch.isHittable)
    }

    func testFixedGridRestoresTabScrollPositions() throws {
        try checkTabScrollPositions(layout: "cards", adaptive: false)
    }

    func testListRestoresTabScrollPositions() throws {
        try checkTabScrollPositions(layout: "list", adaptive: false)
    }

    func testLibraryCollectionAccessibilityAfterSwitching() throws {
        try XCTSkipUnless(phone, "Uses the bottom tab bar.")
        app.launchArguments = ["-ios.collection.layout", "list"]
        launchToNavigation()
        let collection = app.collectionViews["library-collection"]
        let notes = collection.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "library-note-"))
        try XCTSkipUnless(notes.firstMatch.waitForExistence(timeout: 8), "Requires a populated library.")
        XCTAssertTrue(collection.buttons["home-mascot"].exists)
        try app.performAccessibilityAudit(for: [.trait, .sufficientElementDescription])
        app.buttons["tab-notes"].tap()
        let filter = collection.buttons["有图片"]
        filter.tap()
        XCTAssertTrue(filter.isSelected)
        XCTAssertFalse(collection.buttons["home-mascot"].exists)
        XCTAssertTrue(notes.firstMatch.isHittable)
        try app.performAccessibilityAudit(for: [.trait, .sufficientElementDescription])
    }

    func testSingleColumnAdaptiveRestoresTabScrollPositions() throws {
        try checkTabScrollPositions(layout: "cards", adaptive: true, columns: 1)
    }

    func testSingleColumnFixedRestoresTabScrollPositions() throws {
        try checkTabScrollPositions(layout: "cards", adaptive: false, columns: 1)
    }

    private func checkTabScrollPositions(layout: String, adaptive: Bool, columns: Int = 2) throws {
        try XCTSkipUnless(phone, "Uses the bottom tab bar.")
        app.launchArguments = ["-ios.collection.layout", layout, "-ios.collection.gridColumns", String(columns),
                               "-ios.collection.adaptiveGridHeight", adaptive ? "YES" : "NO"]
        launchToNavigation()
        let collection = app.collectionViews["library-collection"]
        XCTAssertTrue(collection.waitForExistence(timeout: 8))
        let cards = collection.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 "))
        try XCTSkipUnless(cards.firstMatch.waitForExistence(timeout: 8), "Requires a populated library.")

        func scrollAndRememberCard(drags: Int) throws -> (String, CGFloat) {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.26, dy: 0.74))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.26, dy: 0.37))
            for _ in 0..<drags {
                start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
            }
            let card = try XCTUnwrap(cards.allElementsBoundByIndex.first {
                $0.isHittable && $0.frame.midY > app.frame.height * 0.25 && $0.frame.midY < app.frame.height * 0.75
            })
            XCTAssertTrue(card.identifier.hasPrefix("library-note-"))
            return (card.identifier, card.frame.minY)
        }

        @discardableResult
        func checkPosition(_ saved: (String, CGFloat)) throws -> XCUIElement {
            let item = try XCTUnwrap(cards.matching(identifier: saved.0).allElementsBoundByIndex.first { $0.isHittable })
            XCTAssertEqual(item.frame.minY, saved.1, accuracy: 2)
            return item
        }

        let homeTab = app.buttons["tab-home"], notesTab = app.buttons["tab-notes"]
        let home = try scrollAndRememberCard(drags: 1)
        notesTab.tap()
        let images = app.buttons["有图片"], all = app.buttons["全部类型"]
        for button in [images, all, images, all] { button.tap() }
        XCTAssertTrue(all.isSelected)
        let notes = try scrollAndRememberCard(drags: 2)
        XCTAssertFalse(all.isHittable, "The notes viewport must have moved past its filter header.")
        for _ in 0..<2 {
            homeTab.tap()
            try checkPosition(home)
            notesTab.tap()
            try checkPosition(notes)
        }
        let note = try checkPosition(notes)
        note.tap()
        let editor = app.descendants(matching: .any)["editor-title"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        app.buttons["返回"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 8))
        try checkPosition(notes)
    }

    func testCollectionTabsDiscardStateWhenSwitchingVaults() throws {
        try XCTSkipUnless(phone, "Uses the bottom tab bar and the disposable QA libraries.")
        launchToNavigation()
        let cards = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 "))
        try XCTSkipUnless(cards.element(boundBy: 2).waitForExistence(timeout: 6), "Requires the populated Native QA vault.")
        let oldCard = cards.firstMatch.label
        app.buttons["tab-notes"].tap()
        app.buttons["有图片"].tap()
        app.buttons["笔记库菜单"].tap()
        app.buttons["切换笔记库"].tap()
        if app.buttons["Unlink QA"].exists { app.buttons["Unlink QA"].tap() }
        else { try chooseQAFolder("Unlink QA", using: "打开笔记库") }

        for tab in ["tab-home", "tab-notes"] {
            app.buttons[tab].tap()
            XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 6))
            XCTAssertNotEqual(cards.firstMatch.label, oldCard)
            XCTAssertFalse(cards.element(boundBy: 1).exists)
        }
        XCTAssertTrue(app.buttons["全部类型"].isSelected)
        try openRegisteredQAVault()
        XCTAssertTrue(app.buttons[oldCard].waitForExistence(timeout: 6))
    }

    func testPhoneAdaptiveCardHeights() throws {
        try XCTSkipUnless(phone, "Uses the two-column iPhone grid.")
        app.launchArguments = ["-ios.collection.layout", "cards", "-ios.collection.gridColumns", "2"]
        launchToNavigation()
        app.buttons["tab-home"].tap()
        let article = app.buttons["打开 内容块间距检查"]
        let photo = app.buttons.matching(NSPredicate(format: "value BEGINSWITH %@", "第 1 张图片")).firstMatch
        let shortNote = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 Inline format")).firstMatch
        try XCTSkipUnless(article.waitForExistence(timeout: 5) && photo.exists && shortNote.exists,
                          "Requires the photo, article, and short text fixtures in Native QA.")
        func selectSize(_ title: String) {
            app.buttons["页面操作"].tap()
            app.buttons["尺寸"].tap()
            assertMenuOrder(["固定高度", "自适应高度"])
            app.buttons[title].tap()
        }
        selectSize("自适应高度")
        XCTAssertGreaterThanOrEqual(photo.frame.height + 1, photo.frame.width)
        XCTAssertGreaterThan(article.frame.height, article.frame.width + 20)
        XCTAssertEqual(shortNote.frame.height, shortNote.frame.width, accuracy: 1)
        let cards = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 "))
        let shortFrame = shortNote.frame
        let nextInColumn = cards.allElementsBoundByIndex.map(\.frame).filter {
            abs($0.minX - shortFrame.minX) < 1 && $0.minY > shortFrame.minY + 1
        }.min { $0.minY < $1.minY }
        let next = try XCTUnwrap(nextInColumn)
        XCTAssertEqual(next.minY - shortFrame.maxY, 6, accuracy: 1)
        XCTAssertLessThan(next.minY, article.frame.maxY)
        app.terminate()
        launchToNavigation()
        XCTAssertGreaterThan(article.frame.height, article.frame.width + 20)
        selectSize("固定高度")
        for card in [photo, article, shortNote] {
            XCTAssertEqual(card.frame.height, card.frame.width, accuracy: 1)
        }
    }

    func testTwoColumnAdaptiveCardsFitPortraitLimit() throws {
        try XCTSkipUnless(phone, "Uses the two-column iPhone waterfall.")
        app.launchArguments = ["-ios.collection.layout", "cards", "-ios.collection.gridColumns", "2",
                               "-ios.collection.adaptiveGridHeight", "YES"]
        launchToNavigation()
        let cards = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 "))
        try XCTSkipUnless(cards.firstMatch.waitForExistence(timeout: 5), "Requires a populated QA library.")
        let frames = cards.allElementsBoundByIndex.map(\.frame).filter { !$0.isEmpty }
        XCTAssertFalse(frames.isEmpty)
        for frame in frames {
            XCTAssertGreaterThanOrEqual(frame.height + 1, frame.width)
            XCTAssertLessThanOrEqual(frame.height, frame.width * 16 / 9 + 1)
        }
    }

    func testAdaptiveGalleryKeepsCoverHeightWhilePaging() throws {
        try XCTSkipUnless(phone, "Uses the two-column iPhone waterfall.")
        app.launchArguments = ["-ios.collection.layout", "cards", "-ios.collection.gridColumns", "2",
                               "-ios.collection.adaptiveGridHeight", "YES"]
        launchToNavigation()
        let gallery = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 大阪·梦洲岛")).firstMatch
        let followingCard = app.buttons["打开 内容块间距检查"]
        try XCTSkipUnless(gallery.waitForExistence(timeout: 5) && followingCard.exists, "Requires the mixed-aspect Osaka gallery in Native QA.")
        let initialFrame = gallery.frame
        let followingFrame = followingCard.frame
        var previous = 1
        for page in [2, 3, 4, 3, 2, 1] {
            if page > previous { gallery.swipeLeft() } else { gallery.swipeRight() }
            previous = page
            let settled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value BEGINSWITH %@", "第 \(page) 张"), object: gallery)
            XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 5), .completed)
            XCTAssertEqual(gallery.frame, initialFrame)
            XCTAssertEqual(followingCard.frame, followingFrame)
        }
    }

    private func visibleTwoPhotoCard(_ value: String) throws -> XCUIElement {
        let matches = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND value == %@", "打开 ", value))
        for _ in 0..<12 {
            if let card = matches.allElementsBoundByIndex.first(where: { $0.isHittable && app.frame.insetBy(dx: 0, dy: 110).contains($0.frame) }) {
                return card
            }
            app.swipeUp()
        }
        throw XCTSkip("Requires a visible two-image card in Native QA.")
    }

    func testPhonePhotoCardUpdatesPageIndicatorOnSwipe() throws {
        try XCTSkipUnless(phone, "Checks the iPhone card carousel.")
        app.launchArguments = ["-ios.collection.layout", "cards"]
        launchToNavigation()
        try openRegisteredQAVault()
        app.buttons["tab-notes"].tap()

        let firstPage = "第 1 张图片，共 2 张"
        let secondPage = "第 2 张图片，共 2 张"
        let cover = app.buttons[try visibleTwoPhotoCard(firstPage).label].firstMatch
        XCTAssertFalse(app.buttons[firstPage].exists)
        XCTAssertFalse(app.buttons[secondPage].exists)
        cover.swipeLeft()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", secondPage), object: cover)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed)
        cover.swipeRight()
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", firstPage), object: cover)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 5), .completed)
    }

    func testPhoneCardEditorReturnsToTheSamePhotoAndCollection() throws {
        try XCTSkipUnless(phone, "Checks the iPhone card editor.")
        guard #available(iOS 18, *) else { throw XCTSkip("Requires the native zoom transition.") }
        app.launchArguments = ["-ios.collection.layout", "cards"]
        app.launchArguments += ["-ios.collection.gridColumns", "2", "-ios.collection.adaptiveGridHeight", "YES"]
        launchToNavigation()
        try openRegisteredQAVault()
        app.buttons["tab-notes"].tap()

        let firstPhoto = "第 1 张图片，共 2 张"
        let secondPhoto = "第 2 张图片，共 2 张"
        let card = app.buttons[try visibleTwoPhotoCard(firstPhoto).label].firstMatch
        let originalFrame = card.frame
        card.swipeLeft()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", secondPhoto), object: card)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed)
        card.tap()

        let editor = app.descendants(matching: .any)["editor-title"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        app.buttons["返回"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertTrue(card.isHittable)
        XCTAssertFalse(editor.exists)
        XCTAssertEqual(card.value as? String, secondPhoto)
        XCTAssertEqual(card.frame.minY, originalFrame.minY, accuracy: 1)
    }

    func testNativeBlockEditingAndLongPressReorder() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        openNewNoteEditor()
        let title = "Block drag " + String(UUID().uuidString.prefix(8))
        let heading = app.descendants(matching: .any)["editor-title"].firstMatch
        heading.tap()
        heading.typeText(title)
        let first = app.textViews["editor-body"].firstMatch
        first.tap()
        app.typeText("First paragraph")
        app.typeText("\n")
        app.typeText("Second paragraph")
        app.buttons["返回"].tap()
        let card = app.buttons["打开 " + title]
        XCTAssertTrue(card.waitForExistence(timeout: 6))
        card.tap()
        let one = app.textViews.matching(NSPredicate(format: "value == %@", "First paragraph")).firstMatch
        let two = app.textViews.matching(NSPredicate(format: "value == %@", "Second paragraph")).firstMatch
        XCTAssertTrue(two.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertLessThan(one.frame.midY, two.frame.midY)
        two.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5))
            .press(forDuration: 0.8, thenDragTo: one.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.2)),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertLessThan(two.frame.midY, one.frame.midY)
        app.buttons["返回"].tap()
        card.tap()
        XCTAssertTrue(two.waitForExistence(timeout: 5))
        XCTAssertLessThan(two.frame.midY, one.frame.midY)
    }

    func testNativeBlockInlineFormatAndTextSelection() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        openNewNoteEditor()
        let title = "Inline format " + String(UUID().uuidString.prefix(8))
        let heading = app.descendants(matching: .any)["editor-title"].firstMatch
        heading.tap()
        heading.typeText(title)
        let body = app.textViews["editor-body"].firstMatch
        body.tap()
        app.buttons["页面操作"].tap()
        let formats = app.buttons["文本格式"]
        XCTAssertTrue(formats.waitForExistence(timeout: 3))
        formats.tap()
        app.buttons["文字"].tap()
        app.collectionViews.buttons["粗体"].tap()
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        app.typeText("Formatted")
        XCTAssertEqual(body.value as? String, "Formatted")
        let word = body.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5))
        word.press(forDuration: 0.8)
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        word.doubleTap()
        let copy = app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", ["Copy", "复制", "拷贝"])).firstMatch
        if !copy.exists {
            let select = app.buttons.matching(NSPredicate(format: "label IN %@", ["Select", "选择"])).firstMatch
            if select.exists { select.tap() }
        }
        XCTAssertTrue(copy.waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["返回"].tap()
        let card = app.buttons["打开 " + title]
        XCTAssertTrue(card.waitForExistence(timeout: 6))
        card.tap()
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        XCTAssertEqual(body.value as? String, "Formatted")
    }

    private func formatChoice(_ title: String) -> XCUIElement {
        app.descendants(matching: .any)["format-choice-" + title].firstMatch
    }

    func testBodyAccessorySelectionHistoryAndLinkFocus() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        openNewNoteEditor()
        let title = "Accessory " + String(UUID().uuidString.prefix(8))
        let heading = app.descendants(matching: .any)["editor-title"].firstMatch
        heading.tap()
        heading.typeText(title)
        let body = app.textViews["editor-body"].firstMatch
        body.tap()
        XCTAssertTrue(app.buttons["editor-format-段落样式"].waitForExistence(timeout: 4))
        app.typeText("Review today")
        body.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5)).doubleTap()
        let bold = app.buttons["editor-format-粗体"]
        XCTAssertTrue(bold.waitForExistence(timeout: 4))
        bold.tap()
        XCTAssertEqual(bold.value as? String, "已应用")
        bold.tap()
        XCTAssertNotEqual(bold.value as? String, "已应用")
        let more = app.buttons["editor-format-更多格式"]
        more.tap()
        formatChoice("撤销").tap()
        XCTAssertEqual(bold.value as? String, "已应用")
        more.tap()
        formatChoice("重做").tap()
        XCTAssertNotEqual(bold.value as? String, "已应用")
        let link = app.buttons["editor-format-链接"]
        link.tap()
        app.buttons["取消"].tap()
        XCTAssertTrue(bold.waitForExistence(timeout: 4))
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        link.tap()
        let address = app.textFields["网页地址"]
        address.tap()
        address.typeText("https://example.com/path")
        app.buttons["完成"].tap()
        XCTAssertTrue(bold.waitForExistence(timeout: 4))
        link.tap()
        XCTAssertEqual(app.textFields["网页地址"].value as? String, "https://example.com/path")
        app.buttons["移除链接"].tap()
        XCTAssertEqual(body.value as? String, "Review today")
        link.tap()
        app.segmentedControls.buttons["链接到笔记"].tap()
        let search = app.textFields["搜索当前笔记库"]
        XCTAssertTrue(search.waitForExistence(timeout: 5), app.debugDescription)
        search.tap()
        search.typeText("内容块间距检查")
        let note = app.buttons.containing(.staticText, identifier: "内容块间距检查").firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        note.tap()
        app.buttons["完成"].tap()
        XCTAssertTrue(bold.waitForExistence(timeout: 4))
        bold.tap()
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "正文选词与格式工具栏"
        capture.lifetime = .keepAlways
        add(capture)
        app.buttons["返回"].tap()
        let card = app.buttons["打开 " + title]
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        card.tap()
        XCTAssertTrue(body.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertEqual(body.value as? String, "Review today")
        body.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5)).tap()
        let destination = app.descendants(matching: .any)["editor-title"].firstMatch
        let opened = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "内容块间距检查"), object: destination)
        XCTAssertEqual(XCTWaiter.wait(for: [opened], timeout: 6), .completed)
    }

    func testBodyMixedStyleSelectionAndDeletion() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        openNewNoteEditor()
        let heading = app.descendants(matching: .any)["editor-title"].firstMatch
        heading.tap()
        heading.typeText("Mixed " + String(UUID().uuidString.prefix(8)))
        let body = app.textViews["editor-body"].firstMatch
        body.tap()
        app.typeText("Monday review")
        let firstWord = body.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5))
        firstWord.doubleTap()
        let bold = app.buttons["editor-format-粗体"]
        bold.tap()
        let applied = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "已应用"), object: bold)
        XCTAssertEqual(XCTWaiter.wait(for: [applied], timeout: 4), .completed)
        body.typeKey("a", modifierFlags: .command)
        let mixed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "混合格式"), object: bold)
        XCTAssertEqual(XCTWaiter.wait(for: [mixed], timeout: 4), .completed)
        bold.tap()
        XCTAssertEqual(bold.value as? String, "已应用")
        bold.tap()
        XCTAssertEqual(body.value as? String, "Monday review")
        XCTAssertNotEqual(bold.value as? String, "已应用")
        body.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(app.buttons["editor-format-段落样式"].waitForExistence(timeout: 3))
        firstWord.doubleTap()
        bold.tap()
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertEqual((body.value as? String)?.trimmingCharacters(in: .whitespaces), "review")

        // The two displayed letters are identical, but only the second is bold.
        body.typeKey("a", modifierFlags: .command)
        app.typeText("xx")
        body.typeKey(.leftArrow, modifierFlags: .shift)
        bold.tap()
        body.typeKey("a", modifierFlags: .command)
        body.typeKey(.leftArrow, modifierFlags: [])
        body.typeKey(.rightArrow, modifierFlags: .shift)
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        body.typeKey("a", modifierFlags: .command)
        XCTAssertEqual(body.value as? String, "x")
        XCTAssertEqual(bold.value as? String, "已应用")
    }

    func testBodyAccessoryParagraphAndOrderedPhotos() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        openNewNoteEditor()
        let title = "Accessory photos " + String(UUID().uuidString.prefix(8))
        let heading = app.descendants(matching: .any)["editor-title"].firstMatch
        heading.tap()
        heading.typeText(title)
        let body = app.textViews["editor-body"].firstMatch
        body.tap()
        app.typeText("Plan Result")
        let paragraph = app.buttons["editor-format-段落样式"]
        paragraph.tap()
        XCTAssertTrue(formatChoice("二级标题").waitForExistence(timeout: 4))
        formatChoice("二级标题").tap()
        XCTAssertEqual(body.value as? String, "Plan Result")
        XCTAssertEqual(paragraph.value as? String, "二级标题")
        paragraph.tap()
        XCTAssertTrue(formatChoice("二级标题").isSelected)
        XCTAssertTrue(formatChoice("四级标题").exists)
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        let menu = XCTAttachment(screenshot: app.screenshot())
        menu.name = "系统段落列表与当前二级标题"
        menu.lifetime = .keepAlways
        add(menu)
        formatChoice("正文").tap()
        // Move from the end to the boundary between the two words.
        for _ in 0..<6 { body.typeKey(.leftArrow, modifierFlags: []) }
        app.buttons["editor-format-添加图片"].tap()
        pickPhotos(count: 2)
        let after = app.textViews.matching(NSPredicate(format: "value == %@", "Result")).firstMatch
        XCTAssertTrue(after.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText("After")
        let before = app.textViews.matching(NSPredicate(format: "value BEGINSWITH %@", "Plan")).firstMatch
        XCTAssertTrue(before.exists)
        app.buttons["返回"].tap()
        let card = app.buttons["打开 " + title]
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        card.tap()
        let right = app.textViews.matching(NSPredicate(format: "value == %@", "AfterResult")).firstMatch
        XCTAssertTrue(right.waitForExistence(timeout: 5))
        XCTAssertLessThan(before.frame.midY, right.frame.midY)
    }

    func testBodyListMenuAndTableSheetReturnToTheCaret() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        openNewNoteEditor()
        let heading = app.descendants(matching: .any)["editor-title"].firstMatch
        heading.tap()
        heading.typeText("Menu " + String(UUID().uuidString.prefix(8)))
        let body = app.textViews["editor-body"].firstMatch
        body.tap()
        app.typeText("AB")
        body.typeKey(.leftArrow, modifierFlags: [])
        let paragraph = app.buttons["editor-format-段落样式"]
        paragraph.tap()
        formatChoice("四级标题").tap()
        XCTAssertEqual(paragraph.value as? String, "四级标题")
        let lists = app.buttons["editor-format-列表"]
        lists.tap()
        formatChoice("无序列表").tap()
        lists.tap()
        XCTAssertTrue(formatChoice("无序列表").isSelected)
        formatChoice("清单").tap()
        app.buttons["editor-format-段落样式"].tap()
        formatChoice("正文").tap()
        app.scrollViews["editor-format-scroll"].swipeLeft()
        app.buttons["editor-format-更多格式"].tap()
        let insertTable = formatChoice("插入表格")
        let choices = app.tables["editor-format-options"]
        for _ in 0..<3 where !insertTable.isHittable { choices.swipeUp() }
        insertTable.tap()
        XCTAssertTrue(app.textFields["第 1 列"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["取消"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText("X")
        XCTAssertEqual(body.value as? String, "AXB")
    }

    func testNativeMixedBlockDragPersists() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        app.buttons["tab-search"].tap()
        let query = app.textFields["搜索笔记或标签"]
        query.tap()
        let title = "原生内容块操作验收"
        query.typeText(title)
        let note = app.buttons[title]
        try XCTSkipUnless(note.waitForExistence(timeout: 6), "Requires the mixed Markdown fixture in Native QA.")
        note.tap()
        func row(_ value: String) -> XCUIElement {
            app.textViews.matching(NSPredicate(format: "value == %@", value)).firstMatch
        }
        func drag(_ source: XCUIElement, beside target: XCUIElement, after: Bool = false) {
            // Establish both screen points before starting the gesture. Looking up an
            // off-center AX element during a drag can scroll the document mid-gesture.
            let screen = app.coordinate(withNormalizedOffset: .zero)
            let from = source.frame, to = target.frame
            let finger = screen.withOffset(CGVector(dx: from.midX, dy: from.midY))
            let y = after ? to.maxY - 2 : to.minY + 2
            finger.press(forDuration: 0.8, thenDragTo: screen.withOffset(CGVector(dx: to.midX, dy: y)),
                         withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        let section = row("Section One"), child = row("Section child"), alpha = row("Alpha paragraph")
        let taskOne = row("Task One"), taskTwo = row("Task Two")
        let photo = app.buttons["预览图片"].firstMatch
        XCTAssertTrue(alpha.waitForExistence(timeout: 6))
        XCTAssertTrue(photo.waitForExistence(timeout: 6), app.debugDescription)
        if section.frame.midY < alpha.frame.midY { drag(alpha, beside: section) }
        XCTAssertLessThan(alpha.frame.midY, section.frame.midY)
        drag(section, beside: alpha)
        XCTAssertLessThan(section.frame.midY, child.frame.midY)
        XCTAssertLessThan(child.frame.midY, alpha.frame.midY)
        app.scrollViews.firstMatch.swipeUp()
        let first = taskOne.frame.midY < taskTwo.frame.midY ? taskOne : taskTwo
        let last = first === taskOne ? taskTwo : taskOne
        drag(last, beside: first)
        XCTAssertLessThan(last.frame.midY, first.frame.midY)
        XCTAssertFalse(app.keyboards.firstMatch.exists, app.debugDescription)
        let photoWasFirst = photo.frame.midY < last.frame.midY
        drag(photo, beside: last, after: photoWasFirst)
        XCTAssertEqual(photo.frame.midY > last.frame.midY, photoWasFirst, app.debugDescription)
        app.buttons["返回"].tap()
        XCTAssertTrue(note.waitForExistence(timeout: 6))
        note.tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 6))
        XCTAssertLessThan(child.frame.midY, alpha.frame.midY)
        XCTAssertEqual(photo.frame.midY > last.frame.midY, photoWasFirst, app.debugDescription)
        XCTAssertLessThan(last.frame.midY, first.frame.midY)
    }

    private func openBlockSpacingNote() throws -> XCUIElement {
        app.launchArguments = ["-ios.appearance", "{theme = system;}"]
        launchToNavigation()
        try openRegisteredQAVault()
        app.buttons["tab-search"].tap()
        let query = app.textFields["搜索笔记或标签"]
        query.tap()
        query.typeText("内容块间距检查")
        let note = app.buttons["内容块间距检查"]
        try XCTSkipUnless(note.waitForExistence(timeout: 6), "Requires the Web block-spacing fixture in Native QA.")
        note.tap()
        return note
    }

    private func text(_ prefix: String) -> XCUIElement {
        app.textViews.matching(NSPredicate(format: "value BEGINSWITH %@", prefix)).firstMatch
    }

    private func jump(_ heading: String) {
        app.buttons["页面操作"].tap()
        app.buttons["大纲"].tap()
        app.buttons[heading].firstMatch.tap()
    }

    func testNativeDetailWebTypographyAndTableEditing() throws {
        let note = try openBlockSpacingNote()
        let heading = text("01 · 正文与行内格式"), first = text("第一段正文"), second = text("第二段正文")
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        XCTAssertEqual(heading.frame.height, phone ? 30 : 34, accuracy: 1)
        XCTAssertEqual(first.frame.minY - heading.frame.maxY, 12, accuracy: 1)
        XCTAssertEqual(second.frame.minY - first.frame.maxY, 12, accuracy: 1)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Web 样例 · 标题与正文"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        jump("06 · 提示块")
        XCTAssertTrue(text("相邻的第二个提示块").waitForExistence(timeout: 6))
        func exact(_ value: String) -> XCUIElement {
            app.textViews.matching(NSPredicate(format: "value == %@", value)).firstMatch
        }
        XCTAssertEqual(exact("带图标提示块").frame.minX - exact("无图标提示块").frame.minX, 32, accuracy: 1)
        let callouts = XCTAttachment(screenshot: app.screenshot())
        callouts.name = "详情提示块"
        callouts.lifetime = .keepAlways
        add(callouts)
        jump("08 · 表格")
        let value = text("上下留白与左右基线")
        XCTAssertTrue(value.waitForExistence(timeout: 6), app.debugDescription)
        let shortColumn = exact("内容块"), longColumn = exact("检查位置")
        XCTAssertGreaterThan(longColumn.frame.width, shortColumn.frame.width + 8)
        XCTAssertEqual(shortColumn.frame.height, 20, accuracy: 1)
        let tables = XCTAttachment(screenshot: app.screenshot())
        tables.name = "详情表格"
        tables.lifetime = .keepAlways
        add(tables)
        value.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText("Z")
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "Z")).firstMatch.exists)
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        app.buttons["返回"].tap()
        note.tap()
        jump("08 · 表格")
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        XCTAssertEqual(value.value as? String, "上下留白与左右基线")
    }

    func testNativeDetailWebQuoteCodeAndNestedLists() throws {
        _ = try openBlockSpacingNote()
        func shot(_ name: String) {
            let image = XCTAttachment(screenshot: app.screenshot())
            image.name = name
            image.lifetime = .keepAlways
            add(image)
        }
        jump("03 · 普通列表与嵌套")
        let start = text("无序列表之前"), root = text("第一项："), child = text("第二级第一项")
        let third = text("第三级内容"), following = text("第三项：回到"), ordered = text("第一步：收集")
        XCTAssertTrue(root.waitForExistence(timeout: 5))
        shot("普通列表与嵌套")
        XCTAssertEqual(root.frame.minX - start.frame.minX, 26, accuracy: 1)
        XCTAssertEqual(child.frame.minX - root.frame.minX, 28, accuracy: 1)
        XCTAssertEqual(third.frame.minX - child.frame.minX, 28, accuracy: 1)
        XCTAssertEqual(child.frame.minY - text("第二项：").frame.maxY, 8, accuracy: 1)
        XCTAssertEqual(following.frame.minY - third.frame.maxY, 14, accuracy: 1)
        XCTAssertEqual(ordered.frame.minX, root.frame.minX, accuracy: 1)
        jump("04 · 任务列表")
        let task = text("包含子任务的父任务"), subtask = text("已完成的子任务")
        XCTAssertTrue(task.waitForExistence(timeout: 5))
        shot("任务列表")
        XCTAssertEqual(task.frame.minX - text("任务列表之前").frame.minX, 26, accuracy: 1)
        XCTAssertEqual(subtask.frame.minX - task.frame.minX, 28, accuracy: 1)
        XCTAssertEqual(subtask.frame.minY - task.frame.maxY, 4, accuracy: 1)
        jump("05 · 引用")
        let intro = text("引用块之前"), first = text("引用的第一段"), second = text("引用的第二段")
        let inner = text("引用内的第一项列表"), last = text("引用内的第二项列表")
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        shot("引用")
        XCTAssertEqual(first.frame.minX - intro.frame.minX, 14, accuracy: 1)
        XCTAssertEqual(first.frame.minY - intro.frame.maxY, 14, accuracy: 1)
        XCTAssertEqual(second.frame.minY - first.frame.maxY, 16, accuracy: 1)
        XCTAssertTrue(inner.exists)
        if inner.exists && last.exists {
            XCTAssertEqual(inner.frame.minX - second.frame.minX, 28, accuracy: 1)
            XCTAssertEqual(inner.frame.minY - second.frame.maxY, 4, accuracy: 1)
            XCTAssertEqual(last.frame.minY - inner.frame.maxY, 6, accuracy: 1)
            XCTAssertEqual(text("引用块之后").frame.minY - last.frame.maxY, 18, accuracy: 1)
        }
        jump("07 · 代码块")
        let before = text("代码块之前"), code = text("const title"), plain = text("没有语言标记的代码块")
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        shot("代码块")
        XCTAssertEqual(code.frame.minX - before.frame.minX, 12, accuracy: 1)
        XCTAssertEqual(code.frame.minY - before.frame.maxY, 26, accuracy: 1)
        XCTAssertEqual(text("代码块之后").frame.minY - code.frame.maxY, 26, accuracy: 1)
        XCTAssertEqual(plain.frame.height, 40, accuracy: 1)
        if abs(before.frame.width - 370) < 1 {
            XCTAssertEqual(code.frame.height, 220, accuracy: 1)
        }
        XCTAssertTrue((code.value as? String)?.contains("\n\nfunction inspectSpacing() {\n  return") == true)
        XCTAssertFalse(app.buttons["复制"].exists)
    }

    func testNativeDetailQuoteCodeAndListEditsSurviveReopen() throws {
        let note = try openBlockSpacingNote()
        let fields = [("03 · 普通列表与嵌套", "第三级内容"), ("05 · 引用", "引用内的第一项列表"), ("07 · 代码块", "const title")]
        func reopen(_ section: String) {
            app.buttons["返回"].tap()
            note.tap()
            jump(section)
        }
        for (section, prefix) in fields {
            jump(section)
            let field = text(prefix)
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            let original = try XCTUnwrap(field.value as? String)
            field.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            app.typeKey("a", modifierFlags: .command)
            app.typeKey(.leftArrow, modifierFlags: [])
            app.typeText("QA")
            let edited = text("QA" + prefix)
            XCTAssertEqual(edited.value as? String, "QA" + original)
            if prefix == "const title" { app.buttons["复制代码"].tap() }
            reopen(section)
            XCTAssertEqual(edited.value as? String, "QA" + original)
            edited.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            app.typeKey("a", modifierFlags: .command)
            app.typeKey(.leftArrow, modifierFlags: [])
            app.typeKey(.rightArrow, modifierFlags: [])
            app.typeKey(.rightArrow, modifierFlags: [])
            app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 2))
            XCTAssertEqual(field.value as? String, original)
            reopen(section)
            XCTAssertEqual(field.value as? String, original)
        }
    }

    func testWebHTMLTableSpansAndParagraphsSurviveEditing() throws {
        app.launchArguments = ["-ios.appearance", "{theme = system;}"]
        launchToNavigation()
        try openRegisteredQAVault()
        openNewNoteEditor()
        let name = "Table " + String(UUID().uuidString.prefix(8))
        let title = app.descendants(matching: .any)["editor-title"].firstMatch
        title.tap()
        title.typeText(name)
        let source = """
        <table><caption>Results</caption><tbody><tr><th rowspan=2><p>Region</p></th><th colspan=2><p>Total</p></th></tr><tr><td><p>Alpha</p><p>Beta</p></td><td align=right><p>42</p></td></tr></tbody><tfoot><tr><td colspan=3><p>Footer</p></td></tr></tfoot></table>
        """
        let body = app.textViews["editor-body"].firstMatch
        body.tap()
        XCTAssertTrue(app.buttons["editor-format-段落样式"].waitForExistence(timeout: 5))
        body.typeText(source)
        body.typeText("\n")
        let next = app.textViews.matching(identifier: "editor-body").element(boundBy: 1)
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        next.tap()
        next.typeText("<table><tr><th>ID</th><th>Last</th></tr><tr><td>\(String(repeating: "ABCDEF", count: 16))</td><td>End</td></tr></table>")
        let card = app.buttons["打开 " + name]
        func reopen() {
            app.buttons["返回"].tap()
            XCTAssertTrue(card.waitForExistence(timeout: 8))
            card.tap()
        }
        func cell(_ value: String) -> XCUIElement {
            app.textViews.matching(NSPredicate(format: "value == %@", value)).firstMatch
        }
        reopen()
        XCTAssertTrue(cell("Beta").waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(cell("Alpha").frame.minX, cell("Total").frame.minX, accuracy: 1)
        XCTAssertEqual(cell("Beta").frame.minX, cell("Alpha").frame.minX, accuracy: 1)
        XCTAssertGreaterThan(cell("Alpha").frame.minY, cell("Region").frame.minY)
        XCTAssertGreaterThan(cell("42").frame.minX, cell("Beta").frame.minX)
        XCTAssertEqual(cell("Footer").frame.minX, cell("Region").frame.minX, accuracy: 1)
        XCTAssertTrue(app.staticTexts["Results"].exists)
        cell("Beta").tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText("Z")
        let edited = try XCTUnwrap(app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "Z")).firstMatch.value as? String)
        XCTAssertEqual(edited.replacingOccurrences(of: "Z", with: ""), "Beta")
        reopen()
        XCTAssertTrue(cell(edited).waitForExistence(timeout: 5))
        XCTAssertTrue(cell("Alpha").exists)
        XCTAssertTrue(app.staticTexts["Results"].exists)
        let tables = XCTAttachment(screenshot: app.screenshot())
        tables.name = "合并单元格与宽表"
        tables.lifetime = .keepAlways
        add(tables)
        let hint = app.staticTexts["左右滚动查看完整表格"]
        XCTAssertTrue(hint.exists, app.debugDescription)
        XCTAssertGreaterThan(cell("ID").frame.width, app.frame.width)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let y = cell("ID").frame.midY
        for _ in 0..<4 where !cell("End").isHittable {
            origin.withOffset(CGVector(dx: app.frame.width - 35, dy: y))
                .press(forDuration: 0.1, thenDragTo: origin.withOffset(CGVector(dx: 36, dy: y)))
        }
        XCTAssertTrue(cell("End").isHittable)
    }

    func testHomeListAlignsWithBothSegments() throws {
        app.launchArguments = ["-ios.collection.layout", "list", "-ios.appearance", "{interfaceTheme = minimal;}"]
        launchToNavigation()
        try XCTSkipIf(app.staticTexts["选择笔记库"].exists, "Requires a connected QA library.")
        if phone { app.buttons["tab-home"].tap() }
        let control = app.segmentedControls.firstMatch
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 ")).firstMatch
        for title in ["最近更新", "已固定"] {
            control.buttons[title].tap()
            XCTAssertTrue(control.buttons[title].isSelected)
            try XCTSkipUnless(row.waitForExistence(timeout: 5), "Requires a QA library with pinned notes.")
            let bounds = app.collectionViews["library-collection"].frame
            XCTAssertEqual(control.frame.minX - bounds.minX, 12, accuracy: 0.5)
            XCTAssertEqual(bounds.maxX - control.frame.maxX, 12, accuracy: 0.5)
            // In the minimal theme the rows are inset 8 pt from the list background.
            XCTAssertEqual(row.frame.minX - control.frame.minX, 8, accuracy: 0.5)
            XCTAssertEqual(control.frame.maxX - row.frame.maxX, 8, accuracy: 0.5)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "首页列表-" + title
            shot.lifetime = .keepAlways
            add(shot)
        }
    }

    func testPhoneListMatchesNarrowH5Rows() throws {
        try XCTSkipUnless(phone, "Measures the narrow collection.")
        app.launchArguments = ["-ios.collection.layout", "list"]
        launchToNavigation()
        app.buttons["tab-notes"].tap()
        let rows = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "打开 "))
        try XCTSkipUnless(rows.firstMatch.waitForExistence(timeout:5),"Requires at least one note in the library.")
        XCTAssertEqual(rows.firstMatch.frame.height,44,accuracy:1)
        XCTAssertGreaterThan(rows.firstMatch.frame.width,app.frame.width * 0.8)
        let shot = XCTAttachment(screenshot:app.screenshot()); shot.name = "iPhone 窄屏列表"; shot.lifetime = .keepAlways; add(shot)
    }

    func testPhoneListThemeInsetsAndOpenRowEdge() throws {
        try XCTSkipUnless(phone, "Checks the narrow list.")
        for (theme, inset) in [("minimal", CGFloat(20)), ("classic", CGFloat(12))] {
            app.launchArguments = ["-ios.appearance", "{interfaceTheme = " + theme + ";}", "-ios.collection.layout", "list"]
            launchToNavigation()
            app.buttons["tab-notes"].tap()
            let rows = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 "))
            let row = rows.firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            XCTAssertEqual(row.frame.minX, inset, accuracy: 1)
            XCTAssertEqual(app.frame.width - row.frame.maxX, inset, accuracy: 1)
            XCTAssertEqual(row.frame.height, 44, accuracy: 1)
            let strip = app.scrollViews["quick-filter-strip"]
            XCTAssertEqual(app.buttons["全部类型"].frame.minX, 12, accuracy: 0.5)
            XCTAssertEqual(app.frame.width - strip.frame.maxX, 12, accuracy: 0.5)
            XCTAssertEqual(row.frame.minY - strip.frame.maxY, theme == "minimal" ? 20 : 12, accuracy: 1)
            XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "筛选标签 ")).firstMatch.exists)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "iPhone 列表 " + theme
            shot.lifetime = .keepAlways
            add(shot)
            app.swipeUp()
            let visibleArea = app.frame.insetBy(dx: 0, dy: 150)
            let visibleRow = try XCTUnwrap(rows.allElementsBoundByIndex.first { $0.isHittable && visibleArea.contains($0.frame) })
            let source = app.buttons[visibleRow.label].firstMatch
            let sourceFrame = source.frame
            source.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
            let editor = app.descendants(matching: .any)["editor-title"].firstMatch
            XCTAssertTrue(editor.waitForExistence(timeout: 6))
            app.buttons["返回"].tap()
            XCTAssertTrue(editor.waitForNonExistence(timeout: 6))
            XCTAssertTrue(source.isHittable)
            XCTAssertEqual(source.frame.minY, sourceFrame.minY, accuracy: 1)
            app.terminate()
        }
    }

    func testWideListDateOpensNoteAndTagFiltersIndependently() throws {
        try XCTSkipUnless(!phone, "Checks the wide list.")
        let orientation = XCUIDevice.shared.orientation
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = orientation }
        app.launchArguments = ["-ios.collection.layout", "list"]
        launchToNavigation()
        let window = app.windows.firstMatch
        if window.frame.width < 800 {
            let origin = window.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: 42, dy: 54)).tap()
            let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let zoom = system.buttons.matching(NSPredicate(format: "label MATCHES[c] %@", ".*(全屏|最大化|缩放|zoom|full screen|maximize).*")).firstMatch
            if zoom.waitForExistence(timeout: 2) {
                zoom.tap()
            }
        }
        try XCTSkipUnless(window.frame.width >= 800, "Requires an iPad window with at least 768 pt of collection space.")
        let chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "筛选标签 ")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 8), app.debugDescription)
        let rows = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 ")).allElementsBoundByIndex
        let row = try XCTUnwrap(rows.first { abs($0.frame.midY - chip.frame.midY) < 2 })
        let name = String(chip.label.dropFirst("筛选标签 ".count))
        XCTAssertEqual(row.frame.height, 36, accuracy: 1)
        let date = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", ".*月.*日.*[0-9]{2}:[0-9]{2}")).allElementsBoundByIndex
            .first { abs($0.frame.midY - row.frame.midY) < 2 }
        XCTAssertNotNil(date)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "iPad 宽屏列表"
        shot.lifetime = .keepAlways
        add(shot)
        try XCTUnwrap(date).coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor-title"].firstMatch.waitForExistence(timeout: 6))
        app.buttons["返回"].tap()
        app.buttons["筛选标签 " + name].firstMatch.tap()
        let filter = app.buttons["筛选笔记"]
        XCTAssertTrue(filter.waitForExistence(timeout: 6))
        XCTAssertEqual(filter.value as? String, "已选 1 个标签")
        XCTAssertFalse(app.buttons["筛选标签 " + name].exists)
    }

    func testQuickCaptureDragReturnsToCompactHeightAndKeepsEditing() throws {
        try XCTSkipUnless(phone, "Uses the iPhone quick capture handle.")
        launchToNavigation()
        try openRegisteredQAVault()
        app.buttons["quick-capture"].tap()
        let input = app.textViews["快速输入内容"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.typeText("1")
        let compactHeight = input.frame.height
        func drag(_ label: String, by distance: CGFloat) {
            let handle = app.buttons[label]
            XCTAssertTrue(handle.waitForExistence(timeout: 5))
            let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        for _ in 0..<2 {
            drag("展开快速记录", by: -110)
            XCTAssertGreaterThan(input.frame.height, compactHeight + 50)
            drag("收起快速记录", by: 110)
            let compact = NSPredicate { _, _ in abs(input.frame.height - compactHeight) <= 1 }
            let settled = XCTNSPredicateExpectation(predicate: compact, object: input)
            XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 5), .completed)
            input.typeText("2")
        }
        XCTAssertTrue((input.value as? String)?.hasSuffix("122") == true)
        app.buttons["记录"].tap()
        XCTAssertTrue(input.waitForNonExistence(timeout: 5))
    }

    func testQuickCaptureRecoversAfterRelaunch() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        let value = "Capture " + UUID().uuidString
        let captureButton = app.buttons.matching(NSPredicate(format:"label IN %@", ["记下此刻的想法…", "继续未完成的记录…"])).firstMatch
        captureButton.tap()
        let input = app.textViews["快速输入内容"]
        XCTAssertTrue(input.waitForExistence(timeout:5))
        input.tap(); input.typeText(value)
        app.buttons["更多记录操作"].tap()
        app.buttons["保留草稿"].tap()
        XCTAssertTrue(app.navigationBars["草稿"].waitForExistence(timeout:5))
        app.terminate(); launchToNavigation()
        if phone { XCTAssertEqual(captureButton.value as? String, "有未完成的草稿") }
        captureButton.tap()
        XCTAssertTrue(input.waitForExistence(timeout:5))
        XCTAssertTrue((input.value as? String)?.contains(value) == true)
        app.buttons["记录"].tap()
        XCTAssertTrue(navigation.waitForExistence(timeout:8))
        if phone {
            XCTAssertEqual(app.buttons["quick-capture"].label, "记下此刻的想法…")
        }
    }

    private func dismissNoteProperties() {
        let header = app.navigationBars["属性"]
        header.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
        XCTAssertTrue(header.waitForNonExistence(timeout: 5))
    }

    func testPropertyChoiceAndReorderSurviveRelaunch() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        let title = "Property review " + String(UUID().uuidString.prefix(8))
        openNewNoteEditor()
        let heading = app.descendants(matching: .any)["editor-title"].firstMatch
        heading.tap()
        heading.typeText(title)
        app.buttons["查看属性"].tap()
        let property = "QA review stages"
        let field = app.buttons["property-value-property:" + property]
        let option = "Design, iOS"
        let choice = app.buttons[option]
        if !field.waitForExistence(timeout: 3) {
            app.buttons["添加属性"].tap()
            app.textFields["属性名称"].tap()
            app.textFields["属性名称"].typeText(property)
            app.buttons["property-type"].tap()
            app.buttons["多选"].tap()
            let add = app.textFields["新选项"]
            add.tap()
            add.typeText(option)
            app.buttons["添加"].tap()
            app.buttons["保存"].tap()
        } else {
            field.tap()
            if choice.exists {
                if !choice.isSelected { choice.tap() }
            } else {
                let add = app.textFields["property-value"]
                add.tap()
                add.typeText(option)
                app.buttons["创建 " + option].tap()
            }
            XCTAssertTrue(app.buttons["移除 " + option].waitForExistence(timeout: 8))
            app.buttons["property-options-done"].tap()
        }
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertEqual(field.value as? String, option)
        app.buttons["属性布局"].tap()
        let menus = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "property-menu-"))
        let original = Array(menus.allElementsBoundByIndex.filter(\.isHittable).prefix(2))
        XCTAssertEqual(original.count, 2)
        let first = app.buttons[original[0].identifier], second = app.buttons[original[1].identifier]
        first.tap()
        app.buttons["下移"].tap()
        XCTAssertLessThan(second.frame.midY, first.frame.midY)
        app.buttons["结束调整"].tap()
        dismissNoteProperties()
        app.terminate()
        launchToNavigation()
        let note = app.buttons["打开 " + title].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        note.tap()
        app.buttons["查看属性"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertEqual(field.value as? String, option)
        field.tap()
        XCTAssertTrue(choice.waitForExistence(timeout: 6))
        XCTAssertTrue(choice.isSelected)
        let temporary = "Option" + String(UUID().uuidString.prefix(6))
        let search = app.textFields["property-value"]
        search.tap()
        search.typeText(temporary)
        app.buttons["创建 " + temporary].tap()
        app.buttons["编辑 " + temporary].tap()
        let optionName = app.textFields["名称"]
        optionName.tap()
        optionName.typeText("x")
        app.buttons["绿色"].tap()
        app.buttons["option-settings-done"].tap()
        let changed = temporary + "x"
        XCTAssertTrue(app.buttons["移除 " + changed].waitForExistence(timeout: 8))
        app.buttons["移除 " + changed].tap()
        app.buttons["编辑 " + changed].tap()
        XCTAssertTrue(app.buttons["绿色"].isSelected)
        app.buttons["删除"].tap()
        app.sheets.buttons["删除"].firstMatch.tap()
        XCTAssertTrue(app.buttons["property-options-done"].waitForExistence(timeout: 8))
        XCTAssertTrue(choice.isSelected)
        app.buttons["property-options-done"].tap()
        app.buttons["属性布局"].tap()
        XCTAssertLessThan(second.frame.midY, first.frame.midY)
        let moved = XCTAttachment(screenshot: app.screenshot())
        moved.name = "属性布局"; moved.lifetime = .keepAlways; add(moved)
        first.tap()
        app.buttons["上移"].tap()
        XCTAssertLessThan(first.frame.midY, second.frame.midY)

        app.buttons["结束调整"].tap()
        dismissNoteProperties()
    }

    func testTagOptionSettingsSurviveReopen() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        let suffix = String(UUID().uuidString.prefix(8)).lowercased()
        let original = "tag" + suffix
        let renamed = original + "x"
        openNewNoteEditor()
        let heading = app.descendants(matching: .any)["editor-title"].firstMatch
        heading.tap()
        heading.typeText("Tag settings " + suffix)
        app.buttons["查看属性"].tap()
        let tags = app.buttons["property-value-system:tags"]
        tags.tap()
        let search = app.textFields["property-value"]
        search.tap()
        search.typeText(original)
        app.buttons["创建 " + original].tap()
        XCTAssertTrue(app.buttons["移除 " + original].waitForExistence(timeout: 8))
        app.buttons["编辑 " + original].tap()
        let name = app.textFields["名称"]
        name.tap()
        name.typeText("x")
        app.buttons["蓝色"].tap()
        app.buttons["option-settings-done"].tap()
        XCTAssertTrue(app.buttons["移除 " + renamed].waitForExistence(timeout: 8))
        app.buttons["property-options-done"].tap()
        XCTAssertEqual(tags.value as? String, renamed)
        tags.tap()
        app.buttons["编辑 " + renamed].tap()
        XCTAssertTrue(app.buttons["蓝色"].isSelected)
        app.buttons["删除"].tap()
        app.sheets.buttons["删除"].firstMatch.tap()
        XCTAssertTrue(app.buttons["property-options-done"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["移除 " + renamed].exists)
        app.buttons["property-options-done"].tap()
        XCTAssertEqual(tags.value as? String ?? "", "")
    }

    func testContentTypeUsesFixedChoicesAndRestoresInference() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        openNewNoteEditor()
        let title = app.textFields["editor-title"]
        title.tap()
        title.typeText("Content type " + String(UUID().uuidString.prefix(8)))
        let properties = app.buttons["查看属性"]
        let type = app.buttons["编辑内容类型"]
        properties.tap()
        XCTAssertTrue(type.waitForExistence(timeout: 8))
        XCTAssertEqual(type.value as? String, "文字")
        dismissNoteProperties()
        let body = app.textViews["editor-body"]
        body.tap()
        body.typeText("![Cover](cover.png)")
        properties.tap()
        XCTAssertTrue(type.waitForExistence(timeout: 8))
        XCTAssertEqual(type.value as? String, "图片")
        type.tap()
        XCTAssertTrue(app.textFields["property-value"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["移除 图片"].exists)
        XCTAssertFalse(app.buttons["编辑 图片"].exists)
        XCTAssertFalse(app.buttons["属性操作"].exists)
        XCTAssertTrue(app.buttons["图片"].isSelected)
        XCTAssertFalse(app.buttons["文字"].isSelected)
        XCTAssertFalse(app.buttons["自动"].exists)
        app.buttons["文字"].tap()
        dismissNoteProperties()
        properties.tap()
        XCTAssertTrue(type.waitForExistence(timeout: 8))
        XCTAssertEqual(type.value as? String, "文字")
        app.buttons["属性布局"].tap()
        app.buttons["property-menu-system:contentType"].tap()
        app.buttons["恢复自动判断"].tap()
        app.buttons["结束调整"].tap()
        XCTAssertEqual(type.value as? String, "图片")
        dismissNoteProperties()
        app.buttons["页面操作"].tap()
        app.buttons["删除笔记"].tap()
        app.alerts.buttons["移入回收站"].tap()
        XCTAssertTrue(navigation.waitForExistence(timeout: 8))
    }

    func testPropertyRowHeightAndCheckboxPersistence() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        openNewNoteEditor()
        let title = app.textFields["editor-title"]
        title.tap()
        title.typeText("Checkbox " + String(UUID().uuidString.prefix(8)))
        let open = app.buttons["查看属性"]
        open.tap()
        let name = "QA checkbox"
        let checkbox = app.switches[name]
        if !checkbox.waitForExistence(timeout: 2) {
            app.buttons["添加属性"].tap()
            app.textFields["属性名称"].tap()
            app.textFields["属性名称"].typeText(name)
            app.buttons["property-type"].tap()
            app.buttons["复选框"].tap()
            app.buttons["保存"].tap()
        }
        XCTAssertTrue(checkbox.waitForExistence(timeout: 8))
        for label in ["更新时间", "创建时间", "文件名", name] {
            let cell = app.cells.containing(.staticText, identifier: label).firstMatch
            XCTAssertEqual(cell.frame.height, 44, accuracy: 0.5, label)
        }
        let updated = app.staticTexts["更新时间"], created = app.staticTexts["创建时间"]
        XCTAssertEqual(abs(created.frame.midY - updated.frame.midY), 44, accuracy: 0.5)

        let initial = try XCTUnwrap(checkbox.value as? String)
        for expected in [initial == "1" ? "0" : "1", initial] {
            checkbox.tap()
            let saved = NSPredicate(format: "value == %@", expected)
            expectation(for: saved, evaluatedWith: checkbox)
            waitForExpectations(timeout: 8)
            dismissNoteProperties()
            open.tap()
            XCTAssertTrue(checkbox.waitForExistence(timeout: 8))
            XCTAssertEqual(checkbox.value as? String, expected)
        }
        let preview = XCTAttachment(screenshot: app.screenshot())
        preview.name = "44pt 属性表单"
        preview.lifetime = .keepAlways
        add(preview)
        dismissNoteProperties()
        app.buttons["页面操作"].tap()
        app.buttons["删除笔记"].tap()
        app.alerts.buttons["移入回收站"].tap()
        XCTAssertTrue(navigation.waitForExistence(timeout: 8))
    }

    func testDragPropertyByNativeHandle() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        let note = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 ")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 6))
        note.tap()
        app.buttons["查看属性"].tap()
        app.buttons["属性布局"].tap()
        let menus = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "property-menu-"))
        let visible = menus.allElementsBoundByIndex.filter(\.isHittable)
        XCTAssertGreaterThan(visible.count, 2)
        let first = app.buttons[visible[0].identifier], second = app.buttons[visible[1].identifier]
        let firstCell = app.cells.containing(.button, identifier: first.identifier).firstMatch
        let secondCell = app.cells.containing(.button, identifier: second.identifier).firstMatch
        let grip = firstCell.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5))
        let target = secondCell.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.92))
        grip.press(forDuration: 0.12, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertLessThan(second.frame.midY, first.frame.midY)
        first.tap()
        app.buttons["上移"].tap()
        XCTAssertLessThan(first.frame.midY, second.frame.midY)
        app.buttons["结束调整"].tap()
        dismissNoteProperties()
    }

    func testPropertyPinTrashAndRestore() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        let title = "Roundtrip " + String(UUID().uuidString.prefix(8))
        openNewNoteEditor()
        let heading = app.descendants(matching:.any)["editor-title"].firstMatch
        heading.tap(); heading.typeText(title)
        let body = app.textViews["editor-body"]
        body.tap(); body.typeText("Saved #roundtrip")
        app.buttons["查看属性"].tap()
        let tags = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "标签")).firstMatch
        XCTAssertTrue(tags.waitForExistence(timeout: 6), app.debugDescription)
        tags.tap()
        let field = app.descendants(matching: .any)["property-value"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap(); field.typeText("acceptance")
        let create = app.buttons["创建 acceptance"]
        (create.exists ? create : app.buttons["acceptance"]).tap()
        XCTAssertTrue(app.buttons["移除 acceptance"].waitForExistence(timeout: 8))
        app.buttons["property-options-done"].tap()
        dismissNoteProperties()
        app.buttons["固定到主页"].tap()
        XCTAssertTrue(app.buttons["取消固定"].waitForExistence(timeout:5))
        app.buttons["返回"].tap()
        app.segmentedControls.buttons["已固定"].tap()
        let row = app.buttons["打开 " + title]
        XCTAssertTrue(row.waitForExistence(timeout:5)); row.tap()
        app.buttons["页面操作"].tap(); app.buttons["删除笔记"].tap()
        app.alerts.buttons["移入回收站"].tap()
        XCTAssertTrue(app.buttons["tab-destinations"].waitForExistence(timeout: 8))
        app.buttons["笔记库菜单"].tap(); app.buttons["垃圾箱"].tap()
        let deleted = app.buttons["trash-preview-" + title]
        XCTAssertTrue(deleted.waitForExistence(timeout:8),app.debugDescription)
        deleted.tap()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout:5))
        app.buttons["完成"].tap()
        app.buttons["trash-restore-" + title].tap()
        selectPhoneDestination("tags")
        app.buttons["acceptance"].tap()
        XCTAssertTrue(row.waitForExistence(timeout:5))
    }

    func testCreateTagGroupAndOpenMemberNotes() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        let name = "Design " + String(UUID().uuidString.prefix(6))
        selectPhoneDestination("tags")
        app.buttons["添加标签"].tap(); app.buttons["新建标签群组"].tap()
        let nameField = app.textFields["名称"]
        nameField.tap(); nameField.typeText(name)
        let details = app.textFields["说明"]
        details.tap(); details.typeText("Design references")
        app.buttons["更换图标"].tap()
        app.buttons["书籍"].tap()
        app.buttons["tag-form-membership"].tap()
        let memberSearch = app.searchFields.firstMatch
        memberSearch.tap(); memberSearch.typeText("field")
        let member = app.collectionViews.buttons["field"]
        member.tap()
        XCTAssertTrue(member.isSelected)
        let memberBar = app.navigationBars["群组成员"]
        memberBar.buttons["关闭"].tap()
        memberBar.buttons.firstMatch.tap()
        XCTAssertEqual(nameField.value as? String, name)
        app.buttons["保存"].tap()
        app.segmentedControls.buttons["标签群组"].tap()
        let group = app.buttons[name]
        XCTAssertTrue(group.waitForExistence(timeout: 5))
        for _ in 0..<8 where !group.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(group.isHittable)
        func memberBelowGroup() -> XCUIElement? {
            let bottom = group.frame.maxY
            return app.buttons.matching(identifier: "field").allElementsBoundByIndex.first {
                abs($0.frame.minY - bottom) <= 1
            }
        }
        XCTAssertNotNil(memberBelowGroup())
        group.tap()
        XCTAssertNil(memberBelowGroup())
        group.tap()
        app.buttons["群组操作 " + name].tap()
        app.buttons["编辑群组"].tap()
        XCTAssertEqual(app.textFields["名称"].value as? String, name)
        XCTAssertEqual(details.value as? String, "Design references")
        XCTAssertEqual(app.buttons["更换图标"].value as? String, "书籍")
        XCTAssertTrue(app.buttons["tag-form-membership"].label.contains("field"))
        details.tap()
        details.typeKey("a", modifierFlags: .command)
        details.typeText("Design sketches")
        app.buttons["保存"].tap()
        app.buttons["群组操作 " + name].tap()
        app.buttons["编辑群组"].tap()
        XCTAssertEqual(details.value as? String, "Design sketches")
        app.buttons["取消"].tap()
        try XCTUnwrap(memberBelowGroup()).tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "打开 Field note")).firstMatch.waitForExistence(timeout:6))
    }

    func testTagFormRoundTrip() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        let name = "form" + UUID().uuidString.prefix(6).lowercased()
        selectPhoneDestination("tags")
        app.buttons["添加标签"].tap()
        app.buttons["新建标签"].tap()
        app.textFields["名称"].tap()
        app.textFields["名称"].typeText(name)
        app.textFields["说明"].tap()
        app.textFields["说明"].typeText("Tag details")
        app.buttons["更换图标"].tap()
        app.segmentedControls.buttons["Emoji"].tap()
        app.buttons["灵感"].tap()
        app.buttons["tag-form-membership"].tap()
        let choices = app.collectionViews.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Design "))
        let group = choices.firstMatch
        if group.exists { group.tap(); XCTAssertTrue(group.isSelected) }
        app.navigationBars["加入群组"].buttons.firstMatch.tap()
        app.buttons["保存"].tap()
        let manage = app.buttons["管理 " + name]
        for _ in 0..<12 where !manage.isHittable { app.scrollViews.firstMatch.swipeUp() }
        manage.tap()
        app.buttons["编辑标签"].tap()
        XCTAssertEqual(app.textFields["说明"].value as? String, "Tag details")
        XCTAssertEqual(app.buttons["更换图标"].value as? String, "💡")
        app.buttons["更换图标"].tap()
        app.buttons["恢复默认图标"].tap()
        app.buttons["取消"].tap()
        app.buttons["管理 " + name].tap()
        app.buttons["编辑标签"].tap()
        XCTAssertEqual(app.buttons["更换图标"].value as? String, "💡")
        app.buttons["删除标签"].tap()
        app.buttons["删除"].tap()
        XCTAssertTrue(manage.waitForNonExistence(timeout: 8))
    }

    private func pickPhotos(count: Int = 1) {
        let images = app.images.matching(NSPredicate(format:"identifier == %@ OR label BEGINSWITH %@ OR label BEGINSWITH %@", "PXGGridLayout-Info","照片,","Photo,"))
        for index in 0..<count {
            let photo = images.element(boundBy: index)
            XCTAssertTrue(photo.waitForExistence(timeout: 8), app.debugDescription)
            photo.tap()
        }
        let confirm = app.buttons["Add"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        confirm.tap()
    }

    func testQuickCaptureRecordsPhotoWithoutText() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        app.buttons["quick-capture"].tap()
        app.buttons["添加图片"].tap()
        pickPhotos(count: 2)
        let previews = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "预览图片"))
        let preview = previews.element(boundBy: 1)
        XCTAssertTrue(preview.waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["记录"].tap()
        XCTAssertTrue(preview.waitForNonExistence(timeout: 8))
        XCTAssertEqual(app.buttons["quick-capture"].label, "记下此刻的想法…")
    }

    func testNativePhotoOpensInDetail() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        openNewNoteEditor()
        let title = "Photo " + String(UUID().uuidString.prefix(8))
        let heading = app.descendants(matching:.any)["editor-title"].firstMatch
        heading.tap(); heading.typeText(title)
        XCTAssertTrue(app.buttons["查看属性"].exists)
        XCTAssertFalse(app.buttons["添加图片"].exists)
        app.buttons["页面操作"].tap()
        app.buttons["添加图片"].tap()
        pickPhotos()
        let preview = app.buttons["预览图片"]
        XCTAssertTrue(preview.waitForExistence(timeout:5),app.debugDescription)
        preview.tap()
        let close = app.buttons["关闭图片"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        app.buttons["返回"].tap()
        XCTAssertTrue(app.buttons["打开 " + title].waitForExistence(timeout:5))
    }

    func testLaunchPerformance() {
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true)], options: options) {
            app.launch()
        }
    }

    // Includes XCTest tap/wait overhead; this measures the same end-to-end scenario on each run.
    func testSidebarPresentationPerformance() {
        launchToNavigation()
        measure(metrics: [XCTClockMetric()], options: options) {
            navigation.tap()
            let close = app.buttons[phone ? "destination-tags" : "收起导航"]
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            close.tap()
            XCTAssertTrue(navigation.waitForExistence(timeout: 5))
        }
    }

    func testSidebarPagesAndVaultMenu() {
        launchToNavigation()
        if phone {
            app.buttons["tab-notes"].tap()
            XCTAssertTrue(app.buttons["tab-notes"].isSelected)
            selectPhoneDestination("tags")
            XCTAssertTrue(navigation.isSelected)
            selectPhoneDestination("calendar")
            XCTAssertTrue(app.staticTexts["日历视图即将推出。"].waitForExistence(timeout: 5))
            XCTAssertTrue(navigation.label.contains("日历"))
            selectPhoneDestination("settings")
            XCTAssertTrue(app.buttons["settings-interfaceTheme"].waitForExistence(timeout: 5))
            XCTAssertTrue(navigation.isSelected)
            app.buttons["tab-home"].tap()
            XCTAssertTrue(app.buttons["tab-home"].isSelected)
            let preview = XCTAttachment(screenshot: app.screenshot())
            preview.name = "iPhone 底部导航"
            preview.lifetime = .keepAlways
            add(preview)
            return
        }
        navigation.tap()
        let header = app.buttons["MemoCard，返回主页"]
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        for title in ["主页", "所有笔记", "日历", "标签"] {
            XCTAssertTrue(app.buttons[title].isHittable, title)
        }
        XCTAssertFalse(app.buttons["日历"].isEnabled)
        XCTAssertFalse(app.buttons["展开或收起快捷筛选"].exists)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "笔记库：")).firstMatch.tap()
        XCTAssertTrue(app.buttons["笔记库设置"].waitForExistence(timeout: 5))
        app.buttons["关闭"].tap()
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        app.buttons["所有笔记"].tap()
        XCTAssertTrue(navigation.waitForExistence(timeout: 5))
    }

    func testPhoneInlineSegmentsSwitchContent() throws {
        try XCTSkipUnless(phone, "Uses the phone navigation.")
        launchToNavigation()
        app.buttons["tab-home"].tap()
        if app.staticTexts["选择笔记库"].waitForExistence(timeout: 2) {
            XCTAssertFalse(app.segmentedControls.firstMatch.exists)
            try chooseQAFolder("Empty", using: "打开笔记库")
            XCTAssertTrue(app.staticTexts["记下第一条笔记"].waitForExistence(timeout: 8))
        }
        let control = app.segmentedControls.firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 8))
        let homeFrame = control.frame
        XCTAssertEqual(homeFrame.height, 40, accuracy: 0.5)
        let capture = app.buttons.matching(NSPredicate(format: "label IN %@", ["记下此刻的想法…", "继续未完成的记录…"])).firstMatch
        XCTAssertGreaterThanOrEqual(capture.frame.height, 44)
        XCTAssertEqual(capture.frame.height, capture.frame.width, accuracy: 1)
        XCTAssertEqual(app.buttons["home-mascot"].frame.minY - app.buttons["页面操作"].frame.maxY, 32, accuracy: 1)
        let pinned = control.buttons["已固定"]
        pinned.tap()
        func waitForSelection(_ segment: XCUIElement) {
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: segment)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed)
        }
        waitForSelection(pinned)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(
            format: "label == %@ OR label BEGINSWITH %@", "把常用笔记固定在这里", "打开 "
        )).firstMatch.waitForExistence(timeout: 5))
        control.buttons["最近更新"].tap()
        waitForSelection(control.buttons["最近更新"])
        let home = XCTAttachment(screenshot: app.screenshot())
        home.name = "主页原生分段控件"
        home.lifetime = .keepAlways
        add(home)

        selectPhoneDestination("tags")
        let groups = control.buttons["标签群组"]
        XCTAssertTrue(groups.waitForExistence(timeout: 8))
        XCTAssertEqual(control.frame.width, homeFrame.width, accuracy: 1)
        XCTAssertEqual(control.frame.height, homeFrame.height, accuracy: 1)
        groups.tap()
        waitForSelection(groups)
        control.buttons["全部"].tap()
        waitForSelection(control.buttons["全部"])
        let tags = XCTAttachment(screenshot: app.screenshot())
        tags.name = "标签原生分段控件"
        tags.lifetime = .keepAlways
        add(tags)
    }

    func testHomeSegmentsScrollWithNotes() throws {
        try XCTSkipUnless(phone, "Uses the phone navigation.")
        launchToNavigation()
        try XCTSkipIf(app.staticTexts["选择笔记库"].exists, "Requires a connected QA library.")
        app.buttons["tab-home"].tap()
        let segments = app.segmentedControls.firstMatch
        XCTAssertTrue(segments.waitForExistence(timeout: 8))
        let note = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 ")).firstMatch
        try XCTSkipUnless(note.waitForExistence(timeout: 5), "Requires notes in the library.")
        let initialNoteY = note.frame.minY
        let initialControlY = segments.frame.minY
        let start = segments.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -80)),
                    withVelocity: .slow, thenHoldForDuration: 0.3)
        let distance = initialNoteY - note.frame.minY
        XCTAssertGreaterThan(distance, 25)
        XCTAssertEqual(initialControlY - segments.frame.minY, distance, accuracy: 2)
    }

    func testPhoneLibraryScrollsBehindNavigationBar() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("Requires native scroll edge effects.") }
        try XCTSkipUnless(phone, "Uses the iPhone navigation bar.")
        launchToNavigation()
        let collection = app.collectionViews["library-collection"]
        let bar = app.navigationBars.firstMatch
        let tabs = app.tabBars.firstMatch
        let card = collection.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 ")).firstMatch
        app.buttons["tab-home"].tap()
        try XCTSkipUnless(card.waitForExistence(timeout: 15), "Requires a populated library.")
        for (tab, header) in [("tab-home", "home-mascot"), ("tab-notes", "全部类型")] {
            app.buttons[tab].tap()
            XCTAssertTrue(card.waitForExistence(timeout: 5))
            let control = app.buttons[header]
            XCTAssertTrue(control.waitForExistence(timeout: 5))
            let headerY = control.frame.minY
            XCTAssertGreaterThanOrEqual(headerY, bar.frame.maxY - 1, "The page header must start below the bar.")
            XCTAssertLessThan(headerY - bar.frame.maxY, bar.frame.height, "Apply the top safe area only once.")
            let drag = collection.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            let distance = min(collection.frame.height / 2, card.frame.minY - bar.frame.maxY + 60)
            drag.press(forDuration: 0.1, thenDragTo: drag.withOffset(CGVector(dx: 0, dy: -distance)),
                       withVelocity: .slow, thenHoldForDuration: 0.25)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = tab + "-scrolled-navigation-edge"
            shot.lifetime = .keepAlways
            add(shot)
            XCTAssertTrue(!control.exists || control.frame.minY < headerY - 10, "The page header must scroll with the cards.")
            XCTAssertLessThan(collection.frame.minY, bar.frame.midY, "Scrolling content must extend behind the navigation controls.")
            XCTAssertGreaterThan(collection.frame.maxY, tabs.frame.midY, "Cards must remain visible behind the floating tabs.")
        }
    }

    func testPopulatedTagDirectoryMargins() throws {
        try XCTSkipUnless(phone, "Uses the phone tag directory.")
        for theme in ["minimal", "classic"] {
            for layout in ["list", "cards"] {
                app.launchArguments = ["-ios.appearance", "{interfaceTheme = " + theme + ";}", "-ios.collection.layout", layout]
                launchToNavigation()
                selectPhoneDestination("tags")
                let tabs = app.segmentedControls.firstMatch
                let cardInset: CGFloat = theme == "minimal" ? 12 : 0
                XCTAssertEqual(tabs.frame.minX, 12, accuracy: 0.5)
                XCTAssertEqual(app.frame.width - tabs.frame.maxX, 12, accuracy: 0.5)
                func checkFirstTag() {
                    let menu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "管理 ")).firstMatch
                    XCTAssertTrue(menu.waitForExistence(timeout: 5))
                    let tag = app.buttons[String(menu.label.dropFirst("管理 ".count))]
                    // The directory chip includes a 12 pt leading inset before the tag button.
                    let chipInset: CGFloat = layout == "cards" ? 12 : 0
                    XCTAssertEqual(tag.frame.minX, tabs.frame.minX + cardInset + chipInset, accuracy: 0.5)
                    if layout == "list" { XCTAssertEqual(menu.frame.maxX, tabs.frame.maxX - cardInset, accuracy: 0.5) }
                }
                func capture(_ segment: String) {
                    let shot = XCTAttachment(screenshot: app.screenshot())
                    shot.name = "tag-directory-" + theme + "-" + layout + "-" + segment
                    shot.lifetime = .keepAlways
                    add(shot)
                }
                tabs.buttons["全部"].tap()
                checkFirstTag()
                capture("all")
                app.buttons["页面操作"].tap()
                app.buttons["标签排序"].tap()
                app.buttons["按笔记数排序"].tap()
                checkFirstTag()

                tabs.buttons["标签群组"].tap()
                let menu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "群组操作 ")).firstMatch
                XCTAssertTrue(menu.waitForExistence(timeout: 5))
                let group = app.buttons[String(menu.label.dropFirst("群组操作 ".count))]
                XCTAssertFalse(app.textFields["搜索群组或成员"].exists)
                XCTAssertFalse(app.staticTexts["名称"].exists)
                XCTAssertFalse(app.staticTexts["笔记数"].exists)
                XCTAssertEqual(group.frame.minX, tabs.frame.minX + cardInset, accuracy: 0.5)
                XCTAssertEqual(menu.frame.maxX, tabs.frame.maxX - cardInset, accuracy: 0.5)
                XCTAssertEqual(group.frame.minY - tabs.frame.maxY, 16 + cardInset, accuracy: 0.5)
                capture("groups")
                XCTAssertEqual(group.value as? String, "已展开")
                group.tap()
                XCTAssertEqual(group.value as? String, "已收起")
                group.tap()
                XCTAssertEqual(group.value as? String, "已展开")
                app.terminate()
            }
        }
    }

    func testTagsScrollStartingOnSegments() throws {
        try XCTSkipUnless(phone, "Uses phone tabs.")
        app.launchArguments = ["-ios.appearance", "{interfaceTheme = minimal;}", "-ios.collection.layout", "cards"]
        launchToNavigation()
        selectPhoneDestination("tags")
        let control = app.segmentedControls.firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 5))
        control.buttons["全部"].tap()
        let tag = app.buttons["field"]
        try XCTSkipUnless(tag.waitForExistence(timeout: 5), "Requires the QA tag directory.")
        let before = tag.frame.minY
        let start = control.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -60)), withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertGreaterThan(before - tag.frame.minY, 20)
        XCTAssertTrue(control.buttons["全部"].isSelected)
    }

    func testPhoneDestinationMenuPressAndSlide() throws {
        try XCTSkipUnless(phone, "Uses the phone tab bar.")
        launchToNavigation()
        let home = app.buttons["tab-home"]
        home.tap()
        navigation.tap()
        let calendar = app.buttons["destination-calendar"]
        XCTAssertTrue(calendar.waitForExistence(timeout: 5))
        let target = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: calendar.frame.midX, dy: calendar.frame.midY))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        XCTAssertTrue(calendar.waitForNonExistence(timeout: 3))
        XCTAssertTrue(home.isSelected)
        navigation.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.45, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.12)
        XCTAssertTrue(app.staticTexts["日历视图即将推出。"].waitForExistence(timeout: 5))
        XCTAssertTrue(navigation.isSelected)
        selectPhoneDestination("tags")
        XCTAssertTrue(app.segmentedControls.buttons["标签群组"].waitForExistence(timeout: 5))
    }

    func testPhoneCenterSearchTab() throws {
        try XCTSkipUnless(phone, "The bottom tabs belong to the phone.")
        app.launchArguments = ["-ios.appearance", "{interfaceTheme = minimal; theme = light;}"]
        launchToNavigation()
        let tabs = app.tabBars.firstMatch
        XCTAssertTrue(tabs.waitForExistence(timeout: 5))
        XCTAssertEqual(tabs.buttons.allElementsBoundByIndex.map(\.identifier),
                       ["tab-home", "tab-notes", "tab-search", "tab-destinations"])
        tabs.buttons["tab-home"].tap()
        let search = tabs.buttons["tab-search"]
        XCTAssertEqual(search.label, "搜索")
        XCTAssertLessThan(app.buttons["tab-notes"].frame.midX, search.frame.midX)
        XCTAssertLessThan(search.frame.midX, navigation.frame.midX)
        XCTAssertGreaterThan(app.buttons["quick-capture"].frame.midX, navigation.frame.midX)
        let preview = XCTAttachment(screenshot: app.screenshot())
        preview.name = "搜索位于底栏第三项"
        preview.lifetime = .keepAlways
        add(preview)
        try XCTSkipUnless(app.buttons["quick-capture"].isEnabled, "Requires a connected vault.")
        XCTAssertTrue(search.isEnabled)
        func darkestGlyphTone(_ item: XCUIElement) throws -> Int {
            let image = try XCTUnwrap(item.screenshot().image.cgImage)
            let center = CGRect(x: image.width / 4, y: image.height / 4, width: image.width / 2, height: image.height / 2)
            let glyph = try XCTUnwrap(image.cropping(to: center))
            let context = try XCTUnwrap(CGContext(data: nil, width: glyph.width, height: glyph.height, bitsPerComponent: 8,
                bytesPerRow: glyph.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(glyph, in: CGRect(x: 0, y: 0, width: glyph.width, height: glyph.height))
            let pixels = UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: glyph.width * glyph.height)
            return Int(try XCTUnwrap(pixels.min()))
        }
        XCTAssertEqual(try darkestGlyphTone(search), try darkestGlyphTone(tabs.buttons["tab-notes"]), accuracy: 5)
        let press = search.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        press.press(forDuration: 0.2, thenDragTo: press.withOffset(CGVector(dx: 0, dy: -80)))
        XCTAssertTrue(tabs.buttons["tab-home"].isSelected)
        XCTAssertFalse(app.buttons["退出搜索"].exists)
        selectPhoneDestination("tags")
        search.tap()
        let close = app.buttons["退出搜索"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        let input = app.textFields["搜索标签"].frame
        let button = close.frame
        XCTAssertEqual(input.height, 44, accuracy: 1)
        XCTAssertEqual(button.width, 44, accuracy: 1)
        XCTAssertEqual(button.height, 44, accuracy: 1)
        XCTAssertEqual(input.minX - app.frame.minX, 16, accuracy: 1)
        XCTAssertEqual(app.frame.maxX - button.maxX, 16, accuracy: 1)
        XCTAssertEqual(button.minX - input.maxX, 12, accuracy: 1)
        XCTAssertEqual(input.midY, button.midY, accuracy: 1)
        let keyboard = app.keyboards.firstMatch
        let bottom = keyboard.exists ? min(keyboard.frame.minY, app.frame.maxY) : app.frame.maxY
        XCTAssertLessThanOrEqual(input.maxY, bottom + 1)
        XCTAssertLessThan(bottom - input.maxY, 64)
        close.tap()
        XCTAssertTrue(navigation.isSelected)
    }

    func testTagDirectorySearchAndCreationMenus() throws {
        try XCTSkipUnless(phone, "Uses the phone tab bar.")
        launchToNavigation()
        selectPhoneDestination("tags")
        XCTAssertFalse(app.textFields["搜索标签"].exists)
        XCTAssertTrue(app.buttons["quick-capture"].exists)
        let add = app.navigationBars.buttons["添加标签"]
        XCTAssertGreaterThan(add.frame.midX, app.frame.midX)
        XCTAssertLessThan(add.frame.midX, app.navigationBars.buttons["页面操作"].frame.midX)
        for title in ["新建标签", "新建标签群组"] {
            add.tap()
            let options = app.collectionViews.buttons
            XCTAssertTrue(options[title].waitForExistence(timeout: 5))
            XCTAssertLessThan(options["新建标签"].frame.midY, options["新建标签群组"].frame.midY)
            options[title].tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
            app.buttons["取消"].tap()
        }
        app.buttons["tab-search"].tap()
        let search = app.textFields["搜索标签"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.typeText("missing-tag-qa")
        XCTAssertTrue(app.staticTexts["没有找到相关标签"].waitForExistence(timeout: 5))
        let menu = app.buttons["搜索范围"]
        let keyboardVisible = app.keyboards.firstMatch.exists
        for scope in ["笔记", "全部", "标签"] {
            menu.tap()
            app.collectionViews.buttons[scope].tap()
            let prompt = scope == "全部" ? "搜索笔记或标签" : "搜索" + scope
            XCTAssertEqual(app.textFields[prompt].value as? String, "missing-tag-qa")
            XCTAssertEqual(menu.value as? String, scope)
            if keyboardVisible { XCTAssertTrue(app.keyboards.firstMatch.exists) }
        }
        search.typeText("2")
        XCTAssertEqual(search.value as? String, "missing-tag-qa2")
        app.buttons["清除搜索"].tap()
        app.buttons["退出搜索"].tap()
        XCTAssertTrue(navigation.isSelected)
    }

    func testPhoneHeaderLayoutMenu() throws {
        try XCTSkipUnless(phone, "Uses the phone navigation.")
        launchToNavigation()
        let library = app.navigationBars.buttons["笔记库菜单"]
        let actions = app.navigationBars.buttons["页面操作"]
        for tab in ["tab-home", "tab-notes"] {
            app.buttons[tab].tap()
            XCTAssertLessThan(library.frame.midX, actions.frame.midX)
            actions.tap()
            assertMenuOrder(["网格", "列表"])
            XCTAssertFalse(app.buttons["新建笔记"].exists)
            XCTAssertFalse(app.buttons["草稿"].exists)
            app.buttons["列表"].tap()
            actions.tap()
            XCTAssertFalse(app.buttons["网格列数"].exists)
            XCTAssertFalse(app.buttons["尺寸"].exists)
            app.buttons["网格"].tap()
            for count in ["1", "2"] {
                actions.tap()
                app.buttons["网格列数"].tap()
                assertMenuOrder(["1", "2"])
                app.buttons[count].tap()
                let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 ")).firstMatch
                if card.exists {
                    let width = app.frame.width - 24
                    XCTAssertEqual(card.frame.width, count == "1" ? width : (width - 6) / 2, accuracy: 1)
                }
            }
        }
        library.tap()
        assertMenuOrder(["切换笔记库", "刷新笔记库", "设置", "草稿", "垃圾箱"])
        app.buttons["切换笔记库"].tap()
        XCTAssertTrue(app.buttons["打开笔记库"].waitForExistence(timeout: 5))
        app.buttons["关闭"].tap()

        selectPhoneDestination("tags")
        actions.tap()
        app.buttons["以列表形式查看"].tap()
        actions.tap()
        XCTAssertFalse(app.buttons["网格列数"].exists)
        app.buttons["以标签形式显示"].tap()
        library.tap()
        if app.buttons["草稿"].isEnabled {
            app.buttons["草稿"].tap()
            XCTAssertTrue(app.navigationBars["草稿"].waitForExistence(timeout: 5))
        }
    }

    private func assertMenuOrder(_ titles: [String], file: StaticString = #filePath, line: UInt = #line) {
        var previousY = -CGFloat.infinity
        for title in titles {
            let item = app.buttons[title]
            XCTAssertTrue(item.waitForExistence(timeout: 5), file: file, line: line)
            XCTAssertGreaterThan(item.frame.midY, previousY, file: file, line: line)
            previousY = item.frame.midY
        }
    }

    func testPhonePagesShareHomeBackground() throws {
        try XCTSkipUnless(phone, "Checks the phone pages in the populated QA library.")
        for (style, mode, neutral) in [("classic", "light", "neutral"), ("minimal", "light", "slate"),
                                        ("classic", "dark", "slate"), ("minimal", "dark", "neutral")] {
            app.launchArguments = ["-ios.appearance", "{interfaceTheme = " + style + "; theme = " + mode + "; neutralPalette = " + neutral + ";}"]
            launchToNavigation()
            let note = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 ")).firstMatch
            try XCTSkipUnless(note.waitForExistence(timeout: 8), "Requires the populated QA library.")

            func gutter(_ name: String) throws -> [UInt8] {
                let shot = app.screenshot()
                let attachment = XCTAttachment(screenshot: shot)
                attachment.name = [style, mode, neutral, name].joined(separator: "-")
                attachment.lifetime = .keepAlways
                add(attachment)
                let image = try XCTUnwrap(shot.image.cgImage)
                let rect = CGRect(x: 4, y: image.height / 2, width: 1, height: 1)
                let pixel = try XCTUnwrap(image.cropping(to: rect))
                let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: 3))
            }

            let home = try gutter("home")
            app.buttons["tab-notes"].tap()
            XCTAssertEqual(try gutter("notes"), home)
            note.tap()
            XCTAssertTrue(app.textViews["editor-body"].waitForExistence(timeout: 6))
            XCTAssertEqual(try gutter("detail"), home)
            app.buttons["返回"].tap()
            app.buttons["tab-search"].tap()
            XCTAssertTrue(app.buttons["退出搜索"].waitForExistence(timeout: 5))
            XCTAssertEqual(try gutter("search"), home)
            app.buttons["退出搜索"].tap()
            app.buttons["笔记库菜单"].tap()
            app.buttons["草稿"].tap()
            XCTAssertEqual(try gutter("drafts"), home)
            app.buttons["tab-home"].tap()
            app.buttons["笔记库菜单"].tap()
            app.buttons["垃圾箱"].tap()
            XCTAssertEqual(try gutter("trash"), home)
            for destination in ["tags", "calendar", "settings"] {
                selectPhoneDestination(destination)
                XCTAssertEqual(try gutter(destination), home, destination)
            }
            app.terminate()
        }
    }

    func testSettingsCanSwitchInterfaceThemes() {
        launchToNavigation()
        app.buttons["笔记库菜单"].tap()
        app.buttons["设置"].tap()
        let theme = app.buttons["settings-interfaceTheme"]
        XCTAssertTrue(theme.waitForExistence(timeout: 8))
        XCTAssertEqual(app.webViews.count, 0)
        let status = app.buttons["本机文件状态"]
        if status.exists {
            status.tap()
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "已索引笔记")).firstMatch.exists)
            status.tap()
        }
        for label in ["经典", "轻简"] {
            theme.tap()
            app.buttons[label].tap()
            XCTAssertTrue(theme.waitForExistence(timeout: 5))
            XCTAssertTrue(theme.label.contains(label) || (theme.value as? String)?.contains(label) == true)
        }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "原生设置"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testCollectionFiltersOpenAndReturnToNotes() throws {
        launchToNavigation()
        if phone { app.buttons["tab-notes"].tap() }
        else { navigation.tap(); app.buttons["所有笔记"].tap() }
        let filter = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "筛选笔记")).firstMatch
        if !filter.waitForExistence(timeout: 8) {
            try XCTSkipIf(app.buttons["打开笔记库"].exists, "Requires a connected notes collection.")
            XCTFail("The collection must expose its filter control.")
            return
        }
        filter.tap()
        let done = app.buttons["完成"]
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        XCTAssertTrue(done.isHittable)
        XCTAssertTrue(app.navigationBars["筛选笔记"].exists)
        let clear = app.buttons["清除筛选"]
        if clear.isEnabled { clear.tap() }
        let types = app.scrollViews["collection-filter-options"].buttons
        let all = types["全部类型"], untagged = types["无标签"]
        XCTAssertLessThan(all.frame.maxX, untagged.frame.minX)
        XCTAssertEqual(all.frame.midY, untagged.frame.midY, accuracy: 1)
        XCTAssertEqual(all.frame.minX, types["有图片"].frame.minX, accuracy: 1)
        XCTAssertEqual(untagged.frame.minX, types["有链接"].frame.minX, accuracy: 1)
        types["有图片"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: clear)], timeout: 5), .completed)
        clear.tap()
        XCTAssertFalse(clear.isEnabled)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "原生笔记筛选"
        capture.lifetime = .keepAlways
        add(capture)
        let search = app.textFields["搜索筛选标签"]
        if app.staticTexts["暂无标签"].exists {
            XCTAssertFalse(search.exists)
        } else {
            XCTAssertFalse(app.webViews.textFields["搜索筛选标签"].exists)
            search.tap()
            search.typeText("nomatch7439")
            XCTAssertTrue(app.staticTexts["没有匹配的标签"].waitForExistence(timeout: 5))
        }
        done.tap()
        XCTAssertTrue(navigation.waitForExistence(timeout: 5))
        XCTAssertTrue(filter.isHittable)
    }

    func testSidebarEdgeGesturesOpenAndCloseNavigation() throws {
        try XCTSkipIf(phone, "Edge gestures belong to the iPad sidebar.")
        launchToNavigation()
        let header = app.buttons["MemoCard，返回主页"]
        XCTAssertFalse(header.exists)
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            .withOffset(CGVector(dx: 12, dy: 0))
        let opened = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        edge.press(forDuration: 0.05, thenDragTo: opened)
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["收起导航"].isHittable)

        let trailing = app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
        let closed = app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
        trailing.press(forDuration: 0.05, thenDragTo: closed)
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: header)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed)
        XCTAssertTrue(app.buttons["导航"].isHittable)
    }

    func testSidebarScrollingPerformance() throws {
        try XCTSkipIf(phone, "The scrollable navigation sidebar belongs to iPad.")
        launchToNavigation()
        navigation.tap()
        XCTAssertTrue(app.buttons["MemoCard，返回主页"].waitForExistence(timeout: 5))
        let children = app.buttons.matching(NSPredicate(format: "label CONTAINS '/'"))
        try XCTSkipUnless(children.count >= 6, "Scrolling baseline requires a connected vault with enough pinned nested tags.")
        try XCTSkipUnless(!children.element(boundBy: children.count - 1).isHittable,
                         "Scrolling baseline requires tags extending beyond the visible sidebar.")

        measure(metrics: [XCTOSSignpostMetric.scrollingAndDecelerationMetric], options: options) {
            app.swipeUp(velocity: .fast)
            app.swipeDown(velocity: .fast)
        }
    }
}
