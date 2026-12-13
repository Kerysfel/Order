import { useEffect, useMemo, useRef, useState, Fragment } from 'react'
import { createRoot } from 'react-dom/client'
import {
  CalendarDays,
  Clock3,
  Ellipsis,
  CircleEllipsis,
  Folder,
  HardDrive,
  ListFilter,
  Menu,
  Plus,
  Search,
  X,
} from 'lucide-react'
import {
  apply,
  draft,
  midnight,
  normalize,
  open,
  tick,
  type Snapshot,
  type Action,
  type Project,
  type Task,
  type Rule,
} from './model.ts'
import { alarms, backup, copy, installed, load, persist, send } from './storage.ts'
import { type Group, type Sort, groups, index, reorder, sorts } from './lists.ts'
import { preview } from './backup.ts'
import { ProjectEditor, TaskEditor, Modal, Footer, Repeat } from './Editors.tsx'
import { Calendar } from './Calendar.tsx'
import { Navigation, sections } from './Navigation.tsx'
import { TaskRow } from './TaskRow.tsx'
import { longDate, priorities, clock, iso, parse } from './format.ts'
import { startDrag } from './drag.ts'
import './styles.css'

type Panel =
  | 'settings'
  | 'backup'
  | 'sort'
  | 'project'
  | 'projectMenu'
  | 'task'
  | 'inline'
  | 'actions'
  | 'date'
  | 'repeat'
  | 'priority'
  | 'move'
  | 'import'
