import SwiftUI

struct TaskQuickEdit: Identifiable {
    let id = UUID()
    let ids: Set<String>
    let today: Date
    let date: Date
    let usesTime: Bool
    let rule: RepeatRule?

    init(ids: Set<String>, tasks: [PlannerTask], today: Date) {
        self.ids = ids
        self.today = today
        let single = tasks.count == 1 ? tasks.first : nil
        date = single?.scheduled ?? today
        usesTime = single?.usesTime ?? false
        rule = single?.repeatRule
    }
}

struct TaskDateEditor: View {
    let request: TaskQuickEdit
    let palette: PlannerPalette
    let save: (TaskBatchAction) -> Void
    @Environment(\.dismiss) private var dismiss
    @PlannerState private var day: Date
    @PlannerState private var time: Date
    @PlannerState private var timeMode: TimeMode
    private enum TimeMode: Hashable { case preserve, allDay, specific }

    init(request: TaskQuickEdit, palette: PlannerPalette, save: @escaping (TaskBatchAction) -> Void) {
        self.request = request
        self.palette = palette
        self.save = save
        _day = PlannerState(wrappedValue: PlannerCalendar.current.startOfDay(for: request.date))
        _time = PlannerState(wrappedValue: request.date)
        _timeMode = PlannerState(wrappedValue: request.ids.count > 1 ? .preserve :
            (request.usesTime ? .specific : .allDay))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PlannerDateCalendar(day: $day, today: request.today, palette: palette)
            Divider()
            HStack(spacing: 8) {
                if request.ids.count > 1 {
                    Picker("Время", selection: $timeMode) {
                        Text("Как в задачах").tag(TimeMode.preserve)
                        Text("Без времени").tag(TimeMode.allDay)
                        Text("Указать время").tag(TimeMode.specific)
                    }
                } else {
                    Toggle("Указать время", isOn: Binding(get: { timeMode == .specific }, set: {
                        timeMode = $0 ? .specific : .allDay
                    }))
                }
                Spacer(minLength: 0)
                if timeMode == .specific {
                    DatePicker("Время", selection: $time, displayedComponents: .hourAndMinute).labelsHidden()
                }
            }
            .font(.system(size: 12))
            .controlSize(.small)
            DateCalendarFooter(title: "Применить", palette: palette,
                               apply: { finish(action) },
                               clear: { finish(.date(nil, usesTime: false)) },
                               someday: { finish(.someday) })
        }
        .padding(14)
        .frame(width: 284)
        .background(palette.surface)
        .foregroundStyle(palette.text)
        .onExitCommand { dismiss() }
    }

    private func finish(_ action: TaskBatchAction) {
        dismiss()
        save(action)
    }

    private var action: TaskBatchAction {
        switch timeMode {
        case .preserve: return .day(day)
        case .allDay: return .date(day, usesTime: false)
        case .specific: return .date(PlannerCalendar.withTime(of: time, on: day), usesTime: true)
        }
    }
}

struct TaskRepeatEditor: View {
    let request: TaskQuickEdit
    let save: (TaskBatchAction) -> Void
    @Environment(\.dismiss) private var dismiss
    @PlannerState private var frequency: Frequency?
    @PlannerState private var interval: Int
    @PlannerState private var onCompletion: Bool

    init(request: TaskQuickEdit, save: @escaping (TaskBatchAction) -> Void) {
        self.request = request
        self.save = save
        _frequency = PlannerState(wrappedValue: request.rule?.frequency)
        _interval = PlannerState(wrappedValue: request.rule?.interval ?? 1)
        _onCompletion = PlannerState(wrappedValue: request.rule?.onCompletion ?? true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Повтор задач").font(.title2.bold())
            if request.ids.count > 1 {
                Text("Выбрано задач: \(request.ids.count)").foregroundStyle(.secondary)
            }
            Picker("Повтор", selection: $frequency) {
                Text("Без повтора").tag(Frequency?.none)
                ForEach(Frequency.allCases) { Text($0.title).tag(Optional($0)) }
            }
            if frequency != nil {
                Stepper("Интервал: \(interval)", value: $interval, in: 1...366)
                Toggle("После завершения предыдущей задачи", isOn: $onCompletion)
                Text("Задачи без даты начнут повторяться с сегодняшнего дня.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Применить") {
                    save(action)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 414)
    }

    private var action: TaskBatchAction {
        guard let frequency else { return .repetition(nil) }
        var rule = RepeatRule(frequency: frequency)
        if let existing = request.rule, existing.frequency == frequency { rule = existing }
        rule.interval = interval
        rule.onCompletion = onCompletion
        return .repetition(rule)
    }
}
