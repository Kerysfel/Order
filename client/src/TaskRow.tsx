import {
  Bell,
  CalendarDays,
  Circle,
  CircleCheck,
  Clock3,
  Flag,
  GripVertical,
  ListChecks,
  NotepadText,
  Repeat,
  Undo2,
} from 'lucide-react'
import type { MouseEvent, PointerEvent } from 'react'
import { type Task, midnight } from './model.ts'
import type { Index } from './lists.ts'
import { clock, shortDate } from './format.ts'
import { moved } from './drag.ts'
export function TaskRow({
  t,
  idx,
  selected,
  toggle,
  click,
  edit,
  context,
  drag,
}: {
  t: Task
  idx: Index
  selected: boolean
  toggle: () => void
  click: (e: MouseEvent) => void
  edit: () => void
  context: () => void
  drag: (e: PointerEvent) => void
}) {
  const p = idx.projects.get(t.projectID ?? ''),
    d = t.scheduled,
    done = t.completed != null,
    trash = t.trashed != null
  const Check = trash ? Undo2 : t.isNote ? NotepadText : done ? CircleCheck : Circle
  const Meta =
    d != null || p || t.repeatRule || t.reminderMinutes != null || t.checklist.length || t.tags.length
  const DateIcon = t.usesTime ? Clock3 : CalendarDays
  return (
    <div
      data-task={t.id}
      className={'task card ' + (selected ? 'selected ' : '') + (done ? 'done' : '')}
      onPointerDown={drag}
      onClick={(e) => {
        if (!moved()) click(e)
      }}
      onDoubleClick={(e) => {
        if (!e.shiftKey && !e.ctrlKey && !e.metaKey && !moved()) edit()
      }}
      onContextMenu={(e) => {
        e.preventDefault()
        if (!moved()) context()
      }}
    >
      <button
        className="bare toggle"
        aria-label={
          (trash ? 'Восстановить' : t.isNote ? 'Открыть заметку' : done ? 'Вернуть в работу' : 'Завершить') +
          ': ' +
          t.title
        }
        onClick={(e) => {
          e.stopPropagation()
          if (!moved()) toggle()
        }}
        onDoubleClick={(e) => e.stopPropagation()}
      >
        <Check />
      </button>
      <div
        className="body"
        role="button"
        tabIndex={0}
        aria-label={t.title}
        onKeyDown={(e) => {
          if (e.key === 'Enter') {
            e.stopPropagation()
            edit()
          }
        }}
      >
        <div className="taskTitle" title={t.title}>
          {t.title}
        </div>
        {Meta ? (
          <div className="meta">
            {d != null && (
              <span className={d < idx.today && !done && !trash ? 'danger' : ''}>
                <DateIcon />
                {midnight(d) === idx.today
                  ? t.usesTime
                    ? clock(d)
                    : 'Сегодня'
                  : shortDate(d) + (t.usesTime ? ' · ' + clock(d) : '')}
              </span>
            )}
            {p && (
              <span>
                <i className="dot" style={{ backgroundColor: p.color }} />
                {p.title}
              </span>
            )}
            {t.repeatRule && <Repeat />}
            {t.reminderMinutes != null && <Bell />}
            {!!t.checklist.length && (
              <span>
                <ListChecks />
                {t.checklist.filter((i) => i.checked).length}/{t.checklist.length}
              </span>
            )}
            {!!t.tags.length && <span>#{t.tags[0]}</span>}
          </div>
        ) : (
          t.notes.trim() && <div className="meta">{t.notes}</div>
        )}
      </div>
      {t.priority > 0 && (
        <Flag
          className={t.priority === 2 ? 'danger flag' : 'accent flag'}
          fill={t.priority === 2 ? 'currentColor' : 'none'}
        />
      )}
      <button
        className="bare grip"
        aria-label="Выбрать задачу"
        onClick={(e) => {
          e.stopPropagation()
          if (!moved()) click(e)
        }}
      >
        <GripVertical />
      </button>
    </div>
  )
}
