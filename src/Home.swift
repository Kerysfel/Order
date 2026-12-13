import Combine
import SwiftUI
import UniformTypeIdentifiers

enum PlannerCommand: String {
    case new, details, project, search, importLocal, importFile, export, today, tomorrow, calendar
    static let event = Notification.Name("Poryadok.Command")

    func send() { NotificationCenter.default.post(name: Self.event, object: self) }
}

struct PlannerHome: View {
    @ObservedObject var store: PlannerStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("plannerTheme") private var theme = "system"
    @AppStorage("plannerAccent") private var accentStyle = PlannerAccent.blue
    @PlannerState private var section: PlannerSection = .today
    @PlannerState private var selectionDate = PlannerCalendar.current.startOfDay(for: Date())
    @PlannerState private var query = ""
    @PlannerState private var quickTitle = ""
    @PlannerState private var tag: String?
    @AppStorage("plannerTaskSort") private var sort = TaskSort.manual
    @PlannerState private var taskEditor: PlannerTask?
    @PlannerState private var composer: Composer?
    @PlannerState private var projectEditor: PlannerProject?
    @PlannerState private var limits: [String: Int] = [:]
    @PlannerState private var settings = false
    @PlannerState private var selectedTaskIDs: Set<String> = []
    @PlannerState private var selectionAnchor: String?
    @PlannerState private var quickEdit: TaskQuickEdit?
    @PlannerState private var datePopover: DatePopover?
    @FocusState private var focus: Focus?
    private enum Focus { case search, quick }
    private enum WorkspaceScrollTarget { case top, composer }
    private enum DateAnchor: Equatable { case task(String), selection }
    private struct DatePopover {
        let anchor: DateAnchor
        let request: TaskQuickEdit
    }
    private struct Composer {
        let draft: TaskEditorDraft
        let section: PlannerSection
        let afterID: String?
        let placement: TaskCreationPosition?
        var focusRequest = UUID()
    }
    private let initialRowsPerGroup = 32
    private let ticker = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    private var palette: PlannerPalette { PlannerPalette(dark: scheme == .dark, accentStyle: accentStyle) }
    private var hasQuery: Bool { !query.clean.isEmpty }
    private var project: PlannerProject? {
        guard case let .project(id) = section else { return nil }
        return store.index.projects[id]
    }
    private var title: String { hasQuery ? "Поиск" : project?.title ?? section.title }
    private var available: Bool { !store.loading && !store.loadFailed }
    private var canCreate: Bool { available && section != .archive && section != .trash && !hasQuery }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 213)
            Rectangle().fill(palette.border).frame(width: 1)
            VStack(spacing: 0) {
                toolbar
                Rectangle().fill(palette.border).frame(height: 1)
                if let activity = store.importActivity { importStatus(activity) }
                workspace
                if !selectedTaskIDs.isEmpty { selectionBar }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.background)
        }
        .background(palette.nav)
        .overlay {
            TaskDragOverlay().allowsHitTesting(false)
        }
        .frame(minWidth: 790, minHeight: 610)
        .preferredColorScheme(theme == "dark" ? .dark : theme == "light" ? .light : nil)
        .tint(palette.accent)
        .task { await openStore() }
        .onReceive(ticker) { _ in store.tick() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in store.tick() }
        .onReceive(NotificationCenter.default.publisher(for: PlannerCommand.event)) {
            if let command = $0.object as? PlannerCommand { handle(command) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, available {
                store.tick()
                Task { await store.refreshReminders() }
            }
        }
        .onChange(of: query) { _, _ in limits = [:]; clearSelection() }
        .onChange(of: tag) { _, _ in limits = [:]; clearSelection() }
        .onChange(of: selectionDate) { _, _ in clearSelection() }
        .onChange(of: store.today) { _, _ in pruneSelection() }
        .sheet(item: $taskEditor) { draft in
            TaskEditor(store: store, initial: draft)
        }
        .sheet(item: $projectEditor) { project in
            ProjectEditor(store: store, initial: project)
        }
        .sheet(item: $quickEdit) { request in
            TaskRepeatEditor(request: request) { run($0, on: request.ids) }
        }
        .sheet(isPresented: $settings) { settingsSheet }
        .sheet(item: $store.pendingImport) { plan in importPreview(plan) }
        .alert("Порядок", isPresented: Binding(get: { store.error != nil || store.message != nil }, set: {
            if !$0 { store.error = nil; store.message = nil }
        })) {
            Button("OK") { store.error = nil; store.message = nil }
        } message: { Text(store.error ?? store.message ?? "") }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                BrandMark(palette: palette)
                Text("Порядок")
                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                    .tracking(-0.45)
                    .foregroundStyle(palette.text)
            }
            .padding(.leading, 17)
            .padding(.top, 42)
            .padding(.bottom, 28)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    sidebarLabel("ПЛАНИРОВАНИЕ")
                    ForEach(PlannerSection.main) { destination in
                        navRow(destination, label: destination.title, icon: destination.icon, count: count(for: destination))
                    }
                    HStack {
                        Text("ПРОЕКТЫ").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1.05)
                        Spacer()
                        Button { handle(.project) } label: { Image(systemName: "plus").font(.system(size: 12, weight: .semibold)) }
                            .buttonStyle(.plain)
                            .help("Новый проект")
                            .accessibilityLabel("Новый проект")
                            .disabled(!available)
                    }
                    .foregroundStyle(palette.faint)
                    .padding(.horizontal, 10)
                    .padding(.top, 22)
                    .padding(.bottom, 6)
                    ForEach(store.index.sidebarProjects) { project in
                        navRow(.project(project.id), label: project.title, icon: "circle.fill",
                               count: nil, color: palette.project(project.color), indent: project.parentID != nil)
                    }
                    sidebarLabel("ХРАНИЛИЩЕ").padding(.top, 22)
                    ForEach(PlannerSection.other) { destination in
                        navRow(destination, label: destination.title, icon: destination.icon)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
            }
            Rectangle().fill(palette.border).frame(height: 1).padding(.horizontal, 15)
            HStack {
                Button { settings = true } label: {
                    Label("Настройки", systemImage: "gearshape")
                        .foregroundStyle(palette.muted)
                        .font(.system(size: 12, weight: .medium))
                }.buttonStyle(.plain)
                Spacer()
                Menu {
                    Button("Найти копию SingularityApp…") { handle(.importLocal) }
                    Button("Выбрать резервную копию…") { handle(.importFile) }
                    Divider()
                    Button("Сохранить резервную копию…") { handle(.export) }
                } label: {
                    Image(systemName: "externaldrive").foregroundStyle(palette.muted)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Резервные копии")
                .accessibilityLabel("Резервные копии")
                .disabled(!available || store.busy)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .background(palette.nav)
    }

    private func sidebarLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .tracking(1.05)
            .foregroundStyle(palette.faint)
            .padding(.leading, 10)
            .padding(.bottom, 6)
    }

    private func count(for destination: PlannerSection) -> Int? {
        switch destination {
        case .today: store.index.today.count + store.index.overdue.count
        case .tomorrow: store.index.byDay[store.tomorrow]?.count ?? 0
        case .inbox: store.index.inbox.count
        default: nil
        }
    }

    private func navRow(_ destination: PlannerSection, label: String, icon: String, count: Int? = nil,
                        color: Color? = nil, indent: Bool = false) -> some View {
        let active = section == destination && !hasQuery
        return Button {
            navigate(destination)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: color == nil ? 13 : 7, weight: .medium))
                    .foregroundStyle(color ?? (active ? palette.accent : palette.faint))
                    .frame(width: 16)
                    .accessibilityHidden(true)
                Text(label)
                    .font(.system(size: 13, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? palette.accent : palette.text)
                    .lineLimit(1)
                Spacer(minLength: 3)
                if let count, count > 0 {
                    Text(count.formatted())
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(active ? palette.accent : palette.faint)
                }
            }
            .padding(.leading, indent ? 19 : 9)
            .padding(.trailing, 10)
            .frame(height: 31)
            .background(active ? palette.accentSoft : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue(count.map { "Задач: \($0)" } ?? "")
        .accessibilityAddTraits(active ? .isSelected : [])
        .modifier(TaskDropHighlight(palette: palette, destination: sidebarDrop(destination, label: label)))
    }

    private var toolbar: some View {
        HStack(spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.faint)
                TextField("Поиск по задачам и заметкам", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($focus, equals: .search)
                    .onExitCommand { query = ""; focus = nil }
                    .accessibilityLabel("Поиск по задачам и заметкам")
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(palette.faint) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Очистить поиск")
                } else {
                    Text("⌘F").font(.system(size: 10, design: .monospaced)).foregroundStyle(palette.faint)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 10)
            .frame(width: 267, height: 31)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(palette.border, lineWidth: 1) }
            Spacer(minLength: 6)
            if store.busy && store.importActivity == nil {
                ProgressView().controlSize(.small).accessibilityLabel("Обработка данных")
            }
            Menu {
                Picker("Сортировка", selection: $sort) {
                    ForEach(TaskSort.allCases) { mode in Text(mode.title).tag(mode) }
                }
                if !store.index.tags.isEmpty {
                    Divider()
                    Picker("Тег", selection: $tag) {
                        Text("Все теги").tag(String?.none)
                        ForEach(store.index.tags, id: \.self) { Text($0).tag(Optional($0)) }
                    }
                }
            } label: {
                Label("Сортировка и фильтры", systemImage: tag == nil ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(palette.text)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 31, height: 30)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(palette.border, lineWidth: 1).allowsHitTesting(false) }
            .help("Сортировка и фильтры")
            Button { handle(.details) } label: {
                Label(section == .notes ? "Новая заметка" : "Новая задача", systemImage: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!available || store.busy)
        }
        .padding(.horizontal, 24)
        .frame(height: 60)
    }

    @ViewBuilder private var workspace: some View {
        if store.loading {
            ProgressView("Открываю локальную базу…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.loadFailed {
            VStack(spacing: 12) {
                Text("База данных недоступна").font(.title2)
                Button("Попробовать снова") { Task { await openStore() } }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: 1).id(WorkspaceScrollTarget.top).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 16) {
                            pageHeader
                            if !hasQuery && section == .today { dayOverview }
                            if !hasQuery && section == .calendar {
                                PlannerCalendarView(index: store.index, today: store.today, palette: palette, selected: $selectionDate) {
                                    run(.day($1), on: $0.ids)
                                }
                            }
                            if !hasQuery && section == .archive { archivedProjects }
                            if canCreate { quickEntry }
                            taskGroups
                        }
                        .padding(.horizontal, 27)
                        .padding(.top, 23)
                        .padding(.bottom, 24)
                        .frame(maxWidth: 1140)
                        .frame(maxWidth: .infinity)
                    }
                }
                .onChange(of: section) { _, _ in
                    scroll.scrollTo(WorkspaceScrollTarget.top, anchor: .top)
                }
                .onChange(of: composer?.focusRequest) { _, request in
                    if request != nil { scroll.scrollTo(WorkspaceScrollTarget.composer) }
                }
            }
        }
    }

    private var pageHeader: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 5) {
                if !hasQuery && (section == .today || section == .tomorrow) {
                    let date = section == .today ? store.today : store.tomorrow
                    Text(PlannerCalendar.label(date, template: "long").capitalizedFirst)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.muted)
                } else if hasQuery {
                    Text("Все задачи, заметки и архив")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.muted)
                }
                Text(title)
                    .font(.system(size: 38, weight: .semibold, design: .rounded))
                    .tracking(-1.3)
                    .foregroundStyle(palette.text)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer()
            if let project, !hasQuery {
                if !project.archived {
                    Menu {
                        Button("Редактировать проект…") { projectEditor = project }
                        Button("Переместить в архив") {
                            Task {
                                if await store.setProjectArchived(project.id, true) { navigate(.archive) }
                            }
                        }
                    } label: {
                        Label("Действия проекта", systemImage: "ellipsis.circle")
                            .labelStyle(.iconOnly).foregroundStyle(palette.muted)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
            }
        }
    }

    private var dayOverview: some View {
        let active = store.index.today.count
        let overdue = store.index.overdue.count
        let completed = store.index.completedToday.count
        let total = active + completed
        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(total == 0 ? "День свободен" : active == 0 ? "План выполнен" : "Прогресс дня")
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .foregroundStyle(palette.text)
                    Text(total == 0 ? "Можно запланировать новую задачу." : "Выполнено \(completed) из \(total)")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.muted)
                }
                Spacer()
                if overdue > 0 {
                    Label("Просрочено: \(overdue)", systemImage: "clock")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.danger)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(palette.surface.opacity(0.65), in: Capsule())
                }
            }
            if total > 0 {
                ProgressView(value: Double(completed), total: Double(total))
                    .progressViewStyle(.linear)
                    .tint(palette.accent)
                    .accessibilityLabel("Прогресс дня")
            }
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.hero, in: RoundedRectangle(cornerRadius: 13))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(palette.border, lineWidth: 1) }
    }

    private var quickEntry: some View {
        HStack(spacing: 11) {
            Image(systemName: section == .notes ? "note.text" : "plus")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.accent)
            TextField(section == .notes ? "Быстрая заметка" : "Быстро добавить задачу", text: $quickTitle)
                .font(.system(size: 13))
                .textFieldStyle(.plain)
                .focused($focus, equals: .quick)
                .onSubmit(addQuick)
                .accessibilityLabel(section == .notes ? "Текст быстрой заметки" : "Название быстрой задачи")
            if !quickTitle.clean.isEmpty {
                Button("Добавить", action: addQuick)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .disabled(store.busy)
            }
        }
        .padding(.horizontal, 13)
        .frame(height: 42)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(focus == .quick ? palette.accent : palette.border, lineWidth: 1) }
    }

    private var displayedGroups: [TaskGroup] {
        store.index.groups(section: section, search: query, tag: tag,
                           sort: sort, selectedDay: selectionDate, anchor: store.today)
    }

    private func visibleIDs(_ groups: [TaskGroup]) -> [String] {
        groups.flatMap { $0.tasks.prefix(limits[$0.id] ?? initialRowsPerGroup).map(\.id) }
    }

    private var taskGroups: some View {
        let groups = displayedGroups
        let visible = visibleIDs(groups)
        let anchor: String? = composer.flatMap { composer in
            if composer.section == section, let afterID = composer.afterID, visible.contains(afterID) { return afterID }
            return nil
        }
        return VStack(alignment: .leading, spacing: 16) {
            if let composer, anchor == nil { inlineEditor(composer) }
            if groups.isEmpty {
                if composer == nil { emptyState }
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(groups) { group in
                        let scope = section.orderScope(group: group.id, day: selectionDate)
                        let limit = limits[group.id] ?? initialRowsPerGroup
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text(group.title)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(group.id == "late" ? palette.danger : palette.text)
                                    .accessibilityAddTraits(.isHeader)
                                Text(group.tasks.count.formatted())
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundStyle(palette.faint)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 3)
                            .modifier(TaskDropSectionBoundary(scope: scope))
                            .padding(.bottom, 10)

                            ForEach(Array(group.tasks.prefix(limit).enumerated()), id: \.element.id) { position, task in
                                taskRow(task, position: position, in: group, visible: visible)
                                if let composer, task.id == anchor { inlineEditor(composer) }
                            }
                            if group.tasks.count > limit {
                                Button("Показать ещё") { limits[group.id] = limit + 70 }
                                    .buttonStyle(.bordered)
                                    .padding(.top, 10)
                            }
                        }
                    }
                }
            }
        }
    }

    private func inlineEditor(_ composer: Composer) -> some View {
        TaskEditor(store: store, draft: composer.draft,
                   inline: TaskEditor.InlineActions(focusRequest: composer.focusRequest, placement: composer.placement) { saved in
            let id = composer.draft.id
            guard self.composer?.draft.id == id else { return }
            if saved, section == composer.section, let placement = composer.placement,
               let group = displayedGroups.first(where: { $0.id == placement.group }),
               let position = group.tasks.firstIndex(where: { $0.id == id }),
               position >= (limits[group.id] ?? initialRowsPerGroup) {
                limits[group.id] = position + 1
            }
            self.composer = nil
        })
        .id(WorkspaceScrollTarget.composer)
    }

    private var emptyState: some View {
        let heading: String
        let detail: String
        if hasQuery || tag != nil {
            heading = "Совпадений нет"
            detail = "Попробуйте другой запрос или сбросьте фильтр."
        } else if section == .archive || section == .trash {
            heading = section == .archive ? "Архив пуст" : "Корзина пуста"
            detail = section == .archive ? "Здесь будут завершённые задачи." : "Из корзины задачи можно восстановить."
        } else {
            heading = section == .notes ? "Заметок пока нет" : "Задач пока нет"
            detail = section == .inbox ? "Сюда попадают новые задачи без даты и проекта." : ""
        }
        return VStack(spacing: 9) {
            Image(systemName: hasQuery ? "magnifyingglass" : section.icon)
                .font(.system(size: 23, weight: .light)).foregroundStyle(palette.accent)
                .accessibilityHidden(true)
            Text(heading).font(.system(size: 15, weight: .semibold)).foregroundStyle(palette.text)
            if !detail.isEmpty { Text(detail).font(.system(size: 12)).foregroundStyle(palette.muted) }
            if store.index.tasks.isEmpty && !hasQuery && section == .today {
                Button("Перенести задачи из SingularityApp…") { handle(.importLocal) }
                    .buttonStyle(.bordered)
                    .padding(.top, 4)
                    .disabled(store.busy)
            }
        }
        .padding(.vertical, 29)
        .frame(maxWidth: .infinity)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 11))
        .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(palette.border, lineWidth: 1) }
    }

    @ViewBuilder private var archivedProjects: some View {
        let projects = store.index.projects.values.filter(\.archived).sorted { $0.title < $1.title }
        if !projects.isEmpty {
            DisclosureGroup("Проекты в архиве (\(projects.count))") {
                VStack(spacing: 7) {
                    ForEach(projects) { project in
                        HStack {
                            Circle().fill(palette.project(project.color)).frame(width: 7, height: 7)
                            Text(project.title)
                            Spacer()
                            Button("Восстановить") { Task { _ = await store.setProjectArchived(project.id, false) } }
                                .disabled(store.busy)
                        }
                    }
                }.padding(.top, 9)
            }
            .padding(12)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func navigate(_ destination: PlannerSection) {
        datePopover = nil
        section = destination
        query = ""
        quickTitle = ""
        tag = nil
        limits = [:]
        focus = nil
        clearSelection()
        if destination == .calendar { selectionDate = store.today }
    }

    private func openStore() async {
        await store.open()
        if !store.loadFailed { await store.refreshReminders() }
    }

    private func importStatus(_ activity: ImportActivity) -> some View {
        HStack(spacing: 9) {
            ProgressView().controlSize(.small).accessibilityHidden(true)
            Text(activity.title).font(.system(size: 12)).foregroundStyle(palette.muted)
            Spacer()
            if activity == .reading {
                Button("Отменить чтение") { store.cancelImportPreview() }.controlSize(.small)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 7)
        .background(palette.surface)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.border).frame(height: 1)
        }
    }

    private func addQuick() {
        let title = quickTitle.clean
        guard !title.isEmpty, !store.busy else { return }
        var task = store.makeDraft(section: section, day: selectionDate)
        task.title = title
        Task {
            if await store.save(task), quickTitle.clean == title {
                quickTitle = ""
                focus = .quick
            }
        }
    }

    private func beginComposition() {
        guard available, !store.busy, taskEditor == nil, projectEditor == nil, quickEdit == nil, datePopover == nil, !settings,
              store.pendingImport == nil else { return }
        if composer != nil {
            composer?.focusRequest = UUID()
            return
        }
        if !canCreate { navigate(.inbox) }
        let groups = selectedTaskIDs.isEmpty ? [] : displayedGroups
        let visible = visibleIDs(groups)
        let anchor = selectionAnchor.flatMap { selectedTaskIDs.contains($0) && visible.contains($0) ? $0 : nil }
            ?? visible.last(where: selectedTaskIDs.contains)
        var placement: TaskCreationPosition?
        if sort == .manual, tag == nil, let anchor,
           let group = groups.first(where: { $0.tasks.contains(where: { $0.id == anchor }) }) {
            placement = TaskCreationPosition(section: section, day: selectionDate, group: group.id, afterID: anchor)
        }
        var draft = store.makeDraft(section: section, day: selectionDate)
        draft.title = quickTitle
        quickTitle = ""
        focus = nil
        composer = Composer(draft: TaskEditorDraft(draft), section: section, afterID: anchor, placement: placement)
    }

    private func handle(_ command: PlannerCommand) {
        switch command {
        case .today: navigate(.today)
        case .tomorrow: navigate(.tomorrow)
        case .calendar: navigate(.calendar)
        case .search: focus = .search
        case .new: beginComposition()
        case .details:
            guard available, !store.busy else { return }
            taskEditor = store.makeDraft(section: canCreate ? section : .inbox, day: selectionDate)
        case .project:
            guard available, !store.busy else { return }
            projectEditor = PlannerProject(title: "")
        case .importLocal:
            guard available else { return }
            Task { await store.previewImport(nil) }
        case .importFile:
            guard available, !store.busy else { return }
            let panel = NSOpenPanel()
            panel.title = "Открыть резервную копию"
            panel.allowedContentTypes = [.json]
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.begin { response in
                if response == .OK, let url = panel.url { Task { await store.previewImport(url) } }
            }
        case .export:
            guard available, !store.busy else { return }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.title = "Сохранить резервную копию"
            panel.nameFieldStringValue = "Poryadok-backup.json"
            panel.begin { response in
                if response == .OK, let url = panel.url { Task { await store.exportBackup(to: url) } }
            }
        }
    }

    private var settingsSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Настройки").font(.title2.bold())
            Picker("Оформление", selection: $theme) {
                Text("Как в системе").tag("system")
                Text("Светлое").tag("light")
                Text("Тёмное").tag("dark")
            }
            .pickerStyle(.segmented)
            Picker("Цвет акцента", selection: $accentStyle) {
                ForEach(PlannerAccent.allCases) { accent in Text(accent.title).tag(accent) }
            }
            .pickerStyle(.segmented)
            VStack(alignment: .leading, spacing: 7) {
                Text("Напоминания").font(.headline)
                switch store.reminderState {
                case .authorized, .provisional:
                    Text("Уведомления разрешены в macOS.").foregroundStyle(.secondary)
                case .denied:
                    Text("Разрешите уведомления в «Системные настройки → Уведомления → Порядок».").foregroundStyle(.secondary)
                default:
                    Button("Разрешить уведомления") { Task { await store.enableReminders() } }
                }
            }
            Divider()
            HStack {
                Text("Данные хранятся на этом Mac.").foregroundStyle(.secondary)
                Spacer()
                Button("Готово") { settings = false }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 475)
    }

    private func importPreview(_ plan: PendingImport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(plan.fromSingularity ? "Перенос из SingularityApp" : "Импорт резервной копии")
                .font(.title2.bold())
            if let captured = plan.captured {
                Text("Копия от " + PlannerCalendar.label(captured, template: "date")).foregroundStyle(.secondary)
            }
            Text("Будет добавлено задач и заметок: \(plan.change.tasks.count). Проектов: \(plan.change.projects.count).")
            Text("Записи, уже добавленные из этой копии, пропускаются.").foregroundStyle(.secondary)
            if plan.unsupportedRules > 0 {
                Text("Неподдерживаемых правил повтора: \(plan.unsupportedRules). Готовые экземпляры задач сохранятся.")
            }
            HStack {
                Spacer()
                Button("Отмена") { store.pendingImport = nil }.keyboardShortcut(.cancelAction)
                Button("Импортировать") {
                    store.pendingImport = nil
                    Task { await store.confirmImport(plan) }
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 5)
        }
        .padding(23)
        .frame(width: 455)
    }
}

