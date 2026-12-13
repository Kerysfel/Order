import { type Task, type Snapshot, fold, midnight, plus } from './model.ts'

export const sorts = {
  manual: 'Ручной порядок',
  date: 'По дате',
  priority: 'По приоритету',
  title: 'По названию',
  created: 'Сначала новые',
}
export type Sort = keyof typeof sorts
export type Group = { key: string; title: string; tasks: Task[]; scope: string }
const collator = new Intl.Collator('ru', { numeric: true, sensitivity: 'base' })
export function index(s: Snapshot, today: number) {
  const projects = new Map(s.projects.map((p) => [p.id, p]))
  const active = s.projects
    .filter((p) => !p.archived)
    .sort((a, b) => a.order - b.order || collator.compare(a.title, b.title))
  const tomorrow = plus(today, 1),
    week = plus(tomorrow, 7)
  const lists: Record<string, Task[]> = {
    today: [],
    late: [],
    done: [],
    archive: [],
    trash: [],
    notes: [],
    someday: [],
    unassigned: [],
    inbox: [],
    week: [],
    later: [],
    undated: [],
    open: [],
  }
  const byDay = new Map<number, Task[]>(),
    tags = new Set<string>()
  for (const t of s.tasks) {
    if (t.trashed != null) {
      lists.trash.push(t)
      continue
    }
    if (t.completed != null || projects.get(t.projectID ?? '')?.archived) {
      lists.archive.push(t)
      if (!t.isNote && t.completed != null && midnight(t.completed) === today) lists.done.push(t)
      continue
    }
    t.tags.forEach((v) => tags.add(v))
    if (t.isNote) {
      lists.notes.push(t)
      continue
    }
    lists.open.push(t)
    if (!t.projectID) lists.unassigned.push(t)
    if (t.someday) {
      lists.someday.push(t)
      continue
    }
    if (t.scheduled != null) {
      const day = midnight(t.scheduled)
      if (!byDay.has(day)) byDay.set(day, [])
      byDay.get(day)!.push(t)
      lists[day < today ? 'late' : day === today ? 'today' : day < week ? 'week' : 'later'].push(t)
    } else {
      if (t.inInbox || !t.projectID) lists.inbox.push(t)
      if (t.projectID) lists.undated.push(t)
    }
  }
  return { projects, active, lists, today, tomorrow, byDay, tags: [...tags].sort(collator.compare) }
}
export type Index = ReturnType<typeof index>
export function groups(idx: Index, section: string, query: string, tag: string, sort: Sort, day: number) {
  const { projects, lists, today, tomorrow, byDay } = idx
  const result: Group[] = []
  const terms = fold(query).split(/\s+/).filter(Boolean)
  const project = section.startsWith('project/')
  function add(key: string, title: string, values = lists[key]) {
    const scope =
      key === 'tomorrow'
        ? 'today'
        : project
          ? section + '/' + key
          : key === 'day'
            ? 'calendar/' + (day + 978307200) + '.0'
            : key
    const tasks = values.filter((t) => {
      if (tag && !t.tags.includes(tag)) return false
      if (!terms.length) return true
      const text = fold(
        [
          t.title,
          t.notes,
          projects.get(t.projectID ?? '')?.title,
          ...t.tags,
          ...t.checklist.map((c) => c.title),
        ].join(' '),
      )
      return terms.every((q) => text.includes(q))
    })
    if (!tasks.length) return
    tasks.sort((a, b) => {
      if (key === 'today' && (a.completed != null || b.completed != null))
        return (a.completed ?? Infinity) - (b.completed ?? Infinity)
      if (sort === 'manual') {
        const rank =
          (a.manualOrders?.[scope] ?? Number.MAX_SAFE_INTEGER) -
          (b.manualOrders?.[scope] ?? Number.MAX_SAFE_INTEGER)
        if (rank) return rank
      }
      if (sort === 'created' && a.created !== b.created) return b.created - a.created
      if (sort === 'title') {
        const order = collator.compare(a.title, b.title)
        if (order) return order
      }
      if (sort === 'priority' && a.priority !== b.priority) return b.priority - a.priority
      if ((sort === 'date' || sort === 'manual') && !['today', 'tomorrow'].includes(key)) {
        const order = (b.trashed ?? b.completed ?? -Infinity) - (a.trashed ?? a.completed ?? -Infinity)
        if (order) return order
      }
      return (
        (a.scheduled ?? Infinity) - (b.scheduled ?? Infinity) ||
        b.priority - a.priority ||
        a.created - b.created ||
        a.id.localeCompare(b.id)
      )
    })
    result.push({ key, title, tasks, scope })
  }
  const scheduled = (t: Task, d: number) => !t.someday && t.scheduled != null && midnight(t.scheduled) === d
  if (terms.length) add('search', 'Результаты', [...lists.open, ...lists.notes, ...lists.archive])
  else if (project) {
    const matches = (t: Task) => t.projectID === section.slice(8)
    add('open', 'Задачи', lists.open.filter(matches))
    add('notes', 'Заметки', lists.notes.filter(matches))
    add('done', 'В архиве', lists.archive.filter(matches))
  } else
    switch (section) {
      case 'today':
        add('late', 'Просрочено')
        add('today', 'На сегодня', lists.today.concat(lists.done.filter((t) => scheduled(t, today))))
        add(
          'completed-today',
          'Выполнено сегодня',
          lists.done.filter((t) => !scheduled(t, today)),
        )
        break
      case 'tomorrow':
        add('tomorrow', 'На завтра', [
          ...(byDay.get(tomorrow) ?? []),
          ...lists.done.filter((t) => scheduled(t, tomorrow)),
        ])
        break
      case 'plans':
        add('week', 'Ближайшие 7 дней')
        add('later', 'Позже')
        add('undated', 'Без даты')
        break
      case 'calendar':
        add('day', 'Задачи на день', byDay.get(day) ?? [])
        break
      default:
        add(
          section,
          (
            {
              notes: 'Заметки',
              archive: 'Задачи',
              trash: 'Удалённые задачи',
              someday: 'Задачи',
              unassigned: 'Задачи',
              inbox: 'Задачи',
            } as Record<string, string>
          )[section],
        )
    }
  return result
}
export function reorder(s: Snapshot, g: Group, ids: string[], target: string, after: boolean): Snapshot {
  if (ids.includes(target)) return s
  const selected = new Set(ids)
  const eligible = g.tasks.filter((t) => g.key !== 'today' || t.completed == null)
  const moving = eligible.filter((t) => selected.has(t.id)),
    rest = eligible.filter((t) => !selected.has(t.id))
  const pivot = rest.findIndex((t) => t.id === target)
  if (pivot < 0 || !moving.length) return s
  const at = pivot + Number(after)
  rest.splice(at, 0, ...moving)
  const ranks = new Map(rest.map((t, i) => [t.id, i * 1024]))
  return {
    ...s,
    tasks: s.tasks.map((t) =>
      ranks.has(t.id) && t.manualOrders?.[g.scope] !== ranks.get(t.id)
        ? { ...t, manualOrders: { ...t.manualOrders, [g.scope]: ranks.get(t.id)! } }
        : t,
    ),
  }
}
