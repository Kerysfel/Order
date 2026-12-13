import SwiftUI

struct PlannerDateCalendar: View {
    @Binding var day: Date
    let today: Date
    let palette: PlannerPalette
    @PlannerState private var month: Date
    @PlannerState private var hoverDay: Date?
    @FocusState private var focusedDay: Date?
    private let calendar = PlannerCalendar.current
    private let weekdays = ["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс"]

    init(day: Binding<Date>, today: Date, palette: PlannerPalette) {
        _day = day
        self.today = today
        self.palette = palette
        _month = PlannerState(wrappedValue: day.wrappedValue)
    }

    var body: some View {
        let dates = PlannerCalendar.monthDays(containing: month)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text(PlannerCalendar.label(month, template: "month").capitalizedFirst)
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                monthButton(-1)
                monthButton(1)
            }
            .padding(.leading, 3)
            Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                GridRow {
                    ForEach(weekdays, id: \.self) { weekday in
                        Text(weekday)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.muted)
                            .frame(width: 34, height: 19)
                            .accessibilityHidden(true)
                    }
                }
                ForEach(0..<(dates.count / 7), id: \.self) { week in
                    GridRow {
                        ForEach(dates[(week * 7)..<((week + 1) * 7)], id: \.self, content: dayButton)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .onMoveCommand(perform: moveFocus)
            HStack(spacing: 6) {
                shortcut("Сегодня", date: today)
                shortcut("Завтра", date: PlannerCalendar.dayAfter(today))
            }
        }
        .foregroundStyle(palette.text)
        .onChange(of: day) { _, newDay in
            if !calendar.isDate(newDay, equalTo: month, toGranularity: .month) { month = newDay }
        }
    }

    private func monthButton(_ direction: Int) -> some View {
        let label = direction < 0 ? "Предыдущий месяц" : "Следующий месяц"
        return Button {
            let start = calendar.dateInterval(of: .month, for: month)?.start ?? month
            if let next = calendar.date(byAdding: .month, value: direction, to: start) { month = next }
        } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 26, height: 25)
                .background(palette.background, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }

    private func dayButton(_ date: Date) -> some View {
        let selected = calendar.isDate(day, inSameDayAs: date)
        let isToday = calendar.isDate(today, inSameDayAs: date)
        let thisMonth = calendar.isDate(date, equalTo: month, toGranularity: .month)
        let foreground = selected ? palette.background : isToday ? palette.accent : thisMonth ? palette.text : palette.faint
        return Button {
            day = date
        } label: {
            Text(calendar.component(.day, from: date).formatted())
                .font(.system(size: 12, weight: selected || isToday ? .semibold : .medium))
                .monospacedDigit()
                .foregroundStyle(foreground)
                .frame(width: 34, height: 29)
                .background(selected ? palette.accent : hoverDay == date ? palette.accentSoft : .clear,
                            in: RoundedRectangle(cornerRadius: 7))
                .overlay {
                    if isToday && !selected {
                        RoundedRectangle(cornerRadius: 7).strokeBorder(palette.accent.opacity(0.6))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focusedDay, equals: date)
        .onHover { inside in
            if inside { hoverDay = date }
            else if hoverDay == date { hoverDay = nil }
        }
        .accessibilityLabel(PlannerCalendar.label(date, template: "long"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func shortcut(_ title: String, date: Date) -> some View {
        Button {
            month = date
            day = date
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.accent)
                .padding(.horizontal, 8)
                .frame(height: 23)
                .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    private func moveFocus(_ direction: MoveCommandDirection) {
        let offset: Int
        switch direction {
        case .left: offset = -1
        case .right: offset = 1
        case .up: offset = -7
        case .down: offset = 7
        @unknown default: return
        }
        if let next = calendar.date(byAdding: .day, value: offset, to: focusedDay ?? day) {
            if !calendar.isDate(next, equalTo: month, toGranularity: .month) { month = next }
            focusedDay = next
        }
    }
}

struct DateCalendarFooter: View {
    let title: String
    let palette: PlannerPalette
    let apply: () -> Void
    let clear: () -> Void
    let someday: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button("Без даты", action: clear).buttonStyle(.plain)
            Button("Когда-нибудь", action: someday).buttonStyle(.plain)
            Spacer(minLength: 0)
            Button(action: apply) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.background)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(palette.accent, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(palette.muted)
        .controlSize(.small)
    }
}