extension PlannerHome {
    private func taskRow(_ task: PlannerTask, position: Int, in group: TaskGroup, visible: [String]) -> some View {
        let scope = section.orderScope(group: group.id, day: selectionDate)
        let completedFirst = section.showsCompletedFirst(in: group.id)
        let previous = position > 0 ? group.tasks[position - 1] : nil
        let neighbors = TaskInsertionNeighbors(
            id: task.id, scope: scope,
            above: completedFirst && previous?.status == .completed ? nil : previous?.id,
            below: position + 1 < group.tasks.count ? group.tasks[position + 1].id : nil
        )
        let canReorder = !hasQuery && tag == nil && !store.busy && (!completedFirst || task.status == .open)
        let input = TaskRowInput(
            palette: palette,
            activate: { clicks, flags in
                if clicks > 1 {
                    if flags.intersection([.shift, .command]).isEmpty { openTask(task.id) }
                } else {
                    selectTask(task.id, flags: flags, visible: visible)
                }
            },
            context: {
                let ids = contextSelection(task.id)
                return taskActions(ids, dateAnchor: .task(task.id))
            },
            drag: {
                guard !store.busy, task.status != .trash else { return nil }
                let ids: Set<String> = selectedTaskIDs.contains(task.id) ? selectedTaskIDs : [task.id]
                let schedulable = ids.compactMap { store.index.tasks[$0] }.filter { $0.status == .open && !$0.isNote }
                return TaskDrag(ids: ids, scope: scope, title: task.title, schedulableCount: schedulable.count)
            },
            keyboard: { handleTaskKey($0, visible: visible) }
        )
        return TaskCard(task: task, project: task.projectID.flatMap { store.index.projects[$0] },
                        palette: palette, today: store.today, busy: store.busy,
                        selected: selectedTaskIDs.contains(task.id), input: input,
                        open: { openTask(task.id) },
                        toggle: {
                            Task {
                                _ = await store.toggle(task.id)
                                pruneSelection()
                            }
                        },
                        trash: { run(task.status == .trash ? .restore : .trash, on: [task.id]) })
            .modifier(TaskRowDrop(palette: palette, neighbors: neighbors,
                                  accepts: { drag in
                drag.scope == scope && !drag.ids.contains(task.id) &&
                    (!completedFirst || drag.ids.allSatisfy { store.index.tasks[$0]?.status == .open })
            }, receive: canReorder ? { drag, after in
                Task {
                    if await store.reorder(drag.ids, around: task.id, after: after, orderedIDs: group.tasks.map(\.id),
                                           scope: scope, usingManualOrder: sort == .manual,
                                           openOnly: completedFirst), sort != .manual {
                        sort = .manual
                    }
                }
            } : nil))
            .popover(item: dateRequest(at: .task(task.id)),
                     attachmentAnchor: .point(UnitPoint(x: 0.24, y: 0)), arrowEdge: .top) { request in
                dateEditor(request)
            }
    }

