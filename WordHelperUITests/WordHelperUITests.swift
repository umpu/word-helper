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

    // MARK: - Keyboard input helpers

    /// Клавиша собственной клавиатуры по видимой подписи («a», «⌫», «×», …).
    private func keyboardButton(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func tapKeys(_ app: XCUIApplication, _ text: String) {
        for character in text {
            let key = keyboardButton(app, String(character))
            XCTAssertTrue(key.waitForExistence(timeout: 5), "key '\(character)' not found")
            key.tap()
        }
    }

    /// Ждёт, пока поле ввода покажет ровно `text` (display стоит над клавиатурой).
    @discardableResult
    private func waitForDisplay(_ app: XCUIApplication, text: String, timeout: TimeInterval = 6) -> Bool {
        let h = screenHeight(app)
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            let found = app.staticTexts.allElementsBoundByIndex.contains {
                $0.exists && $0.label == text && $0.frame.minY > h * 0.5
            }
            if found { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        return false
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

    func testManyBlocksStayPinnedAndScroll() throws {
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
        // Честная проверка «есть ли что скроллить»: если весь контент
        // помещается над полем (пустое место сверху — Spacer прижимает блоки
        // к низу), верхний блок стоит ниже верхней кромки ScrollView, и
        // swipeDown физически ничего не сдвинет. На SE/16 Pro Max так и есть.
        let scrollFrame = scroll.frame
        let inScroll = app.staticTexts.allElementsBoundByIndex.filter {
            $0.exists && $0.frame.maxY > scrollFrame.minY && $0.frame.minY < scrollFrame.maxY
        }
        let contentTop = inScroll.map { $0.frame.minY }.min() ?? scrollFrame.minY
        let hasContentAbove = contentTop <= scrollFrame.minY + 2
        try XCTSkipIf(
            !hasContentAbove,
            "нечего скроллить: все блоки помещаются над полем на этом размере экрана"
        )
        // Нижний (самый свежий) блок до прокрутки — по нему проверяем, что
        // после возврата к низу на месте остаётся он же.
        let pinnedLabel = block.label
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
        let blockAfter = bottomBlock(app, above: field)
        let gapAfter = field.frame.minY - blockAfter.frame.maxY
        print("CASE run after return: gap=\(Int(gapAfter)) pinned='\(pinnedLabel)' after='\(blockAfter.label)'")
        // Прижатие к низу — это зазор у поля и тот же самый нижний блок,
        // а не точная Y-координата (допустим дрейф в пределах строки).
        XCTAssertEqual(blockAfter.label, pinnedLabel, "the same bottom block must return to the field")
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

    // MARK: - Keyboard-driven behaviour

    /// (a) Ввод «run» через собственную клавиатуру → появляется ≥ 1 блок.
    func testTypingRunFromKeyboardShowsBlocks() {
        let app = launch(nil)
        sleep(1)
        XCTAssertTrue(waitForDisplay(app, text: "введи слово"))

        tapKeys(app, "run")
        XCTAssertTrue(waitForDisplay(app, text: "run"), "display must show 'run'")

        let header = app.staticTexts
            .matching(NSPredicate(format: "label BEGINSWITH %@", "переводов:"))
            .firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 3), "expected ≥ 1 translation block for 'run'")
        XCTAssertFalse(app.staticTexts["нет совпадений"].exists)
        app.terminate()
    }

    /// (d) ⌫ стирает по одной букве, × очищает всё.
    func testBackspaceDeletesOneLetterAndClearEmpties() {
        let app = launch(nil)
        sleep(1)
        XCTAssertTrue(waitForDisplay(app, text: "введи слово"))

        tapKeys(app, "run")
        XCTAssertTrue(waitForDisplay(app, text: "run"))

        keyboardButton(app, "⌫").tap()
        XCTAssertTrue(waitForDisplay(app, text: "ru"), "⌫ must delete one letter: run → ru")

        keyboardButton(app, "⌫").tap()
        XCTAssertTrue(waitForDisplay(app, text: "r"), "⌫ must delete one more: ru → r")

        keyboardButton(app, "×").tap()
        XCTAssertTrue(waitForDisplay(app, text: "введи слово"), "× must clear the whole field")
        app.terminate()
    }

    /// (e) Возврат из фона выделяет слово: первая буква заменяет его, а не дописывает.
    func testReturnFromBackgroundReplacesWord() {
        let app = launch(nil)
        sleep(1)
        XCTAssertTrue(waitForDisplay(app, text: "введи слово"))

        tapKeys(app, "run")
        XCTAssertTrue(waitForDisplay(app, text: "run"))

        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        XCTAssertTrue(waitForDisplay(app, text: "run"), "word stays selected after returning from background")
        sleep(1) // scenePhase .active → слово помечается выделенным

        tapKeys(app, "x")
        XCTAssertTrue(waitForDisplay(app, text: "x"), "first key replaces the selected word, not appends")
        XCTAssertFalse(waitForDisplay(app, text: "runx", timeout: 1), "word must not be appended")
        app.terminate()
    }

    // MARK: - Alignment

    /// Короткий перевод должен стоять у левого края и занимать ширину блока,
    /// а не жмётся к центру экрана. «run» — контроль: широкий/многострочный
    /// результат не должен пострадать от фикса.
    func testShortResultIsLeftAligned() {
        for word in ["x", "run"] {
            // «x» вводим клавишей (это про ввод), «run» — seed-аргументом:
            // он нужен только как широкий контроль, набор не проверяем.
            let app = launch(word == "run" ? "run" : nil)
            if word != "run" {
                sleep(1)
                XCTAssertTrue(waitForDisplay(app, text: "введи слово"))
                tapKeys(app, word)
            }
            XCTAssertTrue(waitForDisplay(app, text: word), "display must show '\(word)'")

            let block = app.descendants(matching: .any)
                .matching(identifier: "resultBlock_0")
                .firstMatch
            XCTAssertTrue(block.waitForExistence(timeout: 5),
                          "\(word): resultBlock_0 not found")
            let frame = block.frame
            print("ALIGN \(word): x=\(Int(frame.minX))..\(Int(frame.maxX)) w=\(Int(frame.width))")
            XCTAssertLessThanOrEqual(frame.minX, 40,
                                     "\(word): block must start at the left edge")
            XCTAssertGreaterThan(frame.width, 200,
                                 "\(word): block must span the width, not shrink to the centre")
            app.terminate()
        }
    }
}
