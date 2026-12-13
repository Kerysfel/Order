import SwiftUI

final class TaskEditorDraft: ObservableObject {
    let id: String
    @Published var task: PlannerTask
    @Published var tags: String
    @Published var addingItem = ""
    @Published var saving = false

    init(_ task: PlannerTask) {
        id = task.id
        self.task = task
        tags = task.tags.joined(separator: ", ")
    }
}

struct TaskEditor: View {
    struct InlineActions {
        let focusRequest: UUID
        let placement: TaskCreationPosition?
        let close: (Bool) -> Void
    }

    @ObservedObject var store: PlannerStore
    private let isNote: Bool
    private let inline: InlineActions?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @AppStorage("plannerAccent") private var accentStyle = PlannerAccent.blue
    @FocusState private var titleFocused: Bool
    @StateObject private var editor: TaskEditorDraft
    @PlannerState private var showRepeatOptions = false
    @PlannerState private var showDateCalendar = false
    @PlannerState private var editorError: String?
    @PlannerState private var panel: InlinePanel?
    private enum InlinePanel { case repetition, classification, checklist }
    private var palette: PlannerPalette { PlannerPalette(dark: scheme == .dark, accentStyle: accentStyle) }

    init(store: PlannerStore, initial: PlannerTask) {
        self.init(store: store, draft: TaskEditorDraft(initial), inline: nil)
    }

    init(store: PlannerStore, draft: TaskEditorDraft, inline: InlineActions?) {
        self.store = store
        isNote = draft.task.isNote
        self.inline = inline
        _editor = StateObject(wrappedValue: draft)
    }

    private var draft: PlannerTask {
        get { editor.task }
        nonmutating set { editor.task = newValue }
    }

    private var exists: Bool { store.index.tasks[editor.id] != nil }
    private var saving: Bool { editor.saving }
    private var heading: String {
        if isNote { return exists ? "Заметка" : "Новая заметка" }
        return exists ? "Задача" : "Новая задача"
    }
    private var readOnly: Bool { draft.status == .trash }

    var body: some View {
        Group {
            if let inline {
                inlineForm(inline)
                    .onExitCommand { if !saving { inline.close(false) } }
                    .task(id: inline.focusRequest) {
                        await Task.yield()
                        if !Task.isCancelled { titleFocused = true }
                    }
            } else {
                sheetForm
            }
        }
        .foregroundStyle(palette.text)
        .onAppear { if inline == nil, !exists { titleFocused = true } }
    }