    private func selectTask(_ id: String, flags: NSEvent.ModifierFlags, visible: [String]) {
        focus = nil
        if flags.contains(.shift), let anchor = selectionAnchor,
           let start = visible.firstIndex(of: anchor), let end = visible.firstIndex(of: id) {
            let range = Set(visible[min(start, end)...max(start, end)])
            if flags.contains(.command) { selectedTaskIDs.formUnion(range) }
            else { selectedTaskIDs = range }
        } else if flags.contains(.command) {
            if selectedTaskIDs.remove(id) == nil { selectedTaskIDs.insert(id) }
            selectionAnchor = id
        } else {
            selectedTaskIDs = [id]
            selectionAnchor = id
        }
    }

    private func contextSelection(_ id: String) -> Set<String> {
        if selectedTaskIDs.contains(id) { return selectedTaskIDs }
        selectTask(id, flags: [], visible: [])
        return [id]
    }

    private func clearSelection() {
        selectedTaskIDs = []
        selectionAnchor = nil
    }

    private func pruneSelection() {
        guard !selectedTaskIDs.isEmpty else { return }
        selectedTaskIDs.formIntersection(visibleIDs(displayedGroups))
        if selectedTaskIDs.isEmpty { selectionAnchor = nil }
    }

    private func openTask(_ id: String) {
        guard !store.busy else { return }
        taskEditor = store.index.tasks[id]
    }

