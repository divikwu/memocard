import CryptoKit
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
        let sheet = app.scrollViews.containing(NSPredicate(format: "label BEGINSWITH %@", "笔记库操作 ")).firstMatch
        if !vault.exists, sheet.waitForExistence(timeout: 5) {
            for _ in 0..<20 {
                if vault.exists || app.buttons["笔记库设置"].isHittable { break }
                sheet.swipeUp()
            }
        }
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
        app.launchArguments = ["-vaultBookmark", "NO"]
        launchToNavigation()
        app.buttons["打开笔记库"].tap()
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
        XCTAssertTrue(fixtureFile.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(open.isEnabled,app.debugDescription)
        open.tap()
        XCTAssertTrue(open.waitForNonExistence(timeout:8))
        let loadedNote = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 Field note")).firstMatch
        XCTAssertTrue(loadedNote.waitForExistence(timeout: 15))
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
        let results = app.scrollViews["search-results"]
        let query = app.textFields["搜索笔记或标签"]
        func checkResultInsets() {
            let panelMinX = phone ? app.frame.minX : query.frame.minX - 16
            let panelMaxX = phone ? app.frame.maxX : app.buttons["退出搜索"].frame.maxX + 16
            XCTAssertEqual(results.frame.minX - panelMinX, 12, accuracy: 1)
            XCTAssertEqual(panelMaxX - results.frame.maxX, 12, accuracy: 1)
            if phone { XCTAssertGreaterThanOrEqual(results.frame.maxY, query.frame.maxY) }
        }
        checkResultInsets()
        XCTAssertEqual(groups.firstMatch.frame.minX - results.frame.minX, 12, accuracy: 0.5)
        XCTAssertEqual(results.buttons.firstMatch.frame.height, 44, accuracy: 0.5)
        keepScreenshot("搜索 · 最近搜索")
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists {
            app.buttons["收起键盘"].tap()
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
            XCTAssertTrue(query.isHittable)
            if phone {
                let atBottom = NSPredicate { _, _ in self.app.frame.maxY - query.frame.maxY < 64 }
                XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: atBottom, object: nil)], timeout: 5), .completed)
            }
            checkResultInsets()
            keepScreenshot("搜索 · 键盘收起")
        }
        query.tap(); query.typeText("missing-note-empty-qa")
        XCTAssertTrue(app.staticTexts["没有找到相关笔记或标签"].waitForExistence(timeout: 5))
        checkResultInsets()
        keepScreenshot("搜索 · 无结果")
        let clear = app.buttons["清除搜索"]
        XCTAssertEqual(clear.frame.width, 44, accuracy: 1)
        XCTAssertEqual(clear.frame.height, 44, accuracy: 1)
        clear.tap()
        XCTAssertTrue(groups.firstMatch.waitForExistence(timeout: 5))
        query.tap()
        query.typeText(" Field note 17 ")
        let result = results.buttons["Field note 17"]
        XCTAssertTrue(groups.firstMatch.waitForNonExistence(timeout: 6))
        XCTAssertTrue(result.waitForExistence(timeout: 6))
        XCTAssertTrue(result.isSelected)
        checkResultInsets()
        XCTAssertEqual(result.frame.height, 44, accuracy: 0.5)
        XCTAssertEqual(result.frame.minX, results.frame.minX, accuracy: 0.5)
        XCTAssertEqual(result.frame.maxX, results.frame.maxX, accuracy: 0.5)
        XCTAssertEqual(result.frame.minY - results.frame.minY, 12, accuracy: 1)
        keepScreenshot("搜索 · 有结果")
        result.tap()
        XCTAssertTrue(app.textViews["editor-body"].waitForExistence(timeout: 5))
    }

    func testSearchAlignsTagAndNoteTitlesAndLabelsTagResults() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        try "#东京".write(to: folder.appendingPathComponent("东京拉面.md"), atomically: true, encoding: .utf8)
        try #"{"pinned":[],"icons":{"东京":"🗼"}}"#.write(to: folder.appendingPathComponent(".memocard/tag-preferences.json"), atomically: true, encoding: .utf8)
        launchToNavigation()
        app.buttons["tab-search"].tap()
        let query = app.textFields["搜索笔记或标签"]
        XCTAssertTrue(query.waitForExistence(timeout: 5))
        query.tap()
        query.typeText("东京")
        let results = app.scrollViews["search-results"]
        let tag = results.buttons["标签 东京"], note = results.buttons["东京拉面"]
        XCTAssertTrue(tag.waitForExistence(timeout: 8))
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        keepScreenshot("搜索 · 标签与内容")
        // The note's title is its only accessible child and inherits the button's full frame.
        XCTAssertEqual(tag.staticTexts["东京"].frame.minX - note.frame.minX, 12 + 16 + 8, accuracy: 0.5)
        XCTAssertEqual(tag.frame.maxX - tag.staticTexts["标签"].frame.maxX, 12, accuracy: 0.5)
        XCTAssertFalse(note.staticTexts["标签"].exists)
    }

    func testPhoneSearchScrollsNoteAndTagResults() throws {
        try XCTSkipUnless(phone, "Uses the iPhone search sheet.")
        launchToNavigation()
        try openRegisteredQAVault()
        app.buttons["tab-notes"].tap()
        for tags in [false, true] {
            if tags { selectPhoneDestination("tags") }
            app.buttons["tab-search"].tap()
            let results = app.scrollViews["search-results"]
            let first = results.buttons.firstMatch
            XCTAssertTrue(first.waitForExistence(timeout: 5))
            if app.keyboards.firstMatch.exists {
                app.buttons["收起键盘"].tap()
                XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
            }
            XCTAssertTrue(first.isSelected)
            XCTAssertEqual(first.label.hasPrefix("标签 "), tags)
            let row = results.buttons[first.label]
            let initial = row.frame
            XCTAssertEqual(initial.height, 44, accuracy: 0.5)
            XCTAssertEqual(initial.minX - app.frame.minX, 12, accuracy: 0.5)
            XCTAssertEqual(app.frame.maxX - initial.maxX, 12, accuracy: 0.5)
            keepScreenshot(tags ? "标签搜索 · 选中行" : "笔记搜索 · 选中行")
            results.swipeUp()
            XCTAssertTrue(results.exists)
            XCTAssertTrue(!row.exists || !row.isHittable || row.frame.minY < initial.minY - 8)
            app.buttons["退出搜索"].tap()
        }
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

    private func dismissFilterSheet(options: Bool = false) {
        let search = app.textFields[options ? "collection-filter-option-search" : "collection-filter-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        let top = app.coordinate(withNormalizedOffset: .zero)
        let handleY = options ? app.buttons["完成"].frame.minY - 4 : search.frame.midY - 31
        let handle = top.withOffset(CGVector(dx: app.frame.midX, dy: handleY))
        handle.press(forDuration: 0.12, thenDragTo: handle.withOffset(CGVector(dx: 0, dy: app.frame.height * 0.6)))
        XCTAssertTrue(search.waitForNonExistence(timeout: 5))
    }

    func testContentTypeKeepsTagAndRecoversFromEmptyResults() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        app.buttons["tab-search"].tap()
        let query = app.textFields["搜索笔记或标签"]
        query.tap()
        query.typeText("topic17")
        let tag = app.buttons["标签 topic17"]
        XCTAssertTrue(tag.waitForExistence(timeout: 6))
        tag.tap()
        let chip = app.buttons["图片"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        chip.tap()
        XCTAssertTrue(app.staticTexts["没有找到相关笔记"].waitForExistence(timeout: 5))
        XCTAssertTrue(chip.isSelected)
        app.buttons["筛选笔记"].tap()
        XCTAssertTrue(app.buttons["filter-edit-tags"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["filter-edit-types"].exists)
        XCTAssertFalse(app.buttons["filter-edit-features"].exists)
        dismissFilterSheet()
        app.buttons["查看所有笔记"].tap()
        XCTAssertTrue(app.buttons["全部类型"].isSelected)
        XCTAssertEqual(app.buttons["筛选笔记"].value as? String, "已选 0 项")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 ")).firstMatch.waitForExistence(timeout: 6))

        let filter = app.buttons["筛选笔记"]
        filter.tap()
        let filterSearch = app.textFields["collection-filter-search"]
        filterSearch.tap()
        filterSearch.typeText("topic17")
        let tagOption = app.buttons["filter-option-tag:topic17"]
        XCTAssertTrue(tagOption.waitForExistence(timeout: 5))
        tagOption.tap()
        let appliedTag = app.buttons["filter-edit-tags"]
        XCTAssertTrue(appliedTag.waitForExistence(timeout: 5))
        appliedTag.tap()
        XCTAssertTrue(app.navigationBars["标签"].buttons["完成"].isHittable)
        let tagSearch = app.textFields["collection-filter-option-search"]
        tagSearch.tap()
        tagSearch.typeText("topic17")
        XCTAssertTrue(tagOption.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "filter-option-tag:topic17").count, 1)
        XCTAssertTrue(tagOption.isSelected)
        let originalFrame = tagOption.frame
        tagOption.tap()
        XCTAssertFalse(tagOption.isSelected)
        XCTAssertEqual(tagOption.frame, originalFrame)
        tagOption.tap()
        XCTAssertTrue(tagOption.isSelected)
        XCTAssertEqual(tagOption.frame, originalFrame)
        app.buttons["完成"].tap()
        app.buttons["filter-category-features"].tap()
        app.buttons["filter-option-links"].tap()
        app.buttons["完成"].tap()
        dismissFilterSheet()
        XCTAssertEqual(filter.value as? String, "已选 2 项")
        filter.tap()
        app.buttons["filter-remove-features"].tap()
        XCTAssertTrue(app.buttons["filter-edit-tags"].exists)
        XCTAssertFalse(app.buttons["filter-remove-features"].exists)
        app.buttons["filter-remove-tags"].tap()
        XCTAssertFalse(app.buttons["filter-edit-tags"].exists)
        dismissFilterSheet()
        XCTAssertEqual(filter.value as? String, "已选 0 项")
    }

    func testPhoneContentTypeTabsAreIndependentOfFilters() throws {
        try XCTSkipUnless(phone, "Checks the iPhone content type tabs.")
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        try "手记正文".write(to: folder.appendingPathComponent("随笔.md"), atomically: true, encoding: .utf8)
        try "![照片](photo.jpg)".write(to: folder.appendingPathComponent("相册.md"), atomically: true, encoding: .utf8)
        launchToNavigation()
        app.buttons["tab-notes"].tap()
        let strip = app.segmentedControls.firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 6))
        let all = strip.buttons["全部类型"], text = strip.buttons["手记"], images = strip.buttons["图片"]
        let filter = app.navigationBars.buttons["筛选笔记"]
        let menu = app.navigationBars.buttons["页面操作"]
        let initialFrame = filter.frame
        XCTAssertTrue(all.isSelected)
        XCTAssertEqual(strip.frame.height, 36, accuracy: 0.5)
        XCTAssertEqual(all.frame.width, text.frame.width, accuracy: 1)
        XCTAssertEqual(text.frame.width, images.frame.width, accuracy: 1)
        XCTAssertEqual(strip.frame.minX, 12, accuracy: 0.5)
        XCTAssertEqual(app.frame.width - strip.frame.maxX, 12, accuracy: 0.5)
        XCTAssertEqual(menu.frame.midX - initialFrame.midX, 44, accuracy: 0.5)
        XCTAssertEqual(initialFrame.maxX, menu.frame.minX, accuracy: 0.5)
        XCTAssertEqual(initialFrame.midY, menu.frame.midY, accuracy: 1)
        XCTAssertLessThanOrEqual(initialFrame.maxY, strip.frame.minY)
        XCTAssertGreaterThanOrEqual(initialFrame.height, 44)
        let essay = app.buttons["打开 随笔"], album = app.buttons["打开 相册"]
        for (tab, showsEssay, showsAlbum) in [(text, true, false), (images, false, true), (all, true, true)] {
            tab.tap()
            XCTAssertTrue(tab.isSelected)
            XCTAssertTrue(essay.wait(for: \.exists, toEqual: showsEssay, timeout: 5))
            XCTAssertTrue(album.wait(for: \.exists, toEqual: showsAlbum, timeout: 5))
            XCTAssertEqual(filter.value as? String, "已选 0 项")
        }

        filter.tap()
        app.buttons["filter-category-features"].tap()
        let links = app.buttons["filter-option-links"]
        XCTAssertTrue(links.waitForExistence(timeout: 5))
        links.tap()
        app.buttons["完成"].tap()
        dismissFilterSheet()
        images.tap()
        XCTAssertTrue(images.isSelected)
        XCTAssertEqual(filter.value as? String, "已选 1 项")
        XCTAssertEqual(filter.frame, initialFrame)
        filter.tap()
        let appliedLink = app.buttons["filter-edit-features"]
        XCTAssertTrue(appliedLink.waitForExistence(timeout: 5))
        appliedLink.tap()
        XCTAssertTrue(links.isSelected)
        dismissFilterSheet(options: true)
        XCTAssertFalse(app.buttons["filter-edit-types"].exists)
        app.buttons["filter-remove-features"].tap()
        dismissFilterSheet()
        XCTAssertTrue(images.isSelected)
        XCTAssertEqual(filter.value as? String, "已选 0 项")

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "记录页内容类型"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testKnowledgeAttributionAndPropertyRoundTrip() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        defer { try? FileManager.default.removeItem(at: folder) }
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        let file = folder.appendingPathComponent("渡口.md")
        let marks = #"[{"kind":"example","quote":"试开夜航","source":"模型 A"},{"kind":"decision","quote":"保留访谈","source":"会议 A"},{"kind":"decision","quote":"旧稿","source":"旧会议"}]"#
        let header = String(decoding: try JSONEncoder().encode(marks), as: UTF8.self)
        let body = "试开夜航\n保留访谈\n#港湾 ![[photo.png]]"
        try "---\nmc_project: Bay\nmc_origins: \(header)\nforeign: {x: 1} # keep\n---\n\(body)"
            .write(to: file, atomically: true, encoding: .utf8)
        launchToNavigation()
        app.buttons["tab-notes"].tap()
        app.buttons["打开 渡口"].tap()
        app.buttons["查看属性"].tap()
        let project = app.buttons["property-value-property:mc_project"]
        XCTAssertTrue(project.waitForExistence(timeout: 8))
        XCTAssertEqual(project.label, "项目")
        XCTAssertEqual(project.value as? String, "Bay")
        let summary = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "假设示例 · 模型 A")).firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(summary.label.contains("本人确认的决定 · 会议 A"))
        XCTAssertTrue(summary.label.contains("原文变化或重复，待复核 · 旧会议"))
        keepScreenshot("knowledge-ios")
        project.tap()
        let value = app.descendants(matching: .any)["property-value"].firstMatch
        value.tap()
        value.typeText("X")
        app.buttons["保存"].tap()
        XCTAssertTrue(project.waitForExistence(timeout: 8))
        XCTAssertTrue((project.value as? String)?.contains("X") == true)
        let result = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(result.contains("mc_origins: " + header))
        XCTAssertTrue(result.contains("foreign: {x: 1} # keep"))
        XCTAssertTrue(result.hasSuffix(body))
    }

    func testLibraryChoicePropertiesAppearAndFilterNotes() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        let definitions = """
        {"stage":{"type":"select","options":[{"name":"Open","color":"blue"},{"name":"Done","color":"green"}]},
         "topics":{"type":"multiSelect","options":[{"name":"Design","color":"purple"},{"name":"Travel","color":"orange"}]}}
        """
        try definitions.write(to: folder.appendingPathComponent(".memocard/property-definitions.json"), atomically: true, encoding: .utf8)
        try #"{"property:stage":"进度"}"#.write(to: folder.appendingPathComponent(".memocard/property-labels.json"), atomically: true, encoding: .utf8)
        for (title, stage, topics) in [("Choice match", "Done", "[Design]"), ("Trip", "Open", "[Travel]"), ("Archive", "Done", "[]")] {
            try "---\nstage: \(stage)\ntopics: \(topics)\n---\n记录".write(
                to: folder.appendingPathComponent(title + ".md"), atomically: true, encoding: .utf8)
        }
        launchToNavigation()
        app.buttons["tab-notes"].tap()
        let filter = app.navigationBars.buttons["筛选笔记"]
        filter.tap()
        let stage = app.buttons["filter-category-property:stage"]
        XCTAssertTrue(stage.waitForExistence(timeout: 5))
        XCTAssertEqual(stage.label, "进度")
        stage.tap()
        XCTAssertTrue(app.navigationBars["进度"].buttons["完成"].waitForExistence(timeout: 5))
        let open = app.buttons["filter-option-choice:5:stage:Open"]
        let done = app.buttons["filter-option-choice:5:stage:Done"]
        open.tap()
        done.tap()
        XCTAssertTrue(open.isSelected && done.isSelected)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "单选属性可按多个值筛选"
        capture.lifetime = .keepAlways
        add(capture)
        app.buttons["完成"].tap()
        dismissFilterSheet()
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "library-note-"))
        XCTAssertTrue(cards.element(boundBy: 2).waitForExistence(timeout: 5))
        filter.tap()
        app.buttons["filter-edit-property:stage"].tap()
        XCTAssertTrue(open.isSelected && done.isSelected)
        let openFrame = open.frame, doneFrame = done.frame
        open.tap()
        XCTAssertFalse(open.isSelected)
        XCTAssertTrue(done.isSelected)
        XCTAssertEqual(open.frame, openFrame)
        XCTAssertEqual(done.frame, doneFrame)
        app.buttons["完成"].tap()
        XCTAssertEqual(app.buttons["filter-edit-property:stage"].value as? String, "Done")
        let search = app.textFields["collection-filter-search"]
        search.tap()
        search.typeText("Travel")
        app.buttons["filter-option-choice:6:topics:Travel"].tap()
        app.buttons["filter-edit-property:topics"].tap()
        app.buttons["filter-option-choice:6:topics:Design"].tap()
        XCTAssertTrue(app.buttons["filter-option-choice:6:topics:Travel"].isSelected)
        app.buttons["完成"].tap()
        let topics = app.buttons["filter-edit-property:topics"]
        XCTAssertTrue(topics.waitForExistence(timeout: 5))
        XCTAssertEqual(Set((topics.value as? String ?? "").components(separatedBy: "、")), ["Design", "Travel"])
        keepScreenshot("applied-library-choice-filters")
        dismissFilterSheet()
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(cards.count, 1)
        XCTAssertTrue(cards.firstMatch.label.contains("Choice match"))
        filter.tap()
        topics.tap()
        app.buttons["filter-option-choice:6:topics:Design"].tap()
        app.buttons["完成"].tap()
        XCTAssertEqual(topics.value as? String, "Travel")
        dismissFilterSheet()
        XCTAssertTrue(app.staticTexts["没有找到相关笔记"].waitForExistence(timeout: 5))
        filter.tap()
        app.buttons["filter-remove-property:topics"].tap()
        app.buttons["filter-remove-property:stage"].tap()
        dismissFilterSheet()
        XCTAssertTrue(cards.element(boundBy: 1).waitForExistence(timeout: 5))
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
                let typeTabs = app.segmentedControls.firstMatch.frame
                XCTAssertEqual(typeTabs.minX, left.minX, accuracy: 0.5)
                XCTAssertEqual(typeTabs.maxX, right.maxX, accuracy: 0.5)
                XCTAssertEqual(left.minY - typeTabs.maxY, 12, accuracy: 0.5)
                let shot = XCTAttachment(screenshot: app.screenshot())
                shot.name = "记录页筛选栏与卡片对齐"
                shot.lifetime = .keepAlways
                add(shot)
            }
        }
    }

    func testHomeAndNotesRestoreIndependentScrollPositions() throws {
        try checkTabScrollPositions(layout: "cards", adaptive: true)
    }

    func testReturningFromDetailKeepsLibraryReadingPosition() throws {
        try XCTSkipUnless(phone, "Uses the iPhone collection and detail navigation bars.")
        app.launchArguments = ["-ios.collection.layout", "cards", "-ios.collection.gridColumns", "2",
                               "-ios.collection.adaptiveGridHeight", "YES"]
        launchToNavigation()
        let collection = app.collectionViews["library-collection"]
        let cards = collection.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "library-note-"))
        let title = app.descendants(matching: .any)["editor-title"].firstMatch
        let barButtons = app.navigationBars.buttons
        XCTAssertTrue(cards.firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 8))

        func checkRoundTrip() throws {
            let card = try XCTUnwrap(cards.allElementsBoundByIndex.first {
                $0.isHittable && $0.frame.midY > app.frame.height * 0.28 && $0.frame.midY < app.frame.height * 0.75
            })
            let visible = cards.allElementsBoundByIndex.filter(\.isHittable).map { ($0.identifier, $0.frame) }
            card.tap()
            XCTAssertTrue(title.waitForExistence(timeout: 8))
            XCTAssertTrue(barButtons["页面操作"].isHittable)
            barButtons["返回"].tap()
            XCTAssertTrue(title.waitForNonExistence(timeout: 8))
            XCTAssertTrue(card.wait(for: \.isHittable, toEqual: true, timeout: 8))
            for (id, frame) in visible {
                let restored = cards.matching(identifier: id).firstMatch
                XCTAssertTrue(restored.exists, id)
                XCTAssertEqual(restored.frame.minY, frame.minY, accuracy: 2, id)
            }
        }

        try checkRoundTrip()
        collection.swipeUp(velocity: .slow)
        try checkRoundTrip()
        app.buttons["tab-notes"].tap()
        XCTAssertTrue(cards.firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 8))
        collection.swipeUp(velocity: .slow)
        try checkRoundTrip()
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

    func testAdaptiveWaterfallSpacingAfterFastScroll() throws {
        try XCTSkipUnless(phone, "Uses the iPhone two-column library.")
        app.launchArguments = ["-ios.collection.layout", "cards", "-ios.collection.gridColumns", "2",
                               "-ios.collection.adaptiveGridHeight", "YES"]
        launchToNavigation()
        app.buttons["tab-notes"].tap()
        let collection = app.collectionViews["library-collection"]
        let cards = collection.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "library-note-"))
        try XCTSkipUnless(cards.element(boundBy: 3).waitForExistence(timeout: 6), "Requires a populated library.")

        func visibleCards() throws -> [XCUIElementSnapshot] {
            func collect(_ node: XCUIElementSnapshot) -> [XCUIElementSnapshot] {
                if node.identifier.hasPrefix("library-note-") { return [node] }
                return node.children.flatMap(collect)
            }
            let snapshot = try collection.snapshot()
            return collect(snapshot).filter { $0.frame.intersects(snapshot.frame) }
        }
        func checkSpacing(_ visible: [XCUIElementSnapshot]) {
            for card in visible {
                XCTAssertLessThanOrEqual(card.frame.height, card.frame.width * 16 / 9 + 1, card.label)
            }
            let columns = Dictionary(grouping: visible) { $0.frame.midX.rounded() }
            XCTAssertEqual(columns.count, 2)
            var pairs = 0
            for column in columns.values {
                let ordered = column.sorted { $0.frame.minY < $1.frame.minY }
                for (upper, lower) in zip(ordered, ordered.dropFirst()) {
                    XCTAssertEqual(lower.frame.minY - upper.frame.maxY, 6, accuracy: 1, "\(upper.label) → \(lower.label)")
                    pairs += 1
                }
            }
            XCTAssertGreaterThan(pairs, 0)
        }
        let initial = try visibleCards()
        checkSpacing(initial)
        collection.swipeUp(velocity: .fast)
        let afterFling = try visibleCards()
        XCTAssertNotEqual(Set(initial.map(\.identifier)), Set(afterFling.map(\.identifier)))
        checkSpacing(afterFling)
        collection.swipeUp(velocity: .fast)
        checkSpacing(try visibleCards())
        collection.swipeDown(velocity: .fast)
        checkSpacing(try visibleCards())
    }

    func testAdaptiveWaterfallRepeatedSelections() throws {
        try XCTSkipUnless(phone, "Uses the iPhone tab bar and type strip.")
        app.launchArguments = ["-ios.collection.layout", "cards", "-ios.collection.gridColumns", "2",
                               "-ios.collection.adaptiveGridHeight", "YES"]
        launchToNavigation()
        let home = app.buttons["tab-home"], notes = app.buttons["tab-notes"]
        notes.tap()
        let all = app.buttons["全部类型"], images = app.buttons["图片"]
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

    func testForegroundRefreshKeepsLibraryReadingPosition() throws {
        try XCTSkipUnless(phone, "Uses the iPhone notes list.")
        app.launchArguments = ["-ios.collection.layout", "list"]
        launchToNavigation()
        app.buttons["tab-notes"].tap()
        let list = app.collectionViews["library-collection"]
        let rows = list.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "library-note-"))
        try XCTSkipUnless(rows.element(boundBy: 3).waitForExistence(timeout: 6), "Requires a populated QA library.")
        list.swipeUp(velocity: .slow)
        let row = try XCTUnwrap(rows.allElementsBoundByIndex.first {
            $0.isHittable && $0.frame.midY > app.frame.height * 0.3 && $0.frame.midY < app.frame.height * 0.7
        })
        let id = row.identifier, y = row.frame.minY
        XCUIDevice.shared.press(.home)
        app.activate()
        let restored = rows.matching(identifier: id).firstMatch
        XCTAssertTrue(restored.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertEqual(restored.frame.minY, y, accuracy: 2)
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
        let filter = collection.buttons["图片"]
        filter.tap()
        XCTAssertTrue(filter.isSelected)
        XCTAssertFalse(collection.buttons["home-mascot"].exists)
        XCTAssertTrue(notes.firstMatch.isHittable)
        try app.performAccessibilityAudit(for: [.trait, .sufficientElementDescription])
    }

    func testSingleColumnAdaptiveRestoresTabScrollPositions() throws {
        try checkTabScrollPositions(layout: "cards", adaptive: true, columns: 1)
    }

    func testSingleColumnAdaptsWithSavedFixedHeight() throws {
        try XCTSkipUnless(phone, "Uses the phone layout menu.")
        app.launchArguments = ["-ios.collection.layout", "cards", "-ios.collection.gridColumns", "1",
                               "-ios.collection.adaptiveGridHeight", "NO"]
        launchToNavigation()
        app.buttons["tab-notes"].tap()
        let cards = app.collectionViews["library-collection"].buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "library-note-"))
        try XCTSkipUnless(cards.firstMatch.waitForExistence(timeout: 8), "Requires a populated QA library.")
        let actions = app.navigationBars.buttons["页面操作"]
        let columns = app.buttons["网格列数"], size = app.buttons["尺寸"]
        let width = app.frame.width - 24
        func checkSingleColumn() {
            XCTAssertTrue(cards.allElementsBoundByIndex.contains {
                let frame = $0.frame
                return abs(frame.width - width) < 1 && frame.height > 0 && frame.height < width - 1
            }, "A short note should fit its content in one column.")
            actions.tap()
            XCTAssertTrue(columns.exists)
            XCTAssertFalse(size.exists)
        }
        checkSingleColumn()
        columns.tap()
        app.buttons["2"].tap()
        let square = cards.firstMatch.frame
        XCTAssertEqual(square.width, (width - 6) / 2, accuracy: 1)
        XCTAssertEqual(square.height, square.width, accuracy: 1)
        actions.tap()
        XCTAssertTrue(size.exists)
        columns.tap()
        app.buttons["1"].tap()
        checkSingleColumn()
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
        let images = app.buttons["图片"], all = app.buttons["全部类型"]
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
        try openRegisteredQAVault()
        let cards = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 "))
        try XCTSkipUnless(cards.element(boundBy: 2).waitForExistence(timeout: 6), "Requires the populated Native QA vault.")
        let oldCard = cards.firstMatch.label
        app.buttons["tab-notes"].tap()
        app.buttons["图片"].tap()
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
        XCTAssertGreaterThanOrEqual(photo.frame.height + 1, photo.frame.width * 9 / 16)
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
        for columns in ["1", "2"] {
            app.buttons["页面操作"].tap()
            app.buttons["网格列数"].tap()
            app.buttons[columns].tap()
        }
        app.terminate()
        launchToNavigation()
        XCTAssertGreaterThan(article.frame.height, article.frame.width + 20)
        selectSize("固定高度")
        for card in [photo, article, shortNote] {
            XCTAssertEqual(card.frame.height, card.frame.width, accuracy: 1)
        }
    }

    func testAdaptivePhotoCapsTheCoverRatioInTwoColumns() throws {
        try XCTSkipUnless(phone, "Compares the iPhone adaptive grids.")
        app.launchArguments = ["-ios.collection.layout", "cards", "-ios.collection.gridColumns", "2",
                               "-ios.collection.adaptiveGridHeight", "YES"]
        launchToNavigation()
        try openRegisteredQAVault()
        let photo = app.buttons.matching(NSPredicate(format: "value BEGINSWITH %@", "第 1 张图片")).firstMatch
        try XCTSkipUnless(photo.waitForExistence(timeout: 5), "Requires a gallery in the QA viewport.")
        let card = app.buttons[photo.identifier].firstMatch
        let two = card.frame
        let twoColumnPhoto = XCTAttachment(screenshot: card.screenshot())
        twoColumnPhoto.name = "Two-column photo"
        twoColumnPhoto.lifetime = .keepAlways
        add(twoColumnPhoto)
        app.buttons["页面操作"].tap()
        app.buttons["网格列数"].tap()
        app.buttons["1"].tap()
        let wide = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            card.exists && card.frame.width > two.width * 1.9
        }, object: card)
        XCTAssertEqual(XCTWaiter.wait(for: [wide], timeout: 5), .completed)
        let one = card.frame
        XCTAssertEqual(two.height, two.width * min(one.height / one.width, 16 / 9), accuracy: 1)
        let oneColumnPhoto = XCTAttachment(screenshot: card.screenshot())
        oneColumnPhoto.name = "Single-column photo"
        oneColumnPhoto.lifetime = .keepAlways
        add(oneColumnPhoto)
    }

    func testAdaptiveGalleryKeepsCoverHeightWhilePaging() throws {
        try XCTSkipUnless(phone, "Uses the two-column iPhone waterfall.")
        app.launchArguments = ["-ios.collection.layout", "cards", "-ios.collection.gridColumns", "2",
                               "-ios.collection.adaptiveGridHeight", "YES"]
        launchToNavigation()
        try openRegisteredQAVault()
        let gallery = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 大阪·梦洲岛")).firstMatch
        let followingCard = app.buttons["打开 内容块间距检查"]
        try XCTSkipUnless(gallery.waitForExistence(timeout: 5) && followingCard.exists, "Requires the mixed-aspect Osaka gallery in Native QA.")
        let initialFrame = gallery.frame
        let followingFrame = followingCard.frame
        let value = try XCTUnwrap(gallery.value as? String)
        let count = try XCTUnwrap(value.split(whereSeparator: { !$0.isNumber }).last.flatMap { Int($0) })
        // Start inside the photo, clear of the app's leading-edge sidebar gesture.
        let leading = gallery.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.5))
        let trailing = gallery.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5))
        let turns = [
            (leading, trailing, [count]), (trailing, leading, [1, 2, 3, 4]), (leading, trailing, [3, 2, 1])
        ]
        for (start, end, pages) in turns {
            for page in pages {
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
                let settled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "第 \(page) 张图片，共 \(count) 张"), object: gallery)
                XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 5), .completed)
                XCTAssertEqual(gallery.frame, initialFrame)
                XCTAssertEqual(followingCard.frame, followingFrame)
            }
        }
    }

    private func visibleTwoPhotoCard(_ value: String) throws -> XCUIElement {
        let matches = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND value == %@", "打开 ", value))
        let viewport = app.frame.insetBy(dx: 0, dy: 110)
        for _ in 0..<12 {
            for match in matches.allElementsBoundByIndex {
                let frame = match.frame
                guard !frame.isEmpty, viewport.contains(frame) else { continue }
                let card = app.buttons[match.identifier].firstMatch
                if card.isHittable { return card }
            }
            app.swipeUp()
        }
        throw XCTSkip("Requires a visible two-image card in Native QA.")
    }

    func testPhonePhotoCardUpdatesPageIndicatorOnSwipe() throws {
        try XCTSkipUnless(phone, "Checks the iPhone card carousel.")
        app.launchArguments = ["-ios.collection.layout", "cards", "-ios.collection.gridColumns", "1"]
        launchToNavigation()
        try openRegisteredQAVault()
        app.buttons["tab-notes"].tap()
        app.buttons["图片"].tap()

        let firstPage = "第 1 张图片，共 2 张"
        let secondPage = "第 2 张图片，共 2 张"
        let cover = try visibleTwoPhotoCard(firstPage)
        XCTAssertFalse(app.buttons[firstPage].exists)
        XCTAssertFalse(app.buttons[secondPage].exists)
        let start = cover.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5))
        let end = cover.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.6)
        XCTAssertEqual(cover.value as? String, firstPage)
        let swipes: [() -> Void] = [cover.swipeLeft, cover.swipeRight]
        for swipe in swipes {
            for page in [secondPage, firstPage] {
                swipe()
                let settled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", page), object: cover)
                XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 5), .completed)
            }
        }
        let initialY = cover.frame.minY
        let higher = cover.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.25))
        start.press(forDuration: 0.1, thenDragTo: higher, withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertLessThan(cover.frame.minY, initialY - 10)
        XCTAssertEqual(cover.value as? String, firstPage)
    }

    func testCopyPhotoFromShareSheetKeepsNoteUnchanged() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        let size = CGSize(width: 1300, height: 875)
        let image = UIGraphicsImageRenderer(size: size).pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.systemYellow.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 500, y: 275, width: 300, height: 300))
        }
        try image.write(to: folder.appendingPathComponent("Sunrise.png"))
        let file = folder.appendingPathComponent("Photo export QA.md")
        let body = "![](Sunrise.png)"
        try body.write(to: file, atomically: true, encoding: .utf8)
        launchToNavigation()
        let note = app.buttons["打开 Photo export QA"]
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        note.tap()
        let preview = app.buttons["预览图片"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        preview.tap()
        XCTAssertTrue(app.buttons["关闭图片"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["调整图片顺序"].exists)
        let more = app.buttons["更多图片操作"]
        XCTAssertTrue(more.waitForExistence(timeout: 4))
        keepScreenshot("single-photo-controls")
        more.tap()
        let copy = app.cells["复制"]
        XCTAssertTrue(copy.waitForExistence(timeout: 8))
        let pasteboard = UIPasteboard.general
        let initialCount = pasteboard.changeCount
        keepScreenshot("photo-export")
        copy.tap()
        XCTAssertTrue(copy.waitForNonExistence(timeout: 5))
        XCTAssertTrue(pasteboard.hasImages)
        XCTAssertNotEqual(initialCount, pasteboard.changeCount)
        XCTAssertTrue(app.buttons["关闭图片"].exists)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("Sunrise.png")), image)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), body)
    }

    private func chooseDeleteFromPhotoShareSheet() {
        let remove = app.cells["删除"]
        let save = app.cells["下载"]
        let copy = app.cells["复制"]
        XCTAssertTrue(copy.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(save.exists && remove.exists)
        if #available(iOS 26, *) {
            XCTAssertEqual(app.cells.matching(identifier: "actionGroupCell").firstMatch.label, "删除")
            XCTAssertLessThan(remove.frame.midX, save.frame.midX)
            XCTAssertLessThan(save.frame.midX, copy.frame.midX)
            XCTAssertEqual(remove.frame.midY, copy.frame.midY, accuracy: 2)
        }
        keepScreenshot("photo-share-actions")
        remove.tap()
        XCTAssertTrue(app.staticTexts["从这篇笔记中删除这张图片？"].waitForExistence(timeout: 5))
    }

    func testLongPressDeletesOnlySelectedPhotoFromNote() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        let asset = try XCTUnwrap(UIImage(systemName: "photo.fill")?.pngData())
        for name in ["one.png", "two.png"] { try asset.write(to: folder.appendingPathComponent(name)) }
        let file = folder.appendingPathComponent("Photo removal QA.md")
        // Imported Markdown can mix classic Mac and Windows line endings.
        let body = "保留🌿\r\r![](one.png)\r\r![](two.png)\r\n\r\n保留正文"
        try body.write(to: file, atomically: true, encoding: .utf8)
        func openNote() {
            launchToNavigation()
            let note = app.buttons["打开 Photo removal QA"]
            XCTAssertTrue(note.waitForExistence(timeout: 8))
            note.tap()
        }
        openNote()
        let preview = app.buttons["预览图片"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        preview.tap()
        XCTAssertTrue(app.staticTexts["full-screen-photo-page"].wait(for: \.label, toEqual: "1/2", timeout: 5))
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: 0.8)
        let remove = app.buttons["删除图片"]
        func checkBottomPanel(_ screenshot: String) {
            XCTAssertTrue(remove.waitForExistence(timeout: 4))
            let cancel = app.buttons["取消"]
            XCTAssertTrue(cancel.exists)
            XCTAssertGreaterThan(remove.frame.midY, app.frame.minY + app.frame.height * 0.65)
            XCTAssertGreaterThan(cancel.frame.midY, remove.frame.maxY)
            let prompt = app.staticTexts["从这篇笔记中删除这张图片？"]
            XCTAssertTrue(prompt.exists)
            XCTAssertEqual(prompt.frame.midX, app.frame.midX, accuracy: 3)
            keepScreenshot(screenshot)
        }
        chooseDeleteFromPhotoShareSheet()
        checkBottomPanel("full-screen-photo-delete-actions")
        app.buttons["取消"].tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 4))
        XCTAssertTrue(app.buttons["关闭图片"].exists)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), body)
        app.swipeLeft()
        XCTAssertTrue(app.staticTexts["full-screen-photo-page"].wait(for: \.label, toEqual: "2/2", timeout: 5))
        let sort = app.buttons["调整图片顺序"]
        let more = app.buttons["更多图片操作"]
        XCTAssertTrue(sort.isHittable && more.isHittable)
        XCTAssertEqual(sort.frame.maxX, more.frame.minX, accuracy: 1)
        XCTAssertEqual(sort.frame.midY, more.frame.midY, accuracy: 1)
        keepScreenshot("multi-photo-controls")
        more.tap()
        chooseDeleteFromPhotoShareSheet()
        remove.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["full-screen-photo-page"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["关闭图片"].exists)
        app.terminate()
        openNote()
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        let remaining = try String(contentsOf: file, encoding: .utf8)
        XCTAssertEqual(remaining, "保留🌿\r\r![](one.png)\r\n\r\n保留正文")
        preview.press(forDuration: 0.8)
        chooseDeleteFromPhotoShareSheet()
        checkBottomPanel("detail-photo-delete-actions")
        remove.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 4))
        XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "保留🌿\r\n\r\n保留正文")
        for name in ["one.png", "two.png"] { XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(name)), asset) }
    }

    func testDeletingAnInlineOccurrenceKeepsItsNeighborOpen() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        try XCTUnwrap(UIImage(systemName: "photo.fill")?.pngData()).write(to: folder.appendingPathComponent("repeat.png"))
        let source = """
        ---
        "memocard:contentTypeOverride": "memocard:text"
        ---
        <figure><img src="repeat.png" data-image-caption="第一处"><img src="repeat.png" data-image-caption="第二处"></figure>

        相同的附件还出现在这里。

        ![](repeat.png)
        """
        let file = folder.appendingPathComponent("Inline removal QA.md")
        try source.write(to: file, atomically: true, encoding: .utf8)
        launchToNavigation()
        let note = app.buttons["打开 Inline removal QA"]
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        note.tap()
        let first = app.buttons.matching(NSPredicate(format: "label == %@ AND value == %@", "预览图片", "第 1 张图片，共 2 张")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap()
        XCTAssertTrue(app.buttons["关闭图片"].waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.8)
        chooseDeleteFromPhotoShareSheet()
        let remove = app.buttons["删除图片"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        XCTAssertTrue(app.staticTexts["full-screen-photo-page"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["第二处"].firstMatch.exists)
        XCTAssertTrue(app.buttons["关闭图片"].exists)
        app.buttons["关闭图片"].tap()
        let saved = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(saved.contains("第一处"))
        XCTAssertTrue(saved.contains(#"<figure><img src="repeat.png" data-image-caption="第二处"></figure>"#))
        XCTAssertTrue(saved.contains("![](repeat.png)"))
    }

    func testDraggingDetailPhotoMovesItWithoutOpeningDeleteMenu() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 60)).pngData { context in
            UIColor.systemOrange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 240, height: 60))
        }
        try image.write(to: folder.appendingPathComponent("banner.png"))
        let file = folder.appendingPathComponent("Photo drag QA.md")
        try "---\n\"memocard:contentTypeOverride\": \"memocard:text\"\n---\n移动到这段上方\n\n![](banner.png)"
            .write(to: file, atomically: true, encoding: .utf8)
        launchToNavigation()
        let note = app.buttons["打开 Photo drag QA"]
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        note.tap()
        let photo = app.buttons["预览图片"].firstMatch
        let text = app.textViews.matching(NSPredicate(format: "value == %@", "移动到这段上方")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)).press(forDuration: 0.8,
            thenDragTo: text.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.15)),
            withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertFalse(app.buttons["删除图片"].exists)
        XCTAssertFalse(app.cells["复制"].exists)
        XCTAssertLessThan(photo.frame.midY, text.frame.midY)
        app.buttons["返回"].tap()
        XCTAssertTrue(note.waitForExistence(timeout: 6))
        let saved = try String(contentsOf: file, encoding: .utf8)
        XCTAssertLessThan(try XCTUnwrap(saved.range(of: "banner.png")).lowerBound,
                          try XCTUnwrap(saved.range(of: "移动到这段上方")).lowerBound)
    }

    func testPhotoOrderDragsCancelsSavesAndReopens() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        let captions = ["早餐", "街角", "公园", "日落"]
        let body = try captions.enumerated().map { index, caption in
            let url = folder.appendingPathComponent("p\(index).png")
            try XCTUnwrap(UIImage(systemName: "\(index + 1).circle.fill")?.pngData()).write(to: url)
            return "<img src=\"p\(index).png\" data-image-caption=\"\(caption)\">"
        }.joined(separator: "\n\n")
        let file = folder.appendingPathComponent("Photo order QA.md")
        try body.write(to: file, atomically: true, encoding: .utf8)
        let sort = app.buttons["调整图片顺序"]
        let count = app.staticTexts["full-screen-photo-page"]
        let note = app.buttons["打开 Photo order QA"]

        func openPreview() {
            launchToNavigation()
            XCTAssertTrue(note.waitForExistence(timeout: 10))
            note.tap()
            let photo = app.buttons["预览图片"].firstMatch
            XCTAssertTrue(photo.waitForExistence(timeout: 5))
            photo.tap()
            XCTAssertTrue(count.wait(for: \.label, toEqual: "1/4", timeout: 5))
        }
        func moveFirstToLast() {
            let sortHeight = sort.frame.height
            sort.tap()
            let first = app.descendants(matching: .any)["photo-order-item-0"].firstMatch
            let last = app.descendants(matching: .any)["photo-order-item-3"].firstMatch
            XCTAssertTrue(last.waitForExistence(timeout: 5))
            for button in [app.buttons["取消"], app.buttons["完成"]] {
                XCTAssertEqual(button.frame.height, sortHeight, accuracy: 1)
                XCTAssertEqual(button.frame.width, 44, accuracy: 1)
            }
            XCTAssertEqual(first.frame.minX, last.frame.minX, accuracy: 1)
            let center = CGVector(dx: 0.5, dy: 0.5)
            first.coordinate(withNormalizedOffset: center).press(forDuration: 0.8,
                thenDragTo: last.coordinate(withNormalizedOffset: center), withVelocity: .slow, thenHoldForDuration: 0.35)
            XCTAssertTrue(first.wait(for: \.label, toEqual: "第 4 张图片，共 4 张", timeout: 5))
        }

        openPreview()
        moveFirstToLast()
        app.buttons["取消"].tap()
        XCTAssertTrue(count.wait(for: \.label, toEqual: "1/4", timeout: 5))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), body)
        moveFirstToLast()
        app.buttons["完成"].tap()
        XCTAssertTrue(count.wait(for: \.label, toEqual: "4/4", timeout: 5))
        XCTAssertTrue(app.staticTexts["早餐"].firstMatch.exists)
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).hasSuffix(body))
        app.terminate()
        openPreview()
        XCTAssertTrue(app.staticTexts["街角"].firstMatch.waitForExistence(timeout: 5))
    }

    func testInlinePhotoOrderKeepsRepeatedImagesAndCaptionsTogether() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        try XCTUnwrap(UIImage(systemName: "photo.fill")?.pngData()).write(to: folder.appendingPathComponent("repeat.png"))
        let source = """
        ---
        "memocard:contentTypeOverride": "memocard:text"
        ---
        <figure><img src="repeat.png" data-image-caption="第一处"><img src="repeat.png" data-image-caption="第二处"></figure>

        另一组

        ![](repeat.png)
        """
        let file = folder.appendingPathComponent("Inline order QA.md")
        try source.write(to: file, atomically: true, encoding: .utf8)
        launchToNavigation()
        let note = app.buttons["打开 Inline order QA"]
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        note.tap()
        let gallery = app.buttons.matching(NSPredicate(format: "label == %@ AND value == %@", "预览图片", "第 1 张图片，共 2 张")).firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout: 5))
        let nextPhoto = app.buttons.matching(NSPredicate(format: "label == %@ AND value == %@", "预览图片", "第 2 张图片，共 2 张")).firstMatch
        XCTAssertTrue(nextPhoto.exists)
        XCTAssertLessThanOrEqual(gallery.frame.maxY, nextPhoto.frame.minY)
        XCTAssertLessThan(app.staticTexts["第一处"].frame.midY, app.staticTexts["第二处"].frame.midY)
        gallery.tap()
        app.buttons["调整图片顺序"].tap()
        let first = app.descendants(matching: .any)["photo-order-item-0"].firstMatch
        let second = app.descendants(matching: .any)["photo-order-item-1"].firstMatch
        let center = CGVector(dx: 0.5, dy: 0.5)
        first.coordinate(withNormalizedOffset: center).press(forDuration: 0.8,
            thenDragTo: second.coordinate(withNormalizedOffset: center), withVelocity: .slow, thenHoldForDuration: 0.35)
        app.buttons["完成"].tap()
        XCTAssertTrue(app.staticTexts["full-screen-photo-page"].wait(for: \.label, toEqual: "2/2", timeout: 5))
        XCTAssertTrue(app.staticTexts["第一处"].firstMatch.exists)
        app.swipeRight()
        XCTAssertTrue(app.staticTexts["第二处"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["关闭图片"].tap()
        let single = app.buttons.matching(NSPredicate(format: "label == %@ AND (value == nil OR value == %@)", "预览图片", "")).firstMatch
        XCTAssertTrue(single.waitForExistence(timeout: 3))
        single.tap()
        XCTAssertTrue(app.buttons["关闭图片"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["调整图片顺序"].exists)
        let info = app.buttons["照片信息"]
        XCTAssertEqual(info.frame.midY, app.buttons["关闭图片"].frame.midY, accuracy: 2)
        info.tap()
        XCTAssertTrue(app.staticTexts["repeat"].waitForExistence(timeout: 5))
        app.navigationBars["照片信息"].buttons["完成"].tap()
        XCTAssertTrue(app.buttons["关闭图片"].waitForExistence(timeout: 3))
    }

    func testPickingTwoPhotosInJournalKeepsSeparateRowsAfterReopening() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        let file = folder.appendingPathComponent("Journal photos.md")
        try "---\n\"memocard:contentTypeOverride\": \"memocard:text\"\n---\nText".write(to: file, atomically: true, encoding: .utf8)
        launchToNavigation()
        let note = app.buttons["打开 Journal photos"]
        note.tap()
        let body = app.textViews["editor-body"].firstMatch
        body.tap()
        app.buttons["editor-format-添加图片"].tap()
        pickPhotos(count: 2)
        let stored = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (try? String(contentsOf: file, encoding: .utf8).components(separatedBy: "![](").count) == 3
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [stored], timeout: 20), .completed)
        app.terminate()
        launchToNavigation()
        note.tap()
        // The system picker can return a Live Photo, which exposes a playback image.
        let previews = app.descendants(matching: .any).matching(NSPredicate(
            format: "(elementType == %d AND label == %@) OR identifier == %@",
            XCUIElement.ElementType.button.rawValue, "预览图片", "live-photo-player"))
        XCTAssertTrue(previews.element(boundBy: 1).waitForExistence(timeout: 8))
        XCTAssertEqual(previews.count, 2)
        XCTAssertLessThanOrEqual(previews.element(boundBy: 0).frame.maxY, previews.element(boundBy: 1).frame.minY)
    }

    func testTallWallpaperClosesToItsCroppedGalleryPage() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 1200, height: 2400)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        for i in 1...5 {
            let wallpaper = renderer.pngData { context in
                UIColor(red: 0.1, green: 0.55, blue: 0.85, alpha: 1).setFill()
                context.fill(CGRect(origin: .zero, size: size))
                (i == 1 ? UIColor.yellow : UIColor.magenta).setFill()
                context.fill(CGRect(x: 200, y: 700, width: 800, height: 250))
            }
            try wallpaper.write(to: folder.appendingPathComponent("wall\(i).png"))
        }
        try (1...5).map { "![](wall\($0).png)" }.joined(separator: "\n\n")
            .write(to: folder.appendingPathComponent("Wallpapers.md"), atomically: true, encoding: .utf8)
        launchToNavigation()
        app.buttons["打开 Wallpapers"].tap()
        let preview = app.buttons["预览图片"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        let source = preview.frame
        for index in 1...2 {
            preview.tap()
            let count = app.staticTexts["full-screen-photo-page"]
            XCTAssertTrue(count.wait(for: \.label, toEqual: "1/5", timeout: 5))
            let close = app.buttons["关闭图片"]
            if index == 1 { close.tap() } else {
                let page = app.descendants(matching: .any)["第 1 张图片，共 5 张"].firstMatch
                page.swipeLeft()
                XCTAssertTrue(count.wait(for: \.label, toEqual: "2/5", timeout: 5))
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            }
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
            XCTAssertEqual(preview.value as? String, "第 \(index) 张图片，共 5 张")
            XCTAssertEqual(preview.frame, source)
            let pixels = try XCTUnwrap(preview.screenshot().image.cgImage)
            let marker = try rgb(in: pixels, at: CGPoint(x: pixels.width / 2, y: pixels.height / 3))
            XCTAssertGreaterThan(marker[0], 220)
            XCTAssertEqual(Int(marker[1]), index == 1 ? 255 : 0, accuracy: 15)
            XCTAssertEqual(Int(marker[2]), index == 1 ? 0 : 255, accuracy: 15)
        }

        let close = app.buttons["关闭图片"]
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        for _ in 0..<3 {
            preview.tap()
            XCTAssertTrue(close.waitForExistence(timeout: 3))
            // The second tap interrupts the close while the image is still on its way back.
            center.doubleTap()
            XCTAssertEqual(app.staticTexts["full-screen-photo-page"].label, "2/5")
            center.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 3))
            XCTAssertEqual(preview.value as? String, "第 2 张图片，共 5 张")
            XCTAssertEqual(preview.frame, source)
        }
    }

    func testPhotoRecoveryStartsOnlyOnRequestAndSkipsEmptyLibrary() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        launchToNavigation()
        if phone { selectPhoneDestination("settings") }
        else {
            app.buttons["笔记库菜单"].tap()
            let settings = app.buttons["设置"]
            XCTAssertTrue(settings.wait(for: \.isHittable, toEqual: true, timeout: 5))
            settings.tap()
            XCTAssertTrue(app.scrollViews["settings-form"].waitForExistence(timeout: 5))
        }
        let entry = app.buttons["settings-photo-recovery"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        let start = app.buttons["photo-recovery-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["重新扫描"].exists)
        keepScreenshot("photo-recovery-start")
        start.tap()
        XCTAssertTrue(app.staticTexts["没有找到需要补全的照片"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["重新扫描"].exists)
    }

    func testPhotoInfoFollowsThemeChanges() throws {
        try XCTSkipUnless(phone, "Uses the iPhone settings and notes tabs.")
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id, layout: "cards")
        try XCTUnwrap(UIImage(systemName: "globe")?.pngData()).write(to: folder.appendingPathComponent("globe.png"))
        try "![](globe.png)".write(to: folder.appendingPathComponent("Theme Photo.md"), atomically: true, encoding: .utf8)
        launchToNavigation()
        var previous: [[UInt8]]?
        for (mode, style) in [("深色", ""), ("浅色", "经典"), ("浅色", "轻简")] {
            selectPhoneDestination("settings")
            app.buttons["settings-theme"].tap()
            app.buttons[mode].tap()
            if !style.isEmpty {
                app.buttons["settings-interfaceTheme"].tap()
                app.buttons[style].tap()
            }
            app.buttons["tab-notes"].tap()
            app.buttons["筛选笔记"].tap()
            let reference = try surfaces(at: app.buttons["filter-category-features"], name: mode + style + "-filter")
            XCTAssertNotEqual(reference, previous)
            previous = reference
            dismissFilterSheet()
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 Theme Photo")).firstMatch.tap()
            app.buttons["预览图片"].firstMatch.tap()
            app.buttons["照片信息"].tap()
            let identity = app.descendants(matching: .any)["photo-info-identity"].firstMatch
            XCTAssertEqual(try surfaces(at: identity, name: mode + style + "-photo"), reference)
            app.navigationBars["照片信息"].buttons["完成"].tap()
            app.buttons["关闭图片"].tap()
            app.buttons["返回"].tap()
        }
    }

    func testRapidTapsOutsidePhotoInfoOnlyDismissTheSheet() throws {
        try XCTSkipUnless(phone, "The medium sheet leaves the upper part of the photo exposed on iPhone.")
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        let size = CGSize(width: 400, height: 600)
        let image = UIGraphicsImageRenderer(size: size).pngData { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.magenta.setFill()
            context.fill(CGRect(x: 40, y: 140, width: 320, height: 80))
        }
        try image.write(to: folder.appendingPathComponent("portrait.png"))
        try "![](portrait.png)".write(to: folder.appendingPathComponent("Portrait.md"), atomically: true, encoding: .utf8)
        launchToNavigation()
        app.buttons["打开 Portrait"].tap()
        let preview = app.buttons["预览图片"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        let source = preview.frame
        preview.tap()
        let info = app.buttons["照片信息"]
        let done = app.navigationBars["照片信息"].buttons["完成"]
        let marker = CGVector(dx: 0.5, dy: 0.35)
        let photo = app.coordinate(withNormalizedOffset: marker)
        func checkDismissal(_ tapOutside: () -> Void) throws {
            XCTAssertTrue(info.wait(for: \.isHittable, toEqual: true, timeout: 5))
            info.tap()
            XCTAssertTrue(done.waitForExistence(timeout: 5))
            tapOutside()
            XCTAssertTrue(done.waitForNonExistence(timeout: 3))
            XCTAssertTrue(app.buttons["关闭图片"].wait(for: \.isHittable, toEqual: true, timeout: 3))
            let pixels = try XCTUnwrap(app.screenshot().image.cgImage)
            let point = CGPoint(x: CGFloat(pixels.width) * marker.dx, y: CGFloat(pixels.height) * marker.dy)
            let color = try rgb(in: pixels, at: point)
            XCTAssertGreaterThan(color[0], 220)
            XCTAssertLessThan(color[1], 30)
            XCTAssertGreaterThan(color[2], 220)
        }
        try checkDismissal(photo.tap)
        for _ in 0..<3 { try checkDismissal(photo.doubleTap) }
        photo.tap()
        XCTAssertTrue(info.waitForNonExistence(timeout: 3))
        XCTAssertTrue(preview.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(preview.frame, source)
    }

    func testPhotoInfoFollowsTheVisibleAttachment() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id, layout: "cards") + ["-ios.collection.gridColumns", "2"]
        let assets = folder.appendingPathComponent("assets")
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: false)
        let config = UIImage.SymbolConfiguration(pointSize: 160)
        let globe = UIImage(systemName: "globe", withConfiguration: config)
        try XCTUnwrap(globe?.withTintColor(.systemOrange).pngData()).write(to: assets.appendingPathComponent("globe.png"))
        let sun = try XCTUnwrap(UIImage(systemName: "sun.max.fill", withConfiguration: config))
        let image = UIGraphicsImageRenderer(size: sun.size).image { _ in sun.withTintColor(.systemOrange).draw(at: .zero) }
        let url = assets.appendingPathComponent("sun.max.fill.jpg")
        let output = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(output, try XCTUnwrap(image.cgImage), [
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "RICOH GR IIIx HDF"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:13 09:44:00",
                                            kCGImagePropertyExifISOSpeedRatings: [250], kCGImagePropertyExifFNumber: 2.8,
                                            kCGImagePropertyExifFocalLength: 26.1, kCGImagePropertyExifFocalLenIn35mmFilm: 40,
                                            kCGImagePropertyExifExposureBiasValue: 0.3, kCGImagePropertyExifExposureTime: 0.025]
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(output))
        let note = folder.appendingPathComponent("Photo Info.md")
        let body = "![](assets/globe.png)\n\n![](assets/sun.max.fill.jpg)"
        try body.write(to: note, atomically: true, encoding: .utf8)
        launchToNavigation()
        var filterColors: [[UInt8]]?
        if phone {
            app.buttons["tab-notes"].tap()
            app.buttons["筛选笔记"].tap()
            filterColors = try surfaces(at: app.buttons["filter-category-features"], name: "photo-filter-reference")
            dismissFilterSheet()
        }
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 Photo Info")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 6))
        card.tap()
        let preview = app.buttons["预览图片"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 6))
        preview.tap()
        let toggle = app.buttons["照片信息"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let sort = app.buttons["调整图片顺序"]
        XCTAssertTrue(sort.waitForExistence(timeout: 3))
        XCTAssertEqual(toggle.frame.midY, sort.frame.midY, accuracy: 1)
        XCTAssertLessThanOrEqual(toggle.frame.maxX, sort.frame.minX + 1)
        XCTAssertGreaterThan(toggle.frame.minX, app.staticTexts["full-screen-photo-page"].frame.maxX)
        XCTAssertFalse(app.staticTexts["globe"].exists)
        let first = app.descendants(matching: .any)["第 1 张图片，共 2 张"].firstMatch
        let originalFrame = first.frame
        toggle.tap()
        let closeInfo = app.navigationBars["照片信息"].buttons["完成"]
        XCTAssertTrue(closeInfo.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["globe"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["这张照片没有可读取的拍摄信息。"].exists)
        XCTAssertFalse(app.buttons["photo-info-map"].exists)
        XCTAssertEqual(app.buttons["photo-recovery-picker"].label, "补全照片信息")
        if let filterColors {
            let identity = app.descendants(matching: .any)["photo-info-identity"].firstMatch
            XCTAssertEqual(try surfaces(at: identity, name: "photo-info-file"), filterColors)
        }
        closeInfo.tap()
        XCTAssertTrue(closeInfo.waitForNonExistence(timeout: 3))
        XCTAssertEqual(first.frame, originalFrame)
        first.swipeLeft()
        XCTAssertTrue(app.staticTexts["full-screen-photo-page"].wait(for: \.label, toEqual: "2/2", timeout: 3))
        toggle.tap()
        XCTAssertTrue(app.staticTexts["sun.max.fill"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["globe"].exists)
        XCTAssertTrue(app.staticTexts["RICOH GR IIIx HDF"].exists)
        XCTAssertTrue(app.staticTexts["ISO 250"].exists)
        keepScreenshot("photo-info-exposure")
        XCTAssertFalse(app.buttons["photo-recovery-picker"].exists)
        closeInfo.tap()
        XCTAssertTrue(app.staticTexts["sun.max.fill"].waitForNonExistence(timeout: 3))
        let second = app.descendants(matching: .any)["第 2 张图片，共 2 张"].firstMatch
        second.swipeUp()
        XCTAssertTrue(app.staticTexts["sun.max.fill"].waitForExistence(timeout: 3))
        let bar = app.navigationBars["照片信息"]
        let start = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.96))
        start.press(forDuration: 0.1, thenDragTo: bottom, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(app.staticTexts["sun.max.fill"].waitForNonExistence(timeout: 3))
        app.buttons["关闭图片"].tap()
        XCTAssertTrue(toggle.waitForNonExistence(timeout: 5))
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), body)
    }

    func testPhotoMapOpensTheCaptureLocationInMaps() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        let file = folder.appendingPathComponent("Harbour.jpg")
        let output = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, "public.jpeg" as CFString, 1, nil))
        let icon = try XCTUnwrap(UIImage(systemName: "sailboat.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 120)))
        let image = UIGraphicsImageRenderer(size: icon.size).image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(origin: .zero, size: icon.size))
            icon.withTintColor(.white).draw(at: .zero)
        }
        CGImageDestinationAddImage(output, try XCTUnwrap(image.cgImage), [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 33.8568, kCGImagePropertyGPSLatitudeRef: "S",
                                           kCGImagePropertyGPSLongitude: 151.2153, kCGImagePropertyGPSLongitudeRef: "E"],
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCSubLocation: "Sydney Opera House", kCGImagePropertyIPTCCity: "Sydney"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "iPhone 16 Pro"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:12 15:44:11",
                                            kCGImagePropertyExifISOSpeedRatings: [800], kCGImagePropertyExifFNumber: 1.78,
                                            kCGImagePropertyExifFocalLenIn35mmFilm: 24, kCGImagePropertyExifExposureTime: 0.017]
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(output))
        try "![](Harbour.jpg)".write(to: folder.appendingPathComponent("Harbour.md"), atomically: true, encoding: .utf8)
        launchToNavigation()
        app.buttons["打开 Harbour"].tap()
        let preview = app.buttons["预览图片"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        preview.tap()
        app.buttons["照片信息"].tap()
        let map = app.buttons["photo-info-map"]
        XCTAssertTrue(map.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertEqual(map.label, "Sydney Opera House, Sydney")
        XCTAssertFalse(app.buttons["加载地图"].exists)
        XCTAssertGreaterThan(map.frame.height, 160)
        XCTAssertLessThanOrEqual(map.frame.maxY, app.frame.maxY)
        let copyButton = app.buttons["photo-info-copy"]
        XCTAssertTrue(copyButton.isHittable)
        XCTAssertGreaterThanOrEqual(copyButton.frame.width, 44)
        XCTAssertGreaterThanOrEqual(copyButton.frame.height, 44)
        keepScreenshot("photo-info-map")
        copyButton.tap()
        XCTAssertTrue(copyButton.wait(for: \.label, toEqual: "已复制坐标", timeout: 2))
        let maps = XCUIApplication(bundleIdentifier: "com.apple.Maps")
        for y in [0.35, 0.9] {
            map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)).tap()
            XCTAssertTrue(maps.wait(for: .runningForeground, timeout: 10))
            app.activate()
            XCTAssertTrue(map.wait(for: \.isHittable, toEqual: true, timeout: 5))
        }
        map.press(forDuration: 0.8)
        let copy = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND identifier != %@", "复制坐标", "photo-info-copy")).firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 3))
        copy.tap()
        XCTAssertTrue(copy.waitForNonExistence(timeout: 3))
    }

    func testCompletedPhotoRecoveryKeepsUndoAndRestoresPickerAfterUndo() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        let path = "globe.png"
        let image = try XCTUnwrap(UIImage(systemName: "globe")?.pngData())
        try image.write(to: folder.appendingPathComponent(path))
        try "![](\(path))".write(to: folder.appendingPathComponent("Recovered.md"), atomically: true, encoding: .utf8)
        func digest(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        let fields: [String: Any] = ["capturedAt": "2026:12:12 15:44:11", "model": "iPhone 16 Pro",
                                     "iso": 800, "seconds": 0.017, "aperture": 1.78, "equivalent": 24,
                                     "latitude": 48.8584, "longitude": 2.2945]
        let record = try JSONSerialization.data(withJSONObject: ["version": 1, "digest": digest(image), "fields": fields])
        try record.write(to: folder.appendingPathComponent(".memocard/photo-info-\(digest(Data(path.utf8))).json"))
        launchToNavigation()
        app.buttons["打开 Recovered"].tap()
        let preview = app.buttons["预览图片"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        preview.tap()
        app.buttons["照片信息"].tap()
        let picker = app.buttons["photo-recovery-picker"]
        let map = app.buttons["photo-info-map"]
        XCTAssertTrue(map.waitForExistence(timeout: 5))
        // The recovery section can start below the map in a compact sheet.
        if !app.buttons["撤销补全"].isHittable {
            let bar = app.navigationBars["照片信息"]
            let start = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
            let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08))
            start.press(forDuration: 0.1, thenDragTo: top, withVelocity: .fast, thenHoldForDuration: 0)
        }
        XCTAssertTrue(app.buttons["撤销补全"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(app.staticTexts["已从系统相册补全"].waitForExistence(timeout: 5))
        XCTAssertFalse(picker.exists)
        keepScreenshot("photo-info-recovered")
        app.buttons["撤销补全"].tap()
        app.alerts.buttons["撤销补全"].tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertFalse(map.exists)
        XCTAssertFalse(app.buttons["撤销补全"].exists)
        XCTAssertFalse(app.staticTexts["已从系统相册补全"].exists)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(path)), image)
    }

    func testDetailGalleryPinchAndPan() throws {
        try XCTSkipUnless(phone, "Uses the iPhone photo gallery.")
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id, layout: "cards") + ["-ios.collection.gridColumns", "2"]
        let assets = folder.appendingPathComponent("assets")
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: false)
        let names = ["globe", "sun.max.fill"]
        for name in names {
            let image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 160))
            try XCTUnwrap(image?.withTintColor(.systemOrange).pngData()).write(to: assets.appendingPathComponent(name + ".png"))
        }
        let images = names.map { "![](assets/\($0).png)" }.joined(separator: "\n\n")
        try (images + String(repeating: "\n\n图集正文", count: 40))
            .write(to: folder.appendingPathComponent("Pinch QA.md"), atomically: true, encoding: .utf8)
        launchToNavigation()
        app.buttons["tab-notes"].tap()
        let first = "第 1 张图片，共 2 张"
        let second = "第 2 张图片，共 2 张"
        try visibleTwoPhotoCard(first).tap()
        let preview = app.buttons["预览图片"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        let originalFrame = preview.frame

        func zoomAndPan(_ photo: XCUIElement) {
            let initial = photo.screenshot().pngRepresentation
            photo.pinch(withScale: 2.5, velocity: 2)
            let zoomed = photo.screenshot().pngRepresentation
            XCTAssertNotEqual(initial, zoomed, "Pinching should visibly enlarge the photo.")
            let middle = photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let upperRight = photo.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.35))
            middle.press(forDuration: 0.05, thenDragTo: upperRight)
            XCTAssertNotEqual(zoomed, photo.screenshot().pngRepresentation, "Dragging should move the enlarged image.")
            photo.swipeLeft()
            XCTAssertTrue(photo.exists)
            XCTAssertTrue(photo.label == first || photo.value as? String == first)
            photo.pinch(withScale: 0.25, velocity: -3)
        }

        preview.pinch(withScale: 2.5, velocity: 0.8)
        XCTAssertFalse(app.buttons["关闭图片"].exists)
        XCTAssertEqual(preview.frame.minY, originalFrame.minY, accuracy: 1)
        XCTAssertEqual(preview.value as? String, first)
        preview.swipeLeft()
        let didPage = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", second), object: preview)
        XCTAssertEqual(XCTWaiter.wait(for: [didPage], timeout: 5), .completed)
        preview.pinch(withScale: 1.6, velocity: 0.8)
        XCTAssertEqual(preview.frame, originalFrame)
        preview.tap()
        let fullSecond = app.descendants(matching: .any)[second].firstMatch
        XCTAssertTrue(fullSecond.waitForExistence(timeout: 5))
        let close = app.buttons["关闭图片"]
        let count = app.staticTexts["full-screen-photo-page"]
        XCTAssertTrue(count.waitForExistence(timeout: 3))
        XCTAssertEqual(count.label, "2/2")
        XCTAssertEqual(count.frame.midX, app.frame.midX, accuracy: 2)
        XCTAssertEqual(count.frame.midY, close.frame.midY, accuracy: 3)
        XCTAssertLessThan(close.frame.midX, app.frame.width / 4)
        fullSecond.swipeRight()
        let fullFirst = app.descendants(matching: .any)[first].firstMatch
        XCTAssertTrue(fullFirst.waitForExistence(timeout: 5))
        XCTAssertTrue(count.wait(for: \.label, toEqual: "1/2", timeout: 3))
        XCTAssertEqual(fullFirst.frame.minY, app.frame.minY, accuracy: 1)
        XCTAssertEqual(fullFirst.frame.maxY, app.frame.maxY, accuracy: 1)
        zoomAndPan(fullFirst)
        fullFirst.swipeLeft()
        XCTAssertTrue(fullSecond.waitForExistence(timeout: 5))
        XCTAssertTrue(count.wait(for: \.label, toEqual: "2/2", timeout: 3))
        close.tap()
        XCTAssertEqual(preview.value as? String, second)
        preview.swipeUp()
        XCTAssertLessThan(preview.frame.minY, originalFrame.minY - 10)
    }

    func testPhoneCardEditorReturnsToTheSamePhotoAndCollection() throws {
        try XCTSkipUnless(phone, "Checks the iPhone card editor.")
        guard #available(iOS 18, *) else { throw XCTSkip("Requires the native zoom transition.") }
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id, layout: "cards")
        app.launchArguments += ["-ios.collection.gridColumns", "2", "-ios.collection.adaptiveGridHeight", "YES"]
        for (index, color) in [UIColor.systemBlue, .systemPink, .systemGreen].enumerated() {
            let size = index == 1 ? CGSize(width: 240, height: 180) : CGSize(width: 180, height: 240)
            let image = UIGraphicsImageRenderer(size: size).image { context in
                color.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                UIColor.yellow.setFill()
                context.fill(CGRect(x: 82, y: 51, width: 30, height: 44))
            }
            try XCTUnwrap(image.pngData()).write(to: folder.appendingPathComponent("photo-\(index).png"))
        }
        try "![](photo-0.png)\n\n![](photo-1.png)".write(to: folder.appendingPathComponent("Zoom QA.md"), atomically: true, encoding: .utf8)
        try "![](photo-2.png)".write(to: folder.appendingPathComponent("Solo QA.md"), atomically: true, encoding: .utf8)
        launchToNavigation()
        app.buttons["tab-notes"].tap()
        let firstPhoto = "第 1 张图片，共 2 张"
        let secondPhoto = "第 2 张图片，共 2 张"
        let card = app.buttons["打开 Zoom QA"]
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        let originalFrame = card.frame
        card.swipeLeft()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", secondPhoto), object: card)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed)
        card.tap()

        let editor = app.descendants(matching: .any)["editor-title"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        let detailPhoto = app.buttons.matching(NSPredicate(format: "label == %@ AND value == %@", "预览图片", secondPhoto)).firstMatch
        XCTAssertTrue(detailPhoto.waitForExistence(timeout: 5))
        detailPhoto.tap()
        let count = app.staticTexts["full-screen-photo-page"]
        XCTAssertTrue(count.wait(for: \.label, toEqual: "2/2", timeout: 5))
        app.swipeRight()
        XCTAssertTrue(count.wait(for: \.label, toEqual: "1/2", timeout: 5))
        app.swipeLeft()
        XCTAssertTrue(count.wait(for: \.label, toEqual: "2/2", timeout: 5))
        let close = app.buttons["关闭图片"]
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(detailPhoto.isHittable)
        app.buttons["返回"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertTrue(card.isHittable)
        XCTAssertFalse(editor.exists)
        XCTAssertEqual(card.value as? String, secondPhoto)
        XCTAssertEqual(card.frame.minY, originalFrame.minY, accuracy: 1)

        card.tap()
        XCTAssertTrue(detailPhoto.waitForExistence(timeout: 5))
        detailPhoto.swipeRight()
        let firstPage = app.buttons.matching(NSPredicate(format: "label == %@ AND value == %@", "预览图片", firstPhoto)).firstMatch
        XCTAssertTrue(firstPage.waitForExistence(timeout: 5))
        app.buttons["返回"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertEqual(card.value as? String, firstPhoto)

        func assertPortraitCrop(_ photo: XCUIElement, onCard: Bool) throws {
            let image = try XCTUnwrap(photo.screenshot().image.cgImage)
            let marker = CGPoint(x: CGFloat(image.width) * 0.54, y: CGFloat(image.height) * 0.30)
            let color = try rgb(in: image, at: marker)
            XCTAssertGreaterThan(color[0], 200)
            XCTAssertGreaterThan(color[1], 200)
            XCTAssertLessThan(color[2], 50)

            // At 2 pt from both edges the small detail corner contains green, the larger card corner shows the background.
            let inset = 2 * CGFloat(image.width) / photo.frame.width
            let corner = try rgb(in: image, at: CGPoint(x: inset, y: inset))
            let isGreen = Int(corner[1]) - Int(corner[0]) > 80
            XCTAssertEqual(isGreen, !onCard)
        }

        let single = app.buttons["打开 Solo QA"]
        try assertPortraitCrop(single, onCard: true)
        single.tap()
        let soloPreview = app.buttons["预览图片"].firstMatch
        XCTAssertTrue(soloPreview.waitForExistence(timeout: 5))
        try assertPortraitCrop(soloPreview, onCard: false)
        soloPreview.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(soloPreview.isHittable)
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.75))
        let partial = app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.75))
        edge.press(forDuration: 0.05, thenDragTo: partial, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(soloPreview.isHittable)
        try assertPortraitCrop(soloPreview, onCard: false)
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.75)))
        XCTAssertTrue(single.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(editor.exists)
        try assertPortraitCrop(single, onCard: true)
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
        app.scrollViews["editor-format-scroll"].swipeLeft()
        app.buttons["editor-format-粗体"].tap()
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

    private func openNamedEditor(_ title: String) throws -> XCUIElement {
        launchToNavigation()
        try openRegisteredQAVault()
        openNewNoteEditor()
        let heading = app.descendants(matching: .any)["editor-title"].firstMatch
        heading.tap()
        heading.typeText(title)
        let body = app.textViews["editor-body"].firstMatch
        body.tap()
        return body
    }

    private func reopenNote(_ title: String) {
        app.buttons["返回"].tap()
        let card = app.buttons["打开 " + title]
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        card.tap()
        XCTAssertTrue(app.textViews["editor-body"].firstMatch.waitForExistence(timeout: 6))
    }

    private func keepScreenshot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testTitlePlaceholderDuringPinyinInput() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        app.launchArguments += ["-ios.appearance", "{theme = light;}"]
        launchToNavigation()
        openNewNoteEditor()
        let title = app.textViews["editor-title"]
        title.tap()

        // The second placeholder character lies beyond both the composing "w" and the committed "我".
        func secondCharacterIsBlank() throws -> Bool {
            let image = try XCTUnwrap(title.screenshot().image.cgImage)
            let scale = CGFloat(image.width) / title.frame.width
            func sample(at x: CGFloat) throws -> Data {
                let area = CGRect(x: (x * scale).rounded(), y: 0, width: (16 * scale).rounded(), height: CGFloat(image.height))
                let crop = try XCTUnwrap(image.cropping(to: area))
                return try XCTUnwrap(UIImage(cgImage: crop).pngData())
            }
            return try sample(at: 34) == sample(at: 96)
        }

        XCTAssertFalse(try secondCharacterIsBlank())
        app.keys["w"].tap()
        XCTAssertTrue(try secondCharacterIsBlank(), "拼音尚未选词时也应隐藏标题提示")
        let delete = app.keys["delete"]
        delete.tap()
        XCTAssertFalse(try secondCharacterIsBlank())
        app.keys["w"].tap()
        app.keys["o"].tap()
        app.cells.matching(identifier: "我").firstMatch.tap()
        XCTAssertEqual(title.value as? String, "我")
        XCTAssertTrue(try secondCharacterIsBlank())
        delete.tap()
        XCTAssertFalse(try secondCharacterIsBlank())
    }

    func testReturnFromTitleStartsBodyParagraph() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        #if DEBUG
        app.launchArguments += ["-qa.observeEditorKeyboard", "YES"]
        #endif
        launchToNavigation()
        openNewNoteEditor()
        let title = app.textViews["editor-title"]
        func returnToBody() {
            let titleY = title.frame.minY
            #if DEBUG
            let dismissals = app.staticTexts["qa-editor-keyboard-dismissals"]
            XCTAssertTrue(dismissals.exists)
            let before = dismissals.label
            #endif
            app.buttons["Return"].tap()
            XCTAssertTrue(app.buttons["editor-format-段落样式"].waitForExistence(timeout: 5))
            #if DEBUG
            XCTAssertEqual(dismissals.label, before, "标题切到正文时键盘应保持打开")
            #endif
            XCTAssertEqual(title.frame.minY, titleY, accuracy: 2, "首段已可见时应保持阅读位置")
        }
        title.tap()
        app.typeText("Journal")
        returnToBody()
        app.typeText("First paragraph")
        XCTAssertEqual(title.value as? String, "Journal")
        XCTAssertTrue(bodyField("First paragraph").exists)
        XCTAssertEqual(app.textViews.matching(identifier: "editor-body").count, 1)
        title.tap()
        app.typeKey(.rightArrow, modifierFlags: .command)
        returnToBody()
        app.typeText("Introduction")
        reopenNote("Journal")
        let first = bodyField("Introduction"), second = bodyField("First paragraph")
        XCTAssertTrue(first.exists && second.exists)
        XCTAssertEqual(app.textViews.matching(identifier: "editor-body").count, 2)
        XCTAssertLessThan(first.frame.midY, second.frame.midY)
    }

    func testBackspaceFromLastEmptyParagraphReturnsToEndOfTitle() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        #if DEBUG
        app.launchArguments += ["-qa.observeEditorKeyboard", "YES"]
        #endif
        launchToNavigation()
        openNewNoteEditor()
        let title = app.textViews["editor-title"]
        let body = app.textViews["editor-body"].firstMatch
        let paragraphTools = app.buttons["editor-format-段落样式"]
        let backspace = app.keys["delete"]
        title.tap()
        app.typeText("Journal")
        app.typeKey(.leftArrow, modifierFlags: .command)
        body.tap()
        app.typeText("1")
        XCTAssertEqual(body.value as? String, "1")
        #if DEBUG
        let dismissals = app.staticTexts["qa-editor-keyboard-dismissals"]
        XCTAssertTrue(dismissals.exists)
        let before = dismissals.label
        #endif
        backspace.tap()
        XCTAssertEqual(body.value as? String, "")
        XCTAssertTrue(paragraphTools.exists)
        backspace.tap()
        XCTAssertTrue(paragraphTools.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        #if DEBUG
        XCTAssertEqual(dismissals.label, before)
        #endif
        app.typeText("2")
        XCTAssertEqual(title.value as? String, "Journal2")
        XCTAssertEqual(body.value as? String, "")
    }

    func testReturningAfterClearingNewAutosavedNoteDiscardsOnlyNewNote() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        let existing = folder.appendingPathComponent("Existing.md")
        try "Original body".write(to: existing, atomically: true, encoding: .utf8)
        func notesOnDisk() -> [URL] {
            let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            return (files?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "md" }
        }
        func clear(_ field: XCUIElement) {
            field.tap()
            app.typeKey(.rightArrow, modifierFlags: .command)
            let count = (field.value as? String)?.count ?? 0
            if count > 0 { app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: count)) }
        }
        launchToNavigation()
        openNewNoteEditor()
        let title = app.textViews["editor-title"]
        title.tap()
        app.typeText("Temporary")
        let body = app.textViews["editor-body"].firstMatch
        body.tap()
        app.typeText("Temporary body")
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in notesOnDisk().count == 2 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 8), .completed)
        clear(body)
        clear(title)
        app.buttons["返回"].tap()
        XCTAssertTrue(navigation.waitForExistence(timeout: 8))
        XCTAssertEqual(notesOnDisk(), [existing])
        app.buttons["打开 Existing"].tap()
        clear(body)
        clear(title)
        app.buttons["返回"].tap()
        XCTAssertTrue(navigation.waitForExistence(timeout: 8))
        XCTAssertEqual(notesOnDisk().count, 1)
        XCTAssertFalse(try String(contentsOf: XCTUnwrap(notesOnDisk().first), encoding: .utf8).contains("Original body"))

        openNewNoteEditor()
        app.buttons["查看属性"].tap()
        let type = app.buttons["编辑内容类型"]
        type.tap()
        app.buttons["图片"].tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "图片"), object: type)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 8), .completed)
        dismissNoteProperties()
        title.tap()
        title.typeText("Temporary")
        clear(title)
        app.buttons["返回"].tap()
        XCTAssertTrue(navigation.waitForExistence(timeout: 8))
        XCTAssertEqual(notesOnDisk().count, 2)
        XCTAssertTrue(try notesOnDisk().contains { try String(contentsOf: $0, encoding: .utf8).contains("memocard:image") })
    }

    func testDetailSaveFinishesEditingAndPersists() throws {
        let title = "Save Detail " + UUID().uuidString.prefix(8)
        launchToNavigation()
        try openRegisteredQAVault()
        openNewNoteEditor()
        let heading = app.descendants(matching: .any)["editor-title"].firstMatch
        let body = app.textViews["editor-body"].firstMatch
        let done = app.buttons["editor-finish"]
        let more = app.buttons["页面操作"]
        let toolbar = app.scrollViews["editor-format-scroll"]
        let keyboard = app.keyboards.firstMatch
        XCTAssertFalse(done.exists)
        more.tap()
        let folder = app.buttons["选择保存目录"]
        keepScreenshot("note-detail-new-menu-icons")
        XCTAssertTrue(folder.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["外观和布局"].exists)
        folder.tap()
        let defaultFolder = app.buttons["笔记库默认目录"]
        XCTAssertTrue(defaultFolder.waitForExistence(timeout: 5))
        defaultFolder.tap()

        heading.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        heading.typeText(title)
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))

        body.tap()
        app.typeText("Saved from the toolbar")
        body.tap()
        let docked = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            keyboard.exists && keyboard.frame.midY < self.app.frame.maxY && toolbar.frame.maxY <= keyboard.frame.minY + 4
        }, object: toolbar)
        XCTAssertEqual(XCTWaiter.wait(for: [docked], timeout: 5), .completed)
        XCTAssertEqual(done.label, "保存并完成编辑")
        XCTAssertLessThan(more.frame.maxX, done.frame.minX)
        keepScreenshot("note-finish-editing")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertFalse(toolbar.exists)
        XCTAssertEqual(body.value as? String, "Saved from the toolbar")
        keepScreenshot("note-finish-reading")

        body.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "The button also ends editing without changes.")
        body.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: app.frame.midX, dy: toolbar.frame.minY - 20))
        let end = origin.withOffset(CGVector(dx: app.frame.midX, dy: app.frame.maxY - 40))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertFalse(done.exists || toolbar.exists)

        app.terminate()
        launchToNavigation()
        let card = app.buttons["打开 " + title]
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        card.tap()
        XCTAssertTrue(body.waitForExistence(timeout: 6))
        XCTAssertEqual(heading.value as? String, title)
        XCTAssertEqual(body.value as? String, "Saved from the toolbar")
        XCTAssertFalse(done.exists)
    }

    func testDetailSaveWaitsForPinyinInBodyAndTitle() throws {
        let title = "Save IME " + UUID().uuidString.prefix(8)
        let body = try openNamedEditor(title)
        let heading = app.descendants(matching: .any)["editor-title"].firstMatch
        let done = app.buttons["editor-finish"]
        let pending = app.staticTexts["editor-format-pending"]
        let candidate = app.cells.matching(identifier: "设计").firstMatch

        for letter in "sheji" { app.keys[String(letter)].tap() }
        XCTAssertTrue(candidate.waitForExistence(timeout: 5), "Use the Simplified Pinyin keyboard.")
        done.tap()
        XCTAssertTrue(pending.waitForExistence(timeout: 4))
        XCTAssertTrue(candidate.exists && done.exists)
        keepScreenshot("note-finish-pinyin")
        candidate.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertEqual(body.value as? String, "设计")

        heading.tap()
        heading.typeKey(.rightArrow, modifierFlags: .command)
        for letter in "sheji" { app.keys[String(letter)].tap() }
        XCTAssertTrue(candidate.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(pending.waitForExistence(timeout: 4))
        XCTAssertTrue(candidate.exists && done.exists)
        candidate.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertFalse(pending.exists)
        XCTAssertEqual(heading.value as? String, title + "设计")
        reopenNote(title + "设计")
        XCTAssertEqual(body.value as? String, "设计")
    }

    func testBodyTagCompletionReplacesPrefixAndPersists() throws {
        let title = "P1 Tag " + UUID().uuidString.prefix(8)
        let body = try openNamedEditor(title)
        app.typeText("#top")
        XCTAssertEqual(body.value as? String, "#top")
        let candidate = app.tables["body-tag-suggestions"].cells["topic1"]
        XCTAssertTrue(candidate.waitForExistence(timeout: 5))
        candidate.tap()
        app.typeText("tail")
        XCTAssertEqual(body.value as? String, "#topic1 tail")
        reopenNote(title)
        XCTAssertEqual(body.value as? String, "#topic1 tail")
        keepScreenshot("p1-tag-reopened")
        app.buttons["查看属性"].tap()
        let tags = app.buttons["property-value-system:tags"]
        XCTAssertTrue(tags.waitForExistence(timeout: 5))
        XCTAssertEqual(tags.value as? String, "topic1")
        keepScreenshot("p1-tag-properties")
        dismissNoteProperties()
        app.buttons["返回"].tap()
        app.buttons["tab-search"].tap()
        let search = app.textFields["搜索笔记或标签"]
        search.tap()
        search.typeText("topic1")
        app.buttons["标签 topic1"].tap()
        XCTAssertTrue(app.buttons["打开 " + title].waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons["筛选笔记"].value as? String, "已选 1 个标签")
    }

    func testBodyTagSuggestionsCompleteMidTokenAfterChineseText() throws {
        let title = "P1 Tag Middle " + UUID().uuidString.prefix(8)
        let body = try openNamedEditor(title)
        app.typeText("设计")
        app.typeText("#")
        XCTAssertTrue(app.tables["body-tag-suggestions"].waitForExistence(timeout: 4))
        app.typeText("topOld rest")
        XCTAssertEqual(body.value as? String, "设计 #topOld rest")
        for _ in 0..<8 { app.typeKey(.leftArrow, modifierFlags: []) }
        let option = app.tables["body-tag-suggestions"].cells["topic1"]
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        keepScreenshot("p1-tag-candidates")
        option.tap()
        app.typeText("keep ")
        XCTAssertEqual(body.value as? String, "设计 #topic1 keep rest")
        reopenNote(title)
        XCTAssertEqual(body.value as? String, "设计 #topic1 keep rest")
    }

    private func launchCaptureWithDesignTag() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        try "#设计".write(to: folder.appendingPathComponent("Tags.md"), atomically: true, encoding: .utf8)
        launchToNavigation()
    }

    private func typeUnconfirmedCaptureTag() throws -> XCUIElement {
        let capture = app.buttons["quick-capture"]
        XCTAssertTrue(capture.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        capture.tap()
        app.buttons["capture-tag-picker"].tap()
        for letter in "sheji" { app.keys[String(letter)].tap() }
        // The system candidate has an identifier. The vault suggestions only have labels.
        let chinese = app.cells.matching(identifier: "设计").firstMatch
        XCTAssertTrue(chinese.waitForExistence(timeout: 5), "Use the Simplified Pinyin keyboard.")
        return chinese
    }

    private func recordAndCheckCapture(tag: String, method: String) {
        let input = app.textViews["快速输入内容"]
        let text = input.value as? String ?? ""
        XCTAssertEqual(text.trimmingCharacters(in: .whitespaces), "#" + tag)
        if !text.hasSuffix(" ") { app.typeText(" ") }
        let marker = "P1Capture" + method + UUID().uuidString.prefix(8)
        app.typeText(marker)
        let expected = "#" + tag + " " + marker
        XCTAssertEqual(input.value as? String, expected)
        app.buttons["记录"].doubleTap()
        XCTAssertTrue(input.waitForNonExistence(timeout: 6))
        let latest = app.buttons["打开 " + marker]
        XCTAssertTrue(latest.waitForExistence(timeout: 8))
        latest.tap()
        let body = app.textViews["editor-body"].firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        XCTAssertEqual(body.value as? String, "#" + tag)
        keepScreenshot("p1-quick-reopened-" + method)
        app.buttons["查看属性"].tap()
        let tags = app.buttons["property-value-system:tags"]
        XCTAssertTrue(tags.waitForExistence(timeout: 5))
        XCTAssertEqual(tags.value as? String, tag)
    }

    func testQuickCapturePlaceholderDuringPinyinInput() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        app.launchArguments += ["-ios.appearance", "{theme = light;}"]
        launchToNavigation()
        let capture = app.buttons["quick-capture"]
        XCTAssertTrue(capture.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        let prompt = capture.label
        capture.tap()
        let input = app.textViews["快速输入内容"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))

        // Sample the middle of the prompt, clear of the caret and the short Pinyin syllable.
        func inkRows() throws -> [Int] {
            let image = try XCTUnwrap(input.screenshot().image.cgImage)
            let scale = CGFloat(image.width) / input.frame.width
            let area = CGRect(x: 68, y: 0, width: 64, height: 40)
                .applying(CGAffineTransform(scaleX: scale, y: scale)).integral
            let crop = try XCTUnwrap(image.cropping(to: area))
            let context = try XCTUnwrap(CGContext(data: nil, width: crop.width, height: crop.height,
                bitsPerComponent: 8, bytesPerRow: crop.width, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
            let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            return (0..<crop.height).filter { y in
                (0..<crop.width).contains { x in pixels[y * crop.width + x] < 170 }
            }
        }

        XCTAssertTrue(app.keys["w"].waitForExistence(timeout: 5))
        let empty = try inkRows()
        XCTAssertFalse(empty.isEmpty)
        keepScreenshot("capture-empty-prompt")
        let compactHeight = input.frame.height
        let handle = app.buttons["展开快速记录"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        handle.press(forDuration: 0.1, thenDragTo: handle.withOffset(CGVector(dx: 0, dy: -110)),
                     withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertGreaterThan(input.frame.height, compactHeight + 50)
        keepScreenshot("capture-expanded-prompt")
        XCTAssertEqual(try inkRows(), empty, "Expanding the panel should preserve the prompt’s height and baseline.")
        app.buttons["收起快速记录"].tap()
        let compact = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            abs(input.frame.height - compactHeight) <= 1
        }, object: input)
        XCTAssertEqual(XCTWaiter.wait(for: [compact], timeout: 5), .completed)
        XCTAssertEqual(try inkRows(), empty)
        app.keys["w"].tap()
        XCTAssertFalse(app.staticTexts["请先选字"].exists)
        XCTAssertFalse(app.buttons["记录"].isEnabled)
        keepScreenshot("capture-unconfirmed-pinyin")
        XCTAssertTrue(try inkRows().isEmpty, "The prompt overlaps unconfirmed Pinyin.")
        app.keys["delete"].tap()
        XCTAssertEqual(try inkRows(), empty, "Deleting unconfirmed Pinyin should restore the prompt.")
        app.keys["w"].tap()
        app.keys["o"].tap()
        app.cells.matching(identifier: "我").firstMatch.tap()
        XCTAssertEqual(input.value as? String, "我")
        XCTAssertTrue(app.buttons["记录"].isEnabled)
        XCTAssertTrue(try inkRows().isEmpty)
        app.keys["delete"].tap()
        XCTAssertEqual(input.value as? String ?? "", "")
        XCTAssertFalse(app.staticTexts["请先选字"].exists)
        keepScreenshot("capture-cleared")
        XCTAssertEqual(try inkRows(), empty)
        input.typeText(prompt)
        XCTAssertEqual(input.value as? String, prompt)
        keepScreenshot("capture-typed-prompt")
        let typed = try inkRows()
        XCTAssertEqual(try XCTUnwrap(typed.first), try XCTUnwrap(empty.first), accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(typed.last), try XCTUnwrap(empty.last), accuracy: 1)
    }

    func testQuickCaptureWaitsForPinyinConfirmation() throws {
        try launchCaptureWithDesignTag()
        let chinese = try typeUnconfirmedCaptureTag()
        let record = app.buttons["记录"]
        record.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.textViews["快速输入内容"].exists, "Recording must preserve the marked text and the keyboard.")
        XCTAssertTrue(chinese.exists)
        XCTAssertFalse(record.isEnabled)
        XCTAssertFalse(app.staticTexts["请先选字"].exists)
        keepScreenshot("p1-quick-marked")
        chinese.tap()
        let suggestion = app.tables["capture-tag-suggestions"].cells["设计"]
        XCTAssertTrue(suggestion.waitForExistence(timeout: 5))
        suggestion.tap()
        recordAndCheckCapture(tag: "设计", method: "Candidate")
    }

    func testQuickCapturePreservesSpaceAndLiteralPinyinConfirmations() throws {
        try launchCaptureWithDesignTag()
        for (key, tag, method) in [("space", "设计", "Space"), ("Return", "sheji", "Return")] {
            _ = try typeUnconfirmedCaptureTag()
            app.descendants(matching: .any)[key].firstMatch.tap()
            recordAndCheckCapture(tag: tag, method: method)
            dismissNoteProperties()
            app.buttons["返回"].tap()
        }
    }

    func testInlineMathKeepsTypingOrderAndReopensForEditing() throws {
        let title = "P1 Math " + UUID().uuidString.prefix(8)
        let body = try openNamedEditor(title)
        app.typeText("Start End")
        for _ in 0..<3 { app.typeKey(.leftArrow, modifierFlags: []) }
        chooseMoreFormat("行内公式", in: "文字样式")
        for key in ["x", "^", "2"] { app.typeText(key) }
        XCTAssertEqual(body.value as? String, "Start $x^2$End")
        app.typeKey(.rightArrow, modifierFlags: .command)
        app.typeText("\n")
        app.typeText("Check ")
        chooseMoreFormat("行内公式", in: "文字样式")
        if !app.keys["1"].isHittable { app.keys["more"].tap() }
        for digit in ["1", "2", "3"] { app.keys[digit].tap() }
        let second = app.textViews.matching(identifier: "editor-body").element(boundBy: 1)
        XCTAssertEqual(second.value as? String, "Check $123$")
        keepScreenshot("p1-math-editing")
        reopenNote(title)
        XCTAssertEqual(body.value as? String, "Start \u{fffc}End")
        XCTAssertEqual(second.value as? String, "Check \u{fffc}")
        keepScreenshot("p1-math-reopened")
        let prefixWidth = ("Start " as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 16)]).width
        body.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: prefixWidth + 6, dy: body.frame.height / 2)).tap()
        XCTAssertEqual(body.value as? String, "Start $x^2$End")
        app.typeKey(.leftArrow, modifierFlags: .shift)
        app.typeText("3")
        XCTAssertEqual(body.value as? String, "Start $x^3$End")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(body.value as? String, "Start $x^2$End")
        app.typeKey("z", modifierFlags: [.command, .shift])
        XCTAssertEqual(body.value as? String, "Start $x^3$End")
        reopenNote(title)
        keepScreenshot("p1-math-revised")
        body.tap()
        XCTAssertEqual(body.value as? String, "Start $x^3$End")
    }

    private func openMoreFormats(_ submenu: String? = nil) {
        app.buttons["editor-format-更多格式"].tap()
        if let submenu {
            let category = formatChoice(submenu)
            XCTAssertTrue(category.waitForExistence(timeout: 3))
            category.tap()
        }
    }

    private func chooseMoreFormat(_ name: String, in submenu: String? = nil) {
        openMoreFormats(submenu)
        let choice = formatChoice(name)
        let menu = app.tables["editor-format-options"]
        XCTAssertTrue(menu.waitForExistence(timeout: 3))
        let bounds = menu.frame.insetBy(dx: 0, dy: 8)
        for _ in 0..<8 {
            if choice.exists, bounds.contains(CGPoint(x: bounds.midX, y: choice.frame.midY)), choice.isHittable { break }
            let above = choice.exists && choice.frame.midY < bounds.minY
            let upper = menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28))
            let lower = menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
            (above ? upper : lower).press(forDuration: 0.06, thenDragTo: above ? lower : upper, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        choice.tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 3), "命令未执行：" + name)
    }

    private func bodyField(_ value: String) -> XCUIElement {
        app.textViews.matching(NSPredicate(format: "identifier == %@ AND value == %@", "editor-body", value)).firstMatch
    }

    func testTypingSpaceAfterTurningBoldOffKeepsPlainText() throws {
        let title = "Edit Bold " + UUID().uuidString.prefix(8)
        let body = try openNamedEditor(title)
        let bold = app.buttons["editor-format-粗体"]
        app.typeText("Probe ")
        app.scrollViews["editor-format-scroll"].swipeLeft()
        bold.tap()
        app.typeText("123")
        bold.tap()
        app.typeText(" ")
        XCTAssertEqual(body.value as? String, "Probe 123 ")
        app.typeText("4")
        XCTAssertNotEqual(bold.value as? String, "已应用")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(body.value as? String, "Probe 123 ")
        app.typeKey("z", modifierFlags: [.command, .shift])
        XCTAssertEqual(body.value as? String, "Probe 123 4")
        app.typeText("\n")
        app.typeText("Control ")
        chooseMoreFormat("删除线", in: "文字样式")
        app.typeText("123")
        chooseMoreFormat("删除线", in: "文字样式")
        app.typeText("4")
        reopenNote(title)
        XCTAssertEqual(body.value as? String, "Probe 123 4")
        XCTAssertTrue(bodyField("Control 1234").exists)
        keepScreenshot("edit-bold-reopened")
    }

    func testBaselineStylesAreExclusiveAfterReopen() throws {
        let title = "Edit Script " + UUID().uuidString.prefix(8)
        let body = try openNamedEditor(title)
        app.typeText("Beta")
        app.typeKey("a", modifierFlags: .command)
        chooseMoreFormat("上标", in: "文字样式")
        chooseMoreFormat("下标", in: "文字样式")
        reopenNote(title)
        body.tap()
        app.typeKey("a", modifierFlags: .command)
        openMoreFormats("文字样式")
        XCTAssertTrue(formatChoice("下标").isSelected)
        XCTAssertFalse(formatChoice("上标").isSelected)
        keepScreenshot("edit-scripts-reopened")
    }

    func testTableAndRuleSplitAtCaretAndRestoreHistory() throws {
        let title = "Edit Blocks " + UUID().uuidString.prefix(8)
        _ = try openNamedEditor(title)
        app.typeText("LeftRight")
        for _ in "Right" { app.typeKey(.leftArrow, modifierFlags: []) }
        chooseMoreFormat("插入表格", in: "段落与插入")
        let first = app.textFields["第 1 列"].firstMatch
        first.tap()
        first.typeText("Item")
        app.buttons["插入"].tap()
        XCTAssertTrue(bodyField("Right").waitForExistence(timeout: 5))
        XCTAssertTrue(bodyField("Left").exists)
        app.typeText("A")
        XCTAssertTrue(bodyField("AItem").exists)
        bodyField("Right").tap()
        app.typeKey(.leftArrow, modifierFlags: .command)
        app.typeKey(.rightArrow, modifierFlags: [])
        chooseMoreFormat("分隔线", in: "段落与插入")
        app.typeText("X")
        XCTAssertTrue(bodyField("Xight").exists)
        app.typeKey("z", modifierFlags: .command)
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(bodyField("Right").exists)
        app.typeKey("z", modifierFlags: [.command, .shift])
        reopenNote(title)
        XCTAssertTrue(bodyField("R").exists && bodyField("ight").exists)
        let rule = app.descendants(matching: .any)["editor-horizontal-rule"].firstMatch
        XCTAssertGreaterThan(rule.frame.width, app.frame.width * 0.8)
        keepScreenshot("edit-blocks-reopened")
    }

    func testSpecialBlocksConvertToBodyWithoutLosingLines() throws {
        let title = "Edit Convert " + UUID().uuidString.prefix(8)
        let body = try openNamedEditor(title)
        app.typeText("First")
        app.buttons["editor-format-代码块"].tap()
        app.typeKey(.rightArrow, modifierFlags: .command)
        app.typeText("\nSecond")
        reopenNote(title)
        body.tap()
        XCTAssertTrue(app.buttons["复制代码"].exists)
        keepScreenshot("editor-code-toolbar")
        app.buttons["转为正文"].tap()
        XCTAssertTrue(app.buttons["editor-format-段落样式"].exists)
        XCTAssertEqual(body.value as? String, "First\nSecond")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(app.buttons["复制代码"].exists)
        app.typeKey("z", modifierFlags: [.command, .shift])
        chooseMoreFormat("提示框", in: "段落与插入")
        openMoreFormats("文字样式")
        XCTAssertFalse(app.buttons["editor-format-粗体"].exists)
        XCTAssertTrue(formatChoice("粗体").isHittable)
        app.tables["editor-format-options"].descendants(matching: .any)["editor-format-back"].firstMatch.tap()
        formatChoice("转为正文").tap()
        reopenNote(title)
        XCTAssertEqual(body.value as? String, "First\nSecond")
        keepScreenshot("edit-convert-reopened")
    }

    func testPropertyTagCreateRenameAndLocateBodyOccurrence() throws {
        let suffix = String(UUID().uuidString.prefix(8)).lowercased()
        let title = "Edit Tags " + suffix
        _ = try openNamedEditor(title)
        app.typeText("First #topic1 here")
        app.typeText("\n")
        app.typeText("Second #topic1 here")
        app.buttons["查看属性"].tap()
        let tags = app.buttons["property-value-system:tags"]
        tags.tap()
        let query = app.textFields["property-value"]
        let name = "edit" + suffix
        query.tap()
        query.typeText(name)
        app.buttons["创建并完成"].tap()
        XCTAssertTrue(tags.waitForExistence(timeout: 6))
        tags.tap()
        query.tap()
        query.typeText(name)
        app.buttons["编辑 " + name].tap()
        let field = app.textFields["名称"]
        field.tap()
        field.typeText("x")
        app.buttons["保存"].tap()
        XCTAssertTrue(app.buttons["移除 " + name + "x"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["创建 " + name].exists)
        keepScreenshot("edit-tag-renamed")
        app.buttons["定位正文标签 topic1"].tap()
        XCTAssertTrue(app.buttons["editor-format-粗体"].waitForExistence(timeout: 6))
        app.typeText("topic2")
        reopenNote(title)
        XCTAssertTrue(bodyField("First #topic2 here").exists && bodyField("Second #topic1 here").exists)
        keepScreenshot("edit-tag-located")
    }

    func testMoreStaysVisibleAndWholeBodySelectionCanReplaceAndUndo() throws {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue]
        let title = "Edit Whole " + UUID().uuidString.prefix(8)
        let body = try openNamedEditor(title)
        app.typeText("First paragraph")
        app.typeText("\n")
        app.typeText("Second paragraph")
        let more = app.buttons["editor-format-更多格式"]
        XCTAssertTrue(more.isHittable)
        XCTAssertLessThanOrEqual(more.frame.maxX, app.frame.maxX)
        keepScreenshot("edit-toolbar-caret")
        let position = more.frame
        app.scrollViews["editor-format-scroll"].swipeLeft()
        XCTAssertEqual(more.frame.minX, position.minX, accuracy: 0.5)
        XCTAssertEqual(more.frame.midY, app.scrollViews["editor-format-scroll"].frame.midY, accuracy: 0.5)
        keepScreenshot("toolbar-divider-spacing")
        let link = app.buttons["editor-format-链接"].frame.insetBy(dx: 4, dy: 4)
        let bold = app.buttons["editor-format-粗体"].frame.insetBy(dx: 4, dy: 4)
        let italic = app.buttons["editor-format-斜体"].frame.insetBy(dx: 4, dy: 4)
        XCTAssertEqual(bold.minX - link.maxX, 20, accuracy: 0.5)
        XCTAssertEqual(italic.minX - bold.maxX, 12, accuracy: 0.5)
        XCTAssertEqual(bold.width, 40, accuracy: 0.5)
        more.tap()
        XCTAssertTrue(formatChoice("选择").exists)
        keepScreenshot("edit-toolbar-groups")
        formatChoice("选择").tap()
        XCTAssertTrue(formatChoice("选择本段").exists)
        formatChoice("选择全文").tap()
        let whole = app.textViews["editor-whole-body"]
        XCTAssertTrue(whole.waitForExistence(timeout: 5))
        XCTAssertEqual(whole.value as? String, "First paragraph\n\nSecond paragraph")
        keepScreenshot("edit-whole-selection")
        app.typeText("Replacement")
        app.buttons["取消"].tap()
        XCTAssertTrue(bodyField("Second paragraph").exists)
        chooseMoreFormat("选择全文", in: "选择")
        app.typeText("Replacement")
        app.buttons["完成"].tap()
        XCTAssertTrue(bodyField("Replacement").waitForExistence(timeout: 5))
        chooseMoreFormat("撤销")
        XCTAssertTrue(bodyField("Second paragraph").exists)
        reopenNote(title)
        XCTAssertEqual(body.value as? String, "First paragraph")
    }

    func testMoreFormatsOpensShortSubmenusAndDeduplicatesToolbarCommands() throws {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
                                "-ios.appearance", "{interfaceTheme = minimal; neutralPalette = neutral; theme = light;}"]
        let title = "More Menu " + UUID().uuidString.prefix(8)
        let body = try openNamedEditor(title)
        app.typeText("Format probe")
        body.tap()
        let code = app.buttons["editor-format-代码块"]
        let quote = app.buttons["editor-format-引用"]
        let more = app.buttons["editor-format-更多格式"]
        let menu = app.tables["editor-format-options"]
        let back = menu.descendants(matching: .any)["editor-format-back"].firstMatch
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 4))
        let keyboardFrame = keyboard.frame

        func checkRoot() {
            XCTAssertTrue(menu.waitForExistence(timeout: 4))
            for name in ["撤销", "重做", "选择", "文字样式", "段落与插入"] {
                let row = formatChoice(name)
                XCTAssertTrue(row.exists, name)
                XCTAssertTrue(menu.frame.contains(row.frame), name)
            }
            XCTAssertEqual(menu.cells.count, 5)
        }

        XCTAssertTrue(code.isHittable && quote.isHittable)
        more.tap()
        checkRoot()
        let rootFrame = menu.frame
        keepScreenshot("more-formats-root")
        formatChoice("文字样式").tap()
        XCTAssertTrue(back.isHittable)
        XCTAssertTrue(formatChoice("删除线").isHittable)
        for name in ["粗体", "斜体", "高亮"] { XCTAssertFalse(formatChoice(name).exists, name) }
        keepScreenshot("more-formats-caret-styles")
        back.tap()
        checkRoot()
        XCTAssertEqual(menu.frame, rootFrame)
        XCTAssertEqual(keyboard.frame, keyboardFrame)
        formatChoice("段落与插入").tap()
        XCTAssertTrue(formatChoice("插入表格").isHittable)
        XCTAssertFalse(formatChoice("代码块").exists)
        XCTAssertFalse(formatChoice("引用").exists)
        keepScreenshot("more-formats-caret-inserts")

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.30)).tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 4))
        app.typeKey("a", modifierFlags: .command)
        XCTAssertTrue(app.buttons["editor-format-粗体"].isHittable)
        XCTAssertFalse(code.exists || quote.exists)
        more.tap()
        checkRoot()
        formatChoice("文字样式").tap()
        for name in ["粗体", "斜体", "高亮"] { XCTAssertFalse(formatChoice(name).exists, name) }
        back.tap()
        formatChoice("段落与插入").tap()
        XCTAssertTrue(formatChoice("代码块").isHittable && formatChoice("引用").isHittable)
        keepScreenshot("more-formats-selected-inserts")
        formatChoice("代码块").tap()
        XCTAssertTrue(app.buttons["editor-code-language"].waitForExistence(timeout: 4))
        XCTAssertEqual(body.value as? String, "Format probe")
        reopenNote(title)
        XCTAssertTrue(app.buttons["editor-code-language"].exists)
        XCTAssertEqual(body.value as? String, "Format probe")
    }

    func testFormatMenuWaitsForSystemPinyinCandidate() throws {
        let title = "Edit IME " + UUID().uuidString.prefix(8)
        let body = try openNamedEditor(title)
        for letter in "sheji" { app.keys[String(letter)].tap() }
        let candidate = app.cells.matching(identifier: "设计").firstMatch
        XCTAssertTrue(candidate.waitForExistence(timeout: 4))
        app.buttons["editor-format-段落样式"].tap()
        XCTAssertTrue(app.staticTexts["editor-format-pending"].exists)
        XCTAssertFalse(app.tables["editor-format-options"].exists)
        XCTAssertTrue(candidate.exists)
        keepScreenshot("edit-format-pinyin-pending")
        candidate.tap()
        XCTAssertTrue(formatChoice("一级标题").waitForExistence(timeout: 5))
        formatChoice("一级标题").tap()
        XCTAssertFalse(app.staticTexts["editor-format-pending"].exists)
        reopenNote(title)
        XCTAssertEqual(body.value as? String, "设计")
        keepScreenshot("edit-format-pinyin-reopened")
    }

    func testPropertySearchCanCloseAndWaitsForConfirmedTagName() throws {
        let suffix = String(UUID().uuidString.prefix(8)).lowercased()
        let title = "Edit Search " + suffix
        _ = try openNamedEditor(title)
        app.typeText("Before")
        app.buttons["查看属性"].tap()
        let tags = app.buttons["property-value-system:tags"]
        let query = app.textFields["property-value"]
        tags.tap()
        query.tap()
        query.typeText("filter" + suffix)
        app.buttons["关闭"].firstMatch.tap()
        XCTAssertTrue(tags.waitForExistence(timeout: 4))
        XCTAssertFalse((tags.value as? String ?? "").contains(suffix))
        tags.tap()
        query.tap()
        let prefix = "ime" + suffix
        query.typeText(prefix)
        for letter in "sheji" { app.keys[String(letter)].tap() }
        let candidate = app.cells.matching(identifier: "设计").firstMatch
        XCTAssertTrue(candidate.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["property-options-done"].isEnabled)
        candidate.tap()
        app.buttons["创建并完成"].tap()
        XCTAssertTrue(tags.waitForExistence(timeout: 5))
        XCTAssertEqual(tags.value as? String, prefix + "设计")
        dismissNoteProperties()
        reopenNote(title)
        app.buttons["查看属性"].tap()
        XCTAssertEqual(tags.value as? String, prefix + "设计")
        keepScreenshot("edit-property-confirmed-name")
    }

    func testBlockInsertionAtStartAndEndPreservesOnlyContent() throws {
        let title = "Edit Edges " + UUID().uuidString.prefix(8)
        _ = try openNamedEditor(title)
        app.typeText("Middle")
        app.typeKey(.leftArrow, modifierFlags: .command)
        chooseMoreFormat("插入表格", in: "段落与插入")
        app.textFields["第 1 列"].firstMatch.tap()
        app.typeText("Start")
        app.buttons["插入"].tap()
        let middle = bodyField("Middle")
        XCTAssertTrue(middle.waitForExistence(timeout: 4))
        middle.tap()
        app.typeKey(.rightArrow, modifierFlags: .command)
        chooseMoreFormat("分隔线", in: "段落与插入")
        app.typeText("End")
        XCTAssertTrue(bodyField("End").exists)
        reopenNote(title)
        XCTAssertTrue(bodyField("Start").exists && middle.exists && bodyField("End").exists)
        keepScreenshot("edit-edges-reopened")
    }

    func testLegacyScriptsAndMultifieldCalloutPreserveContents() throws {
        let title = "Edit Legacy " + UUID().uuidString.prefix(8)
        _ = try openNamedEditor(title)
        app.typeText("Seed")
        chooseMoreFormat("选择全文", in: "选择")
        app.typeText("<sub><sup>Beta</sup></sub>\n\n<aside data-callout=\"gray\"><p>One</p><p><strong>Two</strong></p></aside>")
        app.buttons["完成"].tap()
        reopenNote(title)
        bodyField("Beta").tap()
        app.typeKey("a", modifierFlags: .command)
        chooseMoreFormat("上标", in: "文字样式")
        openMoreFormats("文字样式")
        XCTAssertTrue(formatChoice("上标").isSelected)
        XCTAssertFalse(formatChoice("下标").isSelected)
        formatChoice("下标").tap()
        chooseMoreFormat("上标", in: "文字样式")
        chooseMoreFormat("清除文字样式", in: "文字样式")
        chooseMoreFormat("撤销")
        reopenNote(title)
        bodyField("Two").coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: 0.5)).tap()
        chooseMoreFormat("转为正文")
        XCTAssertTrue(bodyField("One").exists && bodyField("Two").exists)
        reopenNote(title)
        bodyField("Beta").tap()
        app.typeKey("a", modifierFlags: .command)
        openMoreFormats("文字样式")
        XCTAssertTrue(formatChoice("上标").isSelected)
        XCTAssertFalse(formatChoice("下标").isSelected)
        keepScreenshot("edit-legacy-reopened")
    }

    func testStyledBlockSplitsPreserveBothSidesAndBoundarySeparators() throws {
        let title = "Edit Styled " + UUID().uuidString.prefix(8)
        _ = try openNamedEditor(title)
        app.typeText("Seed")
        chooseMoreFormat("选择全文", in: "选择")
        app.typeText("Intro\n## **HeadTail**\n\nLast")
        app.buttons["完成"].tap()
        reopenNote(title)
        bodyField("HeadTail").tap()
        app.typeKey(.leftArrow, modifierFlags: .command)
        for _ in "Head" { app.typeKey(.rightArrow, modifierFlags: []) }
        chooseMoreFormat("分隔线", in: "段落与插入")
        XCTAssertTrue(bodyField("Head").exists && bodyField("Tail").exists)
        bodyField("Head").tap()
        app.typeKey(.leftArrow, modifierFlags: .command)
        chooseMoreFormat("分隔线", in: "段落与插入")
        bodyField("Last").tap()
        app.typeKey(.rightArrow, modifierFlags: .command)
        chooseMoreFormat("插入表格", in: "段落与插入")
        app.textFields["第 1 列"].firstMatch.tap()
        app.typeText("End")
        app.buttons["插入"].tap()
        reopenNote(title)
        XCTAssertTrue(bodyField("Head").exists && bodyField("Tail").exists && bodyField("End").exists)
        bodyField("Intro").tap()
        XCTAssertEqual(app.buttons["editor-format-段落样式"].value as? String, "正文")
        keepScreenshot("edit-styled-edges")
    }

    func testCodeBlockConvertsMarkdownPunctuationLiterally() throws {
        let title = "Edit Literal " + UUID().uuidString.prefix(8)
        _ = try openNamedEditor(title)
        app.typeText("Seed")
        app.buttons["editor-format-代码块"].tap()
        app.typeKey("a", modifierFlags: .command)
        let literal = "**stars** <b> $x$ & #topic1"
        app.typeText(literal)
        reopenNote(title)
        bodyField(literal).tap()
        app.buttons["转为正文"].tap()
        XCTAssertTrue(app.buttons["editor-format-段落样式"].waitForExistence(timeout: 4))
        reopenNote(title)
        XCTAssertTrue(bodyField(literal).exists)
        app.buttons["查看属性"].tap()
        let tags = app.buttons["property-value-system:tags"]
        XCTAssertTrue(tags.waitForExistence(timeout: 5))
        tags.tap()
        XCTAssertTrue(app.textFields["property-value"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["定位正文标签 topic1"].exists)
        app.buttons["property-options-done"].tap()
        dismissNoteProperties()
        keepScreenshot("edit-literal-code")
    }

    func testEmptyCodeBlockHasVisiblePanelInLightAndDarkMode() throws {
        try XCTSkipUnless(phone, "Checks the iPhone code panel.")
        for mode in ["light", "dark"] {
            app.launchArguments = ["-ios.appearance", "{interfaceTheme = minimal; neutralPalette = neutral; theme = " + mode + ";}",
                                   "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue]
            let title = "Empty Code " + mode + " " + UUID().uuidString.prefix(8)
            let body = try openNamedEditor(title)
            app.buttons["editor-format-代码块"].tap()
            XCTAssertTrue(app.buttons["转为正文"].waitForExistence(timeout: 4))

            let shot = app.screenshot()
            let attachment = XCTAttachment(screenshot: shot)
            attachment.name = "empty-code-" + mode
            attachment.lifetime = .keepAlways
            add(attachment)
            let image = try XCTUnwrap(shot.image.cgImage)
            let scale = CGFloat(image.width) / app.frame.width
            let frame = body.frame
            func tones(in area: CGRect) throws -> [UInt8] {
                let rect = area.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
                let pixels = try XCTUnwrap(image.cropping(to: rect))
                let context = try XCTUnwrap(CGContext(data: nil, width: pixels.width, height: pixels.height,
                    bitsPerComponent: 8, bytesPerRow: pixels.width,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
                context.draw(pixels, in: CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height))
                let data = try XCTUnwrap(context.data)
                return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: pixels.width * pixels.height))
            }
            func tone(at x: CGFloat) throws -> Int {
                Int(try XCTUnwrap(tones(in: CGRect(x: x, y: frame.midY, width: 1 / scale, height: 1 / scale)).first))
            }
            let panel = try tone(at: frame.midX)
            let page = try tone(at: 4)
            XCTAssertGreaterThan(mode == "light" ? page - panel : panel - page, 7, mode)
            let gutter = try tones(in: CGRect(x: frame.minX, y: frame.minY, width: 12, height: frame.height))
            let lineNumber = Int(try XCTUnwrap(mode == "light" ? gutter.min() : gutter.max()))
            XCTAssertGreaterThan(mode == "light" ? panel - lineNumber : lineNumber - panel, 30, "Line number is too far from the leading inset")
            XCTAssertEqual(app.buttons["editor-code-language"].value as? String, "纯文本")
            app.buttons["转为正文"].tap()
            XCTAssertTrue(app.buttons["editor-format-段落样式"].waitForExistence(timeout: 4))
            app.buttons["返回"].tap()
            app.terminate()
        }
    }

    func testCodeLanguageSelectionKeepsCaretAndSurvivesReopen() throws {
        let title = "Code Language " + UUID().uuidString.prefix(8)
        let body = try openNamedEditor(title)
        app.buttons["editor-format-代码块"].tap()
        app.typeText("echo one\necho two")
        app.typeKey(.leftArrow, modifierFlags: [])
        let language = app.buttons["editor-code-language"]
        XCTAssertEqual(language.value as? String, "纯文本")
        language.tap()
        let bash = app.buttons["Bash"]
        XCTAssertTrue(bash.waitForExistence(timeout: 4))
        bash.tap()
        XCTAssertEqual(language.value as? String, "Bash")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(language.value as? String, "纯文本")
        app.typeKey("z", modifierFlags: [.command, .shift])
        XCTAssertEqual(language.value as? String, "Bash")
        app.typeText("X")
        XCTAssertEqual(body.value as? String, "echo one\necho twXo")
        reopenNote(title)
        XCTAssertTrue(bodyField("echo one\necho twXo").exists)
        XCTAssertEqual(language.value as? String, "Bash")
        keepScreenshot("code-language-reopened")
        language.tap()
        XCTAssertTrue(bash.waitForExistence(timeout: 4))
        keepScreenshot("code-language-menu")
    }

    func testCodeLanguagePreservesFenceParametersAndIndentedContent() throws {
        let title = "Legacy Language " + UUID().uuidString.prefix(8)
        _ = try openNamedEditor(title)
        chooseMoreFormat("选择全文", in: "选择")
        let markdown = app.textViews["editor-whole-body"]
        XCTAssertTrue(markdown.waitForExistence(timeout: 4))
        app.typeText("~~~sh title=example\necho old\n~~~\n\n    first\n      second")
        app.buttons["完成"].tap()
        reopenNote(title)

        let languages = app.buttons.matching(identifier: "editor-code-language")
        let first = languages.element(boundBy: 0)
        let second = languages.element(boundBy: 1)
        XCTAssertEqual(first.value as? String, "Bash")
        XCTAssertEqual(second.value as? String, "纯文本")
        first.tap()
        app.buttons["CSS"].tap()
        let indented = bodyField("first\n  second")
        indented.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.73)).tap()
        app.typeKey(.rightArrow, modifierFlags: .command)
        app.typeKey(.leftArrow, modifierFlags: [])
        second.tap()
        app.buttons["Bash"].tap()
        app.typeText("!")
        reopenNote(title)
        XCTAssertEqual(first.value as? String, "CSS")
        XCTAssertEqual(second.value as? String, "Bash")
        XCTAssertTrue(bodyField("echo old").exists)
        XCTAssertTrue(bodyField("first\n  secon!d").exists)
        keepScreenshot("code-language-legacy-reopened")
    }

    func testBodyAccessorySelectionHistoryAndLinkFocus() throws {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue]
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
        let toolbar = app.scrollViews["editor-format-scroll"].frame
        XCTAssertEqual(bold.frame.insetBy(dx: 4, dy: 4).minX - toolbar.minX, 12, accuracy: 0.5)
        XCTAssertEqual(toolbar.maxX - more.frame.insetBy(dx: 4, dy: 4).maxX, 12, accuracy: 0.5)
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
        keepScreenshot("editor-photo-toolbar")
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
        after.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5)).tap()
        app.buttons["Return"].tap()
        let blank = bodyField("")
        XCTAssertTrue(blank.exists)
        blank.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        app.keys["delete"].tap()
        XCTAssertFalse(blank.exists)
        let pictures = app.buttons.matching(identifier: "预览图片")
        XCTAssertEqual(pictures.count, 2)
        XCTAssertLessThanOrEqual(pictures.element(boundBy: 0).frame.maxY, pictures.element(boundBy: 1).frame.minY)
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
        XCTAssertTrue((pictures.firstMatch.value as? String)?.contains("共 2 张") == true)
        keepScreenshot("photos-kept-after-blank-removal")
    }

    func testTappingParagraphWhitespacePlacesCaretWithoutAddingBlocks() throws {
        let title = "Paragraph Gap " + UUID().uuidString.prefix(8)
        let first = try openNamedEditor(title)
        app.typeText("First")
        app.typeText("\n")
        app.typeText("\n")
        app.typeText("Second")
        let fields = app.textViews.matching(identifier: "editor-body")
        let empty = fields.element(boundBy: 1)
        let second = bodyField("Second")
        XCTAssertTrue(second.waitForExistence(timeout: 4))
        XCTAssertEqual(empty.value as? String, "")

        func tapBody(at y: CGFloat) {
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: 36, dy: y - app.frame.minY)).tap()
        }
        func focusFirst() {
            first.tap()
            app.typeKey(.rightArrow, modifierFlags: .command)
        }

        tapBody(at: empty.frame.midY)
        keepScreenshot("empty-paragraph-spacing")
        XCTAssertEqual(empty.frame.height, first.frame.height, accuracy: 1)
        XCTAssertEqual(second.frame.minY - empty.frame.minY, empty.frame.minY - first.frame.minY, accuracy: 1)

        focusFirst()
        tapBody(at: empty.frame.minY + empty.frame.height * 0.75)
        app.typeText("中")
        XCTAssertTrue(bodyField("中").exists)
        XCTAssertEqual(first.value as? String, "First")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(empty.value as? String, "")

        focusFirst()
        tapBody(at: second.frame.minY - 6)
        app.typeText("间")
        XCTAssertTrue(bodyField("间").exists)
        keepScreenshot("paragraph-gap-focused")

        tapBody(at: second.frame.minY - 6)
        app.typeText("前")
        reopenNote(title)
        XCTAssertEqual(fields.count, 3)
        XCTAssertTrue(bodyField("First").exists && bodyField("间").exists && bodyField("前Second").exists)
        keepScreenshot("paragraph-gap-reopened")
    }

    func testEmptyParagraphsSurviveReopeningAndStayEditable() throws {
        let title = "Saved Blank Lines " + UUID().uuidString.prefix(8)
        _ = try openNamedEditor(title)
        app.typeText("Before")
        for _ in 0..<3 { app.typeText("\n") }
        app.typeText("After")
        app.typeText("\n")
        app.typeText("Next")
        for _ in 0..<2 { app.typeText("\n") }

        let fields = app.textViews.matching(identifier: "editor-body")
        func contents() -> [String] { fields.allElementsBoundByIndex.map { $0.value as? String ?? "" } }
        let expected = ["Before", "", "", "After", "Next", "", ""]
        XCTAssertEqual(contents(), expected)
        keepScreenshot("blank-lines-before-saving")
        reopenNote(title)
        keepScreenshot("blank-lines-reopened")
        XCTAssertEqual(contents(), expected)

        fields.element(boundBy: 1).coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        app.typeText("间")
        reopenNote(title)
        XCTAssertEqual(contents(), ["Before", "间", "", "After", "Next", "", ""])
    }

    func testLeadingAndImportedEmptyParagraphsSurviveReopening() throws {
        let title = "Leading Blank Line " + UUID().uuidString.prefix(8)
        _ = try openNamedEditor(title)
        chooseMoreFormat("选择全文", in: "选择")
        app.typeText("\n\nFirst\n\n\nAfter\n\n1. One\n\n\n\n1. Two")
        app.buttons["完成"].tap()
        reopenNote(title)
        let fields = app.textViews.matching(identifier: "editor-body")
        func contents() -> [String] { fields.allElementsBoundByIndex.map { $0.value as? String ?? "" } }
        XCTAssertEqual(contents(), ["", "First", "", "After", "One", "Two"])
        XCTAssertTrue(app.staticTexts["2."].exists)
        fields.element(boundBy: 0).coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        app.typeText("Before")
        fields.element(boundBy: 2).coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        app.typeText("Between")
        reopenNote(title)
        XCTAssertEqual(contents(), ["Before", "First", "Between", "After", "One", "Two"])
    }

    func testBackspaceRemovesEmptyQuotedParagraphAndRestoresCaret() throws {
        #if DEBUG
        app.launchArguments += ["-qa.observeEditorKeyboard", "YES"]
        #endif
        let title = "Quote Backspace " + UUID().uuidString.prefix(8)
        _ = try openNamedEditor(title)
        app.typeText("说晚安")
        app.typeText("\n")
        app.buttons["editor-format-引用"].tap()
        app.typeText("花花姐")

        let fields = app.textViews.matching(identifier: "editor-body")
        let paragraphStyle = app.buttons["editor-format-段落样式"]
        let backspace = app.keys["delete"]
        app.buttons["Return"].tap()
        XCTAssertEqual(fields.count, 3)
        XCTAssertEqual(fields.element(boundBy: 2).value as? String, "")
        XCTAssertEqual(paragraphStyle.value as? String, "引用")
        XCTAssertTrue(backspace.isHittable)
        #if DEBUG
        let dismissals = app.staticTexts["qa-editor-keyboard-dismissals"]
        XCTAssertTrue(dismissals.exists)
        let count = dismissals.label
        #endif
        keepScreenshot("quote-empty-before-backspace")

        backspace.tap()
        XCTAssertEqual(fields.count, 2, "退格应移除引用里的空行")
        XCTAssertEqual(paragraphStyle.value as? String, "引用")
        XCTAssertTrue(backspace.isHittable)
        #if DEBUG
        XCTAssertEqual(dismissals.label, count, "删除空引用行时键盘应保持打开")
        #endif
        keepScreenshot("quote-empty-after-backspace")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(fields.count, 3)
        app.typeKey("z", modifierFlags: [.command, .shift])
        XCTAssertEqual(fields.count, 2)
        app.typeText("好")
        XCTAssertTrue(bodyField("花花姐好").exists)
        reopenNote(title)
        XCTAssertEqual(fields.count, 2)
        XCTAssertTrue(bodyField("说晚安").exists && bodyField("花花姐好").exists)
        bodyField("花花姐好").tap()
        XCTAssertEqual(paragraphStyle.value as? String, "引用")
        keepScreenshot("quote-empty-deleted-reopened")
    }

    func testBackspaceRemovesLastBulletAfterDeletingItsText() throws {
        let title = "Empty Bullet " + UUID().uuidString.prefix(8)
        let body = try openNamedEditor(title)
        let list = app.buttons["editor-format-列表"]
        let paragraph = app.buttons["editor-format-段落样式"]
        list.tap()
        formatChoice("无序列表").tap()
        app.typeText("A")
        let backspace = app.keys["delete"]
        backspace.tap()
        XCTAssertTrue((body.value as? String ?? "").isEmpty)
        XCTAssertEqual(list.value as? String, "无序列表")
        keepScreenshot("empty-bullet-before-backspace")
        backspace.tap()
        XCTAssertEqual(paragraph.value as? String, "正文")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(list.value as? String, "无序列表")
        app.typeKey("z", modifierFlags: [.command, .shift])
        XCTAssertEqual(paragraph.value as? String, "正文")
        reopenNote(title)
        body.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        XCTAssertEqual(paragraph.value as? String, "正文")
        XCTAssertTrue((body.value as? String ?? "").isEmpty)
        keepScreenshot("empty-bullet-reopened")
    }

    func testBackspaceClearsEmptyHeadingAtDocumentStart() throws {
        let title = "Empty Heading " + UUID().uuidString.prefix(8)
        let body = try openNamedEditor(title)
        let paragraph = app.buttons["editor-format-段落样式"]
        paragraph.tap()
        formatChoice("二级标题").tap()
        app.typeText("A")
        let backspace = app.keys["delete"]
        backspace.tap()
        XCTAssertEqual(body.value as? String, "")
        XCTAssertEqual(paragraph.value as? String, "二级标题")
        backspace.tap()
        XCTAssertEqual(paragraph.value as? String, "正文")
        app.typeText("继续")
        reopenNote(title)
        bodyField("继续").tap()
        XCTAssertEqual(paragraph.value as? String, "正文")

        paragraph.tap()
        formatChoice("二级标题").tap()
        bodyField("继续").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        app.buttons["Return"].tap()
        XCTAssertEqual(paragraph.value as? String, "正文")
        app.typeText("下一段")
        reopenNote(title)
        XCTAssertTrue(bodyField("继续").exists && bodyField("下一段").exists)
    }

    func testBackspaceClearsEmptyCalloutAfterItsText() throws {
        let title = "Empty Callout " + UUID().uuidString.prefix(8)
        let body = try openNamedEditor(title)
        chooseMoreFormat("提示框", in: "段落与插入")
        app.typeText("A")
        app.buttons["Return"].tap()
        app.typeText("B")
        XCTAssertEqual(body.value as? String, "A\nB")
        let backspace = app.keys["delete"]
        backspace.tap()
        backspace.tap()
        XCTAssertEqual(body.value as? String, "A")
        backspace.tap()
        XCTAssertEqual(body.value as? String, "")
        let paragraph = app.buttons["editor-format-段落样式"]
        XCTAssertFalse(paragraph.exists)
        backspace.tap()
        XCTAssertEqual(paragraph.value as? String, "正文")
        app.typeText("继续")
        reopenNote(title)
        bodyField("继续").tap()
        XCTAssertEqual(paragraph.value as? String, "正文")
    }

    func testBackspaceRemovesBlankFollowingCodeWithoutDeletingCode() throws {
        let title = "Blank After Code " + UUID().uuidString.prefix(8)
        _ = try openNamedEditor(title)
        chooseMoreFormat("选择全文", in: "选择")
        app.typeText("```\nKept\n```\n\n\n\nAfter")
        app.buttons["完成"].tap()
        reopenNote(title)
        let fields = app.textViews.matching(identifier: "editor-body")
        XCTAssertEqual(fields.count, 3)
        let blank = fields.element(boundBy: 1)
        XCTAssertEqual(blank.value as? String, "")
        blank.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        app.keys["delete"].tap()
        XCTAssertEqual(fields.count, 2)
        XCTAssertTrue(app.buttons["editor-code-language"].exists)
        app.typeText("!")
        reopenNote(title)
        XCTAssertTrue(bodyField("Kept!").exists && bodyField("After").exists)
    }

    func testBackspaceKeepsTableAndDividerWhileRemovingAdjacentBlankParagraphs() throws {
        let title = "Blocks And Blanks " + UUID().uuidString.prefix(8)
        _ = try openNamedEditor(title)
        chooseMoreFormat("选择全文", in: "选择")
        app.typeText("Before\n\n| A | B |\n| --- | --- |\n| Cell | Peer |\n\n\n\n---\n\n\n\nAfter")
        app.buttons["完成"].tap()
        reopenNote(title)

        let backspace = app.keys["delete"]
        let divider = app.descendants(matching: .any)["editor-horizontal-rule"].firstMatch
        bodyField("Cell").coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
        app.buttons["Return"].tap()
        app.typeText("X")
        XCTAssertTrue(bodyField("Cell\nX").exists && bodyField("Peer").exists)
        backspace.tap()
        backspace.tap()
        reopenNote(title)
        XCTAssertTrue(bodyField("Cell").exists)

        func blanks() -> [XCUIElement] {
            app.textViews.matching(identifier: "editor-body").allElementsBoundByIndex.filter { ($0.value as? String ?? "").isEmpty }
        }
        XCTAssertEqual(blanks().count, 2)
        blanks()[0].coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        backspace.tap()
        app.typeText("!")
        XCTAssertTrue(bodyField("Peer!").exists)
        reopenNote(title)
        XCTAssertEqual(blanks().count, 1)
        blanks()[0].coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        backspace.tap()
        app.typeText("!")
        XCTAssertTrue(bodyField("!After").exists)
        reopenNote(title)
        XCTAssertTrue(divider.exists && bodyField("Peer!").exists && bodyField("!After").exists)
        XCTAssertTrue(blanks().isEmpty)
        keepScreenshot("table-divider-kept-after-blank-removal")
    }

    func testEmptyBlockFormulaAcceptsTypingAndKeepsFencesAfterReopen() throws {
        let title = "Block Formula " + UUID().uuidString.prefix(8)
        _ = try openNamedEditor(title)
        app.typeText("Before")
        app.typeText("\n")
        chooseMoreFormat("块公式", in: "段落与插入")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
        for key in ["x", "+", "1"] { app.typeText(key) }
        reopenNote(title)
        let formula = app.descendants(matching: .any)["editor-block-formula"].firstMatch
        XCTAssertEqual(formula.value as? String, "x+1")
        formula.tap()
        let input = bodyField("x+1")
        XCTAssertTrue(input.exists)
        input.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        app.buttons["Return"].tap()
        app.typeText("+2")
        XCTAssertEqual(formula.value as? String, "x+1\n+2")
        reopenNote(title)
        XCTAssertEqual(formula.value as? String, "x+1\n+2")
        keepScreenshot("block-formula-reopened")
        bodyField("Before").tap()
        chooseMoreFormat("选择全文", in: "选择")
        XCTAssertEqual(app.textViews["editor-whole-body"].value as? String, "Before\n\n$$\nx+1\n+2\n$$")
        app.buttons["取消"].tap()
    }

    func testBackspaceRemovesEmptyQuoteAndFormulaBlocks() throws {
        let title = "Empty Quote Formula " + UUID().uuidString.prefix(8)
        _ = try openNamedEditor(title)
        app.typeText("之前")
        app.typeText("\n")
        app.buttons["editor-format-引用"].tap()
        let paragraph = app.buttons["editor-format-段落样式"]
        XCTAssertEqual(paragraph.value as? String, "引用")
        let backspace = app.keys["delete"]
        backspace.tap()
        XCTAssertEqual(paragraph.value as? String, "正文")
        app.typeText("的内容")
        XCTAssertTrue(bodyField("之前的内容").exists)
        app.typeText("\n")
        chooseMoreFormat("块公式", in: "段落与插入")
        let formula = app.descendants(matching: .any)["editor-block-formula"].firstMatch
        XCTAssertTrue(formula.exists)
        backspace.tap()
        XCTAssertTrue(formula.waitForNonExistence(timeout: 4))
        app.typeText("还在")
        reopenNote(title)
        XCTAssertTrue(bodyField("之前的内容还在").exists)
        XCTAssertFalse(formula.exists)
    }

    func testBackspaceKeepsOtherParagraphsInsideImportedQuoteAndCallout() throws {
        let title = "Embedded Empty Rows " + UUID().uuidString.prefix(8)
        _ = try openNamedEditor(title)
        chooseMoreFormat("选择全文", in: "选择")
        app.typeText("> Head\n>\n> Tail\n\n<aside data-callout=\"gray\"><p>One</p><p>Two</p><p>Three</p></aside>")
        app.buttons["完成"].tap()
        reopenNote(title)

        let backspace = app.keys["delete"]
        func remove(_ value: String) {
            bodyField(value).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
            for _ in value { backspace.tap() }
            XCTAssertTrue(bodyField("").exists)
            backspace.tap()
        }
        remove("Head")
        app.typeText("New")
        XCTAssertTrue(bodyField("NewTail").exists)
        remove("Two")
        app.typeText("!")
        XCTAssertTrue(bodyField("One!").exists && bodyField("Three").exists)
        reopenNote(title)
        XCTAssertTrue(bodyField("NewTail").exists && bodyField("One!").exists && bodyField("Three").exists)
        XCTAssertFalse(bodyField("").exists)
    }

    func testBackspaceRemovesEmptyCodeAndReturnsToPreviousParagraph() throws {
        let title = "Delete Empty Code " + UUID().uuidString.prefix(8)
        let body = try openNamedEditor(title)
        app.typeText("预约")
        app.typeText("\n")
        app.buttons["editor-format-代码块"].tap()
        app.typeText("A")
        let code = app.textViews.matching(identifier: "editor-body").element(boundBy: 1)
        let language = app.buttons["editor-code-language"]
        let backspace = app.keys["delete"]
        app.typeKey(.leftArrow, modifierFlags: [])
        backspace.tap()
        XCTAssertEqual(code.value as? String, "A")
        app.typeKey(.rightArrow, modifierFlags: [])
        backspace.tap()
        XCTAssertEqual(code.value as? String, "")
        XCTAssertTrue(language.exists)
        keepScreenshot("empty-code-before-backspace")

        backspace.tap()
        XCTAssertTrue(language.waitForNonExistence(timeout: 4))
        XCTAssertEqual(app.buttons["editor-format-段落样式"].value as? String, "正文")
        XCTAssertEqual(body.value as? String, "预约")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(language.waitForExistence(timeout: 4))
        XCTAssertEqual(code.value as? String, "")
        app.typeKey("z", modifierFlags: [.command, .shift])
        XCTAssertTrue(language.waitForNonExistence(timeout: 4))
        app.typeText("成功")
        reopenNote(title)
        XCTAssertEqual(body.value as? String, "预约成功")
        XCTAssertFalse(language.exists)
        keepScreenshot("empty-code-deleted-reopened")
    }

    #if DEBUG
    func testKeyboardDoesNotDismissDuringBodyBlockEdits() throws {
        app.launchArguments += ["-qa.observeEditorKeyboard", "YES"]
        let title = "Keyboard Handoff " + UUID().uuidString.prefix(8)
        let first = try openNamedEditor(title)
        app.typeText("事实是")
        first.tap()
        let dismissals = app.staticTexts["qa-editor-keyboard-dismissals"]
        let keyboard = app.keyboards.firstMatch
        let returnKey = app.buttons["Return"]
        let backspace = app.keys["delete"]
        XCTAssertTrue(dismissals.waitForExistence(timeout: 4))
        XCTAssertTrue(returnKey.isHittable)

        var count = dismissals.label
        returnKey.tap()
        let second = app.textViews.matching(identifier: "editor-body").element(boundBy: 1)
        XCTAssertTrue(second.waitForExistence(timeout: 4))
        XCTAssertEqual(dismissals.label, count, "The keyboard dismissed while splitting a paragraph")

        app.buttons["editor-format-代码块"].tap()
        let language = app.buttons["editor-code-language"]
        XCTAssertTrue(language.waitForExistence(timeout: 4))
        XCTAssertTrue(backspace.isHittable)
        count = dismissals.label
        backspace.tap()
        XCTAssertTrue(language.waitForNonExistence(timeout: 4))
        XCTAssertEqual(dismissals.label, count, "The keyboard dismissed while deleting an empty code block")
        XCTAssertTrue(keyboard.isHittable)
        app.typeText("继续")
        reopenNote(title)
        XCTAssertEqual(first.value as? String, "事实是继续")
    }
    #endif

    func testBackspaceRemovesSavedEmptyCodeBetweenParagraphs() throws {
        let title = "Saved Empty Code " + UUID().uuidString.prefix(8)
        _ = try openNamedEditor(title)
        chooseMoreFormat("选择全文", in: "选择")
        app.typeText("Before\n~~~swift\n~~~\nAfter")
        app.buttons["完成"].tap()
        reopenNote(title)
        let language = app.buttons["editor-code-language"]
        XCTAssertEqual(language.value as? String, "Swift")
        let code = app.textViews.matching(identifier: "editor-body").element(boundBy: 1)
        code.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        app.keys["delete"].tap()
        XCTAssertTrue(language.waitForNonExistence(timeout: 4))
        app.typeText("!")
        reopenNote(title)
        XCTAssertTrue(bodyField("Before!").exists)
        XCTAssertTrue(bodyField("After").exists)
        XCTAssertFalse(language.exists)
    }

    func testBackspaceClearsPinyinBeforeRemovingOnlyCodeBlock() throws {
        let title = "Only Empty Code " + UUID().uuidString.prefix(8)
        let body = try openNamedEditor(title)
        app.buttons["editor-format-代码块"].tap()
        for letter in "sheji" { app.keys[String(letter)].tap() }
        XCTAssertTrue(app.cells.matching(identifier: "设计").firstMatch.waitForExistence(timeout: 4))
        let language = app.buttons["editor-code-language"]
        let backspace = app.keys["delete"]
        backspace.tap()
        XCTAssertFalse((body.value as? String ?? "").isEmpty)
        for _ in 0..<4 where !(body.value as? String ?? "").isEmpty { backspace.tap() }
        XCTAssertEqual(body.value as? String, "")
        XCTAssertTrue(language.exists)
        backspace.tap()
        XCTAssertTrue(language.waitForNonExistence(timeout: 4))
        XCTAssertEqual(app.buttons["editor-format-段落样式"].value as? String, "正文")
        reopenNote(title)
        XCTAssertEqual(body.value as? String, "")
        XCTAssertFalse(language.exists)
        body.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        app.typeText("继续")
        reopenNote(title)
        XCTAssertEqual(body.value as? String, "继续")
    }

    func testBackspaceRemovesReopenedNumberAndTaskMarkers() throws {
        let title = "Empty List " + UUID().uuidString.prefix(8)
        let body = try openNamedEditor(title)
        let list = app.buttons["editor-format-列表"]
        for style in ["有序列表", "清单"] {
            list.tap()
            formatChoice(style).tap()
            reopenNote(title)
            body.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
            XCTAssertEqual(list.value as? String, style)
            app.keys["delete"].tap()
            XCTAssertEqual(app.buttons["editor-format-段落样式"].value as? String, "正文")
        }
        app.typeText("继续")
        reopenNote(title)
        XCTAssertEqual(body.value as? String, "继续")
    }

    func testBackspaceOnSavedBareBulletPreservesFollowingItem() throws {
        let title = "Saved Bullet " + UUID().uuidString.prefix(8)
        let first = try openNamedEditor(title)
        app.typeText("Seed")
        chooseMoreFormat("选择全文", in: "选择")
        app.typeText("-\n- Next")
        app.buttons["完成"].tap()
        reopenNote(title)
        XCTAssertTrue((first.value as? String ?? "").isEmpty)
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        app.keys["delete"].tap()
        XCTAssertEqual(app.buttons["editor-format-段落样式"].value as? String, "正文")
        app.typeText("Before")
        reopenNote(title)
        XCTAssertEqual(first.value as? String, "Before")
        let next = bodyField("Next")
        next.tap()
        XCTAssertEqual(app.buttons["editor-format-列表"].value as? String, "无序列表")
    }

    func testBackspaceInListAfterCodeDeletesPinyinBeforeMarker() throws {
        let title = "List Pinyin " + UUID().uuidString.prefix(8)
        _ = try openNamedEditor(title)
        app.typeText("Seed")
        chooseMoreFormat("选择全文", in: "选择")
        app.typeText("```\nKept\n```\n\n- ")
        app.buttons["完成"].tap()
        reopenNote(title)
        let item = app.textViews.matching(identifier: "editor-body").element(boundBy: 1)
        item.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        let list = app.buttons["editor-format-列表"]
        for letter in "sheji" { app.keys[String(letter)].tap() }
        XCTAssertTrue(app.cells.matching(identifier: "设计").firstMatch.waitForExistence(timeout: 4))
        let backspace = app.keys["delete"]
        backspace.tap()
        XCTAssertFalse((item.value as? String ?? "").isEmpty)
        for _ in 0..<4 where !(item.value as? String ?? "").isEmpty { backspace.tap() }
        XCTAssertTrue((item.value as? String ?? "").isEmpty)
        XCTAssertEqual(list.value as? String, "无序列表")
        backspace.tap()
        XCTAssertEqual(app.buttons["editor-format-段落样式"].value as? String, "正文")
        app.typeText("继续")
        reopenNote(title)
        XCTAssertTrue(bodyField("Kept").exists && bodyField("继续").exists)
    }

    func testBodyListMenuAndTableSheetReturnToTheCaret() throws {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue]
        launchToNavigation()
        try openRegisteredQAVault()
        openNewNoteEditor()
        let heading = app.descendants(matching: .any)["editor-title"].firstMatch
        heading.tap()
        heading.typeText("Menu " + String(UUID().uuidString.prefix(8)))
        let body = app.textViews["editor-body"].firstMatch
        body.tap()
        app.typeText("AB")
        // Restore the software keyboard with a touch on the stationary text field.
        // Place the caret by key so UIKit's word-boundary tap behavior does not affect A|B.
        body.tap()
        body.typeKey(.rightArrow, modifierFlags: .command)
        body.typeKey(.leftArrow, modifierFlags: [])
        let paragraph = app.buttons["editor-format-段落样式"]
        let lists = app.buttons["editor-format-列表"]
        let toolbar = app.scrollViews["editor-format-scroll"]
        let keyboard = app.keyboards.firstMatch
        let docked = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            keyboard.exists && keyboard.frame.midY < self.app.frame.maxY && toolbar.frame.maxY <= keyboard.frame.minY + 4
        }, object: toolbar)
        XCTAssertEqual(XCTWaiter.wait(for: [docked], timeout: 6), .completed)
        let hitArea = paragraph.frame
        let firstCircle = hitArea.insetBy(dx: 4, dy: 4)
        XCTAssertEqual(toolbar.frame.height, 48, accuracy: 0.5)
        XCTAssertEqual(hitArea.width, 48, accuracy: 0.5)
        XCTAssertEqual(hitArea.height, 48, accuracy: 0.5)
        XCTAssertEqual(firstCircle.minX - toolbar.frame.minX, 12, accuracy: 0.5)
        XCTAssertEqual(lists.frame.insetBy(dx: 4, dy: 4).minX - firstCircle.maxX, 12, accuracy: 0.5)
        paragraph.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.5)).tap()
        keepScreenshot("edit-paragraph-menu")
        formatChoice("四级标题").tap()
        XCTAssertEqual(paragraph.value as? String, "四级标题")
        lists.tap()
        formatChoice("无序列表").tap()
        lists.tap()
        XCTAssertTrue(formatChoice("无序列表").isSelected)
        keepScreenshot("edit-list-menu")
        formatChoice("清单").tap()
        app.buttons["editor-format-段落样式"].tap()
        formatChoice("正文").tap()
        toolbar.swipeLeft()
        let more = app.buttons["editor-format-更多格式"]
        XCTAssertEqual(toolbar.frame.maxX - more.frame.insetBy(dx: 4, dy: 4).maxX, 12, accuracy: 0.5)
        chooseMoreFormat("插入表格", in: "段落与插入")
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
        app.buttons["editor-outline"].tap()
        let choice = outlineHeading(heading)
        scrollOutline(to: choice)
        XCTAssertTrue(choice.isHittable)
        choice.tap()
    }

    private func scrollOutline(to item: XCUIElement) {
        for _ in 0..<4 where !item.isHittable { app.collectionViews.firstMatch.swipeUp() }
    }

    private func outlineHeading(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", title)).firstMatch
    }

    func testNoteFontMenusSelectAndRestoreOverrides() throws {
        let title = "Font choices " + UUID().uuidString.prefix(8)
        let heading = app.buttons["标题字体"], body = app.buttons["正文字体"]
        let panel = app.navigationBars["外观和布局"]

        func openPanel() {
            app.buttons["页面操作"].tap()
            app.buttons["外观和布局"].tap()
            XCTAssertTrue(panel.waitForExistence(timeout: 5))
            XCTAssertEqual(heading.frame.height, 52, accuracy: 1)
        }

        func choose(_ font: String, for field: XCUIElement) {
            field.tap()
            let option = app.buttons[font]
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            keepScreenshot("字体选项-" + font)
            option.tap()
            XCTAssertTrue(option.waitForNonExistence(timeout: 5))
            XCTAssertTrue(panel.buttons["完成"].isHittable)
            XCTAssertEqual(field.value as? String, font)
        }

        app.launchArguments = ["-ios.appearance", "{interfaceTheme = classic; theme = light;}"]
        let editor = try openNamedEditor(title)
        editor.typeText("Font preview")
        app.buttons["editor-finish"].tap()
        openPanel()
        XCTAssertEqual(heading.value as? String, "跟随全局设置")
        choose("衬线体", for: heading)
        XCTAssertEqual(body.value as? String, "跟随全局设置")
        choose("等宽体", for: body)
        keepScreenshot("轻简-笔记外观和布局")
        panel.buttons["完成"].tap()
        app.buttons["返回"].tap()
        app.terminate()

        app.launchArguments = ["-ios.appearance", "{interfaceTheme = minimal; theme = dark;}"]
        launchToNavigation()
        if phone { app.buttons["tab-notes"].tap() }
        let note = app.buttons["打开 " + title]
        XCTAssertTrue(note.waitForExistence(timeout: 6))
        note.tap()
        openPanel()
        XCTAssertEqual(heading.value as? String, "衬线体")
        XCTAssertEqual(body.value as? String, "等宽体")
        keepScreenshot("经典-笔记外观和布局")
        choose("跟随全局设置", for: body)
        XCTAssertEqual(heading.value as? String, "衬线体")
        panel.buttons["完成"].tap()
        app.buttons["页面操作"].tap()
        app.buttons["删除笔记"].tap()
        app.alerts.buttons["移入回收站"].tap()
    }

    func testDetailOutlineLayoutAndEditingVisibility() throws {
        let title = "Outline " + UUID().uuidString.prefix(8)
        let body = try openNamedEditor(title)
        let titleField = app.descendants(matching: .any)["editor-title"].firstMatch
        let outline = app.buttons["editor-outline"]
        let done = app.buttons["editor-finish"]
        let more = app.buttons["页面操作"]
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertFalse(outline.exists)

        body.tap()
        app.typeText("Seed")
        chooseMoreFormat("选择全文", in: "选择")
        let longHeading = "这是一条很长的中文目录标题，用来检查标题超出时是否只显示一行，并在末尾加上省略号"
        let nested = ["## \(longHeading)\n\nSection content.", "### Topic 2\n\nSection content."]
            + (3...16).map { "## Topic \($0)\n\nSection content." }
        let markdown = (["# Overview\n\nFirst paragraph."] + nested + ["# Finish\n\nLast line of the note."])
            .joined(separator: "\n\n")
        app.typeText(markdown)
        app.buttons["完成"].tap()
        XCTAssertTrue(done.waitForExistence(timeout: 6))
        XCTAssertFalse(outline.exists)
        done.tap()
        XCTAssertTrue(outline.waitForExistence(timeout: 5))
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))

        XCTAssertEqual(outline.frame.width, 44, accuracy: 1)
        XCTAssertEqual(outline.frame.height, 44, accuracy: 1)
        XCTAssertGreaterThan(outline.frame.midY, app.frame.midY)
        jump("Overview")
        let overview = bodyField("Overview")
        XCTAssertTrue(overview.waitForExistence(timeout: 5))
        XCTAssertEqual(outline.frame.minX, overview.frame.minX, accuracy: 1)
        keepScreenshot("detail-outline-reading")

        app.scrollViews.firstMatch.swipeDown()
        titleField.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertFalse(outline.exists)
        done.tap()
        XCTAssertTrue(outline.waitForExistence(timeout: 5))

        more.tap()
        let appearance = app.buttons["外观和布局"]
        XCTAssertTrue(appearance.waitForExistence(timeout: 5))
        XCTAssertFalse(app.collectionViews.buttons["大纲"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.54)).tap()
        XCTAssertTrue(appearance.waitForNonExistence(timeout: 5))

        let anchor = outline.frame
        outline.tap()
        XCTAssertTrue(app.collectionViews.firstMatch.waitForExistence(timeout: 5))
        let first = outlineHeading("Overview")
        let child = outlineHeading("Topic 2")
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertLessThan(first.frame.midY, child.frame.midY)
        XCTAssertLessThan(first.frame.midY, anchor.midY)
        keepScreenshot("detail-outline-menu")
        let longItem = outlineHeading(longHeading)
        XCTAssertTrue(longItem.isHittable)
        XCTAssertEqual(longItem.frame.height, first.frame.height, accuracy: 1)
        let finish = outlineHeading("Finish")
        scrollOutline(to: finish)
        XCTAssertTrue(finish.isHittable)
        finish.tap()
        let last = bodyField("Last line of the note.")
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        XCTAssertTrue(last.isHittable)
        XCTAssertLessThan(last.frame.maxY, outline.frame.minY)
        XCTAssertFalse(keyboard.exists)
        keepScreenshot("detail-outline-last-heading")

        last.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertFalse(outline.exists)
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        keepScreenshot("detail-outline-editing")
        done.tap()
        XCTAssertTrue(outline.waitForExistence(timeout: 5))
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
        XCTAssertEqual(second.frame.minY - first.frame.maxY, 12, accuracy: 1)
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
        let language = app.buttons.matching(identifier: "editor-code-language").firstMatch
        XCTAssertEqual(language.value as? String, "TypeScript")
        shot("代码块")
        XCTAssertEqual(code.frame.minX - before.frame.minX, 8, accuracy: 1)
        XCTAssertEqual(language.frame.minY - before.frame.maxY, 14, accuracy: 1)
        XCTAssertEqual(code.frame.minY, language.frame.maxY, accuracy: 1)
        XCTAssertEqual(text("代码块之后").frame.minY - code.frame.maxY, 22, accuracy: 1)
        XCTAssertEqual(plain.frame.height, 40, accuracy: 1)
        let source = try XCTUnwrap(code.value as? String)
        XCTAssertGreaterThanOrEqual(code.frame.height, CGFloat(source.components(separatedBy: "\n").count) * 20)
        XCTAssertTrue(source.contains("\n\nfunction inspectSpacing() {\n  return"))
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
        XCTAssertEqual(cell("Footer").frame.midX, app.frame.midX, accuracy: 1,
                       "A table that fits should keep both text-column margins")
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
        XCTAssertGreaterThan(cell("ID").frame.width, app.frame.width)
        XCTAssertFalse(app.staticTexts["左右滚动查看完整表格"].exists)
        XCTAssertEqual(cell("ID").frame.minX, cell("Region").frame.minX, accuracy: 1)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let y = cell("ID").frame.midY
        let edge = origin.withOffset(CGVector(dx: app.frame.width - 8, dy: y))
        let start = cell("ID").frame.minX
        edge.press(forDuration: 0.1, thenDragTo: origin.withOffset(CGVector(dx: app.frame.width - 125, dy: y)),
                   withVelocity: .slow, thenHoldForDuration: 0.15)
        XCTAssertLessThan(cell("ID").frame.minX, start - 8, "A swipe in the outer margin should scroll the wide table")
        keepScreenshot("wide-table-crosses-margins")
        let last = cell("End")
        for _ in 0..<5 where !last.isHittable || last.frame.maxX > app.frame.maxX {
            edge.press(forDuration: 0.1, thenDragTo: origin.withOffset(CGVector(dx: 36, dy: y)))
        }
        XCTAssertTrue(last.isHittable)
        XCTAssertLessThanOrEqual(last.frame.maxX, app.frame.maxX)
        keepScreenshot("wide-table-last-column")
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
        for theme in ["minimal", "classic"] {
            app.launchArguments = ["-ios.appearance", "{interfaceTheme = " + theme + ";}", "-ios.collection.layout", "list"]
            launchToNavigation()
            app.buttons["tab-notes"].tap()
            let rows = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 "))
            let row = rows.firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            let moduleInset: CGFloat = theme == "minimal" ? 8 : 0
            XCTAssertEqual(row.frame.minX, 12 + moduleInset, accuracy: 1)
            XCTAssertEqual(app.frame.width - row.frame.maxX, 12 + moduleInset, accuracy: 1)
            XCTAssertEqual(row.frame.height, 44, accuracy: 1)
            let strip = app.segmentedControls.firstMatch
            XCTAssertEqual(strip.frame.minX, 12, accuracy: 0.5)
            XCTAssertEqual(app.frame.width - strip.frame.maxX, 12, accuracy: 0.5)
            XCTAssertEqual(row.frame.minY - strip.frame.maxY, 12 + moduleInset, accuracy: 1)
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
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        try "出发去 #旅行 #海边".write(to: folder.appendingPathComponent("行程.md"), atomically: true, encoding: .utf8)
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

    func testTagDestinationAndQuickCaptureTagButton() throws {
        try XCTSkipUnless(phone, "Uses the iPhone bottom bar.")
        let vaultID = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(vaultID, isDirectory: true)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: vaultID)
        app.launchArguments += ["-ios.appearance", "{interfaceTheme = minimal; theme = light;}"]
        try "周末的 #旅行 #三餐 #阅读 计划。".write(to: folder.appendingPathComponent("出行清单.md"), atomically: true, encoding: .utf8)
        try #"{"pinned":[],"icons":{"旅行":"icon:airplane","三餐":"🍜"}}"#.write(
            to: folder.appendingPathComponent(".memocard/tag-preferences.json"), atomically: true, encoding: .utf8)
        launchToNavigation()
        selectPhoneDestination("tags")
        XCTAssertTrue(app.segmentedControls.buttons["标签群组"].waitForExistence(timeout: 5))
        XCTAssertTrue(navigation.isSelected)
        keepScreenshot("底部导航-标签")
        app.buttons["quick-capture"].tap()
        let picker = app.buttons["capture-tag-picker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertEqual(picker.label, "插入标签")
        XCTAssertFalse(app.buttons["tab-notes"].exists)
        keepScreenshot("快速输入-标签")
        picker.tap()
        let input = app.textViews["快速输入内容"]
        XCTAssertEqual(input.value as? String, "#")
        let suggestion = app.tables["capture-tag-suggestions"].cells["旅行"]
        XCTAssertTrue(suggestion.waitForExistence(timeout: 5))
        XCTAssertTrue(app.tables["capture-tag-suggestions"].cells["三餐"].exists)
        XCTAssertTrue(app.tables["capture-tag-suggestions"].cells["阅读"].exists)
        keepScreenshot("capture-suggestion-icons")
        suggestion.tap()
        XCTAssertEqual((input.value as? String)?.trimmingCharacters(in: .whitespaces), "#旅行")
        input.typeText("#三餐 #阅读 ")
        XCTAssertEqual(input.value as? String, "#旅行 #三餐 #阅读 ")
        keepScreenshot("capture-markdown-tags")
        app.buttons["记录"].tap()
        XCTAssertTrue(input.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tab-notes"].waitForExistence(timeout: 5))
        let saved = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "md" && $0.lastPathComponent != "出行清单.md" }
        let note = try XCTUnwrap(saved.first)
        XCTAssertTrue(try String(contentsOf: note, encoding: .utf8).contains("#旅行 #三餐 #阅读"))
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

    func testPropertyFooterSpacingAndDisclosure() throws {
        try XCTSkipUnless(phone, "Checks the iPhone property sheet.")
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        app.launchArguments += ["-ios.appearance", "{interfaceTheme = minimal; theme = light;}"]
        try "Sample body".write(to: folder.appendingPathComponent("Sample.md"), atomically: true, encoding: .utf8)
        try #"{"order":[],"visibility":{"system:filename":"hidden"}}"#
            .write(to: folder.appendingPathComponent(".memocard/property-layout.json"), atomically: true, encoding: .utf8)
        launchToNavigation()
        app.buttons["tab-notes"].tap()
        app.buttons["打开 Sample"].tap()
        app.buttons["查看属性"].tap()

        let more = app.buttons["更多属性"], collapse = app.buttons["收起"], add = app.buttons["添加属性"]
        let filename = app.staticTexts["文件名"]
        func checkRows(_ toggle: XCUIElement, after field: XCUIElement) {
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            XCTAssertEqual(toggle.frame.height, 44, accuracy: 1)
            XCTAssertEqual(add.frame.height, toggle.frame.height, accuracy: 1)
            XCTAssertEqual(toggle.frame.midY - field.frame.midY, 44, accuracy: 1)
            XCTAssertEqual(add.frame.minX, toggle.frame.minX, accuracy: 1)
            XCTAssertEqual(add.frame.minY - toggle.frame.maxY, 24, accuracy: 1)
        }
        checkRows(more, after: app.buttons["property-value-system:createdAt"])
        XCTAssertFalse(filename.exists)
        keepScreenshot("property-footer-collapsed")
        more.tap()
        checkRows(collapse, after: filename)
        keepScreenshot("property-footer-expanded")
        collapse.tap()
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        XCTAssertFalse(filename.exists)
        add.tap()
        XCTAssertTrue(app.navigationBars["添加属性"].waitForExistence(timeout: 5))
    }

    func testAddPropertyTitleStaysBetweenNavigationActions() throws {
        try XCTSkipUnless(phone, "Checks the iPhone property sheet.")
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        app.launchArguments += ["-ios.appearance", "{interfaceTheme = minimal; theme = light;}"]
        launchToNavigation()
        openNewNoteEditor()
        app.textViews["editor-title"].tap()
        app.textViews["editor-title"].typeText("Field note")
        app.buttons["查看属性"].tap()
        app.buttons["添加属性"].tap()

        let bar = app.navigationBars["添加属性"]
        let title = bar.staticTexts["添加属性"]
        let cancel = bar.buttons["取消"], save = bar.buttons["保存"]
        func checkHeader() {
            XCTAssertTrue(title.waitForExistence(timeout: 5))
            XCTAssertEqual(title.frame.midX, bar.frame.midX, accuracy: 2)
            XCTAssertEqual(title.frame.midY, cancel.frame.midY, accuracy: 3)
            XCTAssertEqual(title.frame.midY, save.frame.midY, accuracy: 3)
        }
        checkHeader()
        XCTAssertFalse(save.isEnabled)
        let name = app.textFields["属性名称"]
        name.tap()
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        checkHeader()
        keepScreenshot("add-property-inline-title")
        name.typeText("Place")
        let value = app.descendants(matching: .any)["property-value"].firstMatch
        value.tap()
        value.typeText("Paris")
        save.tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Paris"].exists || app.buttons.matching(NSPredicate(format: "value == %@", "Paris")).firstMatch.exists)
    }

    func testChangeCreationTimeFromProperties() throws {
        try XCTSkipUnless(phone, "Uses iPhone note navigation.")
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        app.launchArguments += ["-ios.appearance", "{interfaceTheme = minimal; theme = light;}"]
        let file = folder.appendingPathComponent("Field.md")
        try "---\n\"memocard:createdAt\": \"2024-06-12T12:34:00Z\"\n---\n#field".write(to: file, atomically: true, encoding: .utf8)
        func openProperties() {
            launchToNavigation()
            app.buttons["tab-notes"].tap()
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 Field")).firstMatch.tap()
            app.buttons["查看属性"].tap()
        }
        openProperties()
        let field = app.buttons["property-value-system:createdAt"]
        let original = try XCTUnwrap(field.value as? String)
        field.tap()
        let previousDay = app.datePickers.buttons.matching(NSPredicate(format: "label MATCHES %@", ".*(?<![0-9])11(?![0-9]).*")).firstMatch
        XCTAssertTrue(previousDay.waitForExistence(timeout: 5))
        previousDay.tap()
        app.buttons["取消"].tap()
        XCTAssertEqual(field.value as? String, original)
        field.tap()
        previousDay.tap()
        keepScreenshot("property-created-at-editor")
        app.buttons["保存"].tap()
        XCTAssertTrue(app.navigationBars["创建时间"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let changed = try XCTUnwrap(field.value as? String)
        XCTAssertNotEqual(changed, original)
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("2024-06-11T12:34:"))
        app.terminate()
        openProperties()
        XCTAssertEqual(field.value as? String, changed)
    }

    func testPropertySheetsMatchAppearanceSheetCorners() throws {
        try XCTSkipUnless(phone, "Compares the outer corners of iPhone sheets.")
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        app.launchArguments += ["-ios.appearance", "{interfaceTheme = minimal; theme = light;}"]
        launchToNavigation()
        openNewNoteEditor()

        // Measure the sheet's top edge at two insets relative to the flat part of the same edge.
        func cornerProfile(_ title: String) throws -> [Int] {
            let bar = app.navigationBars[title]
            XCTAssertTrue(bar.waitForExistence(timeout: 5))
            let frame = bar.frame
            let image = try XCTUnwrap(app.screenshot().image.cgImage)
            let scale = CGFloat(image.width) / app.frame.width
            func edge(at x: CGFloat) throws -> Int {
                for y in stride(from: Int(frame.midY), through: max(0, Int(frame.minY) - 48), by: -1) {
                    let pixel = try rgb(in: image, at: CGPoint(x: x * scale, y: CGFloat(y) * scale))
                    if pixel[0] < 230 { return y }
                }
                XCTFail("Could not locate the top edge of \(title) at x=\(x).")
                return 0
            }
            let flat = try edge(at: frame.width / 4)
            return try [3, 8].map { try edge(at: CGFloat($0)) - flat }
        }

        app.buttons["页面操作"].tap()
        app.buttons["外观和布局"].tap()
        let reference = try cornerProfile("外观和布局")
        XCTAssertGreaterThan(reference[0], reference[1])
        keepScreenshot("property-corner-reference")
        app.buttons["完成"].tap()
        app.buttons["查看属性"].tap()
        func check(_ title: String) throws {
            for (actual, expected) in zip(try cornerProfile(title), reference) {
                XCTAssertEqual(Double(actual), Double(expected), accuracy: 2, title)
            }
        }
        try check("属性")
        keepScreenshot("property-corner-overview")
        app.buttons["添加属性"].tap()
        try check("添加属性")
        app.buttons["取消"].tap()
        app.buttons["编辑内容类型"].tap()
        try check("内容类型")
        keepScreenshot("property-corner-content-type")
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

    private func scrollTagForm(to row: XCUIElement) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.56))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        let bottom = app.frame.maxY - 24
        for _ in 0..<4 where !row.isHittable || row.frame.maxY > bottom {
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(row.isHittable)
    }

    private func searchEmoji(_ query: String, glyph: String) -> XCUIElement {
        let search = app.textFields["tag-glyph-search"]
        search.tap()
        search.typeText(query)
        return app.buttons["emoji-" + glyph]
    }

    private func tagFormIconFill() throws -> [UInt8] {
        let icon = app.buttons["更换图标"].frame
        let image = try XCTUnwrap(app.screenshot().image.cgImage)
        let scale = CGFloat(image.width) / app.frame.width
        return try rgb(in: image, at: CGPoint(x: (icon.midX - 12) * scale, y: icon.midY * scale))
    }

    func testTagOptionSettingsSurviveReopen() throws {
        try XCTSkipUnless(phone, "Checks the iPhone note and tag directory editors.")
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        app.launchArguments += ["-ios.appearance", "{theme = light;}"]
        let file = folder.appendingPathComponent("周末.md")
        try "---\ntags: [trip]\n---\n周末 #trip".write(to: file, atomically: true, encoding: .utf8)
        let other = folder.appendingPathComponent("行程.md")
        try "行程 #trip".write(to: other, atomically: true, encoding: .utf8)

        let tags = app.buttons["property-value-system:tags"]
        let icon = app.buttons["更换图标"]
        let preview = app.navigationBars.descendants(matching: .any)["tag-form-preview"]
        let name = app.textFields["名称"]
        let details = app.textFields["说明"]
        func chooseColor(_ title: String) {
            let row = app.buttons[title]
            scrollTagForm(to: row)
            row.tap()
            XCTAssertTrue(row.isSelected)
        }
        func openNoteTags() {
            app.buttons["tab-notes"].tap()
            app.buttons["打开 周末"].tap()
            app.buttons["查看属性"].tap()
            tags.tap()
        }
        launchToNavigation()
        openNoteTags()
        app.buttons["编辑 trip"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertEqual(preview.label, "trip")
        name.tap()
        name.typeText("x")
        XCTAssertEqual(preview.label, "tripx")
        details.tap()
        details.typeText("Weekend notes")
        icon.tap()
        app.segmentedControls.buttons["Emoji"].tap()
        searchEmoji("灵感", glyph: "💡").tap()
        XCTAssertEqual(preview.value as? String, "💡，默认")
        chooseColor("蓝色")
        XCTAssertEqual(preview.value as? String, "💡，蓝色")
        keepScreenshot("note-properties-tag-editor")
        app.buttons["保存"].tap()
        XCTAssertTrue(app.buttons["移除 tripx"].waitForExistence(timeout: 8))
        app.buttons["property-options-done"].tap()
        XCTAssertEqual(tags.value as? String, "tripx")
        dismissNoteProperties()
        XCTAssertTrue((app.textViews["editor-body"].firstMatch.value as? String)?.contains("#tripx") == true)
        XCTAssertTrue(try String(contentsOf: other, encoding: .utf8).contains("#tripx"))

        app.buttons["返回"].tap()
        selectPhoneDestination("tags")
        app.segmentedControls.buttons["全部"].tap()
        app.buttons["添加标签"].tap()
        app.buttons["新建标签"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertEqual(preview.label, "标签名称")
        XCTAssertFalse(app.buttons["保存"].isEnabled)
        name.tap()
        name.typeText("books")
        XCTAssertEqual(preview.label, "books")
        icon.tap()
        app.segmentedControls.buttons["图标"].tap()
        app.buttons["书籍"].tap()
        XCTAssertEqual(preview.value as? String, "书籍，默认")
        chooseColor("紫色")
        XCTAssertEqual(preview.value as? String, "书籍，紫色")
        XCTAssertFalse(app.buttons["删除标签"].exists)
        keepScreenshot("new-tag-live-preview")
        app.buttons["保存"].tap()
        XCTAssertTrue(directoryTagButton(named: "books").waitForExistence(timeout: 8))
        directoryTagButton(named: "tripx").tap()
        let headingIcon = app.collectionViews["library-collection"].buttons["编辑标签"]
        headingIcon.tap()
        XCTAssertEqual(name.value as? String, "tripx")
        XCTAssertEqual(details.value as? String, "Weekend notes")
        XCTAssertEqual(icon.value as? String, "💡")
        XCTAssertEqual(preview.value as? String, "💡，蓝色")
        let blueFill = try tagFormIconFill()
        XCTAssertGreaterThan(blueFill[2], blueFill[0])
        chooseColor("黄色")
        XCTAssertEqual(preview.value as? String, "💡，黄色")
        let yellowFill = try tagFormIconFill()
        XCTAssertGreaterThan(yellowFill[0], yellowFill[2])
        keepScreenshot("tag-emoji-yellow-background")
        app.buttons["取消"].tap()
        headingIcon.tap()
        XCTAssertEqual(preview.value as? String, "💡，蓝色")
        icon.tap()
        app.segmentedControls.buttons["图标"].tap()
        app.buttons["书籍"].tap()
        chooseColor("绿色")
        XCTAssertEqual(preview.value as? String, "书籍，绿色")
        keepScreenshot("tag-preview-color-list")
        app.buttons["保存"].tap()
        XCTAssertTrue(headingIcon.waitForExistence(timeout: 8))
        XCTAssertEqual(headingIcon.value as? String, "书籍")

        app.terminate()
        launchToNavigation()
        openNoteTags()
        app.buttons["编辑 tripx"].tap()
        XCTAssertEqual(icon.value as? String, "书籍")
        XCTAssertEqual(preview.value as? String, "书籍，绿色")
        XCTAssertEqual(details.value as? String, "Weekend notes")
        let delete = app.buttons["删除标签"]
        scrollTagForm(to: delete)
        XCTAssertEqual(delete.frame.minY - app.buttons["红色"].frame.maxY, 16, accuracy: 1)
        keepScreenshot("tag-delete-below-colors")
        delete.tap()
        app.buttons["删除"].tap()
        XCTAssertTrue(app.buttons["property-options-done"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["移除 tripx"].exists)
        app.buttons["property-options-done"].tap()
        XCTAssertEqual(tags.value as? String ?? "", "")
        XCTAssertFalse(try String(contentsOf: other, encoding: .utf8).contains("#tripx"))
    }

    func testBlankNoteCanSelectImageTypeBeforeEnteringContent() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        launchToNavigation()
        openNewNoteEditor()
        let properties = app.buttons["查看属性"]
        let type = app.buttons["编辑内容类型"]
        properties.tap()
        type.tap()
        app.buttons["图片"].tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "图片"), object: type)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 8), .completed)
        dismissNoteProperties()
        XCTAssertFalse(app.buttons["重试保存"].exists)

        let title = app.textViews["editor-title"]
        title.tap()
        title.typeText("Image first")
        app.buttons["editor-finish"].tap()
        reopenNote("Image first")
        properties.tap()
        XCTAssertTrue(type.waitForExistence(timeout: 8))
        XCTAssertEqual(type.value as? String, "图片")
    }

    func testContentTypeUsesFixedChoicesAndRestoresInference() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        try "Another note".write(to: folder.appendingPathComponent("Another.md"), atomically: true, encoding: .utf8)
        launchToNavigation()
        openNewNoteEditor()
        let title = app.textViews["editor-title"]
        title.tap()
        title.typeText("Content type " + String(UUID().uuidString.prefix(8)))
        let properties = app.buttons["查看属性"]
        let type = app.buttons["编辑内容类型"]
        properties.tap()
        XCTAssertTrue(type.waitForExistence(timeout: 8))
        XCTAssertEqual(type.value as? String, "手记")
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
        let imageIcon = app.buttons["编辑图片图标"]
        let noteIcon = app.buttons["编辑手记图标"]
        XCTAssertEqual(imageIcon.value as? String, "图片")
        imageIcon.tap()
        app.segmentedControls.buttons["Emoji"].tap()
        XCTAssertTrue(app.buttons["emoji-😀"].waitForExistence(timeout: 5))
        app.buttons["动物与自然"].tap()
        XCTAssertTrue(app.buttons["动物与自然"].isSelected)
        XCTAssertTrue(app.buttons["emoji-🐵"].isHittable)
        keepScreenshot("ios-emoji-browser")
        searchEmoji("摄影", glyph: "📷").tap()
        XCTAssertEqual(imageIcon.value as? String, "📷")
        noteIcon.tap()
        app.buttons["书籍"].tap()
        XCTAssertEqual(noteIcon.value as? String, "书籍")
        keepScreenshot("content-type-option-icons")
        XCTAssertFalse(app.buttons["属性操作"].exists)
        XCTAssertTrue(app.buttons["图片"].isSelected)
        XCTAssertFalse(app.buttons["手记"].isSelected)
        XCTAssertFalse(app.buttons["自动"].exists)
        app.buttons["手记"].tap()
        XCTAssertTrue(app.textFields["property-value"].waitForNonExistence(timeout: 8))
        dismissNoteProperties()
        properties.tap()
        XCTAssertTrue(type.waitForExistence(timeout: 8))
        XCTAssertEqual(type.value as? String, "手记")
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
        app.terminate()
        launchToNavigation()
        app.buttons["tab-notes"].tap()
        app.buttons["打开 Another"].tap()
        properties.tap()
        type.tap()
        XCTAssertTrue(app.buttons["手记"].isSelected)
        XCTAssertEqual(noteIcon.value as? String, "书籍")
        XCTAssertEqual(imageIcon.value as? String, "📷")
        imageIcon.tap()
        XCTAssertTrue(app.buttons["物品"].isSelected)
        searchEmoji("👩🏽‍🚀", glyph: "👩🏽‍🚀").tap()
        XCTAssertEqual(imageIcon.value as? String, "👩🏽‍🚀")
        imageIcon.tap()
        app.buttons["恢复默认图标"].tap()
        XCTAssertEqual(imageIcon.value as? String, "图片")
        XCTAssertEqual(noteIcon.value as? String, "书籍")
    }

    func testPropertyRowHeightAndCheckboxPersistence() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        openNewNoteEditor()
        let title = app.textViews["editor-title"]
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
        let menu = app.buttons["页面操作"]
        let pin = app.buttons["置顶笔记"]
        let delete = app.buttons["删除笔记"]
        XCTAssertFalse(pin.exists)
        menu.tap()
        keepScreenshot("note-detail-actions")
        XCTAssertTrue(pin.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["外观和布局"].exists)
        XCTAssertTrue(delete.exists)
        XCTAssertLessThan(pin.frame.midY, delete.frame.midY)
        XCTAssertFalse(app.buttons["文本格式"].exists || app.buttons["添加图片"].exists || app.buttons["保存笔记"].exists)
        pin.tap()
        menu.tap()
        let unpin = app.buttons["取消置顶"]
        XCTAssertTrue(unpin.waitForExistence(timeout: 5))
        XCTAssertFalse(pin.exists)
        keepScreenshot("note-detail-pinned-actions")
        unpin.tap()
        menu.tap()
        XCTAssertTrue(pin.waitForExistence(timeout: 5))
        XCTAssertFalse(unpin.exists)
        pin.tap()
        app.buttons["返回"].tap()
        app.segmentedControls.buttons["已固定"].tap()
        let row = app.buttons["打开 " + title]
        XCTAssertTrue(row.waitForExistence(timeout:5)); row.tap()
        menu.tap()
        XCTAssertTrue(unpin.waitForExistence(timeout: 5))
        XCTAssertLessThan(unpin.frame.midY, delete.frame.midY)
        delete.tap()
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
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        try "Field note #field".write(to: folder.appendingPathComponent("Field note.md"), atomically: true, encoding: .utf8)
        launchToNavigation()
        let name = "Design notes"
        selectPhoneDestination("tags")
        app.buttons["添加标签"].tap(); app.buttons["新建标签群组"].tap()
        let preview = app.navigationBars.descendants(matching: .any)["tag-form-preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertEqual(preview.label, "群组名称")
        XCTAssertFalse(app.buttons["保存"].isEnabled)
        let nameField = app.textFields["名称"]
        nameField.tap(); nameField.typeText(name)
        XCTAssertEqual(preview.label, name)
        let details = app.textFields["说明"]
        details.tap(); details.typeText("Design references")
        app.buttons["更换图标"].tap()
        app.buttons["书籍"].tap()
        XCTAssertEqual(preview.value as? String, "书籍，默认")
        app.buttons["tag-form-membership"].tap()
        let memberSearch = app.textFields["tag-membership-search"]
        memberSearch.tap(); memberSearch.typeText("field")
        let member = app.buttons["tag-member-field"]
        member.tap()
        XCTAssertTrue(member.isSelected)
        let memberBar = app.navigationBars["群组成员"]
        memberBar.buttons.firstMatch.tap()
        XCTAssertEqual(nameField.value as? String, name)
        let blue = app.buttons["蓝色"]
        scrollTagForm(to: blue)
        blue.tap()
        XCTAssertTrue(blue.isSelected)
        XCTAssertEqual(preview.value as? String, "书籍，蓝色")
        XCTAssertFalse(app.buttons["删除群组"].exists)
        keepScreenshot("new-tag-group-preview")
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
        XCTAssertEqual(preview.value as? String, "书籍，蓝色")
        XCTAssertEqual(app.buttons["更换图标"].value as? String, "书籍")
        let membership = app.buttons["tag-form-membership"]
        XCTAssertEqual(membership.label, "群组成员")
        XCTAssertEqual(membership.value as? String, "1 个标签")
        membership.tap()
        XCTAssertTrue(member.isSelected)
        memberBar.buttons.firstMatch.tap()
        details.tap()
        app.typeText("2026")
        let editedDetails = try XCTUnwrap(details.value as? String)
        XCTAssertTrue(editedDetails.contains("2026"))
        XCTAssertEqual(editedDetails.replacingOccurrences(of: "2026", with: ""), "Design references")
        app.buttons["保存"].tap()
        app.buttons["群组操作 " + name].tap()
        app.buttons["编辑群组"].tap()
        XCTAssertEqual(details.value as? String, editedDetails)
        let green = app.buttons["绿色"]
        scrollTagForm(to: green)
        green.tap()
        XCTAssertEqual(preview.value as? String, "书籍，绿色")
        app.buttons["取消"].tap()
        try XCTUnwrap(memberBelowGroup()).tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "打开 Field note")).firstMatch.waitForExistence(timeout:6))
        XCTAssertTrue(navigation.isSelected)
        tagNotesBar.buttons.firstMatch.tap()
        XCTAssertTrue(app.segmentedControls.buttons["标签群组"].isSelected)
        XCTAssertEqual(group.value as? String, "已展开")
        XCTAssertNotNil(memberBelowGroup())
        app.buttons["群组操作 " + name].tap()
        app.buttons["编辑群组"].tap()
        XCTAssertEqual(preview.value as? String, "书籍，蓝色")
        let delete = app.buttons["删除群组"]
        scrollTagForm(to: delete)
        XCTAssertEqual(delete.frame.minY - app.buttons["红色"].frame.maxY, 16, accuracy: 1)
        delete.tap()
        app.buttons["删除"].tap()
        XCTAssertTrue(group.waitForNonExistence(timeout: 5))
    }

    func testTagFormRoundTrip() throws {
        launchToNavigation()
        try openRegisteredQAVault()
        let name = "form" + UUID().uuidString.prefix(6).lowercased()
        if phone { selectPhoneDestination("tags") }
        else { navigation.tap(); app.buttons["标签"].tap() }
        app.buttons["添加标签"].tap()
        app.buttons["新建标签"].tap()
        app.textFields["名称"].tap()
        app.textFields["名称"].typeText(name)
        let details = app.textFields["说明"]
        details.tap()
        let singleLineHeight = details.frame.height
        details.typeText("Tag details")
        let extra = String(repeating: " More notes.", count: 11)
        details.typeText(extra)
        XCTAssertGreaterThan(details.frame.height, singleLineHeight + 20)
        keepScreenshot("tag-description-wrapped")
        details.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: extra.count))
        XCTAssertEqual(details.value as? String, "Tag details")
        XCTAssertEqual(details.frame.height, singleLineHeight, accuracy: 1)
        keepScreenshot("tag-description-single")
        app.buttons["更换图标"].tap()
        app.segmentedControls.buttons["Emoji"].tap()
        searchEmoji("灵感", glyph: "💡").tap()
        app.buttons["tag-form-membership"].tap()
        let choices = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "tag-member-", "Design "))
        let group = choices.firstMatch
        let hasGroup = group.exists
        if hasGroup { group.tap(); XCTAssertTrue(group.isSelected) }
        app.navigationBars["加入群组"].buttons.firstMatch.tap()
        let membership = app.buttons["tag-form-membership"]
        XCTAssertEqual(membership.label, "加入群组")
        XCTAssertEqual(membership.value as? String, hasGroup ? "1 个群组" : "0 个群组")
        app.buttons["保存"].tap()
        let tag = directoryTagButton(named: name)
        for _ in 0..<12 where !tag.isHittable { app.scrollViews.firstMatch.swipeUp() }
        tag.tap()
        XCTAssertTrue(app.staticTexts["这个标签下还没有笔记"].waitForExistence(timeout: 5))
        XCTAssertTrue(tagNotesHeading(name).exists)
        let icon = app.collectionViews["library-collection"].buttons["编辑标签"]
        XCTAssertEqual(icon.value as? String, "💡")
        icon.tap()
        app.buttons["更换图标"].tap()
        app.segmentedControls.buttons["图标"].tap()
        app.buttons["书籍"].tap()
        XCTAssertTrue(app.navigationBars["选择图标"].waitForNonExistence(timeout: 5))
        app.buttons["保存"].tap()
        XCTAssertEqual(icon.value as? String, "书籍")
        let menu = tagNotesBar.buttons["页面操作"]
        menu.tap()
        XCTAssertFalse(app.buttons["置顶标签"].exists)
        app.buttons["编辑标签"].tap()
        XCTAssertEqual(app.textFields["说明"].value as? String, "Tag details")
        XCTAssertEqual(app.buttons["更换图标"].value as? String, "书籍")
        app.buttons["更换图标"].tap()
        app.buttons["恢复默认图标"].tap()
        app.buttons["取消"].tap()
        tagNotesBar.buttons.firstMatch.tap()
        tag.tap()
        let filter = tagNotesBar.buttons["筛选笔记"]
        filter.tap()
        let search = app.textFields["collection-filter-search"]
        search.tap()
        search.typeText("有链接")
        app.buttons["filter-option-links"].tap()
        dismissFilterSheet()
        XCTAssertEqual(icon.value as? String, "书籍")
        icon.tap()
        app.buttons["更换图标"].tap()
        app.buttons["恢复默认图标"].tap()
        XCTAssertTrue(app.navigationBars["选择图标"].waitForNonExistence(timeout: 5))
        app.buttons["保存"].tap()
        XCTAssertEqual(icon.value as? String, "默认")
        icon.tap()
        app.buttons["更换图标"].tap()
        app.segmentedControls.buttons["Emoji"].tap()
        searchEmoji("灵感", glyph: "💡").tap()
        XCTAssertTrue(app.navigationBars["选择图标"].waitForNonExistence(timeout: 5))
        app.buttons["保存"].tap()
        menu.tap()
        XCTAssertFalse(app.buttons["置顶标签"].exists)
        app.buttons["编辑标签"].tap()
        XCTAssertEqual(app.buttons["更换图标"].value as? String, "💡")
        let renamed = name + "new"
        let nameField = app.textFields["名称"]
        nameField.tap()
        nameField.typeText("new")
        XCTAssertEqual(nameField.value as? String, renamed)
        app.buttons["保存"].tap()
        XCTAssertTrue(tagNotesHeading(renamed).waitForExistence(timeout: 8))
        XCTAssertEqual(icon.value as? String, "💡")
        XCTAssertEqual(filter.value as? String, "已选 1 项")
        menu.tap()
        app.buttons["编辑标签"].tap()
        XCTAssertEqual(nameField.value as? String, renamed)
        scrollTagForm(to: app.buttons["删除标签"])
        app.buttons["删除标签"].tap()
        app.buttons["删除"].tap()
        XCTAssertTrue(app.segmentedControls.buttons["全部"].waitForExistence(timeout: 8))
        XCTAssertFalse(directoryTagButton(named: renamed).exists)
        XCTAssertFalse(tag.exists)
        directoryTagButton(named: "field").tap()
        tagNotesBar.buttons["页面操作"].tap()
        XCTAssertTrue(app.buttons["编辑标签"].exists)
        keepScreenshot("tag-notes-edit-menu")
    }

    private func pickPhotos(count: Int = 1, startingAt: Int = 0) {
        let images = app.images.matching(NSPredicate(format:"identifier == %@ OR label BEGINSWITH %@ OR label BEGINSWITH %@", "PXGGridLayout-Info","照片,","Photo,"))
        for index in 0..<count {
            let photo = images.element(boundBy: startingAt + index)
            XCTAssertTrue(photo.waitForExistence(timeout: 25), app.debugDescription)
            photo.tap()
        }
        let confirm = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label IN %@", "Add", ["Add", "添加"])).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        confirm.tap()
    }

    func testQuickCaptureRecordsPhotoWithoutText() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        launchToNavigation()
        let capture = app.buttons["quick-capture"]
        XCTAssertTrue(capture.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        capture.tap()
        app.buttons["添加图片"].tap()
        pickPhotos(count: 2)
        let previews = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "预览图片"))
        let preview = previews.element(boundBy: 1)
        XCTAssertTrue(preview.waitForExistence(timeout: 15), app.debugDescription)
        keepScreenshot("capture-photo-borders")
        let removeButtons = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "移除图片"))
        let remove = removeButtons.element(boundBy: 1)
        XCTAssertEqual(remove.frame.width, 44, accuracy: 1)
        XCTAssertEqual(remove.frame.height, 44, accuracy: 1)
        preview.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.75)).tap()
        app.buttons["关闭图片"].tap()
        remove.tap()
        XCTAssertEqual(previews.count, 1)
        app.buttons["记录"].tap()
        XCTAssertTrue(previews.firstMatch.waitForNonExistence(timeout: 8))
        XCTAssertEqual(app.buttons["quick-capture"].label, "记下此刻的想法…")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("新内容.md").path))
    }

    func testRemovingCapturePhotoKeepsRestoredThumbnailVisible() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        launchToNavigation()
        let capture = app.buttons["quick-capture"]
        XCTAssertTrue(capture.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        capture.tap()
        app.buttons["添加图片"].tap()
        pickPhotos(count: 2)
        let previews = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "预览图片"))
        let second = previews.element(boundBy: 1)
        XCTAssertTrue(second.waitForExistence(timeout: 15))
        let retainedID = second.identifier
        app.buttons["更多记录操作"].tap()
        app.buttons["保留草稿"].tap()
        XCTAssertTrue(app.buttons["继续编辑"].waitForExistence(timeout: 8))
        app.terminate()

        // Give the surviving image an unambiguous pixel signature after cold draft restoration.
        let marker = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).pngData { context in
            UIColor.magenta.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        try marker.write(to: folder.appendingPathComponent(String(retainedID.dropFirst("capture-photo-".count))))
        launchToNavigation()
        capture.tap()
        let retained = app.buttons[retainedID]
        XCTAssertTrue(retained.waitForExistence(timeout: 8))

        func showsMarker() throws -> Bool {
            let image = try XCTUnwrap(retained.screenshot().image.cgImage)
            let color = try rgb(in: image, at: CGPoint(x: image.width / 2, y: image.height / 2))
            return color[0] > 240 && color[1] < 15 && color[2] > 240
        }
        let loaded = expectation(for: NSPredicate { _, _ in (try? showsMarker()) == true }, evaluatedWith: nil)
        wait(for: [loaded], timeout: 8)
        try withBlockedPhotoWrites(to: folder.appendingPathComponent("assets")) {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "移除图片")).firstMatch.tap()
            XCTAssertEqual(previews.count, 1)
            XCTAssertTrue(try showsMarker(), "Removing a neighbor must keep the decoded thumbnail visible while disk reads are delayed.")
        }
    }

    func testQuickCaptureReordersReadyAndImportingPhotosAndRestoresDraft() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        launchToNavigation()
        let capture = app.buttons["quick-capture"]
        XCTAssertTrue(capture.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        capture.tap()
        app.buttons["添加图片"].tap()
        pickPhotos(count: 4)
        let previews = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "预览图片"))
        let first = previews.element(boundBy: 0), second = previews.element(boundBy: 1)
        XCTAssertTrue(previews.element(boundBy: 3).waitForExistence(timeout: 20))
        let cells = app.collectionViews["capture-photo-grid"].cells
        let firstCell = cells.element(boundBy: 0), secondCell = cells.element(boundBy: 1)
        XCTAssertEqual(firstCell.frame.width, 80, accuracy: 0.5)
        XCTAssertEqual(secondCell.frame.minX - firstCell.frame.maxX, 4, accuracy: 0.5)
        let originalIDs = previews.allElementsBoundByIndex.map(\.identifier)
        let firstID = first.identifier, secondID = second.identifier
        XCTAssertNotEqual(firstID, secondID)

        func drag(_ source: XCUICoordinate, to destination: XCUIElement) {
            let end = destination.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.7))
            source.press(forDuration: 0.8, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.35)
        }
        drag(firstCell.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.7)), to: secondCell)
        XCTAssertTrue(first.wait(for: \.identifier, toEqual: secondID, timeout: 5))

        try withBlockedPhotoWrites(to: folder.appendingPathComponent("assets")) {
            app.buttons["添加图片"].tap()
            pickPhotos(startingAt: 4)
            let pending = app.buttons["取消加入照片"]
            XCTAssertTrue(pending.waitForExistence(timeout: 8))
            let fifthCell = cells.element(boundBy: 4)
            if phone { XCTAssertEqual(fifthCell.frame.minY - firstCell.frame.maxY, 4, accuracy: 0.5) }
            drag(fifthCell.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.7)), to: firstCell)
            XCTAssertLessThan(pending.frame.midX, first.frame.midX)
        }
        XCTAssertTrue(previews.element(boundBy: 4).waitForExistence(timeout: 15))
        let ids = previews.allElementsBoundByIndex.map(\.identifier)
        XCTAssertEqual(Array(ids.dropFirst()), [secondID, firstID] + Array(originalIDs.dropFirst(2)))
        app.buttons["更多记录操作"].tap()
        app.buttons["保留草稿"].tap()
        XCTAssertTrue(app.buttons["继续编辑"].waitForExistence(timeout: 10))
        app.terminate()
        launchToNavigation()
        capture.tap()
        XCTAssertTrue(previews.element(boundBy: 4).waitForExistence(timeout: 8))
        XCTAssertEqual(previews.allElementsBoundByIndex.map(\.identifier), ids)
        app.buttons["记录"].tap()
        XCTAssertTrue(previews.firstMatch.waitForNonExistence(timeout: 8))
        let body = try String(contentsOf: folder.appendingPathComponent("新内容.md"), encoding: .utf8)
        let links = ids.map { "![](" + String($0.dropFirst("capture-photo-".count)) + ")" }
        XCTAssertEqual(body.trimmingCharacters(in: .whitespacesAndNewlines), links.joined(separator: "\n\n"))
    }

    func testQuickCaptureCanTypeWhilePhotoIsImporting() throws {
        try checkQuickCaptureWhileImporting(livePhoto: false)
    }

    func testQuickCaptureKeepsLivePhotoWhenShowingEarlyPreview() throws {
        try checkQuickCaptureWhileImporting(livePhoto: true)
    }

    func testQuickCaptureToolbarDuringPhotoImport() throws {
        try checkQuickCaptureWhileImporting(livePhoto: false, useToolbar: true)
    }

    func testQuickCaptureTitleUsesFirstTextParagraphWithoutTags() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        launchToNavigation()
        let capture = app.buttons["quick-capture"]
        XCTAssertTrue(capture.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        capture.tap()
        let input = app.textViews["快速输入内容"]
        let body = "~~~swift\nlet sample = 1\n~~~\n\n#travel\nMorning #walk light\nSecond paragraph\nMorning light"
        input.tap()
        input.typeText(body)
        app.buttons["记录"].tap()
        XCTAssertTrue(input.waitForNonExistence(timeout: 8))
        let file = folder.appendingPathComponent("Morning light.md")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "~~~swift\nlet sample = 1\n~~~\n\n#travel\n#walk\nSecond paragraph\nMorning light")

        capture.tap()
        input.tap()
        input.typeText("#solo")
        app.buttons["记录"].tap()
        XCTAssertTrue(input.waitForNonExistence(timeout: 8))
        XCTAssertTrue(try String(contentsOf: folder.appendingPathComponent("新内容.md"), encoding: .utf8).contains("#solo"))
    }

    func testQuickCaptureCanEditSuggestedTitleOnPage() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        launchToNavigation()
        let capture = app.buttons["quick-capture"]
        XCTAssertTrue(capture.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        capture.tap()
        let input = app.textViews["快速输入内容"]
        input.tap()
        input.typeText("Morning #walk")
        app.buttons["更多记录操作"].tap()
        app.buttons["切换为页面"].tap()
        let title = app.descendants(matching: .any)["editor-title"].firstMatch
        XCTAssertTrue(title.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertEqual(title.value as? String, "Morning")
        title.tap()
        title.typeKey("a", modifierFlags: .command)
        title.typeText("My title")
        app.buttons["返回"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 8))
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("My title.md"), encoding: .utf8), "#walk")
    }

    func testPhotoDetailCollapsesRepeatedTitleWithoutChangingSource() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        let file = folder.appendingPathComponent("大理洱海边.md")
        let body = "大理洱海边\n#旅游 #大理\n\n![](lake.png)"
        try body.write(to: file, atomically: true, encoding: .utf8)
        try XCTUnwrap(UIImage(systemName: "photo")?.pngData()).write(to: folder.appendingPathComponent("lake.png"))
        launchToNavigation()
        let note = app.buttons["打开 大理洱海边"]
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        note.tap()
        let field = app.textViews["editor-body"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertEqual(field.value as? String, "#旅游 #大理")
        field.tap()
        XCTAssertEqual(field.value as? String, "大理洱海边\n#旅游 #大理")
        app.buttons["返回"].tap()
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), body)
    }

    func testQuickCaptureTitleOnlyDraftOpensAsPage() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        launchToNavigation()
        let capture = app.buttons["quick-capture"]
        XCTAssertTrue(capture.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        capture.tap()
        let input = app.textViews["快速输入内容"]
        input.tap()
        input.typeText("Only heading")
        app.buttons["更多记录操作"].tap()
        app.buttons["保留草稿"].tap()
        let resume = app.buttons["继续编辑"]
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        resume.tap()
        let title = app.descendants(matching: .any)["editor-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.value as? String, "Only heading")
        app.buttons["返回"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 8))
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("Only heading.md"), encoding: .utf8), "")
    }

    func testQuickCaptureCancelsActiveAndQueuedPhotos() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        launchToNavigation()
        let capture = app.buttons["quick-capture"]
        XCTAssertTrue(capture.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        capture.tap()
        let input = app.textViews["快速输入内容"]
        input.tap()
        input.typeText("Keep the text")
        let record = app.buttons["记录"]
        let assets = folder.appendingPathComponent("assets", isDirectory: true)
        try withBlockedPhotoWrites(to: assets) {
            app.buttons["添加图片"].tap()
            pickPhotos(count: 2)
            let cancel = app.buttons.matching(NSPredicate(format: "label == %@", "取消加入照片"))
            XCTAssertTrue(cancel.element(boundBy: 1).waitForExistence(timeout: 5))
            cancel.element(boundBy: 1).tap()
            XCTAssertEqual(cancel.count, 1)
            XCTAssertFalse(record.isEnabled)
            cancel.element(boundBy: 0).tap()
            XCTAssertEqual(cancel.count, 0)
            XCTAssertTrue(record.wait(for: \.isEnabled, toEqual: true, timeout: 5))
            app.buttons["添加图片"].tap()
            pickPhotos(count: 2)
            XCTAssertTrue(cancel.element(boundBy: 1).waitForExistence(timeout: 5))
            cancel.element(boundBy: 0).tap()
            XCTAssertEqual(cancel.count, 1)
        }
        XCTAssertTrue(record.wait(for: \.isEnabled, toEqual: true, timeout: 15))
        record.tap()
        XCTAssertTrue(input.waitForNonExistence(timeout: 8))
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .first { $0.pathExtension == "md" })
        let markdown = try String(contentsOf: file, encoding: .utf8)
        XCTAssertEqual(file.lastPathComponent, "Keep the text.md")
        XCTAssertFalse(markdown.contains("Keep the text"))
        XCTAssertEqual(markdown.components(separatedBy: "![](").count - 1, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: assets.path).filter { !$0.hasPrefix(".") }.count, 1)
    }

    private func withBlockedPhotoWrites(to assets: URL, _ work: () throws -> Void) throws {
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let locked = expectation(description: "Attachment directory locked")
        let release = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            NSFileCoordinator().coordinate(writingItemAt: assets, options: .forReplacing, error: nil) { _ in
                locked.fulfill()
                _ = release.wait(timeout: .now() + 90)
            }
        }
        defer { release.signal() }
        wait(for: [locked], timeout: 5)
        try work()
    }

    private func checkQuickCaptureWhileImporting(livePhoto: Bool, useToolbar: Bool = false) throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        let tagSource = folder.appendingPathComponent("Tag source.md")
        if useToolbar { try "#trip".write(to: tagSource, atomically: true, encoding: .utf8) }
        launchToNavigation()
        let capture = app.buttons["quick-capture"]
        XCTAssertTrue(capture.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        capture.tap()
        let input = app.textViews["快速输入内容"]
        input.tap()
        input.typeText("Before ")
        let record = app.buttons["记录"]
        XCTAssertTrue(record.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        app.buttons["添加图片"].tap()

        // Hold the attachment write so a fast local photo exercises the same interval as a slow import.
        let assets = folder.appendingPathComponent("assets", isDirectory: true)
        try withBlockedPhotoWrites(to: assets) {
            if livePhoto {
                let live = app.images.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS %@",
                                                          "Live Photo", "实况")).firstMatch
                try XCTSkipUnless(live.waitForExistence(timeout: 25), "Seed the simulator with the sample Live Photo.")
                live.tap()
                app.buttons["Add"].tap()
            } else {
                pickPhotos()
            }
            XCTAssertTrue(record.wait(for: \.isEnabled, toEqual: false, timeout: 5))
            XCTAssertTrue(app.images["待导入照片预览"].waitForExistence(timeout: 5),
                          "Show the selected photo while its attachment write is still blocked.")
            app.typeText("during")
            XCTAssertEqual(input.value as? String, "Before during")
            if useToolbar {
                let tags = app.buttons["capture-tag-picker"]
                XCTAssertTrue(tags.isEnabled)
                tags.tap()
                let trip = app.tables["capture-tag-suggestions"].cells["trip"]
                XCTAssertTrue(trip.waitForExistence(timeout: 5), input.debugDescription)
                trip.tap()
                XCTAssertEqual((input.value as? String)?.trimmingCharacters(in: .whitespaces), "Before during #trip")
                let add = app.buttons["添加图片"]
                XCTAssertTrue(add.isEnabled)
                add.tap()
                pickPhotos(startingAt: 1)
                XCTAssertFalse(record.isEnabled)
                let more = app.buttons["更多记录操作"]
                XCTAssertTrue(more.isEnabled)
                more.tap()
                XCTAssertTrue(app.buttons["切换为页面"].isEnabled)
                XCTAssertTrue(app.buttons["另建笔记"].isEnabled)
                app.buttons["保留草稿"].tap()
                XCTAssertTrue(app.staticTexts["正在等待照片导入…"].waitForExistence(timeout: 5))
            }
        }

        if useToolbar {
            XCTAssertTrue(app.buttons["继续编辑"].waitForExistence(timeout: 15))
            XCTAssertTrue(app.staticTexts["Before during"].exists)
            app.terminate()
            launchToNavigation()
            capture.tap()
            XCTAssertTrue(input.waitForExistence(timeout: 5))
            XCTAssertEqual((input.value as? String)?.trimmingCharacters(in: .whitespaces), "Before during #trip")
        }
        XCTAssertTrue(record.wait(for: \.isEnabled, toEqual: true, timeout: 15))
        record.tap()
        XCTAssertTrue(input.waitForNonExistence(timeout: 8))
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let note = try XCTUnwrap(files.first { $0.pathExtension == "md" && $0.lastPathComponent != tagSource.lastPathComponent })
        let markdown = try String(contentsOf: note, encoding: .utf8)
        XCTAssertEqual(note.lastPathComponent, "Before during.md")
        XCTAssertFalse(markdown.contains("Before during"))
        XCTAssertTrue(markdown.contains("![]("))
        if useToolbar {
            XCTAssertTrue(markdown.contains("#trip"))
            XCTAssertEqual(markdown.components(separatedBy: "![](").count - 1, 2)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: assets.path).filter { !$0.hasPrefix(".") }.count, 2)
        }
        if livePhoto {
            XCTAssertTrue(markdown.contains(".livephoto/cover.jpg"))
            let bundle = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: assets, includingPropertiesForKeys: nil)
                .first { $0.pathExtension == "livephoto" })
            XCTAssertTrue(FileManager.default.fileExists(atPath: bundle.appendingPathComponent("paired.mov").path))
        }
    }

    func testLivePhotoAutoplayOnPaging() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../tests/fixtures/images/sample.livephoto").standardizedFileURL
        try XCTSkipUnless(FileManager.default.fileExists(atPath: fixtures.path), "Requires the repository Live Photo fixture on the simulator.")
        try FileManager.default.copyItem(at: fixtures, to: folder.appendingPathComponent("sample.livephoto"))
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("cover.jpg"), to: folder.appendingPathComponent("still.jpg"))
        try "![](still.jpg)\n\n![](sample.livephoto/cover.jpg)".write(to: folder.appendingPathComponent("Live paging QA.md"), atomically: true, encoding: .utf8)
        launchToNavigation()
        let note = app.buttons["打开 Live paging QA"]
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        note.tap()
        let preview = app.buttons["预览图片"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        preview.tap()
        let page = app.staticTexts["full-screen-photo-page"]
        XCTAssertTrue(page.wait(for: \.label, toEqual: "1/2", timeout: 5))
        let player = app.images["live-photo-player"].firstMatch
        for visit in 1...2 {
            app.swipeLeft()
            let playing = NSPredicate(format: "value == %@", "播放中")
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: playing, object: player)], timeout: 4), .completed)
            XCTAssertEqual(page.label, "2/2")
            let ended = NSPredicate(format: "value == %@", "播放结束")
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ended, object: player)], timeout: 8), .completed)
            if visit == 1 {
                app.swipeRight()
                XCTAssertTrue(page.wait(for: \.label, toEqual: "1/2", timeout: 5))
            }
        }
        app.buttons["关闭图片"].tap()
        XCTAssertTrue(page.waitForNonExistence(timeout: 4))
        XCTAssertTrue(player.waitForExistence(timeout: 5))
        XCTAssertNotEqual(player.value as? String, "播放中")
    }

    func testImportAndReopenLivePhoto() throws {
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        try "记录测试".write(to: folder.appendingPathComponent("Live Photo QA.md"), atomically: true, encoding: .utf8)
        launchToNavigation()
        let note = app.buttons["打开 Live Photo QA"]
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        note.tap()
        app.textViews["editor-body"].firstMatch.tap()
        app.buttons["editor-format-添加图片"].tap()
        let live = app.images.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS %@", "Live Photo", "实况")).firstMatch
        try XCTSkipUnless(live.waitForExistence(timeout: 15), "Seed the simulator with simctl addmedia and the original.heic and paired.mov files in tests/fixtures/images/sample.livephoto.")
        live.tap()
        app.buttons["Add"].tap()
        let player = app.images["live-photo-player"].firstMatch
        XCTAssertTrue(player.waitForExistence(timeout: 25), app.debugDescription)
        func waitForAutoplay() {
            let ended = NSPredicate(format: "value == %@", "播放结束")
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ended, object: player)], timeout: 10), .completed)
        }
        func longPressAndCopy() {
            player.press(forDuration: 0.8)
            let copy = app.cells["复制"]
            XCTAssertTrue(copy.waitForExistence(timeout: 5))
            XCTAssertTrue(app.cells["删除"].exists && app.cells["下载"].exists)
            copy.tap()
            XCTAssertTrue(copy.waitForNonExistence(timeout: 5))
            XCTAssertEqual(player.value as? String, "播放结束")
        }
        waitForAutoplay()
        app.buttons["返回"].tap()
        XCTAssertTrue(player.waitForNonExistence(timeout: 5))
        XCTAssertTrue(note.wait(for: \.isHittable, toEqual: true, timeout: 5))
        note.tap()
        waitForAutoplay()
        let inlineFrame = player.frame
        player.pinch(withScale: 2, velocity: 1)
        XCTAssertFalse(app.buttons["关闭图片"].exists)
        XCTAssertEqual(player.frame, inlineFrame)
        longPressAndCopy()
        XCTAssertFalse(app.buttons["关闭图片"].exists)
        player.tap()
        XCTAssertTrue(app.buttons["关闭图片"].waitForExistence(timeout: 5))
        waitForAutoplay()
        let assets = folder.appendingPathComponent("assets")
        let pairs = try FileManager.default.contentsOfDirectory(at: assets, includingPropertiesForKeys: nil)
        let cover = try XCTUnwrap(pairs.first { $0.pathExtension == "livephoto" }).appendingPathComponent("cover.jpg")
        let size = try XCTUnwrap(UIImage(contentsOfFile: cover.path)).size
        let scale = min(app.frame.width / size.width, app.frame.height / size.height)
        XCTAssertEqual(player.frame.width, size.width * scale, accuracy: 2)
        XCTAssertEqual(player.frame.height, size.height * scale, accuracy: 2)
        XCTAssertEqual(player.frame.midX, app.frame.midX, accuracy: 2)
        XCTAssertEqual(player.frame.midY, app.frame.midY, accuracy: 2)
        keepScreenshot("live-photo-badge")
        let restingFrame = player.frame
        player.pinch(withScale: 2, velocity: 1)
        let zoomedFrame = player.frame
        XCTAssertGreaterThan(zoomedFrame.width, restingFrame.width * 1.1)
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.55)))
        XCTAssertGreaterThan(player.frame.midX, zoomedFrame.midX + 2)
        keepScreenshot("live-photo-zoom")
        longPressAndCopy()
        player.pinch(withScale: 0.25, velocity: -3)
        XCTAssertEqual(player.frame.width, restingFrame.width, accuracy: 2)
        keepScreenshot("live-photo-playback")
        player.tap()
        XCTAssertTrue(app.buttons["关闭图片"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(player.value as? String, "播放结束")
        player.tap()
        let more = app.buttons["更多图片操作"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        waitForAutoplay()
        more.tap()
        chooseDeleteFromPhotoShareSheet()
        let remove = app.buttons["删除图片"]
        XCTAssertTrue(remove.waitForExistence(timeout: 4))
        XCTAssertGreaterThan(remove.frame.midY, app.frame.midY)
        remove.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 4))
        XCTAssertTrue(player.waitForNonExistence(timeout: 8))
        XCTAssertFalse(try String(contentsOf: folder.appendingPathComponent("Live Photo QA.md"), encoding: .utf8).contains(".livephoto/"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cover.path))
    }

    func testPhotoNoteCollectsTheOsakaPhotosAboveItsTitle() throws {
        try XCTSkipUnless(phone, "Uses the iPhone search tab and the Osaka QA note.")
        launchToNavigation()
        try openRegisteredQAVault()
        let search = app.tabBars.firstMatch.buttons["tab-search"]
        XCTAssertEqual(search.label, "搜索")
        search.tap()
        let query = app.textFields["搜索笔记或标签"]
        query.tap()
        query.typeText("EXPO 2025")
        let note = app.buttons["大阪·梦洲岛：EXPO 2025 影像记录"]
        try XCTSkipUnless(note.waitForExistence(timeout: 6), "Requires the Osaka note with six body photos and one visible cover.")
        note.tap()
        let preview = app.buttons["预览图片"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        XCTAssertEqual(preview.value as? String, "第 1 张图片，共 7 张")
        let title = app.descendants(matching: .any)["editor-title"].firstMatch
        XCTAssertLessThanOrEqual(preview.frame.maxY, title.frame.minY + 1)
        preview.tap()
        for page in 2...7 {
            app.swipeLeft()
            XCTAssertTrue(app.descendants(matching: .any)["第 \(page) 张图片，共 7 张"].firstMatch.waitForExistence(timeout: 4))
        }
        app.buttons["关闭图片"].tap()
        XCTAssertEqual(preview.value as? String, "第 7 张图片，共 7 张")
        app.swipeUp()
        XCTAssertLessThanOrEqual(app.buttons.matching(identifier: "预览图片").count, 1)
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
        app.textViews["editor-body"].firstMatch.tap()
        app.buttons["editor-format-添加图片"].tap()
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
            XCTAssertEqual(app.buttons["tab-notes"].label, "记录")
            app.buttons["tab-notes"].tap()
            XCTAssertTrue(app.navigationBars["记录"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["tab-notes"].isSelected)
            selectPhoneDestination("tags")
            XCTAssertTrue(navigation.isSelected)
            selectPhoneDestination("calendar")
            XCTAssertTrue(app.staticTexts["日历视图即将推出。"].waitForExistence(timeout: 5))
            XCTAssertTrue(navigation.label.contains("日历"))
            selectPhoneDestination("settings")
            XCTAssertTrue(app.buttons["settings-theme"].waitForExistence(timeout: 5))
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
        for title in ["主页", "记录", "日历", "标签"] {
            XCTAssertTrue(app.buttons[title].isHittable, title)
        }
        XCTAssertFalse(app.buttons["日历"].isEnabled)
        XCTAssertFalse(app.buttons["展开或收起快捷筛选"].exists)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "笔记库：")).firstMatch.tap()
        XCTAssertTrue(app.buttons["笔记库设置"].waitForExistence(timeout: 5))
        app.buttons["关闭"].tap()
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        app.buttons["记录"].tap()
        XCTAssertTrue(app.navigationBars["记录"].waitForExistence(timeout: 5))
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
        XCTAssertEqual(homeFrame.height, 36, accuracy: 0.5)
        let capture = app.buttons.matching(NSPredicate(format: "label IN %@", ["记下此刻的想法…", "继续未完成的记录…"])).firstMatch
        XCTAssertGreaterThanOrEqual(capture.frame.height, 44)
        XCTAssertEqual(capture.frame.height, capture.frame.width, accuracy: 1)
        XCTAssertEqual(app.buttons["home-mascot"].frame.minY - app.buttons["页面操作"].frame.maxY, 32, accuracy: 1)
        let pinned = control.buttons["已固定"]
        control.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.025)).tap()
        func waitForSelection(_ segment: XCUIElement) {
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: segment)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed)
        }
        waitForSelection(pinned)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(
            format: "label == %@ OR label BEGINSWITH %@", "把常用笔记固定在这里", "打开 "
        )).firstMatch.waitForExistence(timeout: 5))
        control.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.975)).tap()
        waitForSelection(control.buttons["最近更新"])
        let home = XCTAttachment(screenshot: app.screenshot())
        home.name = "主页原生分段控件"
        home.lifetime = .keepAlways
        add(home)

        let recent = control.buttons["最近更新"]
        recent.press(forDuration: 0.35, thenDragTo: pinned)
        waitForSelection(pinned)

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
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        for index in 1...30 {
            try "正文".write(to: folder.appendingPathComponent("滚动测试-\(index).md"), atomically: true, encoding: .utf8)
        }
        launchToNavigation()
        app.buttons["tab-home"].tap()
        let segments = app.segmentedControls.firstMatch
        XCTAssertTrue(segments.waitForExistence(timeout: 8))
        segments.buttons["最近更新"].tap()
        let note = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 ")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        let initialNoteY = note.frame.minY
        let initialControlY = segments.frame.minY
        let start = segments.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 25, dy: -80)),
                    withVelocity: .slow, thenHoldForDuration: 0.3)
        let distance = initialNoteY - note.frame.minY
        XCTAssertTrue(segments.buttons["最近更新"].isSelected)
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

    private var directoryTagButtons: XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "value ENDSWITH %@", " 条笔记"))
    }

    private func directoryTagButton(named name: String) -> XCUIElement {
        directoryTagButtons.matching(identifier: name).firstMatch
    }

    private var tagNotesBar: XCUIElement {
        app.navigationBars.containing(.button, identifier: "筛选笔记").firstMatch
    }

    private func tagNotesHeading(_ name: String) -> XCUIElement {
        app.collectionViews["library-collection"].descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ AND label == %@", "tag-notes-heading", name)).firstMatch
    }

    func testTagNotesHeadingUsesSelectedFont() throws {
        try XCTSkipUnless(phone, "Uses the iPhone tag directory.")
        var widths = Set<CGFloat>()
        for font in ["system", "serif", "mono"] {
            app.launchArguments = ["-ios.appearance", "{headingFont = " + font + "; bodyFont = system;}"]
            launchToNavigation()
            try openRegisteredQAVault()
            selectPhoneDestination("tags")
            app.segmentedControls.buttons["全部"].tap()
            directoryTagButton(named: "field").tap()
            let heading = tagNotesHeading("field")
            XCTAssertTrue(heading.waitForExistence(timeout: 5))
            XCTAssertTrue(widths.insert(heading.frame.width).inserted, "The field title should reflect the selected font: " + font)
            keepScreenshot("tag-heading-" + font)
            app.terminate()
        }
    }

    func testTagNotesBottomBarMatchesDirectory() throws {
        try XCTSkipUnless(phone, "Measures the iPhone bottom navigation.")
        let controls = ["tab-notes", "tab-destinations", "quick-capture"]
        func bottomFrames() throws -> [CGRect] {
            try controls.map { id in
                try XCTUnwrap(app.buttons.matching(identifier: id).allElementsBoundByIndex.first { $0.isHittable }, id).frame
            }
        }
        for theme in ["minimal", "classic"] {
            app.launchArguments = ["-ios.appearance", "{interfaceTheme = " + theme + ";}", "-ios.collection.layout", "cards"]
            launchToNavigation()
            try openRegisteredQAVault()
            selectPhoneDestination("tags")
            app.segmentedControls.buttons["全部"].tap()
            let tag = directoryTagButton(named: "field")
            XCTAssertTrue(tag.waitForExistence(timeout: 5))
            let directoryFrames = try bottomFrames()
            keepScreenshot("tag-directory-bottom-" + theme)
            tag.tap()
            XCTAssertTrue(tagNotesHeading("field").waitForExistence(timeout: 5))
            keepScreenshot("tag-notes-bottom-" + theme)
            XCTAssertEqual(try bottomFrames(), directoryFrames)
            tagNotesBar.buttons.firstMatch.tap()
            XCTAssertTrue(tag.waitForExistence(timeout: 5))
            XCTAssertEqual(try bottomFrames(), directoryFrames)
            app.terminate()
        }
    }

    func testTagNotesKeepDirectoryPositionAndAllNotesFilters() throws {
        try XCTSkipUnless(phone, "Uses the iPhone tag directory.")
        app.launchArguments = ["-ios.collection.layout", "list"]
        launchToNavigation()
        try openRegisteredQAVault()
        app.buttons["tab-notes"].tap()
        app.buttons["图片"].tap()
        let filters = app.buttons["筛选笔记"]
        filters.tap()
        let search = app.textFields["collection-filter-search"]
        search.tap()
        search.typeText("topic17")
        app.buttons["filter-option-tag:topic17"].tap()
        dismissFilterSheet()

        selectPhoneDestination("tags")
        directoryTagButton(named: "field").tap()
        let fieldBar = tagNotesBar
        XCTAssertTrue(fieldBar.waitForExistence(timeout: 5))
        XCTAssertTrue(navigation.isSelected)
        let collection = app.collectionViews["library-collection"]
        let notes = collection.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 Field note"))
        XCTAssertTrue(notes.firstMatch.waitForExistence(timeout: 8))
        let heading = tagNotesHeading("field")
        XCTAssertTrue(heading.exists)
        let icon = collection.buttons["编辑标签"]
        XCTAssertFalse(collection.segmentedControls.firstMatch.exists)
        XCTAssertGreaterThanOrEqual(heading.frame.minY, fieldBar.frame.maxY)
        XCTAssertGreaterThanOrEqual(icon.frame.width, 44)
        XCTAssertGreaterThanOrEqual(icon.frame.height, 44)
        let iconBackgroundSize = UIFontMetrics(forTextStyle: .title2).scaledValue(for: 40)
        XCTAssertEqual(heading.frame.minX, icon.frame.minX + iconBackgroundSize + 8, accuracy: 1)
        let titleSize = UIFontMetrics(forTextStyle: .title2).scaledValue(for: 24)
        XCTAssertEqual(heading.frame.height, UIFont.systemFont(ofSize: titleSize, weight: .semibold).lineHeight, accuracy: 1)
        XCTAssertLessThan(icon.frame.maxY, notes.firstMatch.frame.minY)
        XCTAssertFalse(fieldBar.staticTexts["field"].exists)
        keepScreenshot("tag-notes-heading")
        collection.swipeUp(velocity: .slow)
        XCTAssertTrue(!heading.exists || heading.frame.maxY < fieldBar.frame.maxY)
        let visible = try XCTUnwrap(notes.allElementsBoundByIndex.first {
            $0.isHittable && $0.frame.midY > 180 && $0.frame.midY < app.frame.midY
        })
        let note = collection.buttons[visible.identifier]
        let noteY = note.frame.minY
        note.tap()
        XCTAssertTrue(app.descendants(matching: .any)["editor-title"].firstMatch.waitForExistence(timeout: 8))
        app.navigationBars.buttons["返回"].tap()
        XCTAssertTrue(fieldBar.waitForExistence(timeout: 5))
        XCTAssertEqual(note.frame.minY, noteY, accuracy: 2)
        fieldBar.buttons.firstMatch.tap()

        app.scrollViews.firstMatch.swipeUp(velocity: .slow)
        let row = try XCTUnwrap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND value ENDSWITH %@", "topic", " 条笔记"))
            .allElementsBoundByIndex.first { $0.isHittable && $0.frame.midY > 180 && $0.frame.midY < app.frame.midY })
        let name = row.label
        let rowY = row.frame.minY
        row.tap()
        XCTAssertTrue(tagNotesHeading(name).waitForExistence(timeout: 5))
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
        edge.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)))
        XCTAssertTrue(tagNotesHeading(name).waitForNonExistence(timeout: 5))
        XCTAssertEqual(directoryTagButton(named: name).frame.minY, rowY, accuracy: 2)
        app.buttons["tab-notes"].tap()
        XCTAssertTrue(app.buttons["图片"].isSelected)
        XCTAssertEqual(filters.value as? String, "已选 1 个标签")
        filters.tap()
        app.buttons["filter-edit-tags"].tap()
        let tagSearch = app.textFields["collection-filter-option-search"]
        tagSearch.tap()
        tagSearch.typeText("topic17")
        XCTAssertTrue(app.buttons["filter-option-tag:topic17"].isSelected)
    }

    func testTagNotesShareCollectionControlsAndKeepTheirScope() throws {
        try XCTSkipUnless(phone, "Uses the iPhone tag directory.")
        app.launchArguments = ["-ios.collection.layout", "list", "-ios.collection.gridColumns", "2"]
        launchToNavigation()
        try openRegisteredQAVault()
        app.buttons["tab-notes"].tap()
        app.buttons["图片"].tap()
        selectPhoneDestination("tags")
        directoryTagButton(named: "field").tap()

        let bar = tagNotesBar
        let filter = bar.buttons["筛选笔记"]
        XCTAssertTrue(filter.waitForExistence(timeout: 5))
        XCTAssertEqual(filter.value as? String, "已选 0 项")
        XCTAssertFalse(app.buttons["全部类型"].exists)
        filter.tap()
        let search = app.textFields["collection-filter-search"]
        search.tap()
        search.typeText("topic17")
        app.buttons["filter-option-tag:topic17"].tap()
        dismissFilterSheet()
        let note = app.buttons["打开 Field note 17"]
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertEqual(app.collectionViews["library-collection"].buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "library-note-")).count, 1)
        XCTAssertEqual(filter.value as? String, "已选 1 个标签")

        let menu = bar.buttons["页面操作"]
        let headingIcon = app.buttons["编辑标签"]
        menu.tap()
        app.buttons["网格"].tap()
        XCTAssertEqual(note.frame.minY - headingIcon.frame.maxY, 12, accuracy: 1)
        menu.tap()
        app.buttons["网格列数"].tap()
        app.buttons["1"].tap()
        XCTAssertEqual(note.frame.width, app.frame.width - 24, accuracy: 1)
        XCTAssertEqual(headingIcon.frame.minX, note.frame.minX, accuracy: 1)
        XCTAssertEqual(note.frame.minY - headingIcon.frame.maxY, 12, accuracy: 1)
        menu.tap()
        app.buttons["列表"].tap()
        XCTAssertTrue(note.isHittable)
        XCTAssertEqual(filter.value as? String, "已选 1 个标签")

        filter.tap()
        search.tap()
        search.typeText("有图片")
        app.buttons["filter-option-images"].tap()
        dismissFilterSheet()
        XCTAssertTrue(app.staticTexts["没有找到相关笔记"].waitForExistence(timeout: 5))
        app.buttons["清除筛选"].tap()
        XCTAssertTrue(bar.exists)
        XCTAssertFalse(app.buttons["全部类型"].exists)
        XCTAssertEqual(filter.value as? String, "已选 0 项")
        let restored = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "打开 Field note"))
        XCTAssertTrue(restored.element(boundBy: 1).waitForExistence(timeout: 5))
        app.buttons["tab-notes"].tap()
        XCTAssertTrue(app.buttons["图片"].isSelected)
        XCTAssertEqual(app.buttons["筛选笔记"].value as? String, "已选 0 项")
    }

    func testTagSectionTitleAlignsWithFirstTag() throws {
        try XCTSkipUnless(phone, "Uses the phone tag directory.")
        for (theme, layout) in [("minimal", "cards"), ("classic", "cards"), ("classic", "list"), ("minimal", "list")] {
            app.launchArguments = ["-ios.appearance", "{interfaceTheme = " + theme + ";}", "-ios.collection.layout", layout]
            launchToNavigation()
            try XCTSkipUnless(app.buttons["quick-capture"].wait(for: \.isEnabled, toEqual: true, timeout: 20), "Requires a connected vault.")
            selectPhoneDestination("tags")
            let tabs = app.segmentedControls.firstMatch
            tabs.buttons["全部"].tap()
            let tag = directoryTagButtons.firstMatch
            try XCTSkipUnless(tag.waitForExistence(timeout: 5), "Requires a library with tags.")
            let name = tag.label
            let heading = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[A-Z0-9]|其他")).firstMatch
            XCTAssertTrue(heading.exists)
            let moduleInset: CGFloat = theme == "minimal" ? 8 : 0
            let headingInset: CGFloat = layout == "cards" ? 8 + 12 : 8
            XCTAssertEqual(heading.frame.minX, tabs.frame.minX + moduleInset + headingInset, accuracy: 0.5)
            XCTAssertEqual(heading.frame.minY, tabs.frame.maxY + 12 + moduleInset + 8, accuracy: 0.5)
            let titleFontSize = UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: 14)
            XCTAssertEqual(heading.frame.height, UIFont.systemFont(ofSize: titleFontSize).lineHeight, accuracy: 1)
            XCTAssertEqual(heading.frame.minX, tag.frame.minX + (layout == "cards" ? 12 : 0), accuracy: 0.5)
            if layout == "cards" {
                XCTAssertEqual(tag.frame.minY, heading.frame.maxY + 8, accuracy: 0.5)
                XCTAssertEqual(tag.frame.height, 36, accuracy: 0.5)
                tag.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
                    .withOffset(CGVector(dx: 0, dy: -2)).tap()
                XCTAssertTrue(tabs.exists)
                tag.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 1, dy: 1)).tap()
                XCTAssertTrue(tabs.exists)
            }
            keepScreenshot("标签分组标题-" + theme + "-" + layout)
            if layout == "list" {
                XCTAssertEqual(tag.frame.maxX, tabs.frame.maxX - moduleInset - 4, accuracy: 0.5)
                XCTAssertGreaterThanOrEqual(tag.frame.height, 44)
            }
            tag.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
            XCTAssertTrue(tagNotesHeading(name).waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons.matching(identifier: "tab-destinations").firstMatch.isSelected)
            app.terminate()
        }
    }

    func testTagFillsAndSegmentTrackInLightAndDark() throws {
        try XCTSkipUnless(phone, "Uses the iPhone tag directory.")
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        var arguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        arguments[try XCTUnwrap(arguments.firstIndex(of: "list"))] = "cards"
        try "#neutral #ocean".write(to: folder.appendingPathComponent("Colors.md"), atomically: true, encoding: .utf8)
        for (style, mode) in [("classic", "light"), ("minimal", "light"), ("classic", "dark"), ("minimal", "dark")] {
            app.launchArguments = arguments + ["-ios.appearance", "{interfaceTheme = " + style + "; theme = " + mode + ";}",
                                                "-memocard:tag-colors:" + id, "{ocean = blue;}"]
            launchToNavigation()
            selectPhoneDestination("tags")
            let chip = app.buttons["neutral"], blue = app.buttons["ocean"]
            XCTAssertTrue(chip.waitForExistence(timeout: 8))
            let track = app.segmentedControls.firstMatch.frame
            let chipFrame = chip.frame
            let dark = mode == "dark"
            XCTAssertEqual(chipFrame.minX - track.minX, dark || style == "minimal" ? 16 : 8, accuracy: 0.5)
            let image = try XCTUnwrap(app.screenshot().image.cgImage)
            let scale = CGFloat(image.width) / app.frame.width
            func sample(_ x: CGFloat, _ y: CGFloat) throws -> [UInt8] {
                try rgb(in: image, at: CGPoint(x: floor(x * scale), y: floor(y * scale)))
            }
            let page = try sample(track.midX, track.maxY + 5)
            let panel = try sample(track.maxX - 30, chipFrame.midY)
            XCTAssertEqual(panel, Array(repeating: dark ? 23 : 255, count: 3))
            let trackFill = try sample(track.maxX - 24, track.minY + 8)
            let neutral = try sample(chipFrame.midX, chipFrame.minY + 4)
            let colored = try sample(blue.frame.midX, blue.frame.minY + 4)
            let neutralInk = dark ? 255.0 : 38.0
            let blueInk = dark ? [190.0, 219.0, 255.0] : [25.0, 60.0, 184.0]
            XCTAssertNotEqual(trackFill, page)
            for channel in 0..<3 {
                XCTAssertEqual(Double(neutral[channel]), Double(panel[channel]) * 0.94 + neutralInk * 0.06, accuracy: 1)
                XCTAssertEqual(Double(colored[channel]), Double(panel[channel]) * 0.94 + blueInk[channel] * 0.06, accuracy: 1)
            }
            keepScreenshot("标签与分段底色-" + style + "-" + mode)
            app.terminate()
        }
    }

    func testPopulatedTagDirectoryMargins() throws {
        try XCTSkipUnless(phone, "Uses the phone tag directory.")
        for theme in ["minimal", "classic"] {
            let moduleInset: CGFloat = theme == "minimal" ? 8 : 0
            for layout in ["list", "cards"] {
                app.launchArguments = ["-ios.appearance", "{interfaceTheme = " + theme + ";}", "-ios.collection.layout", layout]
                launchToNavigation()
                XCTAssertTrue(app.buttons["quick-capture"].wait(for: \.isEnabled, toEqual: true, timeout: 20), "The QA vault must finish opening before navigation.")
                selectPhoneDestination("tags")
                let tabs = app.segmentedControls.firstMatch
                XCTAssertEqual(tabs.frame.minX, 12, accuracy: 0.5)
                XCTAssertEqual(app.frame.width - tabs.frame.maxX, 12, accuracy: 0.5)
                let listLeading = tabs.frame.minX + moduleInset + 8
                let listTrailing = tabs.frame.maxX - moduleInset - 4
                let tagMenus = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "管理 "))
                func checkFirstTag() {
                    let tag = directoryTagButtons.firstMatch
                    XCTAssertTrue(tag.waitForExistence(timeout: 5))
                    XCTAssertFalse(tagMenus.firstMatch.exists)
                    if layout == "list" {
                        XCTAssertEqual(tag.frame.minX, listLeading, accuracy: 0.5)
                        XCTAssertEqual(tag.frame.maxX, listTrailing, accuracy: 0.5)
                    } else {
                        XCTAssertEqual(tag.frame.minX, tabs.frame.minX + moduleInset + 8, accuracy: 0.5)
                    }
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
                let groupMenus = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "群组操作 "))
                let menu = groupMenus.firstMatch
                XCTAssertTrue(menu.waitForExistence(timeout: 5))
                let name = String(menu.label.dropFirst("群组操作 ".count))
                let group = app.buttons.matching(NSPredicate(format: "label == %@ AND value IN %@", name, ["已展开", "已收起"])).firstMatch
                XCTAssertFalse(app.textFields["搜索群组或成员"].exists)
                XCTAssertFalse(app.staticTexts["名称"].exists)
                XCTAssertFalse(app.staticTexts["笔记数"].exists)
                XCTAssertEqual(group.frame.minX, listLeading, accuracy: 0.5)
                XCTAssertEqual(menu.frame.maxX, listTrailing, accuracy: 0.5)
                XCTAssertEqual(menu.frame.width, 44, accuracy: 0.5)
                XCTAssertEqual(menu.frame.height, 44, accuracy: 0.5)
                XCTAssertEqual(menu.frame.minX - group.frame.maxX, 44, accuracy: 0.5)
                XCTAssertEqual(group.frame.minY - tabs.frame.maxY, 12 + moduleInset, accuracy: 0.5)
                XCTAssertEqual(group.frame.midY, menu.frame.midY, accuracy: 0.5)
                let child = directoryTagButtons.firstMatch
                XCTAssertTrue(child.exists)
                XCTAssertFalse(tagMenus.firstMatch.exists)
                XCTAssertEqual(child.frame.minX, group.frame.minX + 28, accuracy: 0.5)
                if layout == "list" {
                    XCTAssertEqual(child.frame.maxX, listTrailing, accuracy: 0.5)
                } else {
                    let parent = try XCTUnwrap(groupMenus.allElementsBoundByIndex.last { $0.frame.midY < child.frame.midY })
                    XCTAssertEqual(child.frame.minY - parent.frame.maxY, 8, accuracy: 0.5)
                    XCTAssertEqual(child.frame.height, 36, accuracy: 0.5)
                }
                capture("groups")
                let childName = child.label
                child.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
                XCTAssertTrue(tagNotesHeading(childName).waitForExistence(timeout: 5))
                tagNotesBar.buttons.firstMatch.tap()
                XCTAssertTrue(tabs.buttons["标签群组"].isSelected)
                XCTAssertEqual(group.value as? String, "已展开")
                menu.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
                    .withOffset(CGVector(dx: -22, dy: 0)).press(forDuration: 2)
                XCTAssertEqual(group.value as? String, "已收起")
                if groupMenus.count > 1 {
                    let nextHeader = groupMenus.element(boundBy: 1)
                    XCTAssertEqual(nextHeader.frame.minY - menu.frame.maxY, 2, accuracy: 0.5)
                }
                menu.tap()
                app.buttons["编辑群组"].tap()
                XCTAssertEqual(app.textFields["名称"].value as? String, name)
                app.buttons["取消"].tap()
                XCTAssertEqual(group.value as? String, "已收起")
                group.press(forDuration: 2)
                XCTAssertEqual(group.value as? String, "已展开")
                app.terminate()
            }
        }
    }

    func testTagsScrollStartingOnSegments() throws {
        try XCTSkipUnless(phone, "Uses phone tabs.")
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id, layout: "cards")
        let tags = ["#field"] + (1...100).map { "#tag\($0)" }
        try tags.joined(separator: " ").write(to: folder.appendingPathComponent("Tags.md"), atomically: true, encoding: .utf8)
        launchToNavigation()
        selectPhoneDestination("tags")
        let control = app.segmentedControls.firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 5))
        control.buttons["全部"].tap()
        let tag = app.buttons["field"]
        XCTAssertTrue(tag.waitForExistence(timeout: 5))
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
        // Give both translucent tab buttons the same backdrop, independent of the QA vault's cards.
        selectPhoneDestination("calendar")
        XCTAssertTrue(app.staticTexts["日历视图即将推出。"].waitForExistence(timeout: 5))
        func glyphContrast(_ item: XCUIElement) throws -> Int {
            let image = try XCTUnwrap(item.screenshot().image.cgImage)
            let center = CGRect(x: image.width / 4, y: image.height / 4, width: image.width / 2, height: image.height / 2)
            let glyph = try XCTUnwrap(image.cropping(to: center))
            let context = try XCTUnwrap(CGContext(data: nil, width: glyph.width, height: glyph.height, bitsPerComponent: 8,
                bytesPerRow: glyph.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(glyph, in: CGRect(x: 0, y: 0, width: glyph.width, height: glyph.height))
            let pixels = UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: glyph.width * glyph.height)
            // The glass picks up the content underneath each icon. Sample its ink and its local background.
            let tones = pixels.sorted()
            return Int(tones[tones.count * 9 / 10]) - Int(tones[tones.count / 20])
        }
        XCTAssertEqual(try glyphContrast(search), try glyphContrast(tabs.buttons["tab-notes"]), accuracy: 5)
        tabs.buttons["tab-home"].tap()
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
        search.tap()
        let handle = app.buttons["收起键盘"]
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        handle.tap()
        let grip = app.buttons["关闭搜索"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        grip.press(forDuration: 0.12, thenDragTo: grip.withOffset(CGVector(dx: 0, dy: app.frame.height * 0.65)))
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(navigation.isSelected)
    }

    func testTagDirectorySearchAndCreationMenus() throws {
        try XCTSkipUnless(phone, "Uses the phone tab bar.")
        launchToNavigation()
        app.buttons["tab-notes"].tap()
        let actions = app.navigationBars.buttons["页面操作"]
        let filter = app.navigationBars.buttons["筛选笔记"]
        XCTAssertTrue(filter.waitForExistence(timeout: 5))
        let filterFrame = filter.frame, notesMenuFrame = actions.frame
        keepScreenshot("记录页-顶部操作")
        selectPhoneDestination("tags")
        XCTAssertFalse(app.textFields["搜索标签"].exists)
        XCTAssertTrue(app.buttons["quick-capture"].exists)
        let add = app.navigationBars.buttons["添加标签"]
        XCTAssertGreaterThan(add.frame.midX, app.frame.midX)
        XCTAssertEqual(add.frame.midX, filterFrame.midX, accuracy: 1)
        XCTAssertEqual(actions.frame.midX, notesMenuFrame.midX, accuracy: 1)
        XCTAssertEqual(add.frame.width, 44, accuracy: 1)
        XCTAssertEqual(actions.frame.midX - add.frame.midX, 44, accuracy: 1)
        keepScreenshot("标签-顶部操作")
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
        let menu = app.buttons["搜索范围"]
        func checkScopePosition(in field: XCUIElement) {
            let aligned = NSPredicate { _, _ in
                abs(menu.frame.midY - field.frame.midY) <= 0.5
            }
            let settled = XCTNSPredicateExpectation(predicate: aligned, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 5), .completed)
            XCTAssertEqual(menu.frame.width, 44, accuracy: 0.5)
            XCTAssertEqual(menu.frame.maxX, field.frame.maxX, accuracy: 0.5)
            XCTAssertEqual(menu.frame.midY, field.frame.midY, accuracy: 0.5)
        }
        checkScopePosition(in: search)
        search.typeText("missing-tag-qa")
        XCTAssertTrue(app.staticTexts["没有找到相关标签"].waitForExistence(timeout: 5))
        checkScopePosition(in: search)
        keepScreenshot("搜索范围 · 标签")
        let keyboardVisible = app.keyboards.firstMatch.exists
        for scope in ["笔记", "全部", "标签"] {
            menu.tap()
            app.collectionViews.buttons[scope].tap()
            let prompt = scope == "全部" ? "搜索笔记或标签" : "搜索" + scope
            XCTAssertEqual(app.textFields[prompt].value as? String, "missing-tag-qa")
            XCTAssertEqual(menu.value as? String, scope)
            checkScopePosition(in: app.textFields[prompt])
            if keyboardVisible { XCTAssertTrue(app.keyboards.firstMatch.exists) }
        }
        search.typeText("2")
        XCTAssertEqual(search.value as? String, "missing-tag-qa2")
        app.buttons["清除搜索"].tap()
        checkScopePosition(in: search)
        app.buttons["退出搜索"].tap()
        XCTAssertTrue(navigation.isSelected)
    }

    func testDetailPropertiesUsesCollectionToolbarLayout() throws {
        try XCTSkipUnless(phone, "Checks the iPhone navigation bar.")
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        app.launchArguments += ["-ios.appearance", "{theme = light;}"]
        try "城墙下的街巷 #三餐".write(to: folder.appendingPathComponent("西安手记.md"), atomically: true, encoding: .utf8)
        try "#ai #三餐 #咖啡".write(to: folder.appendingPathComponent("标签示例.md"), atomically: true, encoding: .utf8)
        try #"{"pinned":[],"icons":{"ai":"icon:ai","三餐":"🍜"}}"#.write(
            to: folder.appendingPathComponent(".memocard/tag-preferences.json"), atomically: true, encoding: .utf8)
        launchToNavigation()
        app.buttons["tab-notes"].tap()
        let bar = app.navigationBars
        let filter = bar.buttons["筛选笔记"], menu = bar.buttons["页面操作"]
        XCTAssertTrue(filter.waitForExistence(timeout: 5))
        let leftFrame = filter.frame, rightFrame = menu.frame
        app.buttons["打开 西安手记"].tap()
        let properties = bar.buttons["查看属性"]
        XCTAssertTrue(properties.waitForExistence(timeout: 5))
        let aligned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            properties.frame == leftFrame && menu.frame == rightFrame
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [aligned], timeout: 5), .completed)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", "查看属性")).count, 1)
        keepScreenshot("detail-properties-toolbar")

        menu.tap()
        app.buttons["外观和布局"].tap()
        app.buttons["完成"].tap()
        let body = app.textViews["editor-body"].firstMatch
        body.tap()
        body.typeText("。")
        XCTAssertTrue((body.value as? String)?.contains("#三餐") == true)
        keepScreenshot("editor-markdown-tag")
        properties.tap()
        let sheetBar = app.navigationBars["属性"]
        let layout = sheetBar.buttons["属性布局"]
        XCTAssertTrue(layout.waitForExistence(timeout: 5))
        XCTAssertLessThan(layout.frame.maxX, sheetBar.frame.midX)
        layout.tap()
        let done = sheetBar.buttons["结束调整"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertLessThan(done.frame.maxX, sheetBar.frame.midX)
        done.tap()
        let contentType = app.buttons["编辑内容类型"]
        contentType.tap()
        app.buttons["图片"].tap()
        XCTAssertEqual(contentType.value as? String, "图片")
        contentType.tap()
        XCTAssertTrue(app.buttons["图片"].isSelected)
        keepScreenshot("content-type-option-icons")
        app.buttons["property-options-done"].tap()
        app.buttons["property-value-system:tags"].tap()
        let ai = app.buttons["ai"]
        XCTAssertTrue(ai.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["三餐"].exists && app.buttons["咖啡"].exists)
        keepScreenshot("property-tag-option-icons")
        let search = app.textFields["property-value"]
        search.tap()
        search.typeText("ai")
        XCTAssertFalse(app.buttons["咖啡"].exists)
        ai.tap()
        XCTAssertTrue(ai.wait(for: \.isSelected, toEqual: true, timeout: 5))
        keepScreenshot("property-selected-tag-icons")
        app.buttons["property-options-done"].tap()
        dismissNoteProperties()
        XCTAssertTrue((body.value as? String)?.contains("。") == true)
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
        assertMenuOrder(["标签布局", "列表布局", "标签排序"])
        XCTAssertTrue(app.buttons["标签布局"].isSelected)
        keepScreenshot("标签页 · 标签布局菜单")
        app.buttons["列表布局"].tap()
        actions.tap()
        XCTAssertTrue(app.buttons["列表布局"].isSelected)
        XCTAssertFalse(app.buttons["网格列数"].exists)
        app.buttons["标签布局"].tap()
        actions.tap()
        app.buttons["标签排序"].tap()
        assertMenuOrder(["按名称排序", "按笔记数排序"])
        app.buttons["按笔记数排序"].tap()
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

    private func rgb(in image: CGImage, at point: CGPoint) throws -> [UInt8] {
        let pixel = try XCTUnwrap(image.cropping(to: CGRect(origin: point, size: CGSize(width: 1, height: 1))))
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: 3))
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
                return try rgb(in: image, at: rect.origin)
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

    private func fixtureVaultArguments(folder: URL, vaultID: String, layout: String = "list") throws -> [String] {
        let metadata = folder.appendingPathComponent(".memocard", isDirectory: true)
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: true)
        let manifest = try JSONSerialization.data(withJSONObject: ["formatVersion": 2, "vaultId": vaultID])
        try manifest.write(to: metadata.appendingPathComponent("vault.json"), options: .atomic)
        let bookmark = try folder.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        return ["-vaultBookmark", "<" + bookmark.map { String(format: "%02x", $0) }.joined() + ">",
                "-ios.vault.id", vaultID, "-ios.collection.layout", layout,
                "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue]
    }

    private func chooseTypographyOption(_ option: String, for field: XCUIElement) {
        field.tap()
        let choice = app.buttons[option]
        XCTAssertTrue(choice.waitForExistence(timeout: 5), app.debugDescription)
        choice.tap()
        XCTAssertTrue(choice.waitForNonExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, option)
    }

    func testDetailContentStyleOverridesAndInheritance() throws {
        let vaultID = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(vaultID, isDirectory: true)
        let arguments = try fixtureVaultArguments(folder: folder, vaultID: vaultID)
        let prose = String(repeating: "窗外的树影轻轻摇曳，阳光沿着书页慢慢移动。", count: 6)
        for title in ["午后手记", "阅读随笔"] {
            try (prose + "\n\n第二段记录当天的想法。").write(to: folder.appendingPathComponent(title + ".md"),
                                                         atomically: true, encoding: .utf8)
        }
        let panel = app.navigationBars["外观和布局"]
        let margin = app.buttons["左右边距"], spacing = app.buttons["行距"]
        let inherit = "跟随全局设置"
        func openNote(_ title: String) {
            let card = app.buttons["打开 " + title]
            XCTAssertTrue(card.waitForExistence(timeout: 10))
            card.tap()
            XCTAssertTrue(text("第二段").waitForExistence(timeout: 8))
        }
        func openPanel(_ expectedMargin: String, _ expectedSpacing: String) {
            app.buttons["页面操作"].tap()
            app.buttons["外观和布局"].tap()
            XCTAssertTrue(panel.waitForExistence(timeout: 5))
            let fonts = app.staticTexts["字体"], style = app.staticTexts["内容风格"]
            XCTAssertTrue(fonts.exists && style.exists)
            XCTAssertEqual(fonts.frame.minX, style.frame.minX, accuracy: 1)
            XCTAssertLessThan(fonts.frame.maxY, app.buttons["标题字体"].frame.minY)
            XCTAssertLessThan(app.buttons["正文字体"].frame.maxY, style.frame.minY)
            XCTAssertLessThan(margin.frame.minY, spacing.frame.minY)
            XCTAssertEqual(margin.value as? String, expectedMargin)
            XCTAssertEqual(spacing.value as? String, expectedSpacing)
        }
        func checkLayout(inset: CGFloat, lineHeight: CGFloat) {
            let first = text("窗外"), second = text("第二段")
            let page = app.scrollViews.containing(.textView, identifier: "editor-body").firstMatch.frame
            XCTAssertEqual(first.frame.width, min(720, page.width) - 2 * inset, accuracy: 1)
            XCTAssertEqual(first.frame.midX, page.midX, accuracy: 1)
            XCTAssertEqual(second.frame.height, lineHeight, accuracy: 1)
            XCTAssertEqual(second.frame.minY - first.frame.maxY, 12, accuracy: 1)
            let lines = (first.frame.height / lineHeight).rounded()
            XCTAssertGreaterThan(lines, 1)
            XCTAssertEqual(first.frame.height, lines * lineHeight, accuracy: lines * 0.5)
        }
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = arguments + ["-ios.appearance", "{bodyMargin = 16; lineSpacing = standard;}"]
        launchToNavigation()
        openNote("午后手记")
        openPanel(inherit, inherit)
        chooseTypographyOption("宽", for: margin)
        chooseTypographyOption("宽松", for: spacing)
        keepScreenshot("详情-内容风格")
        panel.buttons["完成"].tap()
        checkLayout(inset: 24, lineHeight: 28)
        text("窗外").tap()
        XCTAssertTrue(app.buttons["editor-finish"].waitForExistence(timeout: 5))
        checkLayout(inset: 24, lineHeight: 28)
        app.buttons["editor-finish"].tap()
        XCTAssertTrue(app.buttons["editor-finish"].waitForNonExistence(timeout: 8))
        app.buttons["返回"].tap()
        openNote("阅读随笔")
        openPanel(inherit, inherit)
        panel.buttons["完成"].tap()
        checkLayout(inset: 16, lineHeight: 24)

        app.terminate()
        app.launchArguments = arguments + ["-ios.appearance", "{bodyMargin = 12; lineSpacing = compact;}"]
        launchToNavigation()
        openNote("午后手记")
        checkLayout(inset: 24, lineHeight: 28)
        openPanel("宽", "宽松")
        chooseTypographyOption(inherit, for: margin)
        panel.buttons["完成"].tap()
        checkLayout(inset: 12, lineHeight: 28)
        openPanel(inherit, "宽松")
        chooseTypographyOption(inherit, for: spacing)
        panel.buttons["完成"].tap()
        checkLayout(inset: 12, lineHeight: 22)
    }

    func testBodyTypographyInReadingAndEditing() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("排版验收", isDirectory: true)
        let vaultArguments = try fixtureVaultArguments(folder: folder, vaultID: "f21650cd-a07a-4bae-8915-e100618041b9")
        let title = "午后阅读"
        let prose = String(repeating: "午后的阳光落在书页上。沿着窗边读下去，可以看见树影在纸上轻轻移动。", count: 4)
        let note = folder.appendingPathComponent(title + ".md")
        let markdown = prose + "\n\n第二段用来核对段落留白。\n\n第三段记录 #阅读 想法。"
        try markdown.write(to: note, atomically: true, encoding: .utf8)
        app.launchArguments = vaultArguments + ["-ios.appearance", "{theme = light; neutralPalette = slate; measure = 28; flow = 2;}"]
        let margin = app.buttons["settings-bodyMargin"], spacing = app.buttons["settings-lineSpacing"]
        func openSettings() {
            launchToNavigation()
            app.buttons["笔记库菜单"].tap()
            app.buttons["设置"].tap()
            XCTAssertTrue(margin.waitForExistence(timeout: 5))
            app.scrollViews.containing(.button, identifier: "settings-bodyMargin").firstMatch.swipeUp()
        }
        func checkBody(_ inset: CGFloat, _ lineHeight: CGFloat, gap: CGFloat = 12) {
            let card = app.buttons["打开 " + title]
            XCTAssertTrue(card.waitForExistence(timeout: 10), app.debugDescription)
            card.tap()
            let first = text("午后的阳光"), second = text("第二段"), third = text("第三段")
            XCTAssertTrue(second.waitForExistence(timeout: 6))
            let page = app.scrollViews.containing(.textView, identifier: "editor-body").firstMatch.frame
            if !phone { XCTAssertGreaterThan(page.width, 720) }
            let width = min(page.width, 720) - 2 * inset
            XCTAssertEqual(first.frame.width, width, accuracy: 1)
            XCTAssertEqual(first.frame.midX, page.midX, accuracy: 1)
            XCTAssertEqual(second.frame.height, lineHeight, accuracy: 1)
            XCTAssertEqual(second.frame.minY - first.frame.maxY, gap, accuracy: 1)
            XCTAssertEqual(third.frame.minY - second.frame.maxY, gap, accuracy: 1)
            let lines = (first.frame.height / lineHeight).rounded()
            XCTAssertGreaterThan(lines, 1)
            XCTAssertEqual(first.frame.height, lines * lineHeight, accuracy: lines * 0.5)
            let readSize = first.frame.size
            keepScreenshot("阅读-边距\(inset)-行高\(lineHeight)")
            first.tap()
            XCTAssertTrue(app.buttons["editor-finish"].waitForExistence(timeout: 5))
            XCTAssertEqual(first.frame.size, readSize)
            app.typeText("Z")
            XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS 'Z'")).firstMatch.exists)
            app.typeText(XCUIKeyboardKey.delete.rawValue)
            XCTAssertEqual(first.value as? String, prose)
            keepScreenshot("编辑-边距\(inset)-行高\(lineHeight)")
            if lineHeight == 28 {
                chooseMoreFormat("选择全文", in: "选择")
                let raw = app.textViews["editor-whole-body"]
                XCTAssertTrue(raw.waitForExistence(timeout: 5))
                let sheetWidth = app.navigationBars["正文全文（Markdown）"].frame.width
                XCTAssertEqual(raw.frame.width, min(sheetWidth, 720) - 2 * inset, accuracy: 1)
                app.typeText("Markdown")
                XCTAssertEqual(raw.value as? String, "Markdown")
                app.buttons["取消"].tap()
                XCTAssertEqual(first.value as? String, prose)
            }
            let finish = app.buttons["editor-finish"]
            finish.tap()
            XCTAssertTrue(finish.waitForNonExistence(timeout: 8))
            XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), markdown)
            app.terminate()
        }
        XCUIDevice.shared.orientation = .portrait
        launchToNavigation()
        checkBody(16, 24)
        openSettings()
        XCTAssertLessThan(app.staticTexts["内容风格"].frame.minY, margin.frame.minY)
        XCTAssertLessThan(margin.frame.minY, spacing.frame.minY)
        XCTAssertEqual(margin.value as? String, "标准")
        XCTAssertEqual(spacing.value as? String, "标准")
        XCTAssertFalse(app.buttons["settings-measure"].exists || app.buttons["settings-flow"].exists)
        XCTAssertFalse(app.buttons["恢复默认内容风格"].exists)
        for (marginName, inset, spacingName, height) in [("窄", 12.0, "紧凑", 22.0), ("宽", 24.0, "宽松", 28.0)] {
            chooseTypographyOption(marginName, for: margin)
            chooseTypographyOption(spacingName, for: spacing)
            app.terminate()
            app.launchArguments = vaultArguments
            launchToNavigation()
            checkBody(inset, height)
            openSettings()
            XCTAssertEqual(margin.value as? String, marginName)
            XCTAssertEqual(spacing.value as? String, spacingName)
            XCTAssertEqual(app.buttons["settings-neutralPalette"].value as? String, "冷灰")
        }
        keepScreenshot("外观-正文排版")
        for category in [UIContentSizeCategory.extraLarge, .extraExtraExtraLarge] {
            app.terminate()
            app.launchArguments = Array(vaultArguments.dropLast()) + [category.rawValue]
            launchToNavigation()
            let traits = UITraitCollection(preferredContentSizeCategory: category)
            let scale = UIFontMetrics(forTextStyle: .body).scaledValue(for: 16, compatibleWith: traits) / 16
            checkBody(24, 28 * scale, gap: 12 * scale)
        }
    }

    func testSettingsScrollsThroughNavigationEdge() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("Requires native scroll edge effects.") }
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        app.launchArguments += ["-ios.appearance", "{interfaceTheme = minimal; theme = light;}"]
        launchToNavigation()
        if phone { selectPhoneDestination("settings") }
        else {
            app.buttons["笔记库菜单"].tap()
            app.buttons["设置"].tap()
        }
        let bar = app.navigationBars["设置"], form = app.scrollViews["settings-form"]
        let status = app.buttons["本机文件状态"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        status.tap()
        let initialY = status.frame.midY
        let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.6))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: bar.frame.maxY - initialY - 3)),
                    withVelocity: .slow, thenHoldForDuration: 0.3)
        keepScreenshot("settings-scrolled-navigation-edge")
        XCTAssertLessThan(status.frame.midY, initialY - 20)
        XCTAssertLessThan(form.frame.minY, bar.frame.midY)
        try assertSoftNavigationGutter(bar)
    }

    private func assertSoftNavigationGutter(_ bar: XCUIElement) throws {
        // Sample the empty gutter across the bar edge, clear of controls and card surfaces.
        let image = try XCTUnwrap(app.screenshot().image.cgImage)
        let scale = CGFloat(image.width) / app.frame.width
        let x = (bar.frame.minX - app.frame.minX + 8) * scale
        let edge = bar.frame.maxY - app.frame.minY
        let above = try rgb(in: image, at: CGPoint(x: x, y: (edge - 2) * scale))
        let below = try rgb(in: image, at: CGPoint(x: x, y: (edge + 2) * scale))
        XCTAssertTrue(zip(above, below).allSatisfy { abs(Int($0) - Int($1)) <= 4 }, "The navigation bar should fade into the page.")
    }

    func testNavigationEdgeReachesNestedPropertySheet() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("Requires native scroll edge effects.") }
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        app.launchArguments += ["-ios.appearance", "{interfaceTheme = minimal; theme = light;}"]
        let tags = (1...60).map { String(format: "edge%02d", $0) }.joined(separator: ", ")
        try "---\ntags: [\(tags)]\n---\nKeywords".write(to: folder.appendingPathComponent("Tags.md"), atomically: true, encoding: .utf8)
        try String(repeating: "Paragraph\n\n", count: 50).write(to: folder.appendingPathComponent("Edge.md"), atomically: true, encoding: .utf8)
        launchToNavigation()
        if phone { app.buttons["tab-notes"].tap() }
        else {
            navigation.tap()
            app.buttons["记录"].tap()
        }
        let card = app.buttons["打开 Edge"]
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        XCTAssertLessThan(app.collectionViews["library-collection"].frame.minY, app.navigationBars.firstMatch.frame.midY)
        card.tap()
        app.buttons["查看属性"].tap()
        app.buttons["property-value-system:tags"].tap()
        let bar = app.navigationBars["标签"], field = app.textFields["property-value"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let first = app.buttons["edge01"], start = first.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        let distance = first.frame.midY - bar.frame.maxY
        XCTAssertGreaterThan(distance, 30)
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -distance)),
                    withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertLessThan(first.frame.minY, bar.frame.maxY + 10)
        keepScreenshot("nested-property-scroll-edge")
        try assertSoftNavigationGutter(bar)
    }

    func testAppIconFollowsHomeMascotAcrossLaunches() throws {
        try XCTSkipUnless(phone, "Uses the iPhone home screen.")
        app.launchArguments = ["-vaultBookmark", "NO", "-ios.appearance", "{theme = light;}"]
        let entry = app.buttons["settings-appIcon"]
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let confirmation = system.buttons.matching(NSPredicate(format: "label IN %@", ["好", "确定", "OK"])).firstMatch
        func openPicker() {
            let menu = app.navigationBars.buttons["笔记库菜单"]
            XCTAssertEqual(menu.value as? String ?? "", "")
            menu.tap()
            app.buttons["设置"].tap()
            XCTAssertTrue(entry.waitForExistence(timeout: 5))
            keepScreenshot("icon-settings")
            entry.tap()
            XCTAssertTrue(app.navigationBars["App 图标与形象"].waitForExistence(timeout: 5))
        }
        func choose(_ id: String) {
            let option = app.buttons["app-icon-" + id]
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            if !option.isSelected {
                option.tap()
                if confirmation.waitForExistence(timeout: 15) {
                    if id == "Devin" {
                        XCTAssertTrue(option.isSelected)
                        keepScreenshot("icon-confirmation")
                    }
                    confirmation.tap()
                }
                XCTAssertTrue(option.wait(for: \.isEnabled, toEqual: true, timeout: 10))
                XCTAssertTrue(option.wait(for: \.isSelected, toEqual: true, timeout: 10))
            }
        }
        launchToNavigation()
        openPicker()
        let mascot = app.buttons["home-mascot"]
        for (id, title) in [("Devin", "阿迪 Devin"), ("Mia", "米娅 Mia"), ("Coco", "可可 Coco")] {
            choose(id)
            app.navigationBars["App 图标与形象"].buttons.firstMatch.tap()
            app.buttons["tab-home"].tap()
            XCTAssertTrue(mascot.waitForExistence(timeout: 5))
            XCTAssertEqual(mascot.value as? String, title)
            let resting = mascot.screenshot().pngRepresentation
            let prefix = "icon-" + id.lowercased()
            keepScreenshot(prefix + "-rest")
            mascot.tap()
            XCTAssertNotEqual(resting, mascot.screenshot().pngRepresentation)
            keepScreenshot(prefix + "-camera")
            mascot.tap()
            keepScreenshot(prefix + "-coffee")
            openPicker()
        }
        for name in ["Max", "Kiki", "Kai", "Momo"] {
            choose(name)
        }
        keepScreenshot("icon-picker-light")
        app.navigationBars["App 图标与形象"].buttons.firstMatch.tap()
        XCTAssertEqual(entry.value as? String, "桃桃 Momo")
        app.buttons["tab-home"].tap()
        XCTAssertTrue(mascot.waitForExistence(timeout: 5))
        XCTAssertEqual(mascot.value as? String, "桃桃 Momo")
        keepScreenshot("icon-home")
        mascot.tap()
        app.terminate()
        app.launchArguments = ["-vaultBookmark", "NO", "-ios.appearance", "{theme = dark;}"]
        launchToNavigation()
        XCTAssertEqual(mascot.value as? String, "桃桃 Momo")
        keepScreenshot("icon-home-dark")
        openPicker()
        XCTAssertTrue(app.buttons["app-icon-Momo"].isSelected)
        keepScreenshot("icon-picker-dark")
        choose("AppIcon")
        app.navigationBars["App 图标与形象"].buttons.firstMatch.tap()
        XCTAssertEqual(entry.value as? String, "默认")
        app.buttons["tab-home"].tap()
        XCTAssertEqual(mascot.value as? String, "默认")
    }

    func testSettingsCanSwitchInterfaceThemes() {
        app.launchArguments = ["-ios.appearance", "{theme = light;}"]
        launchToNavigation()
        if phone { selectPhoneDestination("settings") }
        else {
            app.buttons["笔记库菜单"].tap()
            app.buttons["设置"].tap()
        }
        let theme = app.buttons["settings-interfaceTheme"]
        XCTAssertTrue(theme.waitForExistence(timeout: 8))
        XCTAssertEqual(app.webViews.count, 0)
        let status = app.buttons["本机文件状态"]
        if status.exists {
            status.tap()
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "已索引笔记")).firstMatch.exists)
            status.tap()
        }
        for label in ["轻简", "经典", "轻简"] {
            theme.tap()
            let choice = app.buttons[label]
            XCTAssertTrue(choice.waitForExistence(timeout: 5))
            keepScreenshot("界面主题选择-" + label)
            choice.tap()
            XCTAssertTrue(choice.waitForNonExistence(timeout: 5))
            XCTAssertEqual(theme.value as? String, label)
            XCTAssertFalse(app.buttons["settings-radius"].exists)
            if label == "经典" {
                let palette = app.buttons["settings-palette"]
                XCTAssertEqual(palette.frame.minX, theme.frame.minX, accuracy: 1)
                XCTAssertEqual(palette.frame.maxX, theme.frame.maxX, accuracy: 1)
                keepScreenshot("经典设置")
                palette.tap()
                XCTAssertTrue(app.buttons["黑白"].waitForExistence(timeout: 5))
                keepScreenshot("经典设置主题色菜单")
                app.buttons["黑白"].tap()
            }
        }
        let heading = app.staticTexts["外观"]
        let colorMode = app.buttons["settings-theme"]
        XCTAssertEqual(theme.frame.height, 52, accuracy: 1)
        XCTAssertEqual(colorMode.frame.minY, theme.frame.maxY, accuracy: 1)
        XCTAssertEqual(heading.frame.minX, theme.frame.minX + 16, accuracy: 1)
        XCTAssertEqual(theme.frame.minY - heading.frame.maxY, 8, accuracy: 1)
        if status.exists {
            status.tap()
            XCTAssertEqual(status.value as? String, "已展开")
            XCTAssertTrue(app.staticTexts["已索引笔记"].exists)
            status.tap()
            XCTAssertEqual(status.value as? String, "已收起")
        }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "轻简设置"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    private func swatchDiameter(in row: XCUIElement, matching matches: ([UInt8]) -> Bool) throws -> Double {
        let width = row.frame.width
        let image = try XCTUnwrap(row.screenshot().image.cgImage)
        let scale = CGFloat(image.width) / width
        let points = try (0..<Int(width)).filter { x in
            try matches(rgb(in: image, at: CGPoint(x: CGFloat(x) * scale, y: CGFloat(image.height / 2))))
        }
        return Double(points.count)
    }

    func testBlueQuickCaptureRecordButtonColors() throws {
        try XCTSkipUnless(phone, "Checks the iPhone quick capture sheet.")
        for mode in ["light", "dark"] {
            let id = UUID().uuidString.lowercased()
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
            app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
            app.launchArguments += ["-ios.appearance", "{palette = blue; theme = " + mode + ";}"]
            launchToNavigation()
            let capture = app.buttons["quick-capture"]
            XCTAssertTrue(capture.wait(for: \.isEnabled, toEqual: true, timeout: 10))
            capture.tap()
            let input = app.textViews["快速输入内容"]
            XCTAssertTrue(input.waitForExistence(timeout: 5))
            input.typeText("Memo")
            let record = app.buttons["记录"]
            XCTAssertTrue(record.wait(for: \.isEnabled, toEqual: true, timeout: 5))
            let fill = mode == "light" ? [21, 93, 252] : [142, 197, 255]
            let ink = mode == "light" ? [255, 255, 255] : [22, 37, 86]
            let painted = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                guard let image = record.screenshot().image.cgImage else { return false }
                let pixels = (image.width / 3 ..< image.width * 2 / 3).compactMap { x in
                    try? self.rgb(in: image, at: CGPoint(x: x, y: image.height / 2))
                }
                return [fill, ink].allSatisfy { target in pixels.contains { pixel in
                    zip(pixel, target).allSatisfy { abs(Int($0.0) - $0.1) <= 4 }
                } }
            }, object: nil)
            let result = XCTWaiter.wait(for: [painted], timeout: 5)
            keepScreenshot("quick-capture-blue-" + mode)
            XCTAssertEqual(result, .completed, "Expected fill \(fill) and text \(ink) on the \(mode) record button.")
            app.terminate()
        }
    }

    func testSettingsPaletteMenuSwatches() throws {
        try XCTSkipUnless(phone, "Checks the iPhone theme color menu.")
        for (style, mode) in [("minimal", "light"), ("classic", "dark")] {
            app.launchArguments = ["-ios.appearance", "{interfaceTheme = " + style + "; theme = " + mode + ";}"]
            launchToNavigation()
            selectPhoneDestination("settings")
            let palette = app.buttons["settings-palette"]
            palette.tap()
            let sky = app.buttons["天蓝"]
            XCTAssertTrue(sky.waitForExistence(timeout: 5))
            let skyRGB = mode == "light" ? [0, 166, 244] : [116, 212, 255]
            let diameter = try swatchDiameter(in: sky) { pixel in
                zip(pixel, skyRGB).allSatisfy { abs(Int($0.0) - $0.1) <= 4 }
            }
            XCTAssertEqual(diameter, 10, accuracy: 1)
            sky.tap()
            XCTAssertEqual(palette.value as? String, "天蓝")
            palette.tap()
            keepScreenshot("settings-palette-" + mode)
            app.buttons["黑白"].tap()
            app.terminate()
        }
    }

    func testSettingsKeepsLongVaultNameInOneRow() throws {
        try XCTSkipUnless(phone, "Checks the compact settings row.")
        let id = UUID().uuidString.lowercased()
        let name = "设计归档-" + id + "-" + id
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let arguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        for mode in ["light", "dark"] {
            app.launchArguments = arguments + ["-ios.appearance", "{interfaceTheme = classic; theme = " + mode + ";}"]
            launchToNavigation()
            selectPhoneDestination("settings")
            let choose = app.buttons.matching(NSPredicate(
                format: "label CONTAINS %@ AND (label CONTAINS %@ OR value CONTAINS %@)", "切换笔记库", name, name
            )).firstMatch
            XCTAssertTrue(choose.waitForExistence(timeout: 8))
            XCTAssertEqual(choose.frame.height, app.buttons["本机文件状态"].frame.height, accuracy: 1)
            keepScreenshot("笔记库名称-" + mode)
            choose.tap()
            XCTAssertTrue(app.buttons["DOCPicker.actionButton"].waitForExistence(timeout: 8))
            app.terminate()
        }
    }

    func testSettingsSingleVaultActionUsesCapsule() throws {
        try XCTSkipUnless(phone, "Checks the compact settings layout.")
        for style in ["minimal", "classic"] {
            app.launchArguments = ["-vaultBookmark", "NO", "-ios.appearance", "{interfaceTheme = " + style + "; theme = light;}"]
            launchToNavigation()
            app.buttons["笔记库菜单"].tap()
            app.buttons["设置"].tap()
            let action = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "打开笔记库")).firstMatch
            XCTAssertTrue(action.waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["本机文件状态"].exists)
            try assertGroupedCorners(single: action.frame, multiple: app.buttons["settings-interfaceTheme"].frame)
            keepScreenshot(style + "-settings-single")
            app.terminate()
        }
    }

    func testPropertyCardsMatchInBothThemesWhenTagsWrap() throws {
        try XCTSkipUnless(phone && UIScreen.main.bounds.width < 450, "Checks the compact iPhone form layout.")
        for style in ["minimal", "classic"] {
            app.launchArguments = ["-ios.appearance", "{interfaceTheme = " + style + "; theme = light;}"]
            launchToNavigation()
            app.buttons["笔记库菜单"].tap()
            app.buttons["切换笔记库"].tap()
            let vault = app.buttons["Native QA"]
            try XCTSkipUnless(vault.waitForExistence(timeout: 5), "Requires the disposable Native QA vault.")
            let reference = try surfaces(at: app.buttons["新建笔记库"], name: style + "-vault-cards")
            vault.tap()
            XCTAssertTrue(app.buttons["关闭"].waitForNonExistence(timeout: 8))
            openNewNoteEditor()
            let title = app.descendants(matching: .any)["editor-title"].firstMatch
            title.tap()
            title.typeText("Card shapes " + UUID().uuidString.prefix(8))
            let properties = app.buttons["查看属性"]
            properties.tap()
            app.buttons["添加属性"].tap()
            XCTAssertTrue(app.buttons["property-type"].waitForExistence(timeout: 5))
            keepScreenshot(style + "-new-property")
            app.buttons["取消"].tap()
            let tags = app.buttons["property-value-system:tags"]
            tags.tap()
            let optionsHeading = app.staticTexts["选择或创建一个选项"]
            XCTAssertTrue(optionsHeading.waitForExistence(timeout: 5))
            let singleLineY = optionsHeading.frame.minY
            keepScreenshot(style + "-options-single-line")
            app.buttons["property-options-done"].tap()
            dismissNoteProperties()

            let body = app.textViews["editor-body"].firstMatch
            body.tap()
            body.typeText("#component-library #design-system #interaction-design #accessibility ")
            properties.tap()
            tags.tap()
            XCTAssertTrue(optionsHeading.waitForExistence(timeout: 5))
            XCTAssertGreaterThan(optionsHeading.frame.minY, singleLineY + 12)
            keepScreenshot(style + "-options-wrapped")
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "编辑 ")).firstMatch.tap()
            let delete = app.buttons["删除标签"], firstColor = app.buttons["默认"]
            scrollTagForm(to: delete)
            XCTAssertTrue(delete.waitForExistence(timeout: 5))
            XCTAssertEqual(delete.frame.height, 48, accuracy: 1)
            let single = try surfaces(at: delete, name: style + "-option-settings")
            XCTAssertNotEqual(single[0], single[1])
            XCTAssertEqual(single, reference)
            try assertGroupedCorners(single: delete.frame, multiple: firstColor.frame)
            app.buttons["取消"].tap()
            app.buttons["property-options-done"].tap()
            dismissNoteProperties()
            app.buttons["页面操作"].tap()
            app.buttons["删除笔记"].tap()
            app.alerts.buttons["移入回收站"].tap()
            app.terminate()
        }
    }

    private func assertGroupedCorners(single: CGRect, multiple: CGRect, file: StaticString = #filePath, line: UInt = #line) throws {
        let image = try XCTUnwrap(app.screenshot().image.cgImage)
        let scale = CGFloat(image.width) / app.frame.width
        func pixel(_ frame: CGRect, _ x: CGFloat) throws -> [UInt8] {
            try rgb(in: image, at: CGPoint(x: floor((frame.minX + x) * scale), y: floor((frame.minY + 4) * scale)))
        }
        let page = try pixel(single, -3), fill = try pixel(single, 36)
        XCTAssertNotEqual(page, fill, file: file, line: line)
        let radius = single.height / 2
        let edge = radius - sqrt(2 * radius * 4 - 16)
        XCTAssertEqual(try pixel(single, edge - 2), page, file: file, line: line)
        XCTAssertEqual(try pixel(single, edge + 2), fill, file: file, line: line)
        // The 24 pt continuous corner fills x=11.5 here; the system Form's outer mask would clip it.
        XCTAssertEqual(try pixel(multiple, 8), page, file: file, line: line)
        XCTAssertEqual(try pixel(multiple, 11.5), fill, file: file, line: line)
    }

    func testAppliedTagFiltersWrapBesideTitle() throws {
        try XCTSkipUnless(phone && UIScreen.main.bounds.width < 450, "Checks wrapped tags on a compact iPhone.")
        let title = "Wrap tags " + UUID().uuidString.prefix(8)
        _ = try openNamedEditor(title)
        let tags = ["ai", "animation", "component-library", "design-system"]
        app.typeText(tags.map { "#" + $0 }.joined(separator: " ") + " ")
        app.buttons["返回"].tap()
        app.buttons["tab-notes"].tap()
        app.buttons["筛选笔记"].tap()
        app.buttons["filter-category-tags"].tap()
        let animation = app.buttons["filter-option-tag:animation"]
        let originalY = animation.frame.minY
        let noteCount = animation.value as? String
        XCTAssertFalse(noteCount?.isEmpty ?? true)
        animation.tap()
        XCTAssertTrue(animation.isSelected)
        XCTAssertEqual(animation.frame.minY, originalY, accuracy: 1)
        XCTAssertEqual(animation.value as? String, noteCount)
        animation.tap()
        XCTAssertFalse(animation.isSelected)
        XCTAssertEqual(animation.frame.minY, originalY, accuracy: 1)
        for tag in tags {
            app.buttons["filter-option-tag:" + tag].tap()
        }
        keepScreenshot("selected-tag-checkboxes")
        let search = app.textFields["collection-filter-option-search"]
        let viewport = app.scrollViews.containing(.button, identifier: "filter-option-tag:ai").firstMatch
        let searchFrame = search.frame
        XCTAssertEqual(viewport.frame.minY - (searchFrame.midY + 22), 8, accuracy: 1)
        viewport.swipeUp()
        XCTAssertEqual(search.frame, searchFrame)
        keepScreenshot("tag-filter-scrolled")
        app.buttons["完成"].tap()
        let applied = app.buttons["filter-edit-tags"]
        XCTAssertEqual(applied.value as? String, tags.joined(separator: "、"))
        XCTAssertGreaterThan(applied.frame.height, 54)
        XCTAssertEqual(applied.frame.midY, app.buttons["filter-remove-tags"].frame.midY, accuracy: 1)
        keepScreenshot("applied-tags-wrapped")
        app.buttons["filter-remove-tags"].tap()
        dismissFilterSheet()
        app.buttons["打开 " + title].tap()
        app.buttons["页面操作"].tap()
        app.buttons["删除笔记"].tap()
        app.alerts.buttons["移入回收站"].tap()
    }

    private func surfaces(at row: XCUIElement, name: String) throws -> [[UInt8]] {
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let frame = row.frame
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let image = try XCTUnwrap(shot.image.cgImage)
        let scale = CGFloat(image.width) / app.frame.width
        return try [-6, 6].map { offset in
            try rgb(in: image, at: CGPoint(x: ((frame.minX + CGFloat(offset)) * scale).rounded(.down),
                                          y: (frame.midY * scale).rounded(.down)))
        }
    }

    func testIconCategoriesSearchAndSelectedFill() throws {
        try XCTSkipUnless(phone, "Checks the iPhone icon picker.")
        for mode in ["light", "dark"] {
            let id = UUID().uuidString.lowercased()
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
            app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
            app.launchArguments += ["-ios.appearance", "{theme = " + mode + ";}"]
            try "#field".write(to: folder.appendingPathComponent("Field.md"), atomically: true, encoding: .utf8)
            launchToNavigation()
            selectPhoneDestination("tags")
            directoryTagButton(named: "field").tap()
            let edit = app.collectionViews["library-collection"].buttons["编辑标签"]
            edit.tap()
            let changeIcon = app.buttons["更换图标"]
            changeIcon.tap()
            XCTAssertTrue(app.buttons["全部图标"].isSelected)
            XCTAssertTrue(app.buttons["书籍"].isHittable)
            if mode == "light" { keepScreenshot("icon-category-all") }
            let technology = app.buttons["科技与工具"]
            technology.tap()
            XCTAssertTrue(technology.isSelected)
            XCTAssertTrue(app.buttons["键盘"].isHittable)
            XCTAssertFalse(app.buttons["指南针"].exists)
            let search = app.textFields["tag-glyph-search"]
            search.tap()
            search.typeText("compass")
            let compass = app.buttons["指南针"]
            XCTAssertFalse(technology.isSelected)
            compass.tap()
            app.buttons["保存"].tap()
            XCTAssertEqual(edit.value as? String, "指南针")
            edit.tap()
            changeIcon.tap()
            let travel = app.buttons["旅行与地点"]
            XCTAssertTrue(travel.isSelected)
            XCTAssertTrue(compass.isSelected)

            let image = try XCTUnwrap(app.screenshot().image.cgImage)
            let scale = CGFloat(image.width) / app.frame.width
            func fill(_ button: XCUIElement) throws -> [UInt8] {
                let frame = button.frame
                return try rgb(in: image, at: CGPoint(x: (frame.midX + 14) * scale, y: frame.midY * scale))
            }
            XCTAssertEqual(try fill(travel), try fill(compass))
            XCTAssertNotEqual(try fill(travel), try fill(technology))
            keepScreenshot("icon-category-selected-" + mode)
            app.terminate()
        }
    }

    func testEmojiCategoryBarSharesGridSurface() throws {
        try XCTSkipUnless(phone, "Checks the iPhone Emoji picker.")
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        let arguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        try "#field".write(to: folder.appendingPathComponent("Field.md"), atomically: true, encoding: .utf8)
        for mode in ["light", "dark"] {
            app.launchArguments = arguments + ["-ios.appearance", "{theme = " + mode + ";}"]
            launchToNavigation()
            selectPhoneDestination("tags")
            app.buttons["添加标签"].tap()
            app.buttons["新建标签"].tap()
            app.buttons["更换图标"].tap()
            app.segmentedControls.buttons["Emoji"].tap()
            let face = app.buttons["emoji-😀"]
            XCTAssertTrue(face.waitForExistence(timeout: 5))
            let animals = app.buttons["动物与自然"]
            let bar = animals.frame
            let image = try XCTUnwrap(app.screenshot().image.cgImage)
            let scale = CGFloat(image.width) / app.frame.width
            let barFill = try rgb(in: image, at: CGPoint(x: (bar.minX + 3) * scale, y: bar.midY * scale))
            let gridFill = try rgb(in: image, at: CGPoint(x: (face.frame.minX - 3) * scale, y: face.frame.midY * scale))
            XCTAssertEqual(barFill, gridFill)
            XCTAssertEqual(barFill, mode == "light" ? [255, 255, 255] : [23, 23, 23])
            keepScreenshot("emoji-category-card-" + mode)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
            XCTAssertFalse(face.isHittable)
            XCTAssertEqual(animals.frame, bar)
            animals.tap()
            XCTAssertTrue(animals.isSelected)
            XCTAssertTrue(app.buttons["emoji-🐵"].isHittable)
            app.terminate()
        }
    }

    func testTagGroupColorListSwatches() throws {
        try XCTSkipUnless(phone, "Checks the iPhone color list.")
        for mode in ["light", "dark"] {
            let id = UUID().uuidString.lowercased()
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
            app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
            app.launchArguments += ["-ios.appearance", "{theme = " + mode + ";}"]
            launchToNavigation()
            selectPhoneDestination("tags")
            app.buttons["添加标签"].tap()
            app.buttons["新建标签群组"].tap()
            XCTAssertTrue(app.buttons["默认"].isSelected)
            let initialFill = try tagFormIconFill()
            let yellow = app.buttons["黄色"]
            yellow.tap()
            XCTAssertTrue(yellow.isSelected)
            let yellowFill = try tagFormIconFill()
            XCTAssertNotEqual(yellowFill, initialFill)
            XCTAssertGreaterThan(yellowFill[0], yellowFill[2])
            let red = app.buttons["红色"]
            scrollTagForm(to: red)
            let width = try swatchDiameter(in: red) { pixel in Int(pixel[0]) - Int(pixel[1]) > 1 }
            XCTAssertEqual(width, 24, accuracy: 1)
            red.tap()
            XCTAssertTrue(red.isSelected)
            keepScreenshot("tag-group-colors-" + mode)
            app.buttons["取消"].tap()
            app.terminate()
        }
    }

    func testTagSheetsMatchFilterSurfaces() throws {
        try XCTSkipUnless(phone, "Uses iPhone sheet navigation.")
        for style in ["minimal", "classic"] {
            app.launchArguments = ["-ios.appearance", "{interfaceTheme = " + style + "; theme = light;}"]
            launchToNavigation()
            try openRegisteredQAVault()
            selectPhoneDestination("tags")
            app.segmentedControls.buttons["全部"].tap()
            directoryTagButton(named: "field").tap()
            tagNotesBar.buttons["筛选笔记"].tap()
            let expected = try surfaces(at: app.buttons["filter-category-tags"], name: style + "-filter-reference")
            dismissFilterSheet()
            tagNotesBar.buttons["页面操作"].tap()
            app.buttons["编辑标签"].tap()
            let membership = app.buttons["tag-form-membership"]
            XCTAssertEqual(try surfaces(at: membership, name: style + "-tag-form"), expected)
            XCTAssertEqual(membership.frame.height, 48, accuracy: 1)
            let description = app.textFields["说明"]
            description.tap()
            description.typeText(String(repeating: "Description wraps. ", count: 7))
            XCTAssertGreaterThan(description.frame.height, 48)
            keepScreenshot(style + "-tag-form-wrapped")

            let icon = app.buttons["更换图标"]
            icon.tap()
            let book = app.buttons["书籍"]
            let search = app.textFields["tag-glyph-search"]
            if app.segmentedControls.buttons["Emoji"].isSelected { app.segmentedControls.buttons["图标"].tap() }
            book.tap()
            icon.tap()
            XCTAssertTrue(book.isSelected)
            XCTAssertEqual(book.frame.width, book.frame.height, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(book.frame.width, 44)
            keepScreenshot(style + "-tag-glyphs")
            search.tap()
            search.typeText("book")
            XCTAssertTrue(book.isHittable)
            XCTAssertFalse(app.buttons["文件夹"].exists)
            app.segmentedControls.buttons["Emoji"].tap()
            let idea = searchEmoji("灵感", glyph: "💡")
            XCTAssertTrue(idea.isHittable)
            XCTAssertEqual(idea.frame.width, idea.frame.height, accuracy: 0.5)
            idea.tap()
            app.buttons["取消"].tap()
            tagNotesBar.buttons.firstMatch.tap()
            app.segmentedControls.buttons["标签群组"].tap()
            let groupMenu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "群组操作 ")).firstMatch
            if groupMenu.exists {
                groupMenu.tap()
                app.buttons["编辑群组"].tap()
            } else {
                app.buttons["添加标签"].tap()
                app.buttons["新建标签群组"].tap()
            }
            XCTAssertEqual(try surfaces(at: membership, name: style + "-group-form"), expected)
            let firstColor = app.buttons["默认"]
            XCTAssertEqual(firstColor.frame.maxX, membership.frame.maxX, accuracy: 1)
            XCTAssertGreaterThan(firstColor.frame.minY, membership.frame.maxY)
            XCTAssertEqual(firstColor.frame.height, membership.frame.height, accuracy: 1)
            let green = app.buttons["绿色"]
            scrollTagForm(to: green)
            green.tap()
            XCTAssertTrue(green.isSelected)
            app.buttons["取消"].tap()
            app.terminate()
        }
    }

    func testFilterSheetsMatchSettingsSurfaces() throws {
        try XCTSkipUnless(phone, "Checks the phone filter sheets.")
        let id = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchArguments = try fixtureVaultArguments(folder: folder, vaultID: id)
        try "验证分组底色".write(to: folder.appendingPathComponent("分组.md"), atomically: true, encoding: .utf8)
        launchToNavigation()

        for (style, mode) in [("轻简", "浅色"), ("经典", "浅色"), ("经典", "深色"), ("轻简", "深色")] {
            selectPhoneDestination("settings")
            let themePicker = app.buttons["settings-interfaceTheme"]
            app.buttons["settings-theme"].tap()
            app.buttons["浅色"].tap()
            themePicker.tap()
            app.buttons[style].tap()
            app.buttons["settings-theme"].tap()
            app.buttons[mode].tap()
            if mode == "深色" {
                XCTAssertTrue(themePicker.waitForNonExistence(timeout: 5))
                let fixed = app.descendants(matching: .any)["settings-interfaceTheme"]
                XCTAssertEqual(fixed.value as? String, "经典")
            } else {
                XCTAssertEqual(themePicker.value as? String, style)
            }
            let appearanceName = mode == "深色" ? "经典深色（浅色偏好" + style + "）" : style + mode
            let expected = try surfaces(at: app.buttons["settings-palette"], name: appearanceName + "设置")
            XCTAssertNotEqual(expected[0], expected[1])
            if style == "轻简" || mode == "深色" {
                let ink = mode == "深色" ? 255.0 : 38.0
                for (background, fill) in zip(expected[0], expected[1]) {
                    XCTAssertEqual(Double(fill), Double(background) * 0.94 + ink * 0.06, accuracy: 1)
                }
            }

            app.buttons["tab-notes"].tap()
            app.buttons["筛选笔记"].tap()
            let category = app.buttons["filter-category-features"]
            XCTAssertEqual(try surfaces(at: category, name: appearanceName + "筛选"), expected)
            category.tap()
            XCTAssertEqual(try surfaces(at: app.buttons["filter-option-images"], name: appearanceName + "选项"), expected)
            app.buttons["完成"].tap()
            dismissFilterSheet()
        }

        app.terminate()
        launchToNavigation()
        selectPhoneDestination("settings")
        XCTAssertFalse(app.buttons["settings-interfaceTheme"].exists)
        app.buttons["settings-theme"].tap()
        app.buttons["浅色"].tap()
        XCTAssertEqual(app.buttons["settings-interfaceTheme"].value as? String, "轻简")
    }

    func testCollectionFiltersOpenAndReturnToNotes() throws {
        launchToNavigation()
        if phone { app.buttons["tab-notes"].tap() }
        else { navigation.tap(); app.buttons["记录"].tap() }
        let filter = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "筛选笔记")).firstMatch
        if !filter.waitForExistence(timeout: 8) {
            try XCTSkipIf(app.buttons["打开笔记库"].exists, "Requires a connected notes collection.")
            XCTFail("The collection must expose its filter control.")
            return
        }
        filter.tap()
        XCTAssertTrue(app.staticTexts["所有筛选"].waitForExistence(timeout: 8))
        let labels = app.buttons["filter-category-tags"], features = app.buttons["filter-category-features"]
        XCTAssertTrue(labels.exists && features.exists)
        XCTAssertEqual(features.label, "内容类型")
        XCTAssertFalse(app.buttons["filter-category-types"].exists)
        XCTAssertLessThan(labels.frame.midY, features.frame.midY)
        XCTAssertEqual(app.staticTexts["所有筛选"].frame.minX, labels.frame.minX + 16, accuracy: 1)
        let search = app.textFields["collection-filter-search"]
        XCTAssertFalse(app.webViews.textFields["collection-filter-search"].exists)
        search.tap()
        search.typeText("nomatch7439")
        XCTAssertTrue(app.staticTexts["没有匹配的筛选条件"].waitForExistence(timeout: 5))
        app.buttons["清除搜索"].tap()
        search.typeText("图片")
        let photo = app.buttons["filter-option-images"]
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["filter-option-type:image"].exists)
        photo.tap()
        let applied = app.buttons["filter-edit-features"]
        XCTAssertTrue(applied.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["已应用"].frame.minX, applied.frame.minX + 16, accuracy: 1)
        XCTAssertEqual(applied.frame.midY, app.buttons["filter-remove-features"].frame.midY, accuracy: 1)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "已应用的原生笔记筛选"
        capture.lifetime = .keepAlways
        add(capture)
        applied.tap()
        let scopedSearch = app.textFields["collection-filter-option-search"]
        XCTAssertTrue(scopedSearch.waitForExistence(timeout: 5))
        XCTAssertTrue(photo.isSelected)
        let bar = app.navigationBars["内容类型"]
        let title = bar.staticTexts["内容类型"], done = bar.buttons["完成"]
        XCTAssertEqual(title.frame.midX, bar.frame.midX, accuracy: 2)
        XCTAssertGreaterThan(done.frame.minX, title.frame.maxX)
        XCTAssertLessThanOrEqual(done.frame.maxY, scopedSearch.frame.minY)
        let untagged = app.buttons["filter-option-untagged"], links = app.buttons["filter-option-links"]
        XCTAssertEqual(photo.frame.height, 48, accuracy: 0.5)
        XCTAssertEqual(untagged.frame.height, 48, accuracy: 0.5)
        XCTAssertEqual(links.frame.height, 48, accuracy: 0.5)
        XCTAssertEqual(untagged.frame.maxY, photo.frame.minY, accuracy: 0.5)
        XCTAssertEqual(photo.frame.maxY, links.frame.minY, accuracy: 0.5)
        let grouped = XCTAttachment(screenshot: app.screenshot())
        grouped.name = "二级筛选原位勾选"
        grouped.lifetime = .keepAlways
        add(grouped)
        scopedSearch.tap()
        scopedSearch.typeText("有")
        XCTAssertFalse(untagged.exists)
        XCTAssertEqual(links.frame.height, 48, accuracy: 0.5)
        XCTAssertEqual(photo.frame.maxY, links.frame.minY, accuracy: 0.5)
        links.tap()
        XCTAssertTrue(photo.isSelected && links.isSelected)
        XCTAssertEqual(links.frame.maxY - photo.frame.minY, 96, accuracy: 0.5)
        XCTAssertEqual(links.frame.minY, photo.frame.maxY, accuracy: 1)
        done.tap()
        XCTAssertTrue(applied.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "filter-edit-features").count, 1)
        XCTAssertEqual(applied.value as? String, "有图片、有链接")
        XCTAssertFalse(app.buttons["清除筛选"].exists)
        XCTAssertFalse(app.staticTexts["同一条件匹配任一选项，不同条件需同时满足。"].exists)
        applied.tap()
        XCTAssertTrue(photo.isSelected && links.isSelected)
        done.tap()
        app.buttons["filter-remove-features"].tap()
        XCTAssertFalse(app.staticTexts["已应用"].exists)
        dismissFilterSheet()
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

    func testSidebarOpensTagDirectory() throws {
        try XCTSkipIf(phone, "The navigation sidebar belongs to iPad.")
        launchToNavigation()
        navigation.tap()
        XCTAssertTrue(app.buttons["MemoCard，返回主页"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["置顶标签"].exists)
        app.buttons["标签"].tap()
        XCTAssertTrue(app.segmentedControls.buttons["全部"].waitForExistence(timeout: 5))
    }
}
