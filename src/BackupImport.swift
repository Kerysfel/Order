import Foundation

struct ImportedBackup: Sendable {
    let snapshot: PlannerSnapshot
    let fromSingularity: Bool
    var captured: Date? = nil
    var unsupportedRules = 0
}

struct BackupReader {
    private let fractionalDate = ISO8601DateFormatter()
    private let standardDate = ISO8601DateFormatter()

    init() { fractionalDate.formatOptions = [.withInternetDateTime, .withFractionalSeconds] }

    static func latestSingularityURL(in directory: URL? = nil) -> URL? {
        let folder = directory ?? FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Containers/ru.sibirix.singularitydesktop/Data/Library/Application Support/SingularityApp/nedb-backup")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let candidates = names.filter { name in
            let lower = name.lowercased()
            return !lower.hasPrefix(".") && lower.hasSuffix(".json") && !lower.hasSuffix(".cens.json")
        }
        let dated = candidates.filter {
            $0.range(of: #"^AppDatabase_[0-9]{8}_[0-9]{6}\.json$"#, options: .regularExpression) != nil
        }
        if let latest = dated.max() { return folder.appending(path: latest) }

        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey]
        return candidates.compactMap { name -> (URL, Date)? in
            let url = folder.appending(path: name)
            guard let info = try? url.resourceValues(forKeys: keys), info.isRegularFile == true,
                  let modified = info.contentModificationDate else { return nil }
            return (url, modified)
        }.max { $0.1 < $1.1 }?.0
    }

    func read(_ url: URL) throws -> ImportedBackup {
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PlannerError("Выберите резервную копию JSON из «Порядка» или SingularityApp.")
        }
        if root["format"] as? String == PlannerSnapshot.marker {
            guard root["version"] as? Int == 1 else {
                throw PlannerError("Эта резервная копия создана в другой версии «Порядка».")
            }
            return ImportedBackup(snapshot: try JSONDecoder().decode(PlannerSnapshot.self, from: data),
                                  fromSingularity: false)
        }
        return try convert(root)
    }

    private func convert(_ root: [String: Any]) throws -> ImportedBackup {
        guard let records = root["data"] as? [String: Any],
              let rawTasks = records["tasks"] as? [[String: Any]],
              let rawProjects = records["projects"] as? [[String: Any]] else {
            throw PlannerError("Формат резервной копии не распознан.")
        }

        let calendar = PlannerCalendar.current
        let now = Date()
        let created = date(root["created"])
        let tagNames = (records["tags"] as? [[String: Any]] ?? []).reduce(into: [String: String]()) { names, row in
            if let id = row["id"] as? String, let title = row["title"] as? String { names[id] = title }
        }
        let projects = rawProjects.compactMap { row -> PlannerProject? in
            guard !flag(row["_removed"]), let id = row["id"] as? String, !id.isEmpty,
                  let title = row["title"] as? String, !title.clean.isEmpty else { return nil }
            return PlannerProject(id: id, title: title, color: row["color"] as? String ?? "#7C5CE5",
                                  parentID: row["parent"] as? String, order: number(row["parentOrder"]) ?? 0,
                                  archived: date(row["deleteDate"]) != nil)
        }
        let projectIDs = Set(projects.map(\.id))
        let usable = rawTasks.filter { !flag($0["_removed"]) && ($0["id"] as? String)?.isEmpty == false }
        let templates = usable.reduce(into: [String: [String: Any]]()) { result, row in
            if row["recurrence"] is [String: Any], let id = row["id"] as? String { result[id] = row }
        }
        let notesByContainer = (records["notes"] as? [[String: Any]] ?? []).reduce(into: [String: [String]]()) { result, row in
            guard !flag(row["_removed"]), let parent = row["containerId"] as? String,
                  let text = row["content"] as? String, !text.clean.isEmpty else { return }
            if !result[parent, default: []].contains(text) { result[parent, default: []].append(text) }
        }
        var tasks: [PlannerTask] = []
        tasks.reserveCapacity(usable.count)
        var unsupported = 0

        for row in usable {
            guard let id = row["id"] as? String, row["recurrence"] == nil else { continue }
            let project = (row["projectId"] as? String).flatMap { projectIDs.contains($0) ? $0 : nil }
            let title = (row["title"] as? String ?? "").clean
            var task = PlannerTask(id: id, title: title.isEmpty ? "Без названия" : title)
            task.projectID = project
            task.parentID = row["parentId"] as? String
            task.notes = notesByContainer[id]?.joined(separator: "\n\n") ?? row["note"] as? String ?? ""
            task.created = date(row["createdDate"]) ?? created ?? now
            task.scheduled = date(row["start"])
            task.usesTime = flag(row["useTime"])
            if !task.usesTime { task.scheduled = task.scheduled.map { calendar.startOfDay(for: $0) } }
            task.reminderMinutes = (row["notifies"] as? [Int])?.filter { $0 >= 0 }.min()
            task.tags = (row["tags"] as? [String] ?? []).compactMap { tagNames[$0] }
            task.someday = flag(row["deferred"])
            task.inInbox = flag(row["showInBasket"])
            let rawPriority = number(row["priority"]) ?? 1
            task.priority = rawPriority == 0 ? .high : .normal
            task.trashed = date(row["deleteDate"])
            if flag(row["checked"]) || flag(row["complete"]) {
                task.completed = date(row["journalDate"]) ?? date(row["modificatedDate"]) ?? task.created
            }
            if let generator = row["recurrenceGeneratorId"] as? String, templates[generator] != nil {
                task.seriesID = generator
            }
            tasks.append(task)
        }

        let memberIndices = tasks.indices.reduce(into: [String: [Int]]()) { result, index in
            guard let series = tasks[index].seriesID, tasks[index].status != .trash else { return }
            result[series, default: []].append(index)
        }

        for (id, template) in templates.sorted(by: { $0.key < $1.key }) {
            guard date(template["deleteDate"]) == nil, let raw = template["recurrence"] as? [String: Any] else { continue }
            guard let rule = repeatRule(raw, calendar: calendar) else { unsupported += 1; continue }
            let members = memberIndices[id] ?? []
            let latest = members.max { lhs, rhs in
                (tasks[lhs].scheduled ?? .distantPast, tasks[lhs].id) <
                    (tasks[rhs].scheduled ?? .distantPast, tasks[rhs].id)
            }
            if let latest, tasks[latest].scheduled != nil {
                for index in members where tasks[index].status == .open || index == latest {
                    tasks[index].repeatRule = rule
                }
            } else if let next = date(raw["nextTime"]) ?? date(raw["startTime"]), !rule.paused,
                      rule.remaining.map({ $0 > 0 }) ?? true,
                      rule.until.map({ calendar.startOfDay(for: next) <= calendar.startOfDay(for: $0) }) ?? true {
                var task = PlannerTask(id: id, title: (template["title"] as? String ?? "Повторяющаяся задача"))
                task.seriesID = id
                task.repeatRule = rule
                task.usesTime = flag(template["useTime"])
                task.scheduled = task.usesTime ? next : calendar.startOfDay(for: next)
                task.projectID = (template["projectId"] as? String).flatMap { projectIDs.contains($0) ? $0 : nil }
                task.notes = notesByContainer[id]?.joined(separator: "\n\n") ?? template["note"] as? String ?? ""
                task.reminderMinutes = (raw["notifies"] as? [Int])?.filter { $0 >= 0 }.min()
                tasks.append(task)
            }
        }

        let taskIDs = Set(tasks.map(\.id)).union(templates.keys)
        for (container, content) in notesByContainer.sorted(by: { $0.key < $1.key }) where !taskIDs.contains(container) {
            let combined = content.joined(separator: "\n\n")
            let title = combined.components(separatedBy: .newlines).first ?? "Заметка"
            tasks.append(PlannerTask(id: "imported-note-\(container)", title: String(title.prefix(120)), notes: combined,
                                     projectID: projectIDs.contains(container) ? container : nil, isNote: true))
        }
        return ImportedBackup(snapshot: PlannerSnapshot(tasks: tasks, projects: projects), fromSingularity: true,
                              captured: created, unsupportedRules: unsupported)
    }

    private func repeatRule(_ raw: [String: Any], calendar: Calendar) -> RepeatRule? {
        guard let repeatData = raw["repeat"] as? [String: Any], let kind = repeatData["type"] as? String else { return nil }
        let frequency: Frequency
        switch kind {
        case "EVERYDAY": frequency = .daily
        case "EVERYWEEK": frequency = .weekly
        case "EVERYMONTH": frequency = .monthly
        case "EVERYYEAR": frequency = .yearly
        default: return nil
        }
        var rule = RepeatRule(frequency: frequency)
        rule.interval = max(1, number(repeatData["interval"]) ?? 1)
        if frequency == .weekly, let days = repeatData["days"] as? [Int] {
            rule.weekdays = days.filter { (0...6).contains($0) }.map { $0 + 1 }
        }
        if let ending = raw["ending"] as? [String: Any] {
            switch ending["type"] as? String {
            case "DATE": rule.until = date(ending["date"])
            case "ITERATION":
                if let limit = number(ending["limit"]) { rule.remaining = max(0, limit - (number(ending["iterations"]) ?? 0)) }
            default: break
            }
        }
        rule.onCompletion = flag(raw["onlyOnComplete"])
        rule.paused = flag(raw["paused"])
        rule.fromCompletion = flag(raw["startAfterComplete"])
        rule.anchorDay = date(raw["startTime"]).map { calendar.component(.day, from: $0) }
        return rule
    }

    private func date(_ value: Any?) -> Date? {
        guard let value = value as? String else { return nil }
        return fractionalDate.date(from: value) ?? standardDate.date(from: value)
    }

    private func number(_ value: Any?) -> Int? { (value as? NSNumber)?.intValue }
    private func flag(_ value: Any?) -> Bool { (value as? NSNumber)?.boolValue ?? false }
}
