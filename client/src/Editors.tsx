import { useEffect, useRef, useState, type ReactNode } from 'react'
import { Check, Plus, X, Trash2 } from 'lucide-react'
import {
  type Rule,
  type Task,
  type Project,
  type Frequency,
  frequencies,
  midnight,
  uuid,
  fold,
} from './model.ts'
import { clock, iso, parse, priorities, weekdays } from './format.ts'
import { installed } from './storage.ts'

export function Modal({
  title,
  children,
  close,
  wide = false,
}: {
  title: string
  children: ReactNode
  close: () => void
  wide?: boolean
}) {
  const ref = useRef<HTMLDialogElement>(null)
  useEffect(() => {
    const dialog = ref.current!
    dialog.showModal()
    dialog.querySelector<HTMLInputElement>('[data-first]')?.focus()
    return () => dialog.close()
  }, [])
  return (
    <dialog
      ref={ref}
      aria-label={title}
      className={wide ? 'wide' : ''}
      onCancel={(e) => {
        e.preventDefault()
        close()
      }}
      onClick={(e) => {
        if (e.target === ref.current) close()
      }}
    >
      <div className="dialogBody">
        <div className="row">
          <h2>{title}</h2>
          <button className="bare end" type="button" aria-label="Закрыть" onClick={close}>
            <X />
          </button>
        </div>
        {children}
      </div>
    </dialog>
  )
}
export function Footer({
  cancel,
  disabled = false,
  title = 'Сохранить',
  children,
}: {
  cancel: () => void
  disabled?: boolean
  title?: string
  children?: ReactNode
}) {
  return (
    <footer>
      {children}
      <button className="end" type="button" onClick={cancel}>
        Отмена
      </button>
      <button className="primary" type="submit" disabled={disabled}>
        {title}
      </button>
    </footer>
  )
}
export function ProjectEditor({
  project,
  save,
  close,
}: {
  project?: Project
  save: (p: Project) => void
  close: () => void
}) {
  const [title, setTitle] = useState(project?.title ?? '')
  const [color, setColor] = useState(project?.color ?? '#7C5CE5')
  const colors = ['#7C5CE5', '#B46FB0', '#D86C6B', '#D28652', '#C29D38', '#6F9B68', '#4C9B94', '#6398C5']
  return (
    <Modal title={project ? 'Проект' : 'Новый проект'} close={close}>
      <form
        onSubmit={(e) => {
          e.preventDefault()
          if (title.trim())
            save({ ...(project ?? { id: uuid(), order: 0, archived: false }), title: title.trim(), color })
        }}
      >
        <input
          aria-label="Название проекта"
          data-first
          placeholder="Название проекта"
          value={title}
          onChange={(e) => setTitle(e.target.value)}
        />
        <div className="row colors">
          {colors.map((c, i) => (
            <button
              type="button"
              key={c}
              aria-pressed={c === color}
              aria-label={
                [
                  'Фиолетовый',
                  'Сиреневый',
                  'Красный',
                  'Оранжевый',
                  'Жёлтый',
                  'Зелёный',
                  'Бирюзовый',
                  'Синий',
                ][i]
              }
              onClick={() => setColor(c)}
              style={{ backgroundColor: c }}
            >
              {color === c && <Check />}
            </button>
          ))}
        </div>
        <Footer cancel={close} disabled={!title.trim()} />
      </form>
    </Modal>
  )
}
export function Projects({
  projects,
  value,
  set,
}: {
  projects: Project[]
  value?: string
  set: (id?: string) => void
}) {
  return (
    <label>
      Проект
      <select value={value ?? ''} onChange={(e) => set(e.target.value || undefined)}>
        <option value="">Без проекта</option>
        {projects.map((p) => (
          <option key={p.id} value={p.id}>
            {p.title}
            {p.archived ? ' · Архив' : ''}
          </option>
        ))}
      </select>
    </label>
  )
}
export function Repeat({ rule, set }: { rule?: Rule; set: (v?: Rule) => void }) {
  return (
    <div className="stack">
      <div className="columns">
        <label>
          Повтор
          <select
            value={rule?.frequency ?? ''}
            onChange={(e) => {
              const frequency = e.target.value as Frequency
              set(
                frequency
                  ? rule?.frequency === frequency
                    ? rule
                    : {
                        frequency,
                        interval: 1,
                        weekdays: [],
                        onCompletion: true,
                        paused: false,
                        fromCompletion: false,
                      }
                  : undefined,
              )
            }}
          >
            <option value="">Без повтора</option>
            {Object.entries(frequencies).map(([v, k]) => (
              <option key={v} value={v}>
                {k}
              </option>
            ))}
          </select>
        </label>
        {rule && (
          <label>
            Интервал
            <input
              type="number"
              min="1"
              max="366"
              required
              value={rule.interval || ''}
              onChange={(e) => set({ ...rule, interval: Number(e.target.value) })}
            />
          </label>
        )}
      </div>
      {rule && (
        <>
          {rule.frequency === 'weekly' && (
            <div className="row days">
              {weekdays.map((d, i) => {
                const id = ((i + 1) % 7) + 1,
                  checked = rule.weekdays.includes(id)
                return (
                  <button
                    key={d}
                    type="button"
                    aria-pressed={checked}
                    className={checked ? 'selected' : ''}
                    onClick={() =>
                      set({
                        ...rule,
                        weekdays: checked ? rule.weekdays.filter((x) => x !== id) : rule.weekdays.concat(id),
                      })
                    }
                  >
                    {d}
                  </button>
                )
              })}
            </div>
          )}
          <label className="row">
            <input
              type="checkbox"
              checked={rule.onCompletion}
              onChange={(e) => set({ ...rule, onCompletion: e.target.checked })}
            />
            После завершения предыдущей задачи
          </label>
          <label className="row">
            <input
              type="checkbox"
              checked={rule.paused}
              onChange={(e) => set({ ...rule, paused: e.target.checked })}
            />
            Приостановить повтор
          </label>
          {rule.until != null && <small>До {iso(rule.until)}</small>}
          {rule.remaining != null && <small>Осталось повторов: {rule.remaining}</small>}
        </>
      )}
    </div>
  )
}
export function TaskEditor({
  original,
  existing,
  projects,
  close,
  save,
  remove,
  inline,
}: {
  original: Task
  existing: boolean
  projects: Project[]
  close: () => void
  save: (t: Task) => void
  remove: () => void
  inline?: boolean
}) {
  const [t, setTask] = useState(original),
    [tags, setTags] = useState(t.tags.join(', ')),
    [item, setItem] = useState('')
  const update = (patch: Partial<Task>) => setTask((value) => ({ ...value, ...patch }))
  const title = t.isNote ? (existing ? 'Заметка' : 'Новая заметка') : existing ? 'Задача' : 'Новая задача'
  const trash = t.trashed != null
  function list() {
    return item.trim() ? t.checklist.concat({ id: uuid(), title: item.trim(), checked: false }) : t.checklist
  }
  const time = t.usesTime && t.scheduled != null ? clock(t.scheduled) : ''
  const reminders = new Map([
    [0, 'В момент начала'],
    [5, 'За 5 минут'],
    [15, 'За 15 минут'],
    [30, 'За 30 минут'],
    [60, 'За час'],
    [1440, 'За день'],
  ])
  if (t.reminderMinutes != null && !reminders.has(t.reminderMinutes))
    reminders.set(t.reminderMinutes, 'За ' + t.reminderMinutes + ' мин')
  const form = (
    <form
      className={inline ? 'inline' : ''}
      onSubmit={(e) => {
        e.preventDefault()
        if (!t.title.trim() || trash) return
        const unique = new Map<string, string>()
        for (const text of tags.split(','))
          if (fold(text) && !unique.has(fold(text))) unique.set(fold(text), text.trim())
        save({ ...t, tags: [...unique.values()], checklist: list() })
      }}
      onKeyDown={(e) => {
        if (e.key === 'Enter' && (e.ctrlKey || e.metaKey)) {
          e.preventDefault()
          e.currentTarget.requestSubmit()
        }
      }}
    >
      <fieldset disabled={trash}>
        <input
          className="name"
          data-first
          autoFocus={inline}
          required
          placeholder={t.isNote ? 'Название заметки' : 'Название задачи'}
          aria-label="Название"
          value={t.title}
          onChange={(e) => update({ title: e.target.value })}
        />
        <label>
          Описание
          <textarea
            rows={inline ? 2 : 3}
            value={t.notes}
            onChange={(e) => update({ notes: e.target.value })}
          />
        </label>
        <div className="columns">
          <Projects
            value={t.projectID}
            projects={projects}
            set={(projectID) =>
              update({ projectID, parentID: projectID === t.projectID ? t.parentID : undefined })
            }
          />
          {!t.isNote && (
            <label>
              Приоритет
              <select value={t.priority} onChange={(e) => update({ priority: Number(e.target.value) })}>
                {priorities.map((p, i) => (
                  <option key={p} value={i}>
                    {p}
                  </option>
                ))}
              </select>
            </label>
          )}
        </div>
        <label>
          Теги
          <input placeholder="Через запятую" value={tags} onChange={(e) => setTags(e.target.value)} />
        </label>
        {!t.isNote && (
          <>
            <div className="row wrap">
              <label className="row">
                <input
                  type="checkbox"
                  checked={t.scheduled != null}
                  onChange={(e) =>
                    update({
                      scheduled: e.target.checked ? midnight() : undefined,
                      someday: false,
                      usesTime: false,
                      repeatRule: undefined,
                      reminderMinutes: undefined,
                    })
                  }
                />
                Назначить дату
              </label>
              {t.scheduled != null ? (
                <label className="row">
                  <input
                    type="checkbox"
                    checked={t.usesTime}
                    onChange={(e) =>
                      update({
                        usesTime: e.target.checked,
                        scheduled: parse(iso(t.scheduled!), e.target.checked ? '09:00' : ''),
                        reminderMinutes: undefined,
                      })
                    }
                  />
                  Указать время
                </label>
              ) : (
                <label className="row">
                  <input
                    type="checkbox"
                    checked={t.someday}
                    onChange={(e) => update({ someday: e.target.checked })}
                  />
                  Когда-нибудь
                </label>
              )}
            </div>
            {t.scheduled != null && (
              <>
                <div className="columns">
                  <label>
                    Дата
                    <input
                      type="date"
                      required
                      value={iso(t.scheduled)}
                      onChange={(e) => {
                        if (e.target.value) update({ scheduled: parse(e.target.value, time) })
                      }}
                    />
                  </label>
                  {t.usesTime && (
                    <label>
                      Время
                      <input
                        type="time"
                        required
                        value={time}
                        onChange={(e) => update({ scheduled: parse(iso(t.scheduled!), e.target.value) })}
                      />
                    </label>
                  )}
                </div>
                {t.usesTime && (
                  <label>
                    Напомнить
                    <select
                      disabled={!installed}
                      value={t.reminderMinutes ?? ''}
                      onChange={(e) =>
                        update({
                          reminderMinutes: e.target.value === '' ? undefined : Number(e.target.value),
                        })
                      }
                    >
                      <option value="">Без напоминания</option>
                      {[...reminders].map(([n, label]) => (
                        <option key={n} value={n}>
                          {label}
                        </option>
                      ))}
                    </select>
                    {!installed && <small>Напоминания доступны в установочной версии.</small>}
                  </label>
                )}
                <Repeat rule={t.repeatRule} set={(repeatRule) => update({ repeatRule })} />
              </>
            )}
            <div className="stack">
              Чек-лист
              {t.checklist.map((c, i) => (
                <div className="row" key={c.id}>
                  <input
                    type="checkbox"
                    aria-label="Отметить пункт"
                    checked={c.checked}
                    onChange={() =>
                      update({
                        checklist: t.checklist.map((v, j) => (i === j ? { ...c, checked: !c.checked } : v)),
                      })
                    }
                  />
                  <input
                    aria-label="Пункт"
                    value={c.title}
                    onChange={(e) =>
                      update({
                        checklist: t.checklist.map((v, j) => (i === j ? { ...c, title: e.target.value } : v)),
                      })
                    }
                  />
                  <button
                    type="button"
                    className="bare"
                    aria-label="Удалить пункт"
                    onClick={() => update({ checklist: t.checklist.filter((_, j) => i !== j) })}
                  >
                    <X />
                  </button>
                </div>
              ))}
              <div className="row">
                <input
                  value={item}
                  placeholder="Новый пункт"
                  onChange={(e) => setItem(e.target.value)}
                  onKeyDown={(e) => {
                    if (e.key === 'Enter' && !e.metaKey && !e.ctrlKey) {
                      e.preventDefault()
                      update({ checklist: list() })
                      setItem('')
                    }
                  }}
                />
                <button
                  type="button"
                  aria-label="Добавить пункт"
                  onClick={() => {
                    update({ checklist: list() })
                    setItem('')
                  }}
                >
                  <Plus />
                </button>
              </div>
            </div>
          </>
        )}
      </fieldset>
      {trash ? (
        <button type="button" onClick={remove}>
          Восстановить
        </button>
      ) : (
        <Footer cancel={close} disabled={!t.title.trim()}>
          {existing && (
            <button type="button" className="danger" onClick={remove} aria-label="В корзину">
              <Trash2 />
              <span className="desktop">В корзину</span>
            </button>
          )}
        </Footer>
      )}
    </form>
  )
  return inline ? (
    form
  ) : (
    <Modal title={title} wide close={close}>
      {form}
    </Modal>
  )
}