    private func handleTaskKey(_ event: NSEvent, visible: [String]) -> Bool {
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "a" {
            selectedTaskIDs = Set(visible)
            selectionAnchor = visible.first
            return true
        }
        switch event.keyCode {
        case 53:
            clearSelection()
            return true
        case 36, 76:
            if selectedTaskIDs.count == 1, let id = selectedTaskIDs.first { openTask(id); return true }
            return false
        case 51, 117:
            if !selectedTaskIDs.isEmpty, section != .trash { run(.trash, on: selectedTaskIDs); return true }
            return false
        default: return false
        }
    }

    private func sidebarDrop(_ destination: PlannerSection, label: String) -> TaskDropDestination? {
        guard !store.busy else { return nil }
        let action: TaskBatchAction
        let title: String
        switch destination {
        case .today: action = .day(store.today); title = "На сегодня"
        case .tomorrow: action = .day(store.tomorrow); title = "На завтра"
        case .inbox: action = .inbox; title = "Во «Входящие»"
        case .someday: action = .someday; title = "В «Когда-нибудь»"
        case .unassigned: action = .project(nil); title = "Без проекта"
        case let .project(id): action = .project(id); title = "В проект «\(label)»"
        default: return nil
        }
        let openTasksOnly = [.today, .tomorrow, .inbox, .someday].contains(destination)
        return TaskDropDestination(title: title, requiresSchedule: openTasksOnly) { run(action, on: $0.ids) }
    }

