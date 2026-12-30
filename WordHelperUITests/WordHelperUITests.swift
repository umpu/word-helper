import XCTest

final class WordHelperUITests: XCTestCase {
    /// Ошибка подготовки UI: продолжать тест бессмысленно. Раньше на этом
    /// месте стоял force-unwrap, и раннер падал целиком
    /// (`Fatal error: Unexpectedly found nil`), унося остальные тесты прогона.
    private struct MissingElement: Error, CustomStringConvertible {
        let description: String
    }

    /// Таймаут ожиданий. На 3-CPU раннере, где пять симуляторов делят
    /// процессор, один запрос к accessibility-дереву занимает секунды:
    /// фиксированные 6 с истекали раньше, чем приходил ответ (в логе
    /// падения `Find the ... StaticText` шёл по 10–40 с). Ждём состояние,
    /// а не «успел за N секунд».
    private let uiTimeout: TimeInterval = 60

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

    /// Поле ввода — единственный static text с идентификатором `inputDisplay`
    /// (`ContentView.display`). Позицию и подпись больше не угадываем.
    private func display(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts["inputDisplay"]
    }

    /// Ждёт выполнения условия, не крутя busy-loop: `XCTWaiter` опрашивает
    /// предикат раз в секунду и не зависит от числа кадров/анимаций.
    private func wait(timeout: TimeInterval? = nil, _ condition: @escaping () -> Bool) -> Bool {
        if condition() { return true }
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in condition() },
            object: nil
        )
        return XCTWaiter().wait(for: [expectation], timeout: timeout ?? uiTimeout) == .completed
    }

    /// Приложение готово, когда оно в foreground, клавиатура нарисована и поле
    /// ввода есть в дереве. Заменяет `sleep(1)`/`sleep(2)` после запуска.
    private func waitForReady(_ app: XCUIApplication) {
        XCTAssertTrue(
            app.wait(for: .runningForeground, timeout: uiTimeout),
            "app must reach foreground"
        )
        XCTAssertTrue(
            keyboardButton(app, "q").waitForExistence(timeout: uiTimeout),
            "keyboard must appear"
        )
        XCTAssertTrue(
            display(app).waitForExistence(timeout: uiTimeout),
            "input display must appear"
        )
    }

    /// Поле ввода, которое показывает ровно `word`.
    private func field(_ app: XCUIApplication, expecting word: String) throws -> XCUIElement {
        let element = display(app)
        guard element.waitForExistence(timeout: uiTimeout) else {
            throw MissingElement(description: "input display not found")
        }
        // Подождать, пока поле покажет нужный текст: после нажатия клавиши
        // SwiftUI успевает перерисоваться не мгновенно.
        _ = wait { element.label == word }
        guard element.label == word else {
            throw MissingElement(
                description: "input display shows '\(element.label)', expected '\(word)'"
            )
        }
        return element
    }

    /// Ждёт, пока поле ввода покажет ровно `text` (display стоит над клавиатурой).
    @discardableResult
    private func waitForDisplay(
        _ app: XCUIApplication,
        text: String,
        timeout: TimeInterval? = nil
    ) -> Bool {
        let element = display(app)
        guard element.waitForExistence(timeout: timeout ?? uiTimeout) else { return false }
        return wait(timeout: timeout) { element.label == text }
    }

    /// Последний (самый нижний) блок перевода над полем ввода, если он есть.
    private func lastBlock(_ app: XCUIApplication, above field: XCUIElement) -> XCUIElement? {
        app.staticTexts.allElementsBoundByIndex
            .filter { $0.exists && $0.frame.maxY <= field.frame.minY + 2 && $0.frame.maxY > 0 }
            .max { $0.frame.maxY < $1.frame.maxY }
    }

    private func bottomBlock(_ app: XCUIApplication, above field: XCUIElement) throws -> XCUIElement {
        guard let block = lastBlock(app, above: field) else {
            throw MissingElement(description: "no translation block above input field")
        }
        return block
    }

    /// Видимые подписи блоков между верхом экрана и полем — для проверки,
    /// что свайп действительно сдвинул список.
    private func visibleLabels(_ app: XCUIApplication, above field: XCUIElement) -> [String] {
        app.staticTexts.allElementsBoundByIndex
            .filter { $0.exists && $0.frame.minY > 0 && $0.frame.maxY < field.frame.minY }
            .map { "\($0.label)@\(Int($0.frame.minY))" }
            .sorted()
    }

    // MARK: - Keyboard input helpers

    /// Клавиша собственной клавиатуры по видимой подписи («a», «⌫», «×», …).
    private func keyboardButton(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func tapKeys(_ app: XCUIApplication, _ text: String) throws {
        for character in text {
            let key = keyboardButton(app, String(character))
            guard key.waitForExistence(timeout: uiTimeout) else {
                throw MissingElement(description: "key '\(character)' not found")
            }
            key.tap()
        }
    }

    func testShortWordPinnedToField() throws {
        for word in ["a", "f"] {
            let app = launch(word)
            waitForReady(app)
            let field = try field(app, expecting: word)
            let block = try bottomBlock(app, above: field)
            let gap = field.frame.minY - block.frame.maxY
            print("CASE \(word): blockY=\(Int(block.frame.minY))..\(Int(block.frame.maxY)) fieldY=\(Int(field.frame.minY)) gap=\(Int(gap)) screen=\(Int(screenHeight(app)))")
            XCTAssertGreaterThanOrEqual(gap, 0)
            XCTAssertLessThan(gap, 45, "\(word): last block must sit right above the input field")
            app.terminate()
        }
    }

    func testManyBlocksStayPinnedAndScroll() throws {
        let app = launch("run")
        waitForReady(app)
        let field = try field(app, expecting: "run")
        let block = try bottomBlock(app, above: field)
        let gap = field.frame.minY - block.frame.maxY
        print("CASE run: blockY=\(Int(block.frame.minY))..\(Int(block.frame.maxY)) fieldY=\(Int(field.frame.minY)) gap=\(Int(gap))")
        XCTAssertGreaterThanOrEqual(gap, 0)
        XCTAssertLessThan(gap, 45)

        let scroll = app.scrollViews.firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: uiTimeout))
        // Прокручивать нечего, если контент помещается над полем: Spacer
        // прижимает блоки к низу, верхний блок стоит ниже верхней кромки
        // ScrollView, и swipeDown физически ничего не сдвинет. Проверяем факт
        // (frame элементов против frame ScrollView), а не имя устройства:
        // на SE и 16 Pro Max прокрутки нет, на 12 mini — есть.
        let scrollFrame = scroll.frame
        let contentTops = app.staticTexts.allElementsBoundByIndex
            .filter {
                $0.exists
                    && $0.frame.maxY > scrollFrame.minY
                    && $0.frame.minY < scrollFrame.maxY
            }
            .map(\.frame.minY)
        let contentTop = contentTops.min() ?? scrollFrame.minY
        print("SCROLL frame=\(Int(scrollFrame.minY))..\(Int(scrollFrame.maxY)) contentTop=\(Int(contentTop)) blocks=\(contentTops.count)")
        try XCTSkipIf(
            contentTop > scrollFrame.minY + 2,
            "нечего скроллить: все блоки помещаются над полем на этом размере экрана"
        )

        // Нижний (самый свежий) блок до прокрутки — по нему проверяем, что
        // после возврата к низу на месте остаётся он же.
        let pinnedLabel = block.label
        let before = visibleLabels(app, above: field)
        // Список прижат к низу, поэтому «старые» блоки открываются свайпом вниз.
        scroll.swipeDown()
        XCTAssertTrue(
            wait { self.visibleLabels(app, above: field) != before },
            "swipeDown must scroll the results upward"
        )
        let after = visibleLabels(app, above: field)
        print("SCROLL before=\(before.count) after=\(after.count) changed=\(before != after)")
        XCTAssertNotEqual(before, after, "swipeDown must scroll the results upward")

        for _ in 0..<10 { scroll.swipeUp() }
        // Возврат к низу — это зазор у поля и тот же самый нижний блок.
        XCTAssertTrue(
            wait {
                guard let last = self.lastBlock(app, above: field) else { return false }
                let gap = field.frame.minY - last.frame.maxY
                return last.label == pinnedLabel && gap >= 0 && gap < 45
            },
            "scrolled list must return to the pinned bottom"
        )

        let blockAfter = try bottomBlock(app, above: field)
        let gapAfter = field.frame.minY - blockAfter.frame.maxY
        print("CASE run after return: gap=\(Int(gapAfter)) pinned='\(pinnedLabel)' after='\(blockAfter.label)'")
        // Прижатие к низу — это зазор у поля и тот же самый нижний блок,
        // а не точная Y-координата (допустим дрейф в пределах строки).
        XCTAssertEqual(blockAfter.label, pinnedLabel, "the same bottom block must return to the field")
        XCTAssertGreaterThanOrEqual(gapAfter, 0)
        XCTAssertLessThan(gapAfter, 45, "scrolled list must return to the pinned bottom")
        app.terminate()
    }

    func testLongWordDoesNotOverflowHorizontally() throws {
        let word = String(repeating: "a", count: 60)
        let app = launch(word)
        waitForReady(app)
        let field = try field(app, expecting: word)
        let window = app.windows.firstMatch.frame
        print("CASE long60: fieldX=\(Int(field.frame.minX))..\(Int(field.frame.maxX)) windowX=0..\(Int(window.maxX)) fieldH=\(Int(field.frame.height))")
        XCTAssertGreaterThanOrEqual(field.frame.minX, 0)
        XCTAssertLessThanOrEqual(field.frame.maxX, window.maxX)
        XCTAssertLessThan(field.frame.height, 60, "long word must stay on one line")
        app.terminate()
    }

    func testNoResultsAndEmptyKeepFieldInPlace() throws {
        let empty = launch(nil)
        waitForReady(empty)
        let emptyField = try field(empty, expecting: "введи слово")
        XCTAssertTrue(empty.staticTexts["нет совпадений"].waitForExistence(timeout: uiTimeout))
        let emptyY = emptyField.frame.minY
        empty.terminate()

        let noResults = launch("zzzzzzzz")
        waitForReady(noResults)
        let noResultsField = try field(noResults, expecting: "zzzzzzzz")
        XCTAssertTrue(noResults.staticTexts["нет совпадений"].waitForExistence(timeout: uiTimeout))
        let noResultsY = noResultsField.frame.minY
        print("CASE empty/no-results: emptyFieldY=\(Int(emptyY)) noResultsFieldY=\(Int(noResultsY)) delta=\(Int(noResultsY - emptyY))")
        XCTAssertEqual(emptyY, noResultsY, accuracy: 2, "input field must not jump")
        noResults.terminate()
    }

    // MARK: - Keyboard-driven behaviour

    /// (a) Ввод «run» через собственную клавиатуру → появляется ≥ 1 блок.
    func testTypingRunFromKeyboardShowsBlocks() throws {
        let app = launch(nil)
        waitForReady(app)
        XCTAssertTrue(waitForDisplay(app, text: "введи слово"))

        try tapKeys(app, "run")
        XCTAssertTrue(waitForDisplay(app, text: "run"), "display must show 'run'")

        // Раньше проверяли заголовок «переводов:», но счётчик убран из UI
        // (коммит «drop translations counter»). Блоки помечены стабильным
        // `resultBlock_<index>`, поэтому ждём именно блок, а не счётчик.
        let block = app.descendants(matching: .any)
            .matching(identifier: "resultBlock_0")
            .firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: uiTimeout), "expected ≥ 1 translation block for 'run'")
        XCTAssertFalse(app.staticTexts["нет совпадений"].exists)
        app.terminate()
    }

    /// (d) ⌫ стирает по одной букве, × очищает всё.
    func testBackspaceDeletesOneLetterAndClearEmpties() throws {
        let app = launch(nil)
        waitForReady(app)
        XCTAssertTrue(waitForDisplay(app, text: "введи слово"))

        try tapKeys(app, "run")
        XCTAssertTrue(waitForDisplay(app, text: "run"))

        keyboardButton(app, "⌫").tap()
        XCTAssertTrue(waitForDisplay(app, text: "ru"), "⌫ must delete one letter: run → ru")

        keyboardButton(app, "⌫").tap()
        XCTAssertTrue(waitForDisplay(app, text: "r"), "⌫ must delete one more: ru → r")

        keyboardButton(app, "×").tap()
        XCTAssertTrue(waitForDisplay(app, text: "введи слово"), "× must clear the whole field")
        app.terminate()
    }

    /// (g) Апостроф и дефис есть на клавиатуре: слова вроде don't и
    /// mother-in-law набираются целиком и находят переводы (WH-3).
    func testApostropheAndHyphenKeysTypeWords() throws {
        let app = launch(nil)
        waitForReady(app)
        XCTAssertTrue(waitForDisplay(app, text: "введи слово"))

        try tapKeys(app, "don't")
        XCTAssertTrue(waitForDisplay(app, text: "don't"), "apostrophe key must type don't")
        let apostropheBlock = app.descendants(matching: .any)
            .matching(identifier: "resultBlock_0")
            .firstMatch
        XCTAssertTrue(apostropheBlock.waitForExistence(timeout: uiTimeout),
                      "don't must produce a translation block")
        app.terminate()

        let hyphenApp = launch(nil)
        waitForReady(hyphenApp)
        XCTAssertTrue(waitForDisplay(hyphenApp, text: "введи слово"))

        try tapKeys(hyphenApp, "mother-in-law")
        XCTAssertTrue(waitForDisplay(hyphenApp, text: "mother-in-law"),
                      "hyphen key must type mother-in-law")
        let hyphenBlock = hyphenApp.descendants(matching: .any)
            .matching(identifier: "resultBlock_0")
            .firstMatch
        XCTAssertTrue(hyphenBlock.waitForExistence(timeout: uiTimeout),
                      "mother-in-law must produce a translation block")
        hyphenApp.terminate()
    }

    /// (e) Возврат из фона выделяет слово: первая буква заменяет его, а не дописывает.
    func testReturnFromBackgroundReplacesWord() throws {
        let app = launch(nil)
        waitForReady(app)
        XCTAssertTrue(waitForDisplay(app, text: "введи слово"))

        try tapKeys(app, "run")
        XCTAssertTrue(waitForDisplay(app, text: "run"))

        // Явно доводим сценарий до конца: сначала ждём, что приложение ушло
        // в фон, только потом активируем. Раньше `.press(.home)` и `activate()`
        // шли подряд с `sleep(1)`, и на медленном раннере активация приходилась
        // на ещё не завершённый уход в фон.
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(
            wait { app.state == .runningBackground || app.state == .runningBackgroundSuspended },
            "app must reach background before being activated again"
        )
        app.activate()
        XCTAssertTrue(
            app.wait(for: .runningForeground, timeout: uiTimeout),
            "app must return to foreground"
        )
        XCTAssertTrue(waitForDisplay(app, text: "run"), "word stays selected after returning from background")
        // scenePhase .active помечает слово выделенным; ждём сам флаг, а не
        // фиксированную секунду.
        XCTAssertTrue(
            wait { self.display(app).value as? String == "selected" },
            "word must be marked selected after returning from background"
        )

        try tapKeys(app, "x")
        XCTAssertTrue(waitForDisplay(app, text: "x"), "first key replaces the selected word, not appends")
        XCTAssertFalse(waitForDisplay(app, text: "runx", timeout: 2), "word must not be appended")
        app.terminate()
    }

    /// (f) Выбор подсказки после возврата из фона снимает выделение: следующая
    /// буква дописывается к выбранному слову, а не стирает его (WH-4).
    func testSuggestionChoiceAfterReturnClearsReplacing() throws {
        let app = launch(nil)
        waitForReady(app)
        XCTAssertTrue(waitForDisplay(app, text: "введи слово"))

        // «runn» нет в словаре, поэтому вместо блоков придут подсказки по
        // началу ввода: первый пункт — «Runnel».
        try tapKeys(app, "runn")
        let suggestion = app.buttons.matching(NSPredicate(format: "label == %@", "Runnel")).firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: uiTimeout), "suggestion 'Runnel' not found")

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(
            wait { app.state == .runningBackground || app.state == .runningBackgroundSuspended },
            "app must reach background before being activated again"
        )
        app.activate()
        XCTAssertTrue(
            app.wait(for: .runningForeground, timeout: uiTimeout),
            "app must return to foreground"
        )
        XCTAssertTrue(
            wait { self.display(app).value as? String == "selected" },
            "word must be marked selected after returning from background"
        )

        suggestion.tap()
        XCTAssertTrue(waitForDisplay(app, text: "runnel"), "suggestion choice must fill the field")

        try tapKeys(app, "x")
        XCTAssertTrue(
            waitForDisplay(app, text: "runnelx"),
            "typing after a suggestion must append, not replace the chosen word"
        )
        app.terminate()
    }

    /// Выделение слова (возврат из фона) не должно двигать выдачу и поле:
    /// подсветка меняет только цвет фона, а отступы заданы безусловно.
    func testSelectionDoesNotShiftLayout() throws {
        let app = launch("stern")
        waitForReady(app)
        let field = try field(app, expecting: "stern")
        let block = app.descendants(matching: .any)
            .matching(identifier: "resultBlock_0")
            .firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: uiTimeout), "resultBlock_0 not found")

        let fieldBefore = field.frame.minY
        let blockBefore = block.frame.minY
        print("LAYOUT before: blockY=\(blockBefore) fieldY=\(fieldBefore)")

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(
            wait { app.state == .runningBackground || app.state == .runningBackgroundSuspended },
            "app must reach background before being activated again"
        )
        app.activate()
        XCTAssertTrue(
            app.wait(for: .runningForeground, timeout: uiTimeout),
            "app must return to foreground"
        )
        XCTAssertTrue(
            wait { self.display(app).value as? String == "selected" },
            "word must be marked selected after returning from background"
        )

        let fieldAfter = field.frame.minY
        let blockAfter = block.frame.minY
        print("LAYOUT after: blockY=\(blockAfter) fieldY=\(fieldAfter)")
        XCTAssertEqual(fieldAfter, fieldBefore, accuracy: 1,
                       "selection must not move the input field")
        XCTAssertEqual(blockAfter, blockBefore, accuracy: 1,
                       "selection must not move the first result block")
        app.terminate()
    }

    /// Номера блоков: по порядку сверху вниз, единственный блок без номера.
    func testResultNumbering() throws {
        // Два блока: ближний к полю (нижний) — 1), следующий выше — 2).
        let stern = launch("stern")
        waitForReady(stern)
        let bottom = stern.staticTexts["translation_0"]
        let top = stern.staticTexts["translation_1"]
        XCTAssertTrue(bottom.waitForExistence(timeout: uiTimeout), "stern: translation_0 not found")
        XCTAssertTrue(top.waitForExistence(timeout: uiTimeout), "stern: translation_1 not found")
        print("NUMBER stern: bottom='\(bottom.label)' top='\(top.label)'")
        XCTAssertTrue(bottom.label.hasPrefix("1)\u{00A0}"), "bottom block must be numbered 1)")
        XCTAssertTrue(top.label.hasPrefix("2)\u{00A0}"), "top block must be numbered 2)")
        stern.terminate()

        // Один блок: номера нет.
        let single = launch("counterproductive")
        waitForReady(single)
        let only = single.staticTexts["translation_0"]
        XCTAssertTrue(only.waitForExistence(timeout: uiTimeout), "counterproductive: no block")
        print("NUMBER single='\(only.label)'")
        XCTAssertFalse(only.label.hasPrefix("1)"), "single result must not be numbered")
        single.terminate()

        // Много блоков: 1) у поля, номера растут вверх, то есть сверху вниз
        // убывают на единицу.
        let many = launch("run")
        waitForReady(many)
        let numbered = many.staticTexts
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "translation_"))
            .allElementsBoundByIndex
            .filter(\.exists)
            .sorted { $0.frame.minY < $1.frame.minY }
        XCTAssertGreaterThanOrEqual(numbered.count, 2, "run: expected several numbered blocks")
        let numbers = numbered.compactMap { element -> Int? in
            let prefix = element.label.prefix { $0.isNumber }
            return Int(prefix)
        }
        print("NUMBER run: \(numbered.map(\.label))")
        XCTAssertEqual(numbers.count, numbered.count, "run: every block must start with a number")
        if numbers.count >= 2 {
            for pair in zip(numbers, numbers.dropFirst()) {
                XCTAssertEqual(pair.1, pair.0 - 1, "run: numbers must decrease top to bottom")
            }
        }
        many.terminate()
    }

    // MARK: - Alignment

    /// Короткий перевод должен стоять у левого края и занимать ширину блока,
    /// а не жмётся к центру экрана. «run» — контроль: широкий/многострочный
    /// результат не должен пострадать от фикса.
    func testShortResultIsLeftAligned() throws {
        for word in ["x", "run"] {
            // «x» вводим клавишей (это про ввод), «run» — seed-аргументом:
            // он нужен только как широкий контроль, набор не проверяем.
            let app = launch(word == "run" ? "run" : nil)
            waitForReady(app)
            if word != "run" {
                XCTAssertTrue(waitForDisplay(app, text: "введи слово"))
                try tapKeys(app, word)
            }
            XCTAssertTrue(waitForDisplay(app, text: word), "display must show '\(word)'")

            let block = app.descendants(matching: .any)
                .matching(identifier: "resultBlock_0")
                .firstMatch
            XCTAssertTrue(block.waitForExistence(timeout: uiTimeout),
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
