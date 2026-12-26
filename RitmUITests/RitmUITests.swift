import XCTest

/// Нажимают реальные кнопки в симуляторе. Данные — демо-задачи в памяти (-uitest -demo), уведомления выключены.
final class RitmUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(demo: Bool = true, screen: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"] + (demo ? ["-demo"] : []) + (screen.map { ["-screen", $0] } ?? [])
        app.launch()
        return app
    }

    /// Время по умолчанию у новой задачи — следующий час; после 23:00 это уже завтра, и на «Сейчас» её нет.
    /// Календарь приложения и тестов — часовой пояс симулятора (в CI это UTC), поэтому считаем по нему.
    private func skipLateEvening() throws {
        try XCTSkipIf(Calendar.current.component(.hour, from: Date()) >= 23,
                      "после 23:00 новая задача и возврат «на час позже» попадают на завтра — проверка «Сейчас» не имеет смысла")
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// Любой элемент, в подписи которого есть текст (строки-кнопки склеивают подписи детей)
    private func labeled(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Список ленивый: строки ниже экрана не существуют, пока до них не долистать
    private func scrolledTo(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let el = element(app, id)
        var tries = 0
        while !(el.exists && el.isHittable) && tries < 6 {
            app.swipeUp()
            tries += 1
        }
        return el
    }

    private func waitGone(_ el: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let exp = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: el)
        return XCTWaiter().wait(for: [exp], timeout: timeout) == .completed
    }

    private func assertAlive(_ app: XCUIApplication, _ msg: String) {
        XCTAssertEqual(app.state, .runningForeground, "приложение упало: \(msg)")
    }

    // MARK: смоук

    func testAllTabsOpen() {
        let app = launch()
        XCTAssertTrue(app.navigationBars["Сейчас"].waitForExistence(timeout: 10))
        for (tab, title) in [("План", "План"), ("Цели", "Цели"), ("Финансы", "Финансы"), ("Ещё", "Ещё"), ("Сейчас", "Сейчас")] {
            app.tabBars.buttons[tab].tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), "вкладка \(tab)")
        }
        assertAlive(app, "после обхода вкладок")
    }

    // MARK: создание

    func testCreateTodoTask() throws {
        try skipLateEvening()
        let app = launch(demo: false)
        XCTAssertTrue(element(app, "emptyCurrent").waitForExistence(timeout: 10))
        element(app, "addTask").tap()
        let title = element(app, "titleField")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("Позвонить в банк")
        element(app, "saveTask").tap()
        XCTAssertTrue(labeled(app, "Позвонить в банк").waitForExistence(timeout: 5), "задача появилась на «Сейчас»")
        XCTAssertTrue(element(app, "takeButton").exists)
    }

    func testFormDayAndNotesKeepFocus() {
        let app = launch(demo: false)
        XCTAssertTrue(element(app, "addTask").waitForExistence(timeout: 10))
        element(app, "addTask").tap()
        XCTAssertTrue(element(app, "titleField").waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "formDay").waitForExistence(timeout: 3), "под временем — шкала дня")
        XCTAssertTrue(element(app, "draftBlock").exists, "новая задача на шкале")
        let notes = scrolledTo(app, "notesField")
        XCTAssertTrue(notes.exists)
        notes.tap()
        // раньше после первой буквы поле подменялось текстом и клавиатура закрывалась — typeText падал на второй
        notes.typeText("Ab")
        XCTAssertTrue(element(app, "notesField").exists, "после ввода поле осталось")
        XCTAssertEqual(element(app, "notesField").value as? String, "Ab")
    }

    func testCreateWithoutTitleShowsError() {
        let app = launch(demo: false)
        XCTAssertTrue(element(app, "addTask").waitForExistence(timeout: 10))
        element(app, "addTask").tap()
        XCTAssertTrue(element(app, "saveTask").waitForExistence(timeout: 5))
        element(app, "saveTask").tap()
        XCTAssertTrue(element(app, "formError").waitForExistence(timeout: 3))
    }

    func testCreateBacklogTask() {
        let app = launch(demo: false)
        XCTAssertTrue(element(app, "addTask").waitForExistence(timeout: 10))
        element(app, "addTask").tap()
        let title = element(app, "titleField")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("Купить шины")
        element(app, "statusBacklog").tap()
        element(app, "saveTask").tap()
        XCTAssertTrue(waitGone(element(app, "saveTask")))
        XCTAssertFalse(element(app, "backlogLink").exists, "бэклога больше нет на «Сейчас»")
        app.tabBars.buttons["Ещё"].tap()
        XCTAssertTrue(element(app, "backlogLink").waitForExistence(timeout: 5))
        element(app, "backlogLink").tap()
        XCTAssertTrue(labeled(app, "Купить шины").waitForExistence(timeout: 5))
    }

    // MARK: работа с задачами

    func testCompleteCurrent() {
        let app = launch()
        let title = element(app, "currentTitle")
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "overdueChip").exists, "демо-задача просрочена")
        element(app, "currentDone").tap()
        XCTAssertTrue(element(app, "emptyCurrent").waitForExistence(timeout: 5), "после «Готово» в работе пусто")
        assertAlive(app, "после завершения")
    }

    func testCompleteAsksForResult() {
        let app = launch()
        XCTAssertTrue(element(app, "currentDone").waitForExistence(timeout: 10))
        element(app, "currentDone").tap()
        let field = element(app, "resultField")
        XCTAssertTrue(field.waitForExistence(timeout: 5), "после «Готово» — предложение записать итог")
        field.tap()
        field.typeText("Разобрал всё")
        element(app, "saveResult").tap()
        XCTAssertTrue(waitGone(field), "итог сохранён — плашка ушла")
        app.tabBars.buttons["Ещё"].tap()
        element(app, "doneLink").tap()
        XCTAssertTrue(labeled(app, "Итог: Разобрал всё").waitForExistence(timeout: 5), "итог виден в «Готово»")
    }

    func testChecklistOnCurrentCard() {
        let app = launch()
        let first = element(app, "checkItem")
        XCTAssertTrue(first.waitForExistence(timeout: 10), "чек-лист на карточке «В работе»")
        let items = app.descendants(matching: .any).matching(identifier: "checkItem")
        let second = items.element(boundBy: 1)
        XCTAssertEqual(second.value as? String, "не отмечен")
        second.tap()
        let p = NSPredicate(format: "value == %@", "отмечен")
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: p, evaluatedWith: second)], timeout: 5), .completed)
    }

    func testTakeWhenBusyAsksAndCompletesCurrent() {
        let app = launch()
        XCTAssertTrue(element(app, "currentTitle").waitForExistence(timeout: 10))
        XCTAssertEqual(element(app, "currentTitle").label, "Разобрать почту за неделю")
        element(app, "takeButton").tap()                      // первая в «Дальше» — Kafka
        let done = app.buttons["Готово"].firstMatch
        let conflictDone = element(app, "conflictDone")
        XCTAssertTrue(conflictDone.waitForExistence(timeout: 5) || done.waitForExistence(timeout: 1), "спросили про текущую")
        (conflictDone.exists ? conflictDone : app.sheets.buttons["Готово"].firstMatch).tap()
        let newTitle = element(app, "currentTitle")
        let p = NSPredicate(format: "label == %@", "Дописать спецификацию по Kafka-потоку")
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: p, evaluatedWith: newTitle)], timeout: 5), .completed)
        assertAlive(app, "после смены задачи")
    }

    func testTakeWhenBusyReturnsCurrentToTodo() throws {
        try skipLateEvening()
        let app = launch()
        XCTAssertTrue(element(app, "currentTitle").waitForExistence(timeout: 10))
        element(app, "takeButton").tap()
        let ret = element(app, "conflictReturn")
        XCTAssertTrue(ret.waitForExistence(timeout: 5))
        ret.tap()
        let save = element(app, "saveReturn")
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        let p = NSPredicate(format: "label == %@", "Дописать спецификацию по Kafka-потоку")
        let r = XCTWaiter().wait(for: [expectation(for: p, evaluatedWith: element(app, "currentTitle"))], timeout: 8)
        if r != .completed { print("DEBUG-TREE\n" + app.debugDescription) }
        XCTAssertEqual(r, .completed)
        XCTAssertTrue(labeled(app, "Разобрать почту за неделю").waitForExistence(timeout: 3), "старая вернулась в «Дальше»")
    }

    func testSnoozeCurrentClearsOverdue() {
        let app = launch()
        XCTAssertTrue(element(app, "overdueChip").waitForExistence(timeout: 10))
        element(app, "currentSnooze").tap()
        let plus = app.buttons["+1 час"].firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 3))
        plus.tap()
        XCTAssertTrue(waitGone(element(app, "overdueChip")), "после сдвига дедлайна уже не просрочено")
    }

    func testScheduleFromBacklog() {
        let app = launch(screen: "backlog")
        let first = element(app, "scheduleButton")
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        let before = app.descendants(matching: .any).matching(identifier: "backlogRow").count
        first.tap()
        let save = element(app, "saveSchedule")
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        XCTAssertTrue(waitGone(save))
        let after = app.descendants(matching: .any).matching(identifier: "backlogRow").count
        XCTAssertEqual(after, before - 1, "задача ушла из бэклога")
    }

    func testEditAndDeleteTask() {
        let app = launch()
        let row = element(app, "todoRow")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        let before = app.descendants(matching: .any).matching(identifier: "todoRow").count
        row.tap()
        XCTAssertTrue(element(app, "titleField").waitForExistence(timeout: 5))
        let del = scrolledTo(app, "deleteTask")
        XCTAssertTrue(del.exists, "кнопка удаления внизу формы")
        del.tap()
        let confirm = element(app, "confirmDelete")
        if confirm.waitForExistence(timeout: 3) { confirm.tap() } else { app.buttons.matching(NSPredicate(format: "label == 'Удалить'")).lastMatch.tap() }
        let p = NSPredicate(format: "count == %d", before - 1)
        let rows = app.descendants(matching: .any).matching(identifier: "todoRow")
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: p, evaluatedWith: rows)], timeout: 5), .completed)
    }

    // MARK: план

    func testPlanMonthTapOpensWeek() {
        let app = launch(screen: "month")
        XCTAssertTrue(element(app, "monthTitle").waitForExistence(timeout: 10))
        let day = element(app, "mday-15")
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        day.tap()
        XCTAssertTrue(element(app, "weekTitle").waitForExistence(timeout: 5), "переключилось на неделю")
        let header = element(app, "dayHeader")
        XCTAssertTrue(header.waitForExistence(timeout: 3))
        XCTAssertTrue(element(app, "day-15").exists, "в полосе — неделя с 15-м")
    }

    func testPlanWeekNavigation() {
        let app = launch(screen: "week")
        let title = element(app, "weekTitle")
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        let first = title.label
        element(app, "nextWeek").tap()
        XCTAssertNotEqual(title.label, first)
        element(app, "prevWeek").tap()
        XCTAssertEqual(title.label, first)
    }

    // MARK: ещё

    func testMoreScreen() {
        let app = launch(screen: "more")
        XCTAssertTrue(element(app, "copyInstruction").waitForExistence(timeout: 10))
        element(app, "copyInstruction").tap()
        XCTAssertTrue(app.buttons["Скопировано"].waitForExistence(timeout: 3))
        element(app, "archiveLink").tap()
        XCTAssertTrue(app.navigationBars["Архив"].waitForExistence(timeout: 5))
        XCTAssertTrue(labeled(app, "Переподписать приложения").waitForExistence(timeout: 3), "закрытая больше суток назад — в архиве")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(scrolledTo(app, "plannedCount").exists, "диагностика пинков на месте")
    }

    func testLiveActivityToggle() {
        let app = launch(screen: "more")
        let toggle = scrolledTo(app, "liveActivityToggle")
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        let before = toggle.value as? String
        // тап по самому переключателю у правого края строки
        let flip = { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
        flip()
        XCTAssertNotEqual(toggle.value as? String, before, "переключатель переключается")
        if before == "1" {
            XCTAssertTrue(labeled(app, "выключено").waitForExistence(timeout: 3), "статус — выключено")
        }
        flip()   // вернуть как было: настройка живёт между запусками
        XCTAssertEqual(toggle.value as? String, before)
    }

    func testDoneListInMore() {
        let app = launch()
        XCTAssertTrue(element(app, "currentDone").waitForExistence(timeout: 10))
        element(app, "currentDone").tap()
        app.tabBars.buttons["Ещё"].tap()
        let done = element(app, "doneLink")
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(app.navigationBars["Готово"].waitForExistence(timeout: 5))
        XCTAssertTrue(labeled(app, "Разобрать почту за неделю").waitForExistence(timeout: 3), "закрытая задача — в «Готово»")
    }

    func testNotesWithLinks() {
        let app = launch()
        let toggle = element(app, "toggleNotes")
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        toggle.tap()
        XCTAssertTrue(labeled(app, "Топик реализаций").waitForExistence(timeout: 3), "описание раскрылось")
        element(app, "todoRow").tap()
        XCTAssertTrue(scrolledTo(app, "noteLink").exists, "в форме — кликабельная ссылка")
        XCTAssertTrue(labeled(app, "github.com/Nikita-s-analyst").exists)
    }

    // MARK: цели

    func testGoalCloseAndReopenStage() {
        let app = launch(screen: "goal")
        let progress = element(app, "goalProgressText")
        XCTAssertTrue(progress.waitForExistence(timeout: 10))
        XCTAssertEqual(progress.label, "Закрыто 2 из 5")
        scrolledTo(app, "closeStage").tap()
        let confirm = element(app, "confirmClose")
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        let p3 = NSPredicate(format: "label == %@", "Закрыто 3 из 5")
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: p3, evaluatedWith: progress)], timeout: 5), .completed)
        scrolledTo(app, "reopenStage").tap()
        let reopen = element(app, "confirmReopen")
        XCTAssertTrue(reopen.waitForExistence(timeout: 5))
        reopen.tap()
        let p2 = NSPredicate(format: "label == %@", "Закрыто 2 из 5")
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: p2, evaluatedWith: progress)], timeout: 5), .completed)
    }

    func testDeleteGoalWithTasks() {
        let app = launch(screen: "goal")
        XCTAssertTrue(element(app, "goalProgressText").waitForExistence(timeout: 10))
        element(app, "editGoal").tap()
        XCTAssertTrue(element(app, "goalTitleField").waitForExistence(timeout: 5))
        let both = scrolledTo(app, "deleteGoalWithTasks")
        XCTAssertTrue(both.exists, "вторая кнопка под «Удалить цель»")
        both.tap()
        let confirm = element(app, "confirmDeleteAll")
        if confirm.waitForExistence(timeout: 3) { confirm.tap() }
        else { app.buttons.matching(NSPredicate(format: "label == 'Удалить всё'")).lastMatch.tap() }
        XCTAssertTrue(labeled(app, "Цель удалена").waitForExistence(timeout: 5))
    }

    func testCreateGoal() {
        let app = launch(demo: false, screen: "goals")
        XCTAssertTrue(element(app, "emptyGoals").waitForExistence(timeout: 10))
        element(app, "addGoal").tap()
        let title = element(app, "goalTitleField")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("Пробежать 10 км")
        let s1 = element(app, "stageTitle-1")
        s1.tap()
        s1.typeText("5 км без остановки")
        element(app, "addStage").tap()
        let s2 = element(app, "stageTitle-2")
        XCTAssertTrue(s2.waitForExistence(timeout: 3))
        s2.tap()
        s2.typeText("10 км")
        element(app, "saveGoal").tap()
        XCTAssertTrue(labeled(app, "Пробежать 10 км").waitForExistence(timeout: 5))
        XCTAssertTrue(labeled(app, "0 из 2").exists)
    }

    func testAddTaskToStageAndChipOnNow() throws {
        try skipLateEvening()
        let app = launch(screen: "goal")
        XCTAssertTrue(element(app, "goalProgressText").waitForExistence(timeout: 10))
        scrolledTo(app, "addStageTask").tap()
        let title = element(app, "titleField")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("Проверить общую папку")
        element(app, "saveTask").tap()
        XCTAssertTrue(waitGone(element(app, "saveTask")))
        XCTAssertTrue(labeled(app, "Проверить общую папку").waitForExistence(timeout: 5), "задача появилась в этапе")
        app.tabBars.buttons["Сейчас"].tap()
        XCTAssertTrue(labeled(app, "◎ Запустить «Ритм» 1.0 · этап 3").waitForExistence(timeout: 5), "плашка цели на задаче")
    }

    func testCompletedGoalsInMore() {
        let app = launch(screen: "more")
        XCTAssertTrue(element(app, "copyInstruction").waitForExistence(timeout: 10))
        let link = scrolledTo(app, "goalsDoneLink")
        if !link.exists { print("DEBUG-TREE\n" + app.debugDescription) }
        XCTAssertTrue(link.exists)
        link.tap()
        XCTAssertTrue(labeled(app, "Сдать на права").waitForExistence(timeout: 5))
        element(app, "completedGoal").tap()
        XCTAssertTrue(element(app, "goalProgressText").waitForExistence(timeout: 5))
        XCTAssertEqual(element(app, "goalProgressText").label, "Закрыто 3 из 3")
    }

    func testTestTaskCreated() {
        let app = launch(demo: false, screen: "more")
        XCTAssertTrue(element(app, "copyInstruction").waitForExistence(timeout: 10))
        let btn = scrolledTo(app, "testTask")
        XCTAssertTrue(btn.exists)
        btn.tap()
        let ok = app.alerts.buttons["Ок"]
        XCTAssertTrue(ok.waitForExistence(timeout: 5))
        ok.tap()
        app.tabBars.buttons["Сейчас"].tap()
        XCTAssertTrue(labeled(app, "Тестовая задача").waitForExistence(timeout: 5))
    }

    // MARK: финансы

    func testQuickExpenseByCategoryTap() {
        let app = launch(demo: false, screen: "finance")
        let menu = element(app, "financeMenu")
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        let expense = app.buttons["Трата"]
        XCTAssertTrue(expense.waitForExistence(timeout: 5), "в меню «⋯» есть «Трата»")
        expense.tap()
        XCTAssertTrue(element(app, "key-1").waitForExistence(timeout: 5))
        for k in ["1", "2", "4", "0"] { element(app, "key-\(k)").tap() }
        element(app, "cat-Еда").tap()
        XCTAssertTrue(waitGone(element(app, "key-1")), "тап по категории сразу сохраняет")
        XCTAssertTrue(labeled(app, "−1\u{202F}240").waitForExistence(timeout: 5), "«Свободно» ушло в минус на сумму траты")
        XCTAssertTrue(element(app, "donut").exists)
    }

    func testSavingsPutMoney() {
        let app = launch(screen: "finsave")
        let total = element(app, "savedTotal")
        XCTAssertTrue(total.waitForExistence(timeout: 10))
        let before = total.label
        element(app, "putButton").tap()
        XCTAssertTrue(element(app, "key-5").waitForExistence(timeout: 5))
        element(app, "key-5").tap()
        element(app, "key-000").tap()
        element(app, "saveMove").tap()
        let p = NSPredicate(format: "label != %@", before)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: p, evaluatedWith: total)], timeout: 5), .completed, "отложенное выросло")
        XCTAssertTrue(total.label.contains("40\u{202F}000"), "35 000 + 5 000: \(total.label)")
    }

    func testSwipeDeleteOperation() {
        let app = launch(screen: "finops")
        let row = element(app, "txRow")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        let rows = app.descendants(matching: .any).matching(identifier: "txRow")
        let before = rows.count
        row.swipeLeft()
        let del = app.buttons["Удалить"]
        XCTAssertTrue(del.waitForExistence(timeout: 3), "свайп влево показывает «Удалить»")
        del.tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Удалить'")).lastMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        let p = NSPredicate(format: "count == %d", before - 1)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: p, evaluatedWith: rows)], timeout: 5), .completed)
    }
}

private extension XCUIElementQuery {
    var lastMatch: XCUIElement { element(boundBy: count - 1) }
}
