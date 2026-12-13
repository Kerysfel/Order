import Foundation
import Darwin

@main
struct Verify {
    static func main() async {
        do {
            try await run()
        } catch {
            fputs(error.localizedDescription + "\n", stderr)
            exit(EXIT_FAILURE)
        }
    }

    static func run() async throws {
        let calendar = PlannerCalendar.current
        let now = calendar.startOfDay(for: Date())
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)!
        let project = PlannerProject(title: "Проверка")
        var task = PlannerTask(title: "Подъём", notes: "Взять вещи", projectID: project.id, scheduled: now)
        task.checklist = [CheckItem(title: "Проверить", checked: true)]
        task.tags = ["работа"]
        task.repeatRule = RepeatRule(frequency: .daily)
        let next = task.successor(after: now, calendar: calendar)!
        try require(next.scheduled == tomorrow && next.previousID == task.id && next.seriesID == task.id,
                    "Следующее повторение")
        try require(next.checklist.count == 1 && !next.checklist[0].checked, "Сброс чек-листа для повтора")
        let january = calendar.date(from: DateComponents(year: 2027, month: 1, day: 31))!
        let monthly = RepeatRule(frequency: .monthly, anchorDay: 31)
        let february = monthly.next(after: january, relativeTo: january, calendar: calendar)!
        let march = monthly.next(after: february, relativeTo: february, calendar: calendar)!
        try require(calendar.component(.day, from: february) == 28 && calendar.component(.day, from: march) == 31,
                    "Повтор в конце месяца")
        let monday = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30))!
        let wednesday = calendar.date(byAdding: .day, value: 2, to: monday)!
        let decemberGrid = PlannerCalendar.monthDays(containing: wednesday)
        let firstJanuaryWeek = calendar.date(from: DateComponents(year: 2027, month: 1, day: 3))
        let february2027 = calendar.date(from: DateComponents(year: 2027, month: 2, day: 10))!
        let november2026 = calendar.date(from: DateComponents(year: 2026, month: 11, day: 10))!
        try require(decemberGrid.count == 35 && decemberGrid.first == monday && decemberGrid.last == firstJanuaryWeek &&
                    PlannerCalendar.monthDays(containing: february2027).count == 28 &&
                    PlannerCalendar.monthDays(containing: november2026).count == 42,
                    "Календарь начинается в понедельник и показывает полные недели при переходе между месяцами")
        let fortnight = RepeatRule(frequency: .weekly, interval: 2, weekdays: [2, 4])
        try require(fortnight.next(after: monday, relativeTo: monday, calendar: calendar) == wednesday &&
                    fortnight.next(after: wednesday, relativeTo: wednesday, calendar: calendar) ==
                        calendar.date(byAdding: .day, value: 14, to: monday), "Повтор по дням недели")

        let initialIndex = PlannerIndex(tasks: [task.id: task, next.id: next], projects: [project.id: project], now: now)
        try require(initialIndex.today.count == 1 && initialIndex.future.count == 1, "Распределение задач по датам")
        let matching = initialIndex.groups(section: .today, search: "подъем вещи", tag: "работа", sort: .date,
                                           selectedDay: now, anchor: now)
        try require(matching.first?.tasks.count == 2, "Поиск по названию, заметке и тегу")
        let temporary = FileManager.default.temporaryDirectory.appending(path: "poryadok-verify-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let backupFolder = temporary.appending(path: "discovery")
        try FileManager.default.createDirectory(at: backupFolder, withIntermediateDirectories: true)
        for file in ["AppDatabase_20261203_000100.json", "AppDatabase_20261202_230000.json", "AppDatabase_20261204_000100.cens.json"] {
            try Data().write(to: backupFolder.appending(path: file))
        }
        try require(BackupReader.latestSingularityURL(in: backupFolder)?.lastPathComponent == "AppDatabase_20261203_000100.json",
                    "Поиск свежей полной копии по дате в имени")
        let url = temporary.appending(path: "test.sqlite3")
        let database = PlannerDatabase(url: url)
        try await database.apply(PlannerChange(tasks: [task, next], projects: [project]))
        let initialReload = try await database.load()
        try require(initialReload.tasks.contains(task) && initialReload.projects == [project], "Сохранение в SQLite")

        task.completed = now
        task.trashed = now
        try await database.apply(PlannerChange(tasks: [task]))
        let restored = try await PlannerDatabase(url: url).load()
        try require(restored.tasks.first(where: { $0.id == task.id })?.status == .trash, "Хранение корзины после перезапуска")
        task.trashed = nil
        try await database.apply(PlannerChange(tasks: [task]))
        let destination = temporary.appending(path: "export.json")
        try await database.exportBackup(to: destination)
        let local = try BackupReader().read(destination)
        try require(!local.fromSingularity && local.snapshot.tasks.contains(task), "Экспорт и повторное чтение собственной копии")
        let duplicates = await MainActor.run {
            PlannerStore.nonConflicting(local.snapshot, existingTasks: Set(restored.tasks.map(\.id)),
                                         existingProjects: Set(restored.projects.map(\.id)))
        }
        try require(duplicates.tasks.isEmpty && duplicates.projects.isEmpty, "Защита от повторного импорта")
        print("PASS recurrence, date grouping, search, SQLite, trash, backup, duplicate handling")
        print("PASS compact calendar month boundaries with four, five and six weeks")
        try await verifyCompletedToday(at: temporary.appending(path: "completed-today.sqlite3"))
        try await verifyTomorrow(at: temporary.appending(path: "tomorrow.sqlite3"))
        try await verifyTaskCreationPlacement(at: temporary.appending(path: "task-creation.sqlite3"))
        try await verifyProjectCapacity(at: temporary.appending(path: "projects.sqlite3"))
        try await verifyGroupActions(at: temporary.appending(path: "group-actions.sqlite3"))
        try await verifyRepeatedReordering(at: temporary.appending(path: "reorder.sqlite3"))

        guard CommandLine.arguments.contains("--live-backup") else { return }
        guard let source = BackupReader.latestSingularityURL() else { throw PlannerError("Локальная копия отсутствует.") }
        let clock = ContinuousClock()
        let convertStart = clock.now
        let migrated = try BackupReader().read(source)
        let convert = convertStart.duration(to: clock.now)
        let imported = migrated.snapshot
        try require(migrated.fromSingularity && !imported.tasks.isEmpty && !imported.projects.isEmpty, "Чтение копии SingularityApp")
        try require(Set(imported.tasks.map(\.id)).count == imported.tasks.count, "Уникальные задачи после переноса")
        try require(imported.tasks.contains { $0.repeatRule != nil } && imported.tasks.contains { $0.status == .completed },
                    "Повторы и архив после переноса")
        let testDB = PlannerDatabase(url: temporary.appending(path: "migration.sqlite3"))
        let writeStart = clock.now
        try await testDB.apply(PlannerChange(tasks: imported.tasks, projects: imported.projects))
        let write = writeStart.duration(to: clock.now)

        let readStart = clock.now
        let restoredImport = try await testDB.load()
        let read = readStart.duration(to: clock.now)
        let tasks = Dictionary(uniqueKeysWithValues: restoredImport.tasks.map { ($0.id, $0) })
        let projects = Dictionary(uniqueKeysWithValues: restoredImport.projects.map { ($0.id, $0) })
        try require(Set(tasks.keys) == Set(imported.tasks.map(\.id)), "Сохранение всех идентификаторов после импорта")
        let indexStart = clock.now
        let index = PlannerIndex(tasks: tasks, projects: projects, now: now)
        let buildIndex = indexStart.duration(to: clock.now)
        let searchStart = clock.now
        for term in ["про", "задача", "сделать", "2026", "план", "не найдено"] {
            _ = index.groups(section: .today, search: term, tag: nil, sort: .date, selectedDay: now, anchor: now)
        }
        let search = searchStart.duration(to: clock.now) / 6
        let saveStart = clock.now
        for _ in 0..<20 { try await testDB.apply(PlannerChange(tasks: [task])) }
        let save = saveStart.duration(to: clock.now) / 20
        print("PASS imported \(tasks.count) tasks and notes, \(projects.count) projects, \(migrated.unsupportedRules) unsupported recurrence rules")
        print("backup conversion \(ms(convert)) ms, SQLite import \(ms(write)) ms, SQLite reopen \(ms(read)) ms")
        print("index build \(ms(buildIndex)) ms, average search \(ms(search)) ms, average SQLite save \(ms(save)) ms")
        try await verifyImportAndCompletion(at: temporary.appending(path: "workflow.sqlite3"))
    }

    @MainActor
    static func verifyCompletedToday(at url: URL) async throws {
        let calendar = PlannerCalendar.current
        let today = calendar.startOfDay(for: Date())
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let first = PlannerTask(title: "Первая задача", scheduled: today, created: yesterday)
        let second = PlannerTask(title: "Повторяемая задача", scheduled: today, created: yesterday.addingTimeInterval(-1),
                                 repeatRule: RepeatRule(frequency: .daily))
        let third = PlannerTask(title: "Третья задача", scheduled: today, created: yesterday.addingTimeInterval(-2))
        let earlier = PlannerTask(title: "Завершена ранее", scheduled: today, completed: today,
                                  manualOrders: ["today": 20_000])
        let late = PlannerTask(title: "Просроченная задача", scheduled: yesterday, completed: today)
        let anytime = PlannerTask(title: "Задача без даты", completed: today)
        let old = PlannerTask(title: "Завершена вчера", scheduled: yesterday, completed: yesterday)
        let deleted = PlannerTask(title: "Удалена после завершения", scheduled: today, completed: today, trashed: today)
        let database = PlannerDatabase(url: url)
        try await database.apply(PlannerChange(tasks: [first, second, third, earlier, late, anytime, old, deleted]))
        let store = PlannerStore(url: url)
        await store.open()

        func groups(_ index: PlannerIndex, on day: Date, sort: TaskSort = .manual) -> [String: [String]] {
            let groups = index.groups(section: .today, search: "", tag: nil, sort: sort, selectedDay: day, anchor: day)
            return Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0.tasks.map(\.id)) })
        }

        let before = groups(store.index, on: today)
        try require(before["today"] == [earlier.id, first.id, second.id, third.id] && before["late"] == nil &&
                    before["completed-today"] == [late.id, anytime.id] && store.index.completedToday.count == 3,
                    "В представлении дня видны только завершения за текущий день")
        let finished = await store.toggle(second.id)
        let afterFirst = groups(store.index, on: today)
        try require(finished && afterFirst["today"] == [earlier.id, second.id, first.id, third.id] &&
                    store.index.today.count == 2 && store.index.overdue.isEmpty,
                    "Выполненная задача поднимается сразу под ранее завершённую")
        let displayed = afterFirst["today"]!
        let blocked = await store.reorder([first.id], around: earlier.id, after: false, orderedIDs: displayed,
                                          scope: "today", openOnly: true)
        let reordered = await store.reorder([third.id], around: first.id, after: false, orderedIDs: displayed,
                                            scope: "today", openOnly: true)
        try require(!blocked && reordered &&
                    groups(store.index, on: today)["today"] == [earlier.id, second.id, third.id, first.id] &&
                    store.index.tasks[earlier.id]?.manualOrders?["today"] == 20_000,
                    "Ручной порядок меняется только среди активных задач")
        let thirdFinished = await store.toggle(third.id)
        let expected = [earlier.id, second.id, third.id, first.id]
        try require(thirdFinished && groups(store.index, on: today)["today"] == expected &&
                    groups(store.index, on: today, sort: .title)["today"] == expected,
                    "Последнее завершение добавляется в конец выполненных при любой сортировке")
        try require(store.index.tasks[second.id]?.status == .completed &&
                    store.index.future.contains { $0.previousID == second.id && $0.scheduled == tomorrow },
                    "Завершённое повторение видно, а следующее остаётся запланированным")

        let reloaded = PlannerStore(url: url)
        await reloaded.open()
        try require(groups(reloaded.index, on: today)["today"] == expected && reloaded.index.completedToday.count == 5,
                    "Выполненные задачи видны после перезапуска")
        let nextDay = PlannerIndex(tasks: reloaded.index.tasks, now: tomorrow)
        let nextDayIDs = groups(nextDay, on: tomorrow).values.flatMap { $0 }
        try require(nextDay.completedToday.isEmpty &&
                    ![earlier.id, second.id, third.id, late.id, anytime.id].contains(where: nextDayIDs.contains) &&
                    nextDay.completed.count == 6, "На следующий день завершения остаются в архиве")
        let reopened = await reloaded.toggle(third.id)
        try require(reopened && reloaded.index.today.count == 2 &&
                    groups(reloaded.index, on: today)["today"] == [earlier.id, second.id, third.id, first.id] &&
                    reloaded.index.tasks[third.id]?.status == .open, "Возврат в работу восстанавливает ручной порядок")
        print("PASS completed tasks rise in completion order until the next day; reorder, recurrence and reopen")
    }

    @MainActor
    static func verifyTomorrow(at url: URL) async throws {
        let store = PlannerStore(url: url)
        let tomorrow = store.tomorrow
        let later = PlannerCalendar.dayAfter(tomorrow)
        var first = store.makeDraft(section: .tomorrow, day: store.today)
        first.title = "На завтра"
        let time = PlannerCalendar.current.date(bySettingHour: 18, minute: 30, second: 0, of: store.today)!
        let moved = PlannerTask(title: "Перенос с временем", scheduled: time, usesTime: true, reminderMinutes: 10)
        let laterTask = PlannerTask(title: "Позже", scheduled: later)
        try await store.database.apply(PlannerChange(tasks: [moved, laterTask]))
        await store.open()
        let saved = await store.save(first)
        let rescheduled = await store.apply(.day(tomorrow), to: [moved.id])
        let movedOn = store.index.tasks[moved.id]
        try require(saved && rescheduled && first.scheduled == tomorrow &&
                    movedOn?.scheduled == PlannerCalendar.current.date(bySettingHour: 18, minute: 30, second: 0, of: tomorrow) &&
                    movedOn?.reminderMinutes == 10, "Создание и перенос задач на завтра сохраняют дату и время")

        func ids(_ index: PlannerIndex, section: PlannerSection, anchor: Date) -> [String] {
            index.groups(section: section, search: "", tag: nil, sort: .manual, selectedDay: anchor, anchor: anchor)
                .flatMap { $0.tasks.map(\.id) }
        }
        let planned = ids(store.index, section: .tomorrow, anchor: store.today)
        try require(planned == [first.id, moved.id], "В разделе «Завтра» видны задачи только на следующий день")
        let scope = PlannerSection.tomorrow.orderScope(group: "tomorrow", day: tomorrow)
        let reordered = await store.reorder([moved.id], around: first.id, after: false, orderedIDs: planned, scope: scope)
        let refreshed = PlannerStore(url: url)
        await refreshed.open()
        let nextDayIndex = PlannerIndex(tasks: refreshed.index.tasks, now: tomorrow)
        try require(reordered && ids(refreshed.index, section: .tomorrow, anchor: store.today) == [moved.id, first.id] &&
                    ids(nextDayIndex, section: .today, anchor: tomorrow) == [moved.id, first.id] &&
                    ids(nextDayIndex, section: .tomorrow, anchor: tomorrow) == [laterTask.id],
                    "Порядок переносится из «Завтра» в «Сегодня» при смене дня")
        let completed = await refreshed.toggle(first.id)
        try require(completed && ids(refreshed.index, section: .tomorrow, anchor: store.today) == [moved.id, first.id] &&
                    refreshed.index.tasks[first.id]?.status == .completed, "Завершённая заранее задача сохраняет место до полуночи")
        print("PASS Tomorrow creation, timed rescheduling, persistent ordering across midnight and early completion")
    }

    @MainActor
    static func verifyTaskCreationPlacement(at url: URL) async throws {
        let store = PlannerStore(url: url)
        let today = store.today
        let first = PlannerTask(title: "Выбранная задача", scheduled: today, created: today)
        let next = PlannerTask(title: "Следующая задача", scheduled: today, created: today.addingTimeInterval(-1))
        let project = PlannerProject(title: "Проект новой задачи")
        try await store.database.apply(PlannerChange(tasks: [first, next], projects: [project]))
        await store.open()

        let position = TaskCreationPosition(section: .today, day: today, group: "today", afterID: first.id)
        var draft = store.makeDraft(section: .today, day: today)
        draft.title = "Новая задача"
        draft.notes = "Описание новой задачи"
        draft.projectID = project.id
        draft.repeatRule = RepeatRule(frequency: .weekly, interval: 2)
        draft.tags = ["план"]
        draft.checklist = [CheckItem(title: "Подготовить")]
        let inserted = await store.save(draft, placement: position)
        let groups = store.index.groups(section: .today, search: "", tag: nil, sort: .manual,
                                        selectedDay: today, anchor: today)
        try require(inserted && groups.first?.tasks.map(\.id) == [first.id, draft.id, next.id],
                    "Новая задача сохраняется сразу после выбранной строки")

        var outside = store.makeDraft(section: .tomorrow, day: today)
        outside.title = "Задача на другую дату"
        let savedOutside = await store.save(outside, placement: position)
        let reloaded = try await store.database.load()
        let savedDraft = reloaded.tasks.first { $0.id == draft.id }
        try require(savedDraft?.notes == draft.notes && savedDraft?.projectID == project.id &&
                    savedDraft?.scheduled == today && savedDraft?.seriesID == draft.id &&
                    savedDraft?.repeatRule?.interval == 2 && savedDraft?.tags == draft.tags &&
                    savedDraft?.checklist == draft.checklist, "Проект, дата, повтор и описание сохраняются вместе")
        let savedOther = reloaded.tasks.first { $0.id == outside.id }
        try require(savedOutside && savedOther?.scheduled == store.tomorrow && savedOther?.manualOrders == nil,
                    "При выборе другой даты задача сохраняется по месту назначения")
        print("PASS inline task creation, atomic placement, scheduling, repeat and checklist persistence")
    }

    @MainActor
    static func verifyProjectCapacity(at url: URL) async throws {
        let database = PlannerDatabase(url: url)
        let projects = (1...1_000).map { PlannerProject(title: "Проект \($0)", order: $0) }
        try await database.apply(PlannerChange(projects: projects))
        let store = PlannerStore(url: url)
        await store.open()
        try require(store.index.sidebarProjects.count == 1_000, "Все проекты видны в списке")
        let last = PlannerProject(title: "Проект 1001")
        let saved = await store.saveProject(last)
        try require(saved && store.index.sidebarProjects.last?.id == last.id, "Создание 1001-го проекта")
        let reopened = try await database.load()
        try require(reopened.projects.count == 1_001, "Сохранение 1001 проекта после открытия базы")
        print("PASS 1,001 projects in sidebar and SQLite")
    }

    @MainActor
    static func verifyGroupActions(at url: URL) async throws {
        let calendar = PlannerCalendar.current
        let today = calendar.startOfDay(for: Date())
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let timed = calendar.date(bySettingHour: 14, minute: 30, second: 0, of: today)!
        let a = PlannerTask(title: "A", scheduled: timed, usesTime: true, reminderMinutes: 15)
        let b = PlannerTask(title: "B", scheduled: today)
        let c = PlannerTask(title: "C", scheduled: today)
        let d = PlannerTask(title: "D", scheduled: today)
        let project = PlannerProject(title: "Целевой проект")
        try await PlannerDatabase(url: url).apply(PlannerChange(tasks: [a, b, c, d], projects: [project]))
        let store = PlannerStore(url: url)
        await store.open()
        let picked: Set<String> = [a.id, c.id]
        let original = [a.id, b.id, c.id, d.id]
        let ordered = [b.id, d.id, a.id, c.id]
        let reordered = await store.reorder(picked, around: d.id, after: true, orderedIDs: original, scope: "today")
        let group = store.index.groups(section: .today, search: "", tag: nil, sort: .manual, selectedDay: today, anchor: today)
        try require(reordered && group.first?.tasks.map(\.id) == ordered, "Порядок блока и соседних задач")
        let invalid = await store.reorder(picked, around: a.id, after: false, orderedIDs: original, scope: "today")
        try require(!invalid, "Перетаскивание на элемент выделения")
        let reloaded = try await PlannerDatabase(url: url).load()
        let rank = reloaded.tasks.first { $0.id == a.id }?.manualOrders?["today"]
        let preceding = reloaded.tasks.first { $0.id == d.id }?.manualOrders?["today"]
        try require((preceding ?? Int.max) < (rank ?? Int.min), "Хранение ручного порядка после открытия SQLite")
        let moved = await store.apply(.project(project.id), to: picked)
        let rescheduled = await store.apply(.day(tomorrow), to: picked)
        let raised = await store.apply(.priority(.high), to: picked)
        let movedA = store.index.tasks[a.id]
        let movedC = store.index.tasks[c.id]
        try require(moved && rescheduled && raised && movedA?.projectID == project.id && movedC?.projectID == project.id,
                    "Применение проектных и календарных действий ко всему выделению")
        try require(movedC?.scheduled == tomorrow && movedA?.scheduled == calendar.date(byAdding: .day, value: 1, to: timed) &&
                    movedA?.reminderMinutes == 15 && movedA?.priority == .high && movedC?.priority == .high,
                    "Перенос сохраняет время и напоминание")
        let repeating = await store.apply(.repetition(RepeatRule(frequency: .weekly)), to: [a.id])
        let completed = await store.apply(.complete, to: picked)
        try require(repeating && completed && picked.allSatisfy { store.index.tasks[$0]?.status == .completed },
                    "Завершение выбранных задач")
        let successors = store.index.tasks.values.filter { $0.previousID == a.id }
        try require(successors.count == 1 && successors.first?.projectID == project.id, "Продолжение серии при массовом завершении")
        let trashed = await store.apply(.trash, to: picked)
        let restored = await store.apply(.restore, to: picked)
        try require(trashed && restored && picked.allSatisfy { store.index.tasks[$0]?.status == .completed },
                    "Корзина восстанавливает предыдущее состояние всего выделения")
        print("PASS manual ordering, batch dates and projects, priority, repeat, completion, trash")
    }

    @MainActor
    static func verifyRepeatedReordering(at url: URL) async throws {
        let calendar = PlannerCalendar.current
        let today = calendar.startOfDay(for: Date())
        let farDate = calendar.date(byAdding: .day, value: 30, to: today)!
        let project = PlannerProject(title: "Длинный список")
        let items = (0..<1_800).map { position in
            PlannerTask(id: "rank-\(position)", title: "Задача \(position)", projectID: project.id,
                        scheduled: farDate, created: today.addingTimeInterval(-Double(position)))
        }
        let database = PlannerDatabase(url: url)
        try await database.apply(PlannerChange(tasks: items, projects: [project]))
        let store = PlannerStore(url: url)
        await store.open()
        var expected = items.map(\.id)
        let clock = ContinuousClock()
        let initialStart = clock.now
        let initial = await store.reorder([expected[0]], around: expected.last!, after: true,
                                         orderedIDs: expected, scope: "later")
        let initialTime = initialStart.duration(to: clock.now)
        try require(initial, "Первое перемещение в длинном списке")
        let head = expected.removeFirst()
        expected.append(head)
        let oldRanks = store.index.tasks
        var durations: [Duration] = []
        for iteration in 0..<100 {
            let source = 64 + iteration * 11
            let target = source + 4
            let moving = expected[source]
            let anchor = expected[target]
            let start = clock.now
            let saved = await store.reorder([moving], around: anchor, after: true, orderedIDs: expected, scope: "later")
            durations.append(start.duration(to: clock.now))
            try require(saved, "Перестановка в серии \(iteration + 1)")
            let moved = expected.remove(at: source)
            expected.insert(moved, at: target)
        }
        let displayed = store.index.groups(section: .plans, search: "", tag: nil, sort: .manual,
                                           selectedDay: today, anchor: today)
        try require(displayed.first?.tasks.map(\.id) == expected, "Подтверждённый порядок после 100 перемещений")
        let reloaded = try await database.load()
        let persisted = reloaded.tasks.sorted { ($0.manualOrders?["later"] ?? Int.max) < ($1.manualOrders?["later"] ?? Int.max) }
        try require(persisted.map(\.id) == expected, "Сохранённый порядок длинного списка")
        let changed = persisted.filter { task in task.manualOrders != oldRanks[task.id]?.manualOrders }.count
        try require(changed == 100, "После 100 перемещений изменились ранги только перемещённых задач")

        let first = expected[0]
        for id in expected[8..<36] {
            let ok = await store.reorder([id], around: first, after: true, orderedIDs: expected, scope: "later")
            try require(ok, "Пополнение тесного промежутка между соседними задачами")
            expected.removeAll { $0 == id }
            expected.insert(id, at: 1)
        }
        let dense = store.index.groups(section: .plans, search: "", tag: nil, sort: .manual,
                                       selectedDay: today, anchor: today)
        try require(dense.first?.tasks.map(\.id) == expected, "Ручной порядок после пополнения рангов")
        let sorted = durations.sorted()
        print("PASS 100 reorders in 1,800 tasks, 100 changed ranks, repeated moves into one gap")
        print("first reorder \(ms(initialTime)) ms, usual reorder median \(ms(sorted[50])) ms, p95 \(ms(sorted[94])) ms")
    }

    @MainActor
    static func verifyImportAndCompletion(at url: URL) async throws {
        let store = PlannerStore(url: url)
        await store.open()
        let clock = ContinuousClock()
        let previewStart = clock.now
        await store.previewImport(nil)
        let preview = previewStart.duration(to: clock.now)
        guard let plan = store.pendingImport else { throw PlannerError("Окно импорта не получило предварительные данные.") }
        store.pendingImport = nil
        let importStart = clock.now
        await store.confirmImport(plan)
        let saveImport = importStart.duration(to: clock.now)
        try require(store.index.tasks.count == plan.change.tasks.count && store.index.projects.count == plan.change.projects.count,
                    "Импорт через те же методы, что вызывает окно приложения")

        let ids = store.index.openTasks.sorted { ($0.scheduled ?? .distantFuture, $0.id) <
            ($1.scheduled ?? .distantFuture, $1.id) }.map(\.id)
        try require(ids.count >= 100, "Набор данных для проверки серии завершений")
        var durations: [Duration] = []
        for id in ids.prefix(50) {
            let start = clock.now
            let saved = await store.toggle(id)
            durations.append(start.duration(to: clock.now))
            try require(saved && store.index.tasks[id]?.status == .completed, "Завершение задачи в рабочем списке")
        }
        let batch = Array(ids.dropFirst(50).prefix(50))
        let batchStart = clock.now
        let count = await withTaskGroup(of: Bool.self) { group in
            for id in batch { group.addTask { await store.toggle(id) } }
            var completed = 0
            for await status in group where status { completed += 1 }
            return completed
        }
        let batchTime = batchStart.duration(to: clock.now)
        let loaded = try await PlannerDatabase(url: url).load()
        let completedIDs = Set(loaded.tasks.filter { $0.status == .completed }.map(\.id))
        try require(count == batch.count && ids.prefix(100).allSatisfy(completedIDs.contains),
                    "Все 100 завершений записаны в SQLite без пропусков")
        let ordered = durations.sorted()
        print("PASS store import and 100 completions, 50 queued together")
        print("store preview \(ms(preview)) ms, confirm import \(ms(saveImport)) ms")
        print("completion median \(ms(ordered[ordered.count / 2])) ms, max \(ms(ordered.last ?? .zero)) ms")
        print("50 queued completions \(ms(batchTime)) ms total")
    }

    static func require(_ success: Bool, _ label: String) throws {
        guard success else { throw PlannerError("Проверка не прошла. " + label) }
    }

    static func ms(_ duration: Duration) -> String {
        String(format: "%.2f", Double(duration.components.seconds) * 1_000 +
               Double(duration.components.attoseconds) / 1e15)
    }
}
