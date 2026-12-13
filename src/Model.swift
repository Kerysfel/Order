import Foundation

enum TaskStatus: String, Codable, Hashable {
    case open, completed, trash
}

enum Priority: Int, CaseIterable, Codable, Identifiable, Sendable {
    case normal, medium, high
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .normal: "Обычный"
        case .medium: "Средний"
        case .high: "Высокий"
        }
    }
}

enum Frequency: String, CaseIterable, Codable, Identifiable, Sendable {
    case daily, weekly, monthly, yearly
    var id: String { rawValue }
    var title: String {
        switch self {
        case .daily: "Каждый день"
        case .weekly: "Каждую неделю"
        case .monthly: "Каждый месяц"
        case .yearly: "Каждый год"
        }
    }
    var component: Calendar.Component {
        switch self {
        case .daily: .day
        case .weekly: .weekOfYear
        case .monthly: .month
        case .yearly: .year
        }
    }
}

struct RepeatRule: Codable, Equatable, Hashable, Sendable {
    var frequency: Frequency
    var interval = 1
    var weekdays: [Int] = []
    var until: Date? = nil
    var remaining: Int? = nil
    var onCompletion = true
    var paused = false
    var fromCompletion = false
    var anchorDay: Int? = nil

    var title: String {
        interval == 1 && weekdays.count < 2 && !paused ? frequency.title : "По расписанию"
    }

    func next(after date: Date, relativeTo pivot: Date, calendar: Calendar) -> Date? {
        guard !paused, remaining.map({ $0 > 0 }) ?? true else { return nil }
        let interval = max(1, min(366, interval))
        var current = date
        if fromCompletion {
            let time = calendar.dateComponents([.hour, .minute, .second], from: date)
            current = calendar.date(
                bySettingHour: time.hour ?? 0, minute: time.minute ?? 0,
                second: time.second ?? 0, of: pivot
            ) ?? pivot
        }
        let validWeekdays = Set(weekdays.filter { (1...7).contains($0) })
        let originalDay = anchorDay ?? calendar.component(.day, from: date)
        func advance(_ value: Date) -> Date? {
            if frequency == .weekly, !validWeekdays.isEmpty {
                for offset in 1...7 {
                    guard let next = calendar.date(byAdding: .day, value: offset, to: value) else { continue }
                    guard validWeekdays.contains(calendar.component(.weekday, from: next)) else { continue }
                    let crossesWeek = calendar.dateInterval(of: .weekOfYear, for: next)?.start !=
                        calendar.dateInterval(of: .weekOfYear, for: value)?.start
                    return calendar.date(byAdding: .weekOfYear, value: crossesWeek ? interval - 1 : 0, to: next)
                }
                return nil
            }
            guard [.monthly, .yearly].contains(frequency),
                  let start = calendar.dateInterval(of: .month, for: value)?.start,
                  let target = calendar.date(byAdding: frequency.component, value: interval, to: start),
                  let days = calendar.range(of: .day, in: .month, for: target)
            else { return calendar.date(byAdding: frequency.component, value: interval, to: value) }
            guard let day = calendar.date(byAdding: .day, value: min(originalDay, days.count) - 1, to: target)
            else { return nil }
            let time = calendar.dateComponents([.hour, .minute, .second], from: value)
            return calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0,
                                 second: time.second ?? 0, of: day)
        }

        for _ in 0..<4_000 {
            guard let next = advance(current), next > current else { return nil }
            if let until, calendar.startOfDay(for: next) > calendar.startOfDay(for: until) { return nil }
            if next > pivot { return next }
            current = next
        }
        return nil
    }
}

struct CheckItem: Codable, Equatable, Identifiable, Sendable {
    var id = UUID().uuidString
    var title: String
    var checked = false
}

struct PlannerTask: Codable, Equatable, Identifiable, Sendable {
    var id = UUID().uuidString
    var title: String
    var notes = ""
    var projectID: String? = nil
    var parentID: String? = nil
    var scheduled: Date? = nil
    var usesTime = false
    var reminderMinutes: Int? = nil
    var priority: Priority = .normal
    var tags: [String] = []
    var checklist: [CheckItem] = []
    var someday = false
    var inInbox = false
    var isNote = false
    var created = Date()
    var completed: Date? = nil
    var trashed: Date? = nil
    var repeatRule: RepeatRule? = nil
    var seriesID: String? = nil
    var previousID: String? = nil
    var manualOrders: [String: Int]? = nil

    var status: TaskStatus { trashed != nil ? .trash : (completed != nil ? .completed : .open) }
    var reminderDate: Date? {
        guard usesTime, status == .open, !isNote, !someday, let scheduled, let reminderMinutes else { return nil }
        return scheduled.addingTimeInterval(-Double(reminderMinutes) * 60)
    }