    private func run(_ action: TaskBatchAction, on ids: Set<String>) {
        guard !store.busy, !ids.isEmpty else { return }
        Task {
            if await store.apply(action, to: ids) { pruneSelection() }
        }
    }

    private func editDate(_ tasks: [PlannerTask], at anchor: DateAnchor) {
        guard !tasks.isEmpty, !store.busy else { return }
        let request = TaskQuickEdit(ids: Set(tasks.map(\.id)), tasks: tasks, today: store.today)
        datePopover = DatePopover(anchor: anchor, request: request)
    }

    private func dateRequest(at anchor: DateAnchor) -> Binding<TaskQuickEdit?> {
        Binding(get: { datePopover?.anchor == anchor ? datePopover?.request : nil },
                set: { request in
            if request == nil, datePopover?.anchor == anchor { datePopover = nil }
        })
    }

    private func dateEditor(_ request: TaskQuickEdit) -> some View {
        TaskDateEditor(request: request, palette: palette) { run($0, on: request.ids) }
    }

    private func projectActions(_ ids: Set<String>) -> [TaskMenuItem] {
        let entries = ids.compactMap { store.index.tasks[$0] }.filter { $0.status != .trash }
        guard !entries.isEmpty else { return [] }
        var result: [TaskMenuItem] = []
        if entries.contains(where: { $0.status == .open && !$0.isNote }) {
            result.append(.command("Входящие", icon: "tray") { run(.inbox, on: ids) })
        }
        result.append(.command("Без проекта", icon: "square.dashed") { run(.project(nil), on: ids) })
        let projects = store.index.sidebarProjects
        if !projects.isEmpty {
            result.append(.divider)
            result += projects.map { project in
                .command(project.title, icon: "folder") { run(.project(project.id), on: ids) }
            }
        }
        return result
    }

