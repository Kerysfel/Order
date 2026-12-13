import SwiftUI

struct TaskCard: View {
    let task: PlannerTask
    let project: PlannerProject?
    let palette: PlannerPalette
    let today: Date
    let busy: Bool
    let selected: Bool
    let input: TaskRowInput
    let open: () -> Void
    let toggle: () -> Void
    let trash: () -> Void

    private var rowInput: TaskRowInput {
        var fullRow = input
        if !task.isNote && !busy { fullRow.leadingClick = task.status == .trash ? trash : toggle }
        return fullRow
    }

    private var metadataVisible: Bool {
        project != nil || task.scheduled != nil || task.repeatRule != nil || task.reminderMinutes != nil ||
            !task.tags.isEmpty || !task.checklist.isEmpty
    }

    var body: some View {
        HStack(spacing: 0) {
            if task.isNote {
                Image(systemName: "note.text")
                    .foregroundStyle(palette.accent)
                    .frame(width: TaskRowInput.leadingWidth)
                    .accessibilityHidden(true)
            } else if task.status == .trash {
                Button(action: trash) {
                    Image(systemName: "arrow.uturn.backward").frame(width: TaskRowInput.leadingWidth, height: 40)
                }
                .buttonStyle(.plain)
                .foregroundStyle(palette.accent)
                .help("Восстановить")
                .accessibilityLabel("Восстановить: " + task.title)
                .disabled(busy)
            } else {
                Button(action: toggle) {
                    Image(systemName: task.status == .completed ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(task.status == .completed ? palette.success : palette.faint)
                        .font(.system(size: 19, weight: .regular))
                        .frame(width: TaskRowInput.leadingWidth, height: 42)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(task.status == .completed ? "Вернуть в работу" : "Завершить")
                .accessibilityLabel((task.status == .completed ? "Вернуть в работу: " : "Завершить: ") + task.title)
                .disabled(busy)
            }
            Button { input.activate(1, []) } label: {
                HStack(spacing: 9) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(task.title)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(task.status == .completed ? palette.muted : palette.text)
                            .strikethrough(task.status == .completed)
                            .lineLimit(1)
                        if metadataVisible { metadata }
                        else if !task.notes.clean.isEmpty {
                            Text(task.notes)
                                .font(.system(size: 11)).lineLimit(1).foregroundStyle(palette.muted)
                        }
                    }
                    Spacer(minLength: 0)
                    if task.priority != .normal {
                        Image(systemName: task.priority == .high ? "flag.fill" : "flag")
                            .foregroundStyle(task.priority == .high ? palette.danger : palette.accent)
                            .font(.system(size: 11))
                    }
                }
                .padding(.vertical, 8)
                .padding(.trailing, 13)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(task.title)
            .accessibilityLabel(task.title)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityAction(named: Text("Открыть")) { open() }
        }
        .background(selected ? palette.accentSoft : palette.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? palette.accent : palette.border, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .overlay {
            rowInput.accessibilityHidden(true)
        }
    }

    private var metadata: some View {
        HStack(spacing: 9) {
            if let date = task.scheduled {
                let calendar = PlannerCalendar.current
                let current = calendar.isDate(date, inSameDayAs: today)
                let time = task.usesTime ? PlannerCalendar.label(date, template: "time") : nil
                let label = current ? time ?? "Сегодня" :
                    PlannerCalendar.label(date, template: "date") + (time.map { " · " + $0 } ?? "")
                Label(label, systemImage: task.usesTime ? "clock" : "calendar")
                    .foregroundStyle(task.status == .open && date < today ? palette.danger : palette.muted)
            }
            if let project {
                HStack(spacing: 4) {
                    Circle().fill(palette.project(project.color)).frame(width: 5, height: 5)
                    Text(project.title).lineLimit(1)
                }
            }
            if task.repeatRule != nil { Image(systemName: "repeat").help("Повторяющаяся задача") }
            if task.reminderMinutes != nil { Image(systemName: "bell").help("Напоминание") }
            if !task.checklist.isEmpty {
                Label("\(task.checklist.filter(\.checked).count)/\(task.checklist.count)", systemImage: "checklist")
            }
            if let firstTag = task.tags.first { Text("#" + firstTag).lineLimit(1) }
        }
        .font(.system(size: 11))
        .foregroundStyle(palette.muted)
        .lineLimit(1)
    }
}