const themes = { system: 'Системное', light: 'Светлое', dark: 'Тёмное' }
const accents = { blue: 'Синий', graphite: 'Графит', violet: 'Фиолетовый', green: 'Зелёный' }
function usePreference<T extends string>(key: string, choices: Record<T, string>) {
  const [value, set] = useState<T>(
    () =>
      (Object.keys(choices).find((v) => v === localStorage.getItem(key)) as T) ??
      (Object.keys(choices)[0] as T),
  )
  return [
    value,
    (v: T) => {
      localStorage.setItem(key, v)
      set(v)
    },
  ] as const
}
function App({ initial }: { initial: Snapshot }) {
  const [data, setData] = useState(initial)
  const [theme, setTheme] = usePreference('theme', themes),
    [accent, setAccent] = usePreference('accent', accents)
  const [sort, setSort] = usePreference<Sort>('sort', sorts)
  const [today, setToday] = useState(() => midnight()),
    [day, setDay] = useState(today)
  const [section, setSection] = useState('today'),
    [query, setQuery] = useState(''),
    [tag, setTag] = useState('')
  const [panel, setPanel] = useState<Panel>(),
    [drawer, setDrawer] = useState(false),
    [quick, setQuick] = useState('')
  const [edit, setEdit] = useState<Task>(),
    [project, setProject] = useState<Project>()
  const [selected, select] = useState<string[]>([]),
    anchor = useRef<string>(undefined)
  const [plan, setPlan] = useState<ReturnType<typeof preview>>()
  const [error, setError] = useState(''),
    [notice, notify] = useState('')
  const [limit, setLimit] = useState<Record<string, number>>({})
  const [newDay, changeDay] = useState(''),
    [time, setTime] = useState(''),
    [rule, setRule] = useState<Rule>()
  const [allDay, setAllDay] = useState(false)
  const search = useRef<HTMLInputElement>(null),
    file = useRef<HTMLInputElement>(null),
    main = useRef<HTMLElement>(null)
  const current = useRef(initial),
    saving = useRef(Promise.resolve()),
    failed = useRef(false)
  const idx = useMemo(() => index(data, today), [data, today])
  const displayed = useMemo(
    () => groups(idx, section, query, tag, sort, day),
    [idx, section, query, tag, sort, day],
  )
  const visible = displayed.flatMap((g) => g.tasks.slice(0, limit[g.key] ?? 32))
  const chosen = visible.filter((t) => selected.includes(t.id))
  const hasOpen = chosen.some((t) => open(t) && !t.isNote),
    hasTrash = chosen.some((t) => t.trashed != null)
  const searching = !!query.trim(),
    notes = section === 'notes'
  const active = section.startsWith('project/') ? idx.projects.get(section.slice(8)) : undefined
  const [heading, Symbol] = searching
    ? ['Поиск', Search]
    : (sections[section] ?? [active?.title ?? 'Проект', Folder])
  const canCreate = !searching && !['trash', 'archive'].includes(section)
  const archived = data.projects.filter((p) => p.archived)
  const total = idx.lists.today.length + idx.lists.done.length
  const placement = selected.length && sort === 'manual' && !tag ? anchor.current : undefined
  const close = () => setPanel(undefined)
  function show(p: Panel) {
    setDrawer(false)
    setPanel(p)
  }
  function reset() {
    select([])
    anchor.current = undefined
  }
  function go(key: string) {
    setSection(key)
    setDay(today)
    setQuery('')
    setTag('')
    setQuick('')
    setDrawer(false)
    reset()
    close()
    setLimit({})
    main.current?.scrollTo(0, 0)
  }
  function report(e: unknown) {
    setError(e instanceof Error ? e.message : 'Не удалось выполнить действие.')
  }
  function commit(value: Snapshot) {
    if (failed.current) return
    const old = current.current
    if (value === old) return
    current.current = value
    saving.current = saving.current.then(async () => {
      if (failed.current) return
      try {
        await persist(old, value)
        setData(value)
      } catch (e) {
        failed.current = true
        current.current = old
        setData(old)
        close()
        setError('Изменения не сохранены. ' + (e instanceof Error ? e.message : 'Проверьте свободное место.'))
      }
    })
  }
  function act(action: Action, ids = selected) {
    commit(apply(current.current, ids, action))
    reset()
    close()
  }
  function startTask(t?: Task, inline = false) {
    if (!t && !canCreate) go('inbox')
    setEdit(t ?? { ...draft(canCreate ? section : 'inbox', day, today), title: quick })
    show(inline ? 'inline' : 'task')
  }
  function saveTask(t: Task) {
    const state = current.current
    const original = state.tasks.find((v) => v.id === t.id)
    const value = normalize(t, original)
    let next = {
      ...state,
      tasks: original ? state.tasks.map((a) => (a.id === t.id ? value : a)) : state.tasks.concat(value),
    }
    if (!original && placement && panel === 'inline') {
      const g = groups(index(next, today), section, query, tag, sort, day).find((g) =>
        g.tasks.some((a) => a.id === placement),
      )
      if (g) next = reorder(next, g, [t.id], placement, true)
    }
    if (!original) setQuick('')
    if (installed && value.reminderMinutes != null && value.reminderMinutes !== original?.reminderMinutes)
      allow()
    commit(next)
    close()
    reset()
  }
  function saveProject(p: Project) {
    const state = current.current
    const found = state.projects.some((v) => v.id === p.id)
    const projects = found
      ? state.projects.map((a) => (a.id === p.id ? p : a))
      : state.projects.concat({ ...p, order: state.projects.reduce((n, a) => Math.max(n, a.order), 0) + 1 })
    commit({ ...state, projects })
    close()
    if (!found) go('project/' + p.id)
    else if (p.archived) go('archive')
  }
  function openProject(p?: Project) {
    setProject(p)
    show('project')
  }
  function selectTask(id: string, toggle = false, range = false) {
    const a = visible.findIndex((t) => t.id === anchor.current),
      b = visible.findIndex((t) => t.id === id)
    if (range && a >= 0) {
      select(visible.slice(Math.min(a, b), Math.max(a, b) + 1).map((t) => t.id))
      return
    }
    anchor.current = id
    select(toggle ? (selected.includes(id) ? selected.filter((v) => v !== id) : [...selected, id]) : [id])
  }
  function move(g: Group, t: Task, to: HTMLElement, after: boolean) {
    const ids = selected.includes(t.id) ? selected : [t.id]
    const { day: stamp, destination, task } = to.dataset
    if (stamp != null) act({ day: Number(stamp) }, ids)
    else if (destination === 'inbox' || destination === 'someday') act(destination, ids)
    else if (destination === 'today' || destination === 'tomorrow') act({ day: idx[destination] }, ids)
    else if (destination)
      act({ project: destination === 'unassigned' ? undefined : destination.slice(8) }, ids)
    else if (task && !searching && !tag && t.trashed == null) {
      const updated = reorder(data, g, ids, task, after)
      if (updated !== data) {
        commit(updated)
        setSort('manual')
      }
    }
  }
  function dateEdit() {
    setAllDay(false)
    const t = chosen.length === 1 ? chosen[0] : undefined
    changeDay(iso(t?.scheduled ?? today))
    setTime(t?.usesTime && t.scheduled != null ? clock(t.scheduled) : '')
    show('date')
  }
  function schedule() {
    if (installed) send('reminders', JSON.stringify(alarms(current.current))).catch(report)
  }
  function allow() {
    send('permission')
      .then((v) => {
        if (v !== 'pending')
          notify(v === 'denied' ? 'Разрешите уведомления в настройках устройства.' : 'Напоминания включены.')
        schedule()
      })
      .catch(report)
  }
  function back() {
    if (panel) close()
    else if (drawer) setDrawer(false)
    else if (selected.length) reset()
    else if (query) setQuery('')
    else if (section !== 'today') go('today')
    else return false
    return true
  }
  useEffect(() => {
    const media = matchMedia('(prefers-color-scheme: dark)')
    function applyTheme() {
      const dark = theme === 'dark' || (theme === 'system' && media.matches)
      document.documentElement.dataset.mode = dark ? 'dark' : 'light'
      document.documentElement.dataset.accent = accent
      document.querySelector('meta[name=theme-color]')?.setAttribute('content', dark ? '#141923' : '#F5F7FB')
      if (installed && !window.planner) send('theme', dark ? 'dark' : 'light').catch(report)
    }
    applyTheme()
    media.addEventListener('change', applyTheme)
    return () => media.removeEventListener('change', applyTheme)
  }, [theme, accent])
  useEffect(() => {
    function refresh() {
      const d = midnight()
      setToday(d)
      commit(tick(current.current, d))
    }
    refresh()
    const timer = setInterval(refresh, 60000)
    document.addEventListener('visibilitychange', refresh)
    return () => {
      clearInterval(timer)
      document.removeEventListener('visibilitychange', refresh)
    }
  }, [])
  useEffect(() => {
    schedule()
  }, [data])
  useEffect(() => {
    if (!notice) return
    const t = setTimeout(() => notify(''), 3600)
    return () => clearTimeout(t)
  }, [notice])
  useEffect(() => {
    if (panel === 'inline') document.querySelector('.inline')?.scrollIntoView({ block: 'nearest' })
  }, [panel])
  useEffect(() => {
    window.plannerBack = back
    function key(e: KeyboardEvent) {
      if (panel && panel !== 'inline') return
      const input = (e.target as HTMLElement).matches('input,textarea,select')
      if (e.key === 'Escape') {
        e.preventDefault()
        back()
        return
      }
      if (panel === 'inline') return
      if (e.metaKey || e.ctrlKey) {
        if (e.code === 'KeyN') startTask(undefined, !e.shiftKey)
        else if (e.code === 'KeyP' && e.shiftKey) openProject()
        else if (e.code === 'KeyF') search.current?.focus()
        else if (e.code === 'KeyA' && !input) select(visible.map((t) => t.id))
        else if (e.code === 'Digit1') go('today')
        else if (e.code === 'Digit2') go('calendar')
        else if (e.code === 'Digit3') go('tomorrow')
        else return
        e.preventDefault()
      } else if (!input && chosen.length) {
        if (['Delete', 'Backspace'].includes(e.key) && !hasTrash) act('trash')
        if (e.key === 'Enter' && chosen.length === 1 && !(e.target as HTMLElement).closest('button'))
          startTask(chosen[0])
      }
    }
    window.addEventListener('keydown', key)
    return () => window.removeEventListener('keydown', key)
  })
  const editor = edit && (panel === 'task' || panel === 'inline') && (
    <TaskEditor
      key={edit.id}
      inline={panel === 'inline'}
      existing={data.tasks.some((t) => t.id === edit.id)}
      original={edit}
      projects={idx.active.concat(archived.filter((p) => p.id === edit.projectID))}
      save={saveTask}
      close={close}
      remove={() => act(edit.trashed == null ? 'trash' : 'restore', [edit.id])}
    />
  )
  const filtered = searching || !!tag
  return (
    <>
      <Navigation
        idx={idx}
        current={searching ? '' : section}
        go={go}
        add={() => openProject()}
        settings={() => show('settings')}
        backup={() => show('backup')}
        visible={drawer}
        close={() => setDrawer(false)}
      />
      <div className="workspace">
        <header className="row">
          <button className="mobile" aria-label="Меню" onClick={() => setDrawer(true)}>
            <Menu />
          </button>
          <div className="search row">
            <Search />
            <input
              ref={search}
              type="search"
              placeholder="Поиск задач и заметок"
              aria-label="Поиск по задачам и заметкам"
              value={query}
              onChange={(e) => {
                setQuery(e.target.value)
                reset()
                setLimit({})
              }}
            />
            {!query && <small className="desktop">Ctrl F</small>}
          </div>
          <button
            className={'end ' + (tag ? 'selected' : '')}
            aria-label="Сортировка и фильтры"
            onClick={() => show('sort')}
          >
            <ListFilter />
          </button>
          <button
            className="new"
            aria-label={notes ? 'Новая заметка' : 'Новая задача'}
            onClick={() => startTask()}
          >
            <Plus />
            <span className="desktop">{notes ? 'Новая заметка' : 'Новая задача'}</span>
          </button>
        </header>
        <main ref={main}>
          <div className="page">
            <div className="row title">
              <div>
                {searching ? (
                  <p>Все задачи, заметки и архив</p>
                ) : (
                  ['today', 'tomorrow'].includes(section) && (
                    <p>{longDate(section === 'today' ? today : idx.tomorrow)}</p>
                  )
                )}
                <h1>{heading}</h1>
              </div>
              {active && !searching && (
                <button
                  className="bare end"
                  aria-label="Действия проекта"
                  onClick={() => show('projectMenu')}
                >
                  <CircleEllipsis />
                </button>
              )}
              {tag && (
                <button
                  className="end"
                  onClick={() => {
                    setTag('')
                    reset()
                  }}
                >
                  #{tag}
                  <X />
                </button>
              )}
            </div>
            {!searching && section === 'today' && (
              <section className="hero card">
                <div className="row wrap">
                  <div>
                    <h2>
                      {!total ? 'День свободен' : !idx.lists.today.length ? 'План выполнен' : 'Прогресс дня'}
                    </h2>
                    <p>
                      {!total
                        ? 'Можно запланировать новую задачу.'
                        : 'Выполнено ' + idx.lists.done.length + ' из ' + total}
                    </p>
                  </div>
                  {!!idx.lists.late.length && (
                    <span className="row end danger pill">
                      <Clock3 />
                      Просрочено: {idx.lists.late.length}
                    </span>
                  )}
                </div>
                {total > 0 && <progress value={idx.lists.done.length} max={total} />}
              </section>
            )}
            {!searching && section === 'calendar' && (
              <Calendar
                idx={idx}
                day={day}
                set={(n) => {
                  setDay(n)
                  reset()
                }}
              />
            )}
            {!searching && section === 'archive' && !!archived.length && (
              <details className="card">
                <summary>Проекты в архиве ({archived.length})</summary>
                {archived.map((p) => (
                  <div key={p.id} className="row">
                    <i className="dot" style={{ backgroundColor: p.color }} />
                    {p.title}
                    <button className="end" onClick={() => saveProject({ ...p, archived: false })}>
                      Восстановить
                    </button>
                  </div>
                ))}
              </details>
            )}
            {canCreate && (
              <form
                className="quick card row"
                onSubmit={(e) => {
                  e.preventDefault()
                  if (quick.trim()) saveTask({ ...draft(section, day, today), title: quick })
                }}
              >
                <Plus />
                <input
                  placeholder={notes ? 'Быстрая заметка' : 'Быстро добавить задачу'}
                  value={quick}
                  onChange={(e) => setQuick(e.target.value)}
                />
                {!!quick.trim() && <button className="bare accent">Добавить</button>}
              </form>
            )}
            {panel === 'inline' && !placement && editor}
            {!displayed.length && panel !== 'inline' && (
              <section className="empty card">
                <Symbol />
                <h3>
                  {filtered
                    ? 'Совпадений нет'
                    : notes
                      ? 'Заметок пока нет'
                      : section === 'archive'
                        ? 'Архив пуст'
                        : section === 'trash'
                          ? 'Корзина пуста'
                          : 'Задач пока нет'}
                </h3>
                {filtered ? (
                  <p>Попробуйте другой запрос или сбросьте фильтр.</p>
                ) : section === 'inbox' ? (
                  <p>Сюда попадают новые задачи без даты и проекта.</p>
                ) : section === 'archive' ? (
                  <p>Здесь будут завершённые задачи.</p>
                ) : section === 'trash' ? (
                  <p>Из корзины задачи можно восстановить.</p>
                ) : null}
                {!data.tasks.length && !filtered && section === 'today' && (
                  <button onClick={() => file.current?.click()}>Перенести задачи из SingularityApp…</button>
                )}
              </section>
            )}
            {displayed.map((g) => (
              <section className="group" key={g.key}>
                <h3 className={g.key === 'late' ? 'danger' : ''}>
                  {g.title}
                  <small>{g.tasks.length}</small>
                </h3>
                {g.tasks.slice(0, limit[g.key] ?? 32).map((t) => (
                  <Fragment key={t.id}>
                    <TaskRow
                      t={t}
                      idx={idx}
                      selected={selected.includes(t.id)}
                      edit={() => startTask(t)}
                      toggle={() =>
                        t.trashed != null
                          ? act('restore', [t.id])
                          : t.isNote
                            ? startTask(t)
                            : act(open(t) ? 'complete' : 'reopen', [t.id])
                      }
                      context={() => {
                        if (!selected.includes(t.id)) selectTask(t.id)
                        show('actions')
                      }}
                      click={(e) => {
                        const grip = (e.target as HTMLElement).closest('.grip')
                        const touch = matchMedia('(pointer:coarse)').matches
                        if (touch && !selected.length && !grip) startTask(t)
                        else selectTask(t.id, !!grip || touch || e.ctrlKey || e.metaKey, e.shiftKey)
                      }}
                      drag={(e) =>
                        startDrag(
                          e,
                          t.title +
                            (selected.includes(t.id) && selected.length > 1 ? ' · ' + selected.length : ''),
                          () => selectTask(t.id, true),
                          (to, after) => move(g, t, to, after),
                        )
                      }
                    />
                    {panel === 'inline' && placement === t.id && editor}
                  </Fragment>
                ))}
                {g.tasks.length > (limit[g.key] ?? 32) && (
                  <button onClick={() => setLimit({ ...limit, [g.key]: (limit[g.key] ?? 32) + 70 })}>
                    Показать ещё
                  </button>
                )}
              </section>
            ))}
          </div>
        </main>
        {!!chosen.length && (
          <div className="selection row">
            <b>Выбрано: {chosen.length}</b>
            <button aria-label="Снять выделение" className="bare" onClick={reset}>
              <X />
            </button>
            <span className="end" />
            {hasOpen && (
              <button onClick={dateEdit} aria-label="Дата">
                <CalendarDays />
                <span className="desktop">Дата</span>
              </button>
            )}
            {!hasTrash && (
              <button aria-label="Проект" onClick={() => show('move')}>
                <Folder />
                <span className="desktop">Проект</span>
              </button>
            )}
            <button aria-label="Действия" onClick={() => show('actions')}>
              <Ellipsis />
              <span className="desktop">Действия</span>
            </button>
          </div>
        )}
      </div>
      {panel === 'task' && editor}
      {panel === 'project' && <ProjectEditor project={project} save={saveProject} close={close} />}
      {panel === 'projectMenu' && active && (
        <Modal title={active.title} close={close}>
          <button onClick={() => openProject(active)}>Редактировать проект…</button>
          <button onClick={() => saveProject({ ...active, archived: true })}>Переместить в архив</button>
        </Modal>
      )}
      {panel === 'actions' && (
        <Modal title="Действия" close={close}>
          {chosen.length === 1 && (
            <button onClick={() => startTask(chosen[0])}>
              {chosen[0].isNote ? 'Открыть заметку' : 'Открыть задачу'}
            </button>
          )}
          {hasOpen && (
            <>
              <button onClick={dateEdit}>Изменить дату и время…</button>
              <button
                onClick={() => {
                  setRule(chosen.length === 1 ? chosen[0].repeatRule : undefined)
                  show('repeat')
                }}
              >
                Повторять…
              </button>
              <button onClick={() => act('complete')}>Завершить</button>
            </>
          )}
          {!hasTrash && (
            <>
              {chosen.some((t) => t.completed != null) && (
                <button onClick={() => act('reopen')}>Вернуть в работу</button>
              )}
              <button onClick={() => show('priority')}>Приоритет</button>
              <button onClick={() => show('move')}>Изменить проект</button>
              {chosen.length === 1 &&
                chosen[0].projectID &&
                idx.projects.get(chosen[0].projectID)?.archived === false && (
                  <button onClick={() => go('project/' + chosen[0].projectID)}>Показать в проекте</button>
                )}
              {hasOpen && <button onClick={() => act('note')}>Преобразовать в заметки</button>}
              <button onClick={() => act('duplicate')}>Дублировать</button>
            </>
          )}
          <button
            onClick={() => {
              copy(chosen.map((t) => t.title).join('\n'))
                .then(() => notify('Скопировано'))
                .catch(report)
              close()
            }}
          >
            Скопировать названия
          </button>
          {hasTrash ? (
            <button onClick={() => act('restore')}>Восстановить</button>
          ) : (
            <button className="danger" onClick={() => act('trash')}>
              В корзину
            </button>
          )}
        </Modal>
      )}
      {panel === 'date' && (
        <Modal title="Дата и время" close={close}>
          <form
            onSubmit={(e) => {
              e.preventDefault()
              act({
                day: parse(newDay, time),
                time: time ? true : chosen.length > 1 && !allDay ? undefined : false,
              })
            }}
          >
            <div className="columns">
              <label>
                Дата
                <input required type="date" value={newDay} onChange={(e) => changeDay(e.target.value)} />
              </label>
              <label>
                Время
                <input type="time" value={time} onChange={(e) => setTime(e.target.value)} />
              </label>
            </div>
            {chosen.length > 1 && !time && (
              <label className="row">
                <input type="checkbox" checked={allDay} onChange={(e) => setAllDay(e.target.checked)} />
                Убрать время у всех
              </label>
            )}
            <div className="row">
              <button type="button" onClick={() => act({ day: undefined })}>
                Без даты
              </button>
              <button type="button" onClick={() => act('someday')}>
                Когда-нибудь
              </button>
            </div>
            <Footer cancel={close} title="Применить" />
          </form>
        </Modal>
      )}
      {panel === 'repeat' && (
        <Modal title="Повтор задач" close={close}>
          <form
            onSubmit={(e) => {
              e.preventDefault()
              act({ rule })
            }}
          >
            <Repeat rule={rule} set={setRule} />
            <Footer cancel={close} title="Применить" />
          </form>
        </Modal>
      )}
      {panel === 'move' && (
        <Modal title="Изменить проект" close={close}>
          {hasOpen && <button onClick={() => act('inbox')}>Входящие</button>}
          <button onClick={() => act({ project: undefined })}>Без проекта</button>
          {idx.active.map((p) => (
            <button key={p.id} onClick={() => act({ project: p.id })}>
              <i className="dot" style={{ backgroundColor: p.color }} />
              {p.title}
            </button>
          ))}
        </Modal>
      )}
      {panel === 'priority' && (
        <Modal title="Приоритет" close={close}>
          {priorities.map((p, i) => (
            <button key={i} onClick={() => act({ priority: i })}>
              {p}
            </button>
          ))}
        </Modal>
      )}
      {panel === 'sort' && (
        <Modal title="Сортировка и фильтры" close={close}>
          <label>
            Сортировка
            <select
              value={sort}
              onChange={(e) => {
                setSort(e.target.value as Sort)
                reset()
              }}
            >
              {Object.entries(sorts).map(([v, k]) => (
                <option key={v} value={v}>
                  {k}
                </option>
              ))}
            </select>
          </label>
          <label>
            Тег
            <select
              value={tag}
              onChange={(e) => {
                setTag(e.target.value)
                reset()
              }}
            >
              <option value="">Все теги</option>
              {idx.tags.map((t) => (
                <option key={t}>{t}</option>
              ))}
            </select>
          </label>
          <button className="primary" onClick={close}>
            Готово
          </button>
        </Modal>
      )}
      {panel === 'settings' && (
        <Modal title="Настройки" close={close}>
          <label>
            Оформление
            <select value={theme} onChange={(e) => setTheme(e.target.value as keyof typeof themes)}>
              {Object.entries(themes).map(([v, k]) => (
                <option key={v} value={v}>
                  {k}
                </option>
              ))}
            </select>
          </label>
          <label>
            Цвет акцента
            <select value={accent} onChange={(e) => setAccent(e.target.value as keyof typeof accents)}>
              {Object.entries(accents).map(([v, k]) => (
                <option key={v} value={v}>
                  {k}
                </option>
              ))}
            </select>
          </label>
          {installed && (
            <button
              onClick={() => {
                allow()
                close()
              }}
            >
              Разрешить уведомления
            </button>
          )}
          <button onClick={() => show('backup')}>
            <HardDrive />
            Резервные копии
          </button>
          <p>Данные хранятся на этом устройстве.</p>
          <button className="primary" onClick={close}>
            Готово
          </button>
        </Modal>
      )}
      <input
        type="file"
        hidden
        ref={file}
        accept=".json,application/json"
        onChange={async (e) => {
          const f = e.target.files?.[0]
          e.target.value = ''
          if (!f) return
          try {
            setPlan(preview(await f.text(), current.current))
            show('import')
          } catch {
            close()
            setError('Не удалось прочитать файл. Выберите копию «Порядка» или SingularityApp в формате JSON.')
          }
        }}
      />
      {panel === 'backup' && (
        <Modal title="Резервные копии" close={close}>
          <button onClick={() => file.current?.click()}>Выбрать резервную копию…</button>
          <button
            onClick={() => {
              backup(data).catch(report)
              close()
            }}
          >
            Сохранить резервную копию…
          </button>
        </Modal>
      )}
      {panel === 'import' && plan && (
        <Modal title={plan.native ? 'Импорт резервной копии' : 'Перенос из SingularityApp'} close={close}>
          <p>
            Будет добавлено задач и заметок: {plan.tasks.length}. Проектов: {plan.projects.length}.
          </p>
          <p>Записи, уже добавленные из этой копии, пропускаются.</p>
          {plan.unsupported > 0 && <p>Неподдерживаемых правил повтора: {plan.unsupported}</p>}
          <button
            className="primary"
            disabled={!plan.tasks.length && !plan.projects.length}
            onClick={() => {
              commit({
                ...data,
                tasks: data.tasks.concat(plan.tasks),
                projects: data.projects.concat(plan.projects),
              })
              setPlan(undefined)
              go('today')
            }}
          >
            Импортировать
          </button>
        </Modal>
      )}
      {notice && (
        <div className="toast" role="status">
          {notice}
        </div>
      )}
      {error && (
        <Modal
          title="Порядок"
          close={() => {
            if (!failed.current) setError('')
            else location.reload()
          }}
        >
          <p>{error}</p>
          <button onClick={() => (failed.current ? location.reload() : setError(''))}>
            {failed.current ? 'Открыть заново' : 'Закрыть'}
          </button>
        </Modal>
      )}
    </>
  )
}
const root = createRoot(document.getElementById('root')!)
load()
  .then((initial) => root.render(<App initial={initial} />))
  .catch(() =>
    root.render(
      <section className="empty">
        <h2>База данных недоступна</h2>
        <button onClick={() => location.reload()}>Попробовать снова</button>
      </section>,
    ),
  )
if (isSecureContext && !installed && 'serviceWorker' in navigator)
  navigator.serviceWorker.register('./sw.js')
