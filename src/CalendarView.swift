import SwiftUI

enum CalendarMode: String, CaseIterable, Identifiable {
    case month, week, day
    var id: Self { self }
    var title: String {
        switch self {
        case .month: "Месяц"
        case .week: "Неделя"
        case .day: "День"
        }
    }
    var component: Calendar.Component {
        switch self {
        case .month: .month
        case .week: .weekOfYear
        case .day: .day
        }
    }
}

struct PlannerCalendarView: View {
    let index: PlannerIndex
    let today: Date
    let palette: PlannerPalette
    @Binding var selected: Date
    let moveTasks: (TaskDrag, Date) -> Void
    @PlannerState private var mode: CalendarMode = .month
    private let calendar = PlannerCalendar.current
    private let weekdays = ["ПН", "ВТ", "СР", "ЧТ", "ПТ", "СБ", "ВС"]

    private var displayed: [Date] {
        switch mode {
        case .day: return [selected]
        case .week:
            let start = calendar.dateInterval(of: .weekOfYear, for: selected)?.start ?? selected
            return offsets(from: start, count: 7)
        case .month:
            return PlannerCalendar.monthDays(containing: selected)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(PlannerCalendar.label(selected, template: mode == .day ? "long" : "month").capitalizedFirst)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(palette.text)
                Spacer(minLength: 4)
                Picker("Период", selection: $mode) {
                    ForEach(CalendarMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 200)
                Button("Сегодня") { selected = today }
                    .buttonStyle(.bordered)
                IconControl(icon: "chevron.left", label: "Предыдущий период", palette: palette) { step(-1) }
                IconControl(icon: "chevron.right", label: "Следующий период", palette: palette) { step(1) }
            }
            if mode != .day {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 7), spacing: 5) {
                    ForEach(weekdays, id: \.self) { day in
                        Text(day).font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(palette.faint)
                            .padding(.bottom, 4)
                    }
                    ForEach(displayed, id: \.self, content: dayCell)
                }
            } else {
                Label(PlannerCalendar.label(selected, template: "date"), systemImage: "calendar")
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                    .padding(.horizontal, 8)
                    .modifier(TaskDropHighlight(palette: palette, destination: drop(on: selected)))
            }
        }
        .padding(16)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(palette.border, lineWidth: 1) }
    }

    private func dayCell(_ date: Date) -> some View {
        let count = index.byDay[date]?.count ?? 0
        let isSelected = calendar.isDate(date, inSameDayAs: selected)
        let isToday = calendar.isDate(date, inSameDayAs: today)
        let inMonth = mode != .month || calendar.isDate(date, equalTo: selected, toGranularity: .month)
        return Button {
            selected = date
        } label: {
            HStack(spacing: 3) {
                Text(calendar.component(.day, from: date).formatted())
                    .font(.system(size: 13, weight: isToday || isSelected ? .semibold : .regular))
                    .foregroundStyle(isToday ? palette.accent : inMonth ? palette.text : palette.faint)
                Spacer(minLength: 0)
                if count > 0 {
                    Text(count.formatted())
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(palette.accent)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: mode == .week ? 54 : 31)
            .background(isSelected ? palette.accentSoft : palette.background.opacity(0.7),
                        in: RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(isSelected ? palette.accent : .clear, lineWidth: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(PlannerCalendar.label(date, template: "long") + ", задач: \(count)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .modifier(TaskDropHighlight(palette: palette, destination: drop(on: date)))
    }

    private func drop(on date: Date) -> TaskDropDestination {
        TaskDropDestination(title: "На " + PlannerCalendar.label(date, template: "date"), requiresSchedule: true) {
            moveTasks($0, date)
        }
    }

    private func offsets(from date: Date, count: Int) -> [Date] {
        (0..<max(0, count)).compactMap { calendar.date(byAdding: .day, value: $0, to: date) }
    }

    private func step(_ step: Int) {
        if let date = calendar.date(byAdding: mode.component, value: step, to: selected) { selected = date }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