    private var sheetForm: some View {
        VStack(spacing: 0) {
            HStack {
                Text(heading).font(.system(size: 23, weight: .semibold, design: .rounded))
                Spacer()
                if draft.status == .completed { Label("Завершена", systemImage: "checkmark.circle.fill").foregroundStyle(palette.success) }
                if readOnly { Label("В корзине", systemImage: "trash").foregroundStyle(palette.danger) }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 17)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    TextField("Название", text: $editor.task.title)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 18, weight: .semibold))
                        .focused($titleFocused)
                        .accessibilityLabel("Название")
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Описание").font(.subheadline.weight(.medium))
                        descriptionField(minHeight: isNote ? 165 : 78)
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        Picker("Проект", selection: $editor.task.projectID) { projectChoices }
                        if !isNote { priorityPicker }
                        tagsField
                    }
                    if !isNote {
                        scheduleControls
                        checklist
                    }
                }
                .padding(22)
                .disabled(readOnly || saving)
            }
            if let editorError {
                Text(editorError)
                    .foregroundStyle(palette.danger)
                    .font(.callout)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 9)
            }
            Divider()
            footer
        }
        .frame(width: 538, height: isNote ? 480 : 650)
        .background(palette.background)
    }

    private func inlineForm(_ inline: InlineActions) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                TextField(isNote ? "Новая заметка" : "Новая задача", text: $editor.task.title)
                    .font(.system(size: 17, weight: .semibold))
                    .textFieldStyle(.plain)
                    .focused($titleFocused)
                    .onSubmit(save)
                    .accessibilityLabel(isNote ? "Название заметки" : "Название задачи")
                descriptionField(minHeight: 55, placeholder: "Описание")
                    .frame(height: isNote ? 90 : 55)
                HStack(spacing: 8) {
                    projectMenu
                    if !isNote { dateButton; repeatMenu }
                    Spacer(minLength: 0)
                    Menu {
                        Button(isNote ? "Теги" : "Приоритет и теги") { show(.classification) }
                        if !isNote { Button("Чек-лист") { show(.checklist) } }
                    } label: {
                        Label("Ещё", systemImage: "ellipsis.circle")
                    }
                    .help("Дополнительные параметры")
                }
                .menuStyle(.borderlessButton)
                .fixedSize(horizontal: false, vertical: true)
                if let panel {
                    Divider()
                    inlinePanel(panel)
                }
            }
            .disabled(saving)
            Divider()
            HStack(spacing: 8) {
                if let editorError {
                    Text(editorError).font(.callout).foregroundStyle(palette.danger)
                }
                Spacer()
                Button("Отмена") { inline.close(false) }.disabled(saving)
                Button("Сохранить", action: save)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(draft.title.clean.isEmpty || saving || store.busy)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10).strokeBorder(palette.accent.opacity(0.55), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private func descriptionField(minHeight: CGFloat, placeholder: String? = nil) -> some View {
        TextEditor(text: $editor.task.notes)
            .font(.system(size: 13))
            .scrollContentBackground(.hidden)
            .padding(5)
            .frame(minHeight: minHeight)
            .background((inline == nil ? palette.surface : palette.background), in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6).strokeBorder(palette.border, lineWidth: 1).allowsHitTesting(false)
            }
            .overlay(alignment: .topLeading) {
                if let placeholder, draft.notes.isEmpty {
                    Text(placeholder)
                        .font(.system(size: 13))
                        .foregroundStyle(palette.faint)
                        .padding(.leading, 10)
                        .padding(.top, 5)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel("Описание")
    }

    @ViewBuilder private var projectChoices: some View {
        Text("Без проекта").tag(String?.none)
        ForEach(store.index.sidebarProjects) { project in Text(project.title).tag(Optional(project.id)) }
        if let id = draft.projectID, let archived = store.index.projects[id], archived.archived {
            Text(archived.title + " · Архив").tag(Optional(archived.id))
        }
    }

    private var projectMenu: some View {
        let project = draft.projectID.flatMap { store.index.projects[$0]?.title } ?? "Без проекта"
        return Menu {
            menuChoice("Без проекта", selected: draft.projectID == nil) { draft.projectID = nil }
            ForEach(store.index.sidebarProjects) { project in
                menuChoice(project.title, selected: draft.projectID == project.id) { draft.projectID = project.id }
            }
        } label: {
            Label(project, systemImage: "folder").lineLimit(1)
        }
        .frame(maxWidth: 160, alignment: .leading)
        .help("Выбрать проект")
        .accessibilityLabel("Проект: " + project)
    }

    private var dateButton: some View {
        let date = draft.scheduled.map { date in
            let calendar = PlannerCalendar.current
            let day = calendar.isDate(date, inSameDayAs: store.today) ? "Сегодня" :
                calendar.isDate(date, inSameDayAs: store.tomorrow) ? "Завтра" : PlannerCalendar.label(date, template: "date")
            return draft.usesTime ? day + " · " + PlannerCalendar.label(date, template: "time") : day
        } ?? (draft.someday ? "Когда-нибудь" : "Без даты")
        return Button {
            showDateCalendar.toggle()
        } label: {
            Label(date, systemImage: "calendar").lineLimit(1)
        }
        .buttonStyle(.borderless)
        .help("Выбрать дату")
        .accessibilityLabel("Дата: " + date)
        .popover(isPresented: $showDateCalendar, arrowEdge: .top) {
            draftDateCalendar
        }
    }

    private var draftDateCalendar: some View {
        VStack(alignment: .leading, spacing: 10) {
            PlannerDateCalendar(day: Binding(get: { draft.scheduled ?? store.today }, set: { setDay($0) }),
                                today: store.today, palette: palette)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Указать время", isOn: Binding(get: { draft.usesTime }, set: { usesTime in
                    if usesTime, draft.scheduled == nil { setDay(store.today) }
                    draft.usesTime = usesTime
                    if !usesTime { draft.reminderMinutes = nil }
                }))
                if draft.usesTime { timeControls(scheduleDate) }
            }
            .font(.system(size: 12))
            .controlSize(.small)
            DateCalendarFooter(title: "Готово", palette: palette, apply: { showDateCalendar = false },
                               clear: { setDay(nil); showDateCalendar = false }, someday: {
                setDay(nil)
                draft.someday = true
                showDateCalendar = false
            })
        }
        .padding(14)
        .frame(width: 284)
        .background(palette.surface)
        .foregroundStyle(palette.text)
        .onExitCommand { showDateCalendar = false }
    }

    private var repeatMenu: some View {
        Menu {
            menuChoice("Без повтора", selected: draft.repeatRule == nil) { setFrequency(nil) }
            ForEach(Frequency.allCases) { frequency in
                menuChoice(frequency.title, selected: draft.repeatRule?.frequency == frequency) { setFrequency(frequency) }
            }
            Divider()
            Button("Параметры повтора…") { show(.repetition) }
        } label: {
            Label(draft.repeatRule?.title ?? "Повтор", systemImage: "repeat").lineLimit(1)
        }
        .help("Настроить повтор")
        .accessibilityLabel(draft.repeatRule.map { "Повтор: " + $0.title } ?? "Повтор")
    }

    private func menuChoice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if selected { Label(title, systemImage: "checkmark") }
            else { Text(title) }
        }
    }

    private func show(_ requested: InlinePanel) {
        panel = panel == requested ? nil : requested
    }

    @ViewBuilder private func inlinePanel(_ panel: InlinePanel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch panel {
            case .repetition:
                Picker("Повтор", selection: repeatFrequency) { repeatChoices }
                if draft.repeatRule != nil { repeatOptions }
            case .classification:
                if !isNote { priorityPicker }
                tagsField
            case .checklist:
                checklist
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var scheduleControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Расписание").font(.headline)
            dateControls
            if draft.scheduled != nil {
                Picker("Повтор", selection: repeatFrequency) { repeatChoices }
                if draft.repeatRule != nil {
                    DisclosureGroup("Параметры повтора", isExpanded: $showRepeatOptions) {
                        repeatOptions.padding(.top, 8)
                    }
                }
            }
        }
    }

    @ViewBuilder private var dateControls: some View {
        Toggle("Назначить дату", isOn: Binding(get: { draft.scheduled != nil }, set: {
            draft.scheduled = $0 ? store.today : nil
            if $0 { draft.someday = false }
        }))
        if draft.scheduled != nil {
            DatePicker("Дата", selection: scheduleDate, displayedComponents: [.date])
            Toggle("Указать время", isOn: $editor.task.usesTime)
            if draft.usesTime { timeControls(scheduleDate) }
        } else {
            Toggle("Когда-нибудь", isOn: $editor.task.someday)
        }
    }

    private var scheduleDate: Binding<Date> {
        Binding(get: { draft.scheduled ?? store.today }, set: { draft.scheduled = $0 })
    }

    @ViewBuilder private func timeControls(_ date: Binding<Date>) -> some View {
        DatePicker("Время", selection: date, displayedComponents: [.hourAndMinute])
        Picker("Напомнить", selection: $editor.task.reminderMinutes) {
            Text("Без напоминания").tag(Int?.none)
            Text("В момент начала").tag(Optional(0))
            Text("За 5 минут").tag(Optional(5))
            Text("За 15 минут").tag(Optional(15))
            Text("За 30 минут").tag(Optional(30))
            Text("За час").tag(Optional(60))
            Text("За день").tag(Optional(1440))
            if let value = draft.reminderMinutes, ![0, 5, 15, 30, 60, 1440].contains(value) {
                Text("За \(value) мин").tag(Optional(value))
            }
        }
    }

    private func setDay(_ day: Date?) {
        guard let day else {
            draft.scheduled = nil
            draft.someday = false
            draft.usesTime = false
            draft.reminderMinutes = nil
            draft.repeatRule = nil
            return
        }
        if draft.usesTime, let date = draft.scheduled {
            draft.scheduled = PlannerCalendar.withTime(of: date, on: day)
        } else {
            draft.scheduled = day
        }
        draft.someday = false
    }

    @ViewBuilder private var repeatChoices: some View {
        Text("Без повтора").tag(Frequency?.none)
        ForEach(Frequency.allCases) { Text($0.title).tag(Optional($0)) }
    }

    private var repeatOptions: some View {
        VStack(alignment: .leading, spacing: 8) {
            Stepper("Интервал: \(draft.repeatRule?.interval ?? 1)",
                    value: ruleBinding(\.interval, fallback: 1), in: 1...366)
            Toggle("После завершения предыдущей задачи", isOn: ruleBinding(\.onCompletion, fallback: true))
            Toggle("Приостановить повтор", isOn: ruleBinding(\.paused, fallback: false))
            if draft.repeatRule?.frequency == .weekly {
                HStack(spacing: 6) {
                    ForEach(Array(zip([2, 3, 4, 5, 6, 7, 1], ["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс"])), id: \.0) { day, name in
                        Toggle(name, isOn: weekday(day)).toggleStyle(.button).controlSize(.small)
                    }
                }
            }
            if let until = draft.repeatRule?.until {
                Text("До " + PlannerCalendar.label(until, template: "date")).foregroundStyle(.secondary)
            }
            if let remaining = draft.repeatRule?.remaining {
                Text("Осталось повторов: \(remaining)").foregroundStyle(.secondary)
            }
        }
    }

    private var priorityPicker: some View {
        Picker("Приоритет", selection: $editor.task.priority) {
            ForEach(Priority.allCases) { Text($0.title).tag($0) }
        }
    }

    private var tagsField: some View {
        TextField("Теги через запятую", text: $editor.tags)
            .textFieldStyle(.roundedBorder)
            .accessibilityLabel("Теги через запятую")
    }

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Чек-лист").font(.headline)
            ForEach($editor.task.checklist) { $item in
                HStack {
                    Toggle("Отметить пункт", isOn: $item.checked).labelsHidden()
                    TextField("Пункт", text: $item.title).textFieldStyle(.roundedBorder)
                    Button {
                        draft.checklist.removeAll { $0.id == item.id }
                    } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.plain).help("Удалить пункт")
                    .accessibilityLabel("Удалить пункт")
                }
            }
            HStack {
                TextField("Новый пункт", text: $editor.addingItem)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addItem)
                Button(action: addItem) { Image(systemName: "plus") }
                    .help("Добавить пункт")
                    .accessibilityLabel("Добавить пункт")
                    .disabled(editor.addingItem.clean.isEmpty)
            }
        }
    }

    private var footer: some View {
        HStack {
            if exists && !readOnly {
                Button(role: .destructive) {
                    Task {
                        await store.trash(draft.id)
                        if store.index.tasks[draft.id]?.status == .trash { dismiss() }
                    }
                } label: { Label("В корзину", systemImage: "trash") }
                .disabled(store.busy)
            }
            Spacer()
            Button(readOnly ? "Закрыть" : "Отмена") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .disabled(saving)
            if readOnly {
                Button("Восстановить") {
                    Task {
                        await store.trash(draft.id, restore: true)
                        if store.index.tasks[draft.id]?.status != .trash { dismiss() }
                    }
                }.keyboardShortcut(.defaultAction).disabled(store.busy)
            } else {
                Button("Сохранить", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.title.clean.isEmpty || saving || store.busy)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
    }

    private var repeatFrequency: Binding<Frequency?> {
        Binding(get: { draft.repeatRule?.frequency }, set: setFrequency)
    }

    private func setFrequency(_ frequency: Frequency?) {
        if let frequency {
            if draft.scheduled == nil { setDay(store.today) }
            if draft.repeatRule?.frequency != frequency { draft.repeatRule = RepeatRule(frequency: frequency) }
        } else {
            draft.repeatRule = nil
        }
    }

    private func ruleBinding<Value>(_ key: WritableKeyPath<RepeatRule, Value>, fallback: Value) -> Binding<Value> {
        Binding(get: { draft.repeatRule?[keyPath: key] ?? fallback },
                set: { draft.repeatRule?[keyPath: key] = $0 })
    }

    private func weekday(_ day: Int) -> Binding<Bool> {
        Binding(get: { draft.repeatRule?.weekdays.contains(day) ?? false }, set: { enabled in
            if enabled { draft.repeatRule?.weekdays.append(day) }
            else { draft.repeatRule?.weekdays.removeAll { $0 == day } }
        })
    }

    private func addItem() {
        let title = editor.addingItem.clean
        guard !title.isEmpty else { return }
        draft.checklist.append(CheckItem(title: title))
        editor.addingItem = ""
    }

    private func save() {
        guard !draft.title.clean.isEmpty, !saving, !store.busy else { return }
        addItem()
        var seen = Set<String>()
        draft.tags = editor.tags.split(separator: ",").map { String($0).clean }.filter {
            !$0.isEmpty && seen.insert($0.searchKey).inserted
        }
        editor.saving = true
        editorError = nil
        Task {
            if await store.save(draft, placement: inline?.placement) {
                if let inline { inline.close(true) } else { dismiss() }
            } else {
                editorError = store.error ?? "Не удалось сохранить задачу."
            }
            editor.saving = false
        }
    }
}

struct ProjectEditor: View {
    @ObservedObject var store: PlannerStore
    @Environment(\.dismiss) private var dismiss
    @PlannerState private var draft: PlannerProject
    private let colors = ["#7C5CE5", "#B46FB0", "#D86C6B", "#D28652", "#C29D38", "#6F9B68", "#4C9B94", "#6398C5"]

    init(store: PlannerStore, initial: PlannerProject) {
        self.store = store
        _draft = State(initialValue: initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(store.index.projects[draft.id] == nil ? "Новый проект" : "Проект").font(.title2.bold())
            TextField("Название проекта", text: $draft.title).textFieldStyle(.roundedBorder)
            HStack(spacing: 10) {
                ForEach(Array(zip(colors, ["Фиолетовый", "Сиреневый", "Красный", "Оранжевый", "Жёлтый", "Зелёный", "Бирюзовый", "Синий"])), id: \.0) { color, name in
                    Button { draft.color = color } label: {
                        Circle().fill(Color(hex: color)).frame(width: 23, height: 23)
                            .overlay {
                                if draft.color == color {
                                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(draft.color == color ? .isSelected : [])
                }
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Сохранить") {
                    Task { if await store.saveProject(draft) { dismiss() } }
                }.keyboardShortcut(.defaultAction).disabled(draft.title.clean.isEmpty || store.busy)
            }
        }
        .padding(22)
        .frame(width: 365)
    }
}
