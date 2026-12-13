import Foundation
import Combine
import UserNotifications

struct PlannerIndex: Sendable {
    var tasks: [String: PlannerTask]
    let projects: [String: PlannerProject]
    let sidebarProjects: [PlannerProject]
    var openTasks: [PlannerTask] = []
    var completed: [PlannerTask] = []
    var completedToday: [PlannerTask] = []
    var trashed: [PlannerTask] = []
    var notes: [PlannerTask] = []
    var today: [PlannerTask] = []
    var overdue: [PlannerTask] = []
    var inbox: [PlannerTask] = []
    var future: [PlannerTask] { upcoming + later }
    var unassigned: [PlannerTask] = []
    var someday: [PlannerTask] = []
    var byDay: [Date: [PlannerTask]] = [:]
    var tags: [String] = []
    private var upcoming: [PlannerTask] = []
    private var later: [PlannerTask] = []
    private var unscheduledPlans: [PlannerTask] = []
    private var tasksByProject: [String: [PlannerTask]] = [:]
    private var notesByProject: [String: [PlannerTask]] = [:]
    private var completedByProject: [String: [PlannerTask]] = [:]
    private var searchKeys: [String: String] = [:]

    init(tasks: [String: PlannerTask] = [:], projects: [String: PlannerProject] = [:], now: Date = Date(),
         previous: PlannerIndex? = nil, invalidatedTasks: Set<String> = [], invalidatedProjects: Set<String> = []) {
        self.tasks = tasks
        self.projects = projects
        if let previous, invalidatedProjects.isEmpty, projects.count == previous.projects.count {
            sidebarProjects = previous.sidebarProjects
        } else {
            sidebarProjects = projects.values.filter { !$0.archived }.sorted {
                if $0.order != $1.order { return $0.order < $1.order }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        }
        let calendar = PlannerCalendar.current
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        let nextWeek = calendar.date(byAdding: .day, value: 7, to: end) ?? end
        var tagSet = Set<String>()

        for task in tasks.values {
            let project = task.projectID.flatMap { projects[$0] }
            if !invalidatedTasks.contains(task.id), task.projectID.map({ !invalidatedProjects.contains($0) }) ?? true,
               let cached = previous?.searchKeys[task.id] {
                searchKeys[task.id] = cached
            } else {
                searchKeys[task.id] = ([task.title, task.notes, project?.title ?? ""] +
                                       task.tags + task.checklist.map(\.title)).joined(separator: "\n").searchKey
            }
            if task.status == .trash { trashed.append(task); continue }
            if task.status == .completed || project?.archived == true {
                completed.append(task)
                if let id = task.projectID { completedByProject[id, default: []].append(task) }
                if !task.isNote, let date = task.completed, date >= start, date < end {
                    completedToday.append(task)
                }
                continue
            }
            tagSet.formUnion(task.tags)
            if task.isNote {
                notes.append(task)
                if let id = task.projectID { notesByProject[id, default: []].append(task) }
                continue
            }
            if let id = task.projectID { tasksByProject[id, default: []].append(task) }
            openTasks.append(task)
            if task.projectID == nil { unassigned.append(task) }
            if task.someday { someday.append(task); continue }
            if let date = task.scheduled {
                byDay[calendar.startOfDay(for: date), default: []].append(task)
                if date < start { overdue.append(task) }
                else if date < end { today.append(task) }
                else if date < nextWeek { upcoming.append(task) }
                else { later.append(task) }
            } else {
                if task.inInbox || task.projectID == nil { inbox.append(task) }
                if task.projectID != nil { unscheduledPlans.append(task) }
            }
        }
        tags = tagSet.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func groups(section: PlannerSection, search: String, tag: String?, sort: TaskSort,
                selectedDay: Date, anchor: Date) -> [TaskGroup] {
        let terms = search.clean.searchKey.split(whereSeparator: \.isWhitespace).map(String.init)
        let isFiltered = tag != nil || !terms.isEmpty
        func matches(_ task: PlannerTask) -> Bool {
            if let tag, !task.tags.contains(tag) { return false }
            if terms.isEmpty { return true }
            let key = searchKeys[task.id] ?? ""
            return terms.allSatisfy { key.range(of: $0, options: .literal) != nil }
        }
        func group(_ id: String, _ title: String, _ values: [PlannerTask], sortByCompletion: Bool = true) -> TaskGroup? {
            let filtered = isFiltered ? values.filter(matches) : values
            guard !filtered.isEmpty else { return nil }
            let scope = section.orderScope(group: id, day: selectedDay)
            let sorted = ordered(filtered, by: sort, scope: scope, sortByCompletion: sortByCompletion)
            let tasks = section.showsCompletedFirst(in: id) ? completedFirst(sorted) : sorted
            return TaskGroup(id: id, title: title, tasks: tasks)
        }
        if !terms.isEmpty {
            return [group("search", "Результаты", openTasks + notes + completed)].compactMap { $0 }
        }

        switch section {
        case .today:
            let calendar = PlannerCalendar.current
            var dayTasks = today
            var otherFinishedTasks: [PlannerTask] = []
            for task in completedToday {
                if !task.someday, let scheduled = task.scheduled, calendar.isDate(scheduled, inSameDayAs: anchor) {
                    dayTasks.append(task)
                }
                else { otherFinishedTasks.append(task) }
            }
            return [group("late", "Просрочено", overdue),
                    group("today", "На сегодня", dayTasks, sortByCompletion: false),
                    group("completed-today", "Выполнено сегодня", otherFinishedTasks)].compactMap { $0 }
        case .tomorrow:
            let calendar = PlannerCalendar.current
            let day = PlannerCalendar.dayAfter(anchor)
            let finished = completedToday.filter {
                !$0.someday && ($0.scheduled.map { calendar.isDate($0, inSameDayAs: day) } ?? false)
            }
            return [group("tomorrow", "На завтра", (byDay[day] ?? []) + finished,
                          sortByCompletion: false)].compactMap { $0 }
        case .inbox: return [group("inbox", "Задачи", inbox)].compactMap { $0 }
        case .plans:
            return [group("week", "Ближайшие 7 дней", upcoming), group("later", "Позже", later),
                    group("undated", "Без даты", unscheduledPlans)].compactMap { $0 }
        case .calendar:
            return [group("day", "Задачи на день", byDay[PlannerCalendar.current.startOfDay(for: selectedDay)] ?? [])].compactMap { $0 }
        case .unassigned: return [group("unassigned", "Задачи", unassigned)].compactMap { $0 }
        case .someday: return [group("someday", "Задачи", someday)].compactMap { $0 }
        case .notes: return [group("notes", "Заметки", notes)].compactMap { $0 }
        case .archive: return [group("archive", "Задачи", completed)].compactMap { $0 }
        case .trash: return [group("trash", "Удалённые задачи", trashed)].compactMap { $0 }
        case let .project(id):
            return [group("open", "Задачи", tasksByProject[id] ?? []),
                    group("notes", "Заметки", notesByProject[id] ?? []),
                    group("done", "В архиве", completedByProject[id] ?? [])].compactMap { $0 }
        }
    }

    private func completedFirst(_ items: [PlannerTask]) -> [PlannerTask] {
        var finished: [(task: PlannerTask, time: Date)] = []
        var active: [PlannerTask] = []
        for task in items {
            if let time = task.completed { finished.append((task, time)) }
            else { active.append(task) }
        }
        return finished.sorted { $0.time < $1.time }.map(\.task) + active
    }

    private func ordered(_ items: [PlannerTask], by sort: TaskSort, scope: String,
                         sortByCompletion: Bool) -> [PlannerTask] {
        guard sort == .manual else {
            return items.sorted { precedes($0, $1, by: sort, sortByCompletion: sortByCompletion) }
        }
        let ranked = items.map { (task: $0, rank: tasks[$0.id]?.manualOrders?[scope] ?? .max) }
        return ranked.sorted { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            return precedes(lhs.task, rhs.task, by: .date, sortByCompletion: sortByCompletion)
        }.map(\.task)
    }

    private func precedes(_ lhs: PlannerTask, _ rhs: PlannerTask, by sort: TaskSort,
                          sortByCompletion: Bool) -> Bool {
        switch sort {
        case .manual, .date:
            let first = lhs.trashed ?? lhs.completed
            let second = rhs.trashed ?? rhs.completed
            if sortByCompletion, first != second {
                return (first ?? .distantPast) > (second ?? .distantPast)
            }
        case .priority:
            if lhs.priority != rhs.priority { return lhs.priority.rawValue > rhs.priority.rawValue }
        case .title:
            let order = lhs.title.localizedStandardCompare(rhs.title)
            if order != .orderedSame { return order == .orderedAscending }
        case .created:
            if lhs.created != rhs.created { return lhs.created > rhs.created }
        }
        if lhs.scheduled != rhs.scheduled { return (lhs.scheduled ?? .distantFuture) < (rhs.scheduled ?? .distantFuture) }
        if lhs.priority != rhs.priority { return lhs.priority.rawValue > rhs.priority.rawValue }
        if lhs.created != rhs.created { return lhs.created > rhs.created }
        return lhs.id < rhs.id
    }
}

struct PendingImport: Identifiable {
    let id = UUID()
    let fromSingularity: Bool
    let captured: Date?
    let unsupportedRules: Int
    let change: PlannerChange
}

struct TaskCreationPosition {
    let section: PlannerSection
    let day: Date
    let group: String
    let afterID: String
}

enum ImportActivity: Equatable {
    case reading, writing

    var title: String {
        switch self {
        case .reading: "Читаю резервную копию…"
        case .writing: "Сохраняю задачи…"
        }
    }
}

@MainActor
final class PlannerStore: ObservableObject {
    @Published private(set) var index = PlannerIndex()
    @Published private(set) var loading = true
    @Published private(set) var busy = false
    @Published private(set) var importActivity: ImportActivity?
    @Published private(set) var loadFailed = false
    @Published private(set) var today = PlannerCalendar.current.startOfDay(for: Date())
    @Published private(set) var reminderState: UNAuthorizationStatus = .notDetermined
    @Published var error: String?
    @Published var message: String?
    @Published var pendingImport: PendingImport?
    var tomorrow: Date { PlannerCalendar.dayAfter(today) }
    let database: PlannerDatabase
    private var tasks: [String: PlannerTask] = [:]
    private var projects: [String: PlannerProject] = [:]
    private var prepared = false
    private var reminderSync: Task<Void, Never>?
    private var writing = false
    private var waitingWriters: [CheckedContinuation<Void, Never>] = []
    private var importRead: (id: UUID, task: Task<ImportedBackup, Error>)?

    init(url: URL = PlannerDatabase.standardURL()) { database = PlannerDatabase(url: url) }

    func open() async {
        guard !prepared else { return }
        prepared = true
        loading = true
        loadFailed = false
        do {
            let snapshot = try await database.load()
            tasks = Self.keyed(snapshot.tasks)
            projects = Self.keyed(snapshot.projects)
            refresh()
            loading = false
            tick()
        } catch {
            prepared = false
            loadFailed = true
            loading = false
            self.error = error.localizedDescription
        }
    }

    private static func keyed<T: Identifiable>(_ objects: [T]) -> [String: T] where T.ID == String {
        Dictionary(objects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func makeDraft(section: PlannerSection, day: Date, note: Bool = false) -> PlannerTask {
        var task = PlannerTask(title: "")
        task.isNote = note || section == .notes
        switch section {
        case .today: task.scheduled = today
        case .tomorrow: task.scheduled = tomorrow
        case .calendar: task.scheduled = PlannerCalendar.current.startOfDay(for: day)
        case .inbox: task.inInbox = true
        case .someday: task.someday = true
        case let .project(id): task.projectID = id
        default: break
        }
        if task.isNote { task.scheduled = nil }
        return task
    }

    @discardableResult
    func save(_ original: PlannerTask, placement: TaskCreationPosition? = nil) async -> Bool {
        var draft = original
        draft.title = draft.title.clean
        guard !draft.title.isEmpty else { return false }
        let calendar = PlannerCalendar.current
        if let date = draft.scheduled, !draft.usesTime { draft.scheduled = calendar.startOfDay(for: date) }
        if draft.scheduled == nil || draft.isNote {
            draft.reminderMinutes = nil
            draft.repeatRule = nil
            draft.usesTime = false
        }
        if draft.isNote { draft.scheduled = nil; draft.someday = false }
        if draft.scheduled != nil { draft.someday = false; draft.inInbox = false }
        if draft.projectID != nil { draft.inInbox = false }
        if draft.reminderMinutes != nil, !draft.usesTime { draft.reminderMinutes = nil }
        if draft.repeatRule != nil, draft.seriesID == nil { draft.seriesID = draft.id }
        if let date = draft.scheduled, tasks[draft.id]?.scheduled != draft.scheduled {
            draft.repeatRule?.anchorDay = calendar.component(.day, from: date)
        }
        draft.checklist = draft.checklist.filter { !$0.title.clean.isEmpty }
        let previouslyReminded = tasks[draft.id]?.reminderMinutes
        let success = await commit {
            guard let placement, tasks[draft.id] == nil else { return PlannerChange(tasks: [draft]) }
            return changesForInsertion(draft, placement: placement)
        }
        if success, draft.reminderMinutes != nil, previouslyReminded != draft.reminderMinutes,
           reminderState == .notDetermined {
            await enableReminders()
        }
        return success
    }

    private func changesForInsertion(_ draft: PlannerTask, placement: TaskCreationPosition) -> PlannerChange {
        let section = placement.section
        let day = placement.day
        let candidate = PlannerIndex(tasks: [draft.id: draft], projects: projects, now: today, previous: index)
        let destination = candidate.groups(section: section, search: "", tag: nil, sort: .manual,
                                           selectedDay: day, anchor: today)
        guard destination.contains(where: { $0.id == placement.group }),
              let group = index.groups(section: section, search: "", tag: nil, sort: .manual,
                                       selectedDay: day, anchor: today).first(where: { $0.id == placement.group }),
              let anchor = group.tasks.first(where: { $0.id == placement.afterID }) else {
            return PlannerChange(tasks: [draft])
        }

        let openOnly = section.showsCompletedFirst(in: placement.group)
        let items = group.tasks.compactMap { tasks[$0.id] }.filter { !openOnly || $0.status == .open }
        let insertion = items.firstIndex(where: { $0.id == anchor.id }).map { $0 + 1 } ?? 0
        let scope = section.orderScope(group: placement.group, day: day)
        let stride = 1024
        if let rank = ranksBetween(items, at: insertion, count: 1, scope: scope, stride: stride)?.first {
            return PlannerChange(tasks: [settingRank(rank, scope: scope, on: draft)])
        }
        var reordered = items
        reordered.insert(draft, at: insertion)
        return PlannerChange(tasks: reordered.enumerated().compactMap { offset, task in
            let rank = offset * stride
            guard task.manualOrders?[scope] != rank else { return nil }
            return settingRank(rank, scope: scope, on: task)
        })
    }

    private func settingRank(_ rank: Int, scope: String, on original: PlannerTask) -> PlannerTask {
        var task = original
        if task.manualOrders == nil { task.manualOrders = [:] }
        task.manualOrders?[scope] = rank
        return task
    }

    func saveProject(_ original: PlannerProject) async -> Bool {
        var project = original
        project.title = project.title.clean
        guard !project.title.isEmpty else { return false }
        if projects[project.id] == nil { project.order = (projects.values.map(\.order).max() ?? 0) + 1 }
        return await commit(PlannerChange(projects: [project]))
    }

    func setProjectArchived(_ id: String, _ archived: Bool) async -> Bool {
        guard var project = projects[id] else { return false }
        project.archived = archived
        return await commit(PlannerChange(projects: [project]))
    }

    @discardableResult
    func toggle(_ id: String) async -> Bool {
        guard !loading, !loadFailed, !busy else { return false }
        await acquireWrite()
        defer { releaseWrite() }
        guard let task = tasks[id], !task.isNote, task.status != .trash else { return false }
        let action: TaskBatchAction = task.status == .completed ? .reopen : .complete
        let changes = changesForBatch(action, to: [id])
        return await persist(PlannerChange(tasks: changes))
    }

    func trash(_ id: String, restore: Bool = false) async {
        _ = await apply(restore ? .restore : .trash, to: [id])
    }

    @discardableResult
    func apply(_ action: TaskBatchAction, to selected: Set<String>) async -> Bool {
        guard !selected.isEmpty else { return false }
        return await commit { PlannerChange(tasks: changesForBatch(action, to: selected)) }
    }

    @discardableResult
    func reorder(_ selected: Set<String>, around target: String, after: Bool,
                 orderedIDs: [String], scope: String, usingManualOrder: Bool = true, openOnly: Bool = false) async -> Bool {
        guard !loading, !loadFailed, !busy, !selected.contains(target), !selected.isEmpty else { return false }
        await acquireWrite()
        defer { releaseWrite() }

        var existing = orderedIDs.compactMap { tasks[$0] }.filter { !openOnly || $0.status == .open }
        if usingManualOrder {
            let ranks = existing.map { $0.manualOrders?[scope] ?? .max }
            if zip(ranks, ranks.dropFirst()).contains(where: { lhs, rhs in lhs > rhs }) {
                existing = existing.enumerated().sorted { lhs, rhs in
                    (ranks[lhs.offset], lhs.offset) < (ranks[rhs.offset], rhs.offset)
                }.map(\.element)
            }
        }
        let moving = existing.filter { selected.contains($0.id) }
        let remaining = existing.filter { !selected.contains($0.id) }
        guard !moving.isEmpty, let pivot = remaining.firstIndex(where: { $0.id == target }) else { return false }
        let insertion = pivot + (after ? 1 : 0)
        var ordered = remaining
        ordered.insert(contentsOf: moving, at: insertion)
        guard !zip(ordered, existing).allSatisfy({ lhs, rhs in lhs.id == rhs.id }) else { return false }

        let stride = 1024
        let assignments: [(PlannerTask, Int)]
        if usingManualOrder,
           let ranks = ranksBetween(remaining, at: insertion, count: moving.count, scope: scope, stride: stride) {
            assignments = Array(zip(moving, ranks))
        } else {
            assignments = ordered.enumerated().map { ($0.element, $0.offset * stride) }
        }
        let changes = assignments.compactMap { original, rank -> PlannerTask? in
            guard original.manualOrders?[scope] != rank else { return nil }
            return settingRank(rank, scope: scope, on: original)
        }
        do {
            try await database.apply(PlannerChange(tasks: changes))
            for task in changes { tasks[task.id] = task }
            index.tasks = tasks
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    private func ranksBetween(_ tasks: [PlannerTask], at position: Int, count: Int,
                              scope: String, stride: Int) -> [Int]? {
        let left = position > 0 ? tasks[position - 1].manualOrders?[scope] : nil
        let right = position < tasks.count ? tasks[position].manualOrders?[scope] : nil
        // An unranked task to the left would sort after the moved block.
        if position > 0, left == nil { return nil }
        switch (left, right) {
        case let (left?, right?):
            let (gap, overflow) = right.subtractingReportingOverflow(left)
            guard !overflow, gap > count else { return nil }
            let step = gap / (count + 1)
            return (1...count).map { left + $0 * step }
        case let (left?, nil):
            let (_, overflow) = left.addingReportingOverflow(count * stride)
            guard !overflow else { return nil }
            return (1...count).map { left + $0 * stride }
        case let (nil, right?):
            let (start, overflow) = right.subtractingReportingOverflow(count * stride)
            guard !overflow else { return nil }
            return (0..<count).map { start + $0 * stride }
        case (nil, nil):
            return (0..<count).map { $0 * stride }
        }
    }

    private func changesForBatch(_ action: TaskBatchAction, to selected: Set<String>) -> [PlannerTask] {
        if case let .project(id?) = action, projects[id]?.archived != false { return [] }
        let now = Date()
        let calendar = PlannerCalendar.current
        var changes: [PlannerTask] = []
        var advancedSeries = Set<String>()
        for id in selected.sorted() {
            guard let original = tasks[id] else { continue }
            if original.status == .trash {
                guard case .restore = action else { continue }
            }
            var task = original
            switch action {
            case .complete:
                guard task.status == .open, !task.isNote else { continue }
                task.completed = now
                let series = task.seriesID ?? task.id
                if !task.someday, !advancedSeries.contains(series), !hasLaterOccurrence(task) {
                    let earliest = task.repeatRule?.onCompletion == true ? now : today.addingTimeInterval(-1)
                    if let following = task.successor(after: max(task.scheduled ?? today, earliest), calendar: calendar) {
                        changes.append(following)
                        advancedSeries.insert(series)
                    }
                }
            case .reopen:
                guard task.status == .completed else { continue }
                task.completed = nil
            case .trash: task.trashed = now
            case .restore: task.trashed = nil
            case .inbox:
                guard task.status == .open, !task.isNote else { continue }
                task.projectID = nil
                task.parentID = nil
                setSchedule(nil, usesTime: false, on: &task)
                task.someday = false
                task.inInbox = true
            case .someday:
                guard task.status == .open, !task.isNote else { continue }
                task.someday = true
                task.inInbox = false
            case .duplicate:
                task.id = UUID().uuidString
                task.created = now
                task.completed = nil
                task.parentID = nil
                task.manualOrders = nil
                task.repeatRule = nil
                task.seriesID = nil
                task.previousID = nil
                task.checklist = task.checklist.map { CheckItem(title: $0.title) }
            case .makeNote:
                guard task.status == .open, !task.isNote else { continue }
                task.isNote = true
                setSchedule(nil, usesTime: false, on: &task)
                task.repeatRule = nil
                task.seriesID = nil
                task.someday = false
                task.inInbox = false
            case let .date(date, usesTime):
                guard task.status == .open, !task.isNote else { continue }
                setSchedule(date, usesTime: usesTime, on: &task)
            case let .day(date):
                guard task.status == .open, !task.isNote else { continue }
                let destination = task.usesTime && task.scheduled != nil
                    ? PlannerCalendar.withTime(of: task.scheduled ?? date, on: date) : calendar.startOfDay(for: date)
                setSchedule(destination, usesTime: task.usesTime, on: &task)
            case let .project(id):
                task.projectID = id
                if id != original.projectID { task.parentID = nil }
                if id != nil { task.inInbox = false }
            case let .priority(priority): task.priority = priority
            case let .repetition(rule):
                guard task.status == .open, !task.isNote else { continue }
                task.repeatRule = rule
                if rule != nil {
                    if task.scheduled == nil { setSchedule(today, usesTime: false, on: &task) }
                    task.seriesID = task.seriesID ?? task.id
                    if let scheduled = task.scheduled { task.repeatRule?.anchorDay = calendar.component(.day, from: scheduled) }
                }
            }
            if task != original { changes.append(task) }
        }
        return changes
    }

    private func setSchedule(_ date: Date?, usesTime: Bool, on task: inout PlannerTask) {
        let calendar = PlannerCalendar.current
        task.scheduled = date.map { usesTime ? $0 : calendar.startOfDay(for: $0) }
        task.usesTime = date != nil && usesTime
        if !task.usesTime { task.reminderMinutes = nil }
        if let date {
            task.someday = false
            task.inInbox = false
            task.repeatRule?.anchorDay = calendar.component(.day, from: date)
        }
    }

    static func nonConflicting(_ snapshot: PlannerSnapshot, existingTasks: Set<String>,
                               existingProjects: Set<String>) -> PlannerChange {
        let tasks = keyed(snapshot.tasks).values.filter { !existingTasks.contains($0.id) && !$0.title.clean.isEmpty }
        let projects = keyed(snapshot.projects).values.filter { !existingProjects.contains($0.id) && !$0.title.clean.isEmpty }
        return PlannerChange(tasks: Array(tasks), projects: Array(projects))
    }

    func previewImport(_ file: URL?) async {
        guard !loading, !loadFailed, !busy, pendingImport == nil else { return }
        cancelImportPreview()
        let id = UUID()
        let reading = Task.detached(priority: .userInitiated) {
            guard let url = file ?? BackupReader.latestSingularityURL() else {
                throw PlannerError("Локальная копия SingularityApp не найдена. Скачайте её через «Справка → Скачать резервную копию» и выберите JSON-файл.")
            }
            try Task.checkCancellation()
            return try BackupReader().read(url)
        }
        importRead = (id, reading)
        importActivity = .reading
        defer {
            if importRead?.id == id {
                importRead = nil
                importActivity = nil
            }
        }
        do {
            let backup = try await reading.value
            guard importRead?.id == id else { return }
            let change = Self.nonConflicting(backup.snapshot, existingTasks: Set(tasks.keys), existingProjects: Set(projects.keys))
            guard !change.tasks.isEmpty || !change.projects.isEmpty else {
                message = "Все записи из этой копии уже есть в приложении."
                return
            }
            pendingImport = PendingImport(fromSingularity: backup.fromSingularity, captured: backup.captured,
                                          unsupportedRules: backup.unsupportedRules, change: change)
        } catch {
            if importRead?.id == id { self.error = error.localizedDescription }
        }
    }

    func cancelImportPreview() {
        guard let reading = importRead else { return }
        importRead = nil
        importActivity = nil
        reading.task.cancel()
    }

    func confirmImport(_ importPlan: PendingImport) async {
        guard !busy else { return }
        importActivity = .writing
        defer { importActivity = nil }
        let change = Self.nonConflicting(
            PlannerSnapshot(tasks: importPlan.change.tasks, projects: importPlan.change.projects),
            existingTasks: Set(tasks.keys), existingProjects: Set(projects.keys))
        if await commit(change) {
            message = "Импорт завершён. Задачи и заметки — \(change.tasks.count), проекты — \(change.projects.count)."
        }
    }

    func exportBackup(to destination: URL) async {
        guard !loading, !busy, !loadFailed else { return }
        busy = true
        defer { busy = false }
        do {
            try await database.exportBackup(to: destination)
            message = "Резервная копия сохранена."
        } catch { self.error = error.localizedDescription }
    }

    func tick() {
        let calendar = PlannerCalendar.current
        let date = calendar.startOfDay(for: Date())
        if today != date { today = date; refresh() }
        guard !loading, !busy, !loadFailed else { return }
        let candidates = tasks.values.filter {
            $0.status != .trash && !$0.someday && $0.repeatRule?.onCompletion == false &&
                ($0.scheduled.map { $0 < today } ?? false) &&
                !($0.projectID.flatMap { projects[$0]?.archived } ?? false)
        }
        guard !candidates.isEmpty else { return }
        let latestOfSeries = Dictionary(candidates.map { ($0.seriesID ?? $0.id, $0) }, uniquingKeysWith: { lhs, rhs in
            (lhs.scheduled ?? .distantPast, lhs.id) > (rhs.scheduled ?? .distantPast, rhs.id) ? lhs : rhs
        })
        let next = latestOfSeries.values.compactMap { task in
            hasLaterOccurrence(task) ? nil : task.successor(after: today.addingTimeInterval(-1), calendar: calendar)
        }
        guard !next.isEmpty else { return }
        Task { _ = await commit(PlannerChange(tasks: next)) }
    }

    private func hasLaterOccurrence(_ task: PlannerTask) -> Bool {
        guard let series = task.seriesID ?? (task.repeatRule == nil ? nil : task.id),
              let date = task.scheduled else { return true }
        return tasks.values.contains {
            $0.id != task.id && $0.seriesID == series && $0.status != .trash &&
                ($0.scheduled.map { $0 > date } ?? false)
        }
    }

    private func commit(_ change: PlannerChange) async -> Bool {
        await commit { change }
    }

    private func commit(_ makeChange: () -> PlannerChange) async -> Bool {
        guard !loading, !loadFailed, !busy else { return false }
        busy = true
        defer { busy = false }
        await acquireWrite()
        defer { releaseWrite() }
        let change = makeChange()
        guard !change.tasks.isEmpty || !change.projects.isEmpty else { return false }
        return await persist(change)
    }

    private func acquireWrite() async {
        if writing {
            await withCheckedContinuation { waitingWriters.append($0) }
        } else {
            writing = true
        }
    }

    private func releaseWrite() {
        if waitingWriters.isEmpty { writing = false }
        else { waitingWriters.removeFirst().resume() }
    }

    private func persist(_ change: PlannerChange) async -> Bool {
        do {
            try await database.apply(change)
            for task in change.tasks { tasks[task.id] = task }
            for project in change.projects { projects[project.id] = project }
            let date = today
            let previous = index
            let taskIDs = Set(change.tasks.map(\.id))
            let projectIDs = Set(change.projects.map(\.id))
            let updated = await Task.detached(priority: .userInitiated) { [tasks, projects] in
                PlannerIndex(tasks: tasks, projects: projects, now: date, previous: previous,
                             invalidatedTasks: taskIDs, invalidatedProjects: projectIDs)
            }.value
            if today == date { index = updated } else { refresh() }
            queueReminders()
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    private func refresh() {
        index = PlannerIndex(tasks: tasks, projects: projects, now: today)
    }

    func refreshReminders() async {
        let center = UNUserNotificationCenter.current()
        reminderState = await center.notificationSettings().authorizationStatus
        queueReminders()
    }

    func enableReminders() async {
        do {
            _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            await refreshReminders()
        } catch { self.error = error.localizedDescription }
    }

    private func queueReminders() {
        guard reminderState == .authorized || reminderState == .provisional else { return }
        let previousSync = reminderSync
        previousSync?.cancel()
        let upcoming = index.openTasks.compactMap { task -> (PlannerTask, Date)? in
            guard let date = task.reminderDate, date > Date() else { return nil }
            return (task, date)
        }.sorted { $0.1 < $1.1 }.prefix(48)
        reminderSync = Task {
            await previousSync?.value
            guard !Task.isCancelled else { return }
            let center = UNUserNotificationCenter.current()
            let pending = await center.pendingNotificationRequests()
            guard !Task.isCancelled else { return }
            let existing = Dictionary(uniqueKeysWithValues: pending.map { ($0.identifier, $0) })
            let wanted = Set(upcoming.map { $0.0.id })
            center.removePendingNotificationRequests(withIdentifiers: existing.keys.filter { !wanted.contains($0) })
            for (task, time) in upcoming {
                guard !Task.isCancelled else { return }
                let calendar = PlannerCalendar.current
                let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: time)
                if let previous = existing[task.id], previous.content.title == task.title,
                   let trigger = previous.trigger as? UNCalendarNotificationTrigger, trigger.dateComponents == parts { continue }
                let content = UNMutableNotificationContent()
                content.title = task.title
                content.body = "Напоминание о задаче"
                content.sound = .default
                let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
                do {
                    try await center.add(UNNotificationRequest(identifier: task.id, content: content, trigger: trigger))
                } catch {
                    if !Task.isCancelled { self.error = "Не удалось запланировать напоминание. " + error.localizedDescription }
                    return
                }
            }
        }
    }
}