    private func taskActions(_ ids: Set<String>, dateAnchor: DateAnchor) -> [TaskMenuItem] {
        let entries = ids.compactMap { store.index.tasks[$0] }
        let current = entries.filter { $0.status != .trash }
        let open = current.filter { $0.status == .open && !$0.isNote }
        var items: [TaskMenuItem] = []
        if entries.count == 1, let task = entries.first {
            items.append(.command(task.isNote ? "Открыть заметку" : "Открыть задачу", icon: "arrow.up.right.square") {
                openTask(task.id)
            })
        }
        guard !store.busy else { return items }
        if !open.isEmpty {
            items += [
                .command("Изменить дату и время…", icon: "calendar") { editDate(open, at: dateAnchor) },
                .command("Повторять…", icon: "repeat") {
                    quickEdit = TaskQuickEdit(ids: ids, tasks: open, today: store.today)
                },
                .command("Завершить", icon: "checkmark.circle") { run(.complete, on: ids) }
            ]
        }
        if current.contains(where: { $0.status == .completed }) {
            items.append(.command("Вернуть в работу", icon: "arrow.uturn.backward") { run(.reopen, on: ids) })
        }
        if !current.isEmpty {
            items += [
                .submenu("Приоритет", icon: "flag", items: Priority.allCases.map { priority in
                    .command(priority.title, icon: priority == .high ? "flag.fill" : "flag") {
                        run(.priority(priority), on: ids)
                    }
                }),
                .submenu("Изменить проект", icon: "folder", items: projectActions(ids))
            ]
            if entries.count == 1, let projectID = entries.first?.projectID,
               store.index.projects[projectID]?.archived == false {
                items.append(.command("Показать в проекте", icon: "arrow.right.circle") { navigate(.project(projectID)) })
            }
            items.append(.divider)
            if !open.isEmpty {
                items.append(.command("Преобразовать в заметки", icon: "note.text") { run(.makeNote, on: ids) })
            }
            items.append(.command("Дублировать", icon: "plus.square.on.square") { run(.duplicate, on: ids) })
        }
        items.append(.command("Скопировать названия", icon: "document.on.document") {
            let text = visibleIDs(displayedGroups).filter(ids.contains).compactMap { store.index.tasks[$0]?.title }.joined(separator: "\n")
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        })
        if entries.contains(where: { $0.status == .trash }) {
            items.append(.command("Восстановить", icon: "arrow.uturn.backward") { run(.restore, on: ids) })
        }
        if !current.isEmpty {
            items.append(.command("В корзину", icon: "trash", destructive: true) { run(.trash, on: ids) })
        }
        return items
    }

