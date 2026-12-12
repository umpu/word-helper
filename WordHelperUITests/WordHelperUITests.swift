import XCTest

final class WordHelperUITests: XCTestCase {
    private func launch(_ word: String?) -> XCUIApplication {
        let app = XCUIApplication()
        if let word {
            app.launchArguments = ["-seedWord", word]
        } else {
            app.launchArguments = []
        }
        app.launch()
        return app
    }

    private func screenHeight(_ app: XCUIApplication) -> CGFloat {
        app.windows.firstMatch.frame.height
    }

    /// Переводы, лежащие над полем ввода. Поле — это текст с точным значением
    /// запроса; клавиши ниже него в этот диапазон не попадают.
    private func inputField(_ app: XCUIApplication, word: String) -> XCUIElement {
        let h = screenHeight(app)
        let candidates = app.staticTexts.allElementsBoundByIndex.filter { e in
            e.exists && e.label == word
                && e.frame.minY > h * 0.60 && e.frame.minY < h * 0.78
        }
        XCTAssertFalse(candidates.isEmpty, "input field '\(word)' not found")
        return candidates.max(by: { $0.frame.minY < $1.frame.minY })!
    }

    private func bottomBlock(_ app: XCUIApplication, above field: XCUIElement) -> XCUIElement {
        let items = app.staticTexts.allElementsBoundByIndex.filter { e in
            e.exists && e.frame.maxY <= field.frame.minY + 2 && e.frame.maxY > 0
        }
        XCTAssertFalse(items.isEmpty, "no translation block above input field")
        return items.max(by: { $0.frame.maxY < $1.frame.maxY })!
    }

    func testShortWordPinnedToField() {
        for word in ["a", "f"] {
            let app = launch(word)
            sleep(1)
            let field = inputField(app, word: word)
            let block = bottomBlock(app, above: field)
            let gap = field.frame.minY - block.frame.maxY
            print("CASE \(word): blockY=\(Int(block.frame.minY))..\(Int(block.frame.maxY)) fieldY=\(Int(field.frame.minY)) gap=\(Int(gap)) screen=\(Int(screenHeight(app)))")
            XCTAssertGreaterThanOrEqual(gap, 0)
            XCTAssertLessThan(gap, 45, "\(word): last block must sit right above the input field")
            app.terminate()
        }
    }

    func testManyBlocksStayPinnedAndScroll() {
        let app = launch("run")
        sleep(2)
        let field = inputField(app, word: "run")
        let block = bottomBlock(app, above: field)
        let gap = field.frame.minY - block.frame.maxY
        print("CASE run: blockY=\(Int(block.frame.minY))..\(Int(block.frame.maxY)) fieldY=\(Int(field.frame.minY)) gap=\(Int(gap))")
        XCTAssertGreaterThanOrEqual(gap, 0)
        XCTAssertLessThan(gap, 45)

        let scroll = app.scrollViews.firstMatch
        XCTAssertTrue(scroll.exists)
        let anchor = "сущ. · Act or instance of running, of moving rapidly using the feet."
        let anchorBefore = app.staticTexts[anchor].frame.minY
        let before = app.staticTexts.allElementsBoundByIndex
            .filter { $0.exists && $0.frame.minY > 0 && $0.frame.maxY < field.frame.minY }
            .map { "\($0.label)@\(Int($0.frame.minY))" }
            .sorted()
        // Список прижат к низу, поэтому «старые» блоки открываются свайпом вниз.
        scroll.swipeDown()
        sleep(1)
        let after = app.staticTexts.allElementsBoundByIndex
            .filter { $0.exists && $0.frame.minY > 0 && $0.frame.maxY < field.frame.minY }
            .map { "\($0.label)@\(Int($0.frame.minY))" }
            .sorted()
        print("SCROLL before=\(before.count) after=\(after.count) changed=\(before != after)")
        XCTAssertNotEqual(before, after, "swipeDown must scroll the results upward")

        for _ in 0..<10 { scroll.swipeUp() }
        sleep(1)
        let anchorAfter = app.staticTexts[anchor].frame.minY
        let blockAfter = bottomBlock(app, above: field)
        let gapAfter = field.frame.minY - blockAfter.frame.maxY
        print("CASE run after return: gap=\(Int(gapAfter)) anchorBefore=\(Int(anchorBefore)) anchorAfter=\(Int(anchorAfter))")
        XCTAssertEqual(anchorAfter, anchorBefore, accuracy: 6, "list must return to the pinned bottom")
        XCTAssertGreaterThanOrEqual(gapAfter, 0)
        XCTAssertLessThan(gapAfter, 45, "scrolled list must return to the pinned bottom")
        app.terminate()
    }

    func testLongWordDoesNotOverflowHorizontally() {
        let word = String(repeating: "a", count: 60)
        let app = launch(word)
        sleep(1)
        let field = inputField(app, word: word)
        let window = app.windows.firstMatch.frame
        print("CASE long60: fieldX=\(Int(field.frame.minX))..\(Int(field.frame.maxX)) windowX=0..\(Int(window.maxX)) fieldH=\(Int(field.frame.height))")
        XCTAssertGreaterThanOrEqual(field.frame.minX, 0)
        XCTAssertLessThanOrEqual(field.frame.maxX, window.maxX)
        XCTAssertLessThan(field.frame.height, 60, "long word must stay on one line")
        app.terminate()
    }

    func testNoResultsAndEmptyKeepFieldInPlace() {
        let empty = launch(nil)
        sleep(1)
        let emptyField = inputField(empty, word: "введи слово")
        let emptyY = emptyField.frame.minY
        XCTAssertTrue(empty.staticTexts["нет совпадений"].exists)
        empty.terminate()

        let noResults = launch("zzzzzzzz")
        sleep(1)
        let noResultsField = inputField(noResults, word: "zzzzzzzz")
        let noResultsY = noResultsField.frame.minY
        XCTAssertTrue(noResults.staticTexts["нет совпадений"].exists)
        print("CASE empty/no-results: emptyFieldY=\(Int(emptyY)) noResultsFieldY=\(Int(noResultsY)) delta=\(Int(noResultsY - emptyY))")
        XCTAssertEqual(emptyY, noResultsY, accuracy: 2, "input field must not jump")
        noResults.terminate()
    }
}