    func successor(after pivot: Date, calendar: Calendar) -> PlannerTask? {
        guard let scheduled, let repeatRule,
              let next = repeatRule.next(after: scheduled, relativeTo: pivot, calendar: calendar)
        else { return nil }
        var copy = self
        copy.id = UUID().uuidString
        copy.completed = nil
        copy.trashed = nil
        copy.created = Date()
        copy.scheduled = next
        copy.seriesID = seriesID ?? id
        copy.previousID = id
        copy.manualOrders = nil
        copy.checklist = checklist.map { CheckItem(title: $0.title) }
        if let remaining = repeatRule.remaining { copy.repeatRule?.remaining = remaining - 1 }
        return copy
    }
}

struct PlannerProject: Codable, Equatable, Identifiable, Sendable {
    var id = UUID().uuidString
    var title: String
    var color = "#7C5CE5"
    var parentID: String? = nil
    var order: Int = 0
    var archived = false
}

struct PlannerSnapshot: Codable, Sendable {
    static let marker = "poryadok-local"
    var format = Self.marker
    var version = 1
    var tasks: [PlannerTask] = []
    var projects: [PlannerProject] = []
}

enum PlannerSection: Hashable, Identifiable {
    case today, tomorrow, inbox, plans, calendar, unassigned, someday, notes, archive, trash, project(String)
    static let main: [Self] = [.today, .tomorrow, .inbox, .plans, .calendar]
    static let other: [Self] = [.unassigned, .someday, .notes, .archive, .trash]
    var id: Self { self }

    var title: String {
        switch self {
        case .today: "Сегодня"
        case .tomorrow: "Завтра"
        case .inbox: "Входящие"
        case .plans: "Планы"
        case .calendar: "Календарь"
        case .unassigned: "Без проекта"
        case .someday: "Когда-нибудь"
        case .notes: "Заметки"
        case .archive: "Архив"
        case .trash: "Корзина"
        case .project: "Проект"
        }
    }

    var icon: String {
        switch self {
        case .today: "sun.max"
        case .tomorrow: "sun.horizon"
        case .inbox: "tray"
        case .plans: "list.bullet.rectangle"
        case .calendar: "calendar"
        case .unassigned: "square.dashed"
        case .someday: "moon.stars"
        case .notes: "note.text"
        case .archive: "archivebox"
        case .trash: "trash"
        case .project: "circle.fill"
        }
    }

    func orderScope(group: String, day: Date) -> String {
        switch self {
        case .tomorrow where group == "tomorrow": return "today" // The planned order follows the tasks into Today.
        case let .project(id): return "project/\(id)/\(group)"
        case .calendar: return "calendar/\(PlannerCalendar.current.startOfDay(for: day).timeIntervalSince1970)"
        default: return group
        }
    }

    func showsCompletedFirst(in group: String) -> Bool {
        self == .today && group == "today"
    }
}

enum TaskSort: String, CaseIterable, Identifiable {
    case manual, date, priority, title, created
    var id: Self { self }
    var title: String {
        switch self {
        case .manual: "Ручной порядок"
        case .date: "По дате"
        case .priority: "По приоритету"
        case .title: "По названию"
        case .created: "Сначала новые"
        }
    }
}

enum TaskBatchAction {
    case complete, reopen, trash, restore, inbox, someday, duplicate, makeNote
    case date(Date?, usesTime: Bool)
    case day(Date)
    case project(String?)
    case priority(Priority)
    case repetition(RepeatRule?)
}

struct TaskGroup: Identifiable {
    var id: String
    var title: String
    var tasks: [PlannerTask]
}

enum PlannerCalendar {
    static var current: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "ru_RU")
        calendar.timeZone = .current
        calendar.firstWeekday = 2
        return calendar
    }

    static func dayAfter(_ date: Date) -> Date {
        let calendar = current
        let start = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
    }

    static func withTime(of time: Date, on day: Date) -> Date {
        let calendar = current
        let start = calendar.startOfDay(for: day)
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        return calendar.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: start) ?? start
    }

    static func monthDays(containing date: Date) -> [Date] {
        let calendar = current
        guard let month = calendar.dateInterval(of: .month, for: date),
              let start = calendar.dateInterval(of: .weekOfYear, for: month.start)?.start,
              let last = calendar.date(byAdding: .day, value: -1, to: month.end),
              let end = calendar.dateInterval(of: .weekOfYear, for: last)?.end,
              let count = calendar.dateComponents([.day], from: start, to: end).day else { return [] }
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    static func label(_ date: Date, template: String) -> String {
        date.formatted(dateFormat(template).locale(Locale(identifier: "ru_RU")))
    }

    private static func dateFormat(_ template: String) -> Date.FormatStyle {
        switch template {
        case "long": return .dateTime.weekday(.wide).day().month(.wide)
        case "month": return .dateTime.month(.wide).year()
        case "time": return .dateTime.hour().minute()
        default: return .dateTime.day().month(.abbreviated).year()
        }
    }
}

extension String {
    var clean: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var searchKey: String {
        folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "ru_RU"))
    }
}