    private var selectionBar: some View {
        let ids = selectedTaskIDs
        let dateTasks = ids.compactMap { store.index.tasks[$0] }.filter { $0.status == .open && !$0.isNote }
        let projects = projectActions(ids)
        return HStack(spacing: 10) {
            Text("Выбрано: \(ids.count)").font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.text)
            Button(action: clearSelection) {
                Image(systemName: "xmark.circle").foregroundStyle(palette.muted)
            }
            .buttonStyle(.plain)
            .help("Снять выделение")
            .accessibilityLabel("Снять выделение")
            Spacer()
            if !dateTasks.isEmpty {
                Button { editDate(dateTasks, at: .selection) } label: { Label("Дата", systemImage: "calendar") }
                    .disabled(store.busy)
                    .popover(item: dateRequest(at: .selection), arrowEdge: .top) { request in
                        dateEditor(request)
                    }
            }
            if !projects.isEmpty { selectionMenu("Проект", icon: "folder", actions: projects) }
            selectionMenu("Действия", icon: "ellipsis.circle", actions: taskActions(ids, dateAnchor: .selection))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 9)
        .background(palette.surface)
        .overlay(alignment: .top) {
            Rectangle().fill(palette.border).frame(height: 1)
        }
    }

    private func selectionMenu(_ title: String, icon: String, actions: [TaskMenuItem]) -> some View {
        Menu {
            TaskMenuContent(items: actions)
        } label: {
            Label(title, systemImage: icon)
        }
        .fixedSize()
        .disabled(store.busy)
    }
}
