import { z } from 'zod'

// The macOS v1 backup stores seconds since the Foundation reference date.
const epoch = Date.UTC(2001, 0, 1)
export const seconds = (d = new Date()) => (d.getTime() - epoch) / 1000
export const date = (n: number) => new Date(epoch + n * 1000)
export function midnight(n = seconds()) {
  const d = date(n)
  d.setHours(0, 0, 0, 0)
  return seconds(d)
}
export function plus(n: number, days: number) {
  const d = date(n)
  d.setDate(d.getDate() + days)
  return seconds(d)
}
export function withTime(day: number, time: number) {
  const d = date(day),
    t = date(time)
  d.setHours(t.getHours(), t.getMinutes(), t.getSeconds(), 0)
  return seconds(d)
}
export function month(n: number, count: number, day = date(n).getDate()) {
  const d = date(n)
  d.setMonth(d.getMonth() + count + 1, 0)
  d.setDate(Math.min(day, d.getDate()))
  return seconds(d)
}
export const monday = (n: number) => plus(midnight(n), -((date(n).getDay() + 6) % 7))
export function grid(n: number, week = false) {
  const first = week ? monday(n) : monday(month(n, 0, 1))
  const end = week ? plus(first, 7) : month(n, 1, 1)
  const days: number[] = []
  for (let d = first; d < end || days.length % 7; d = plus(d, 1)) days.push(d)
  return days
}
export const uuid = () => {
  const bytes = crypto.getRandomValues(new Uint8Array(16))
  bytes[6] = 64 | (bytes[6] & 15)
  bytes[8] = 128 | (bytes[8] & 63)
  return Array.from(
    bytes,
    (b, i) => ([4, 6, 8, 10].includes(i) ? '-' : '') + b.toString(16).padStart(2, '0'),
  ).join('')
}
export const fold = (s: string) => s.trim().toLowerCase().normalize('NFD').replace(/\p{M}/gu, '')
export const frequencies = {
  daily: 'Каждый день',
  weekly: 'Каждую неделю',
  monthly: 'Каждый месяц',
  yearly: 'Каждый год',
}
const id = z.string().min(1)
const timestamp = z.number().min(-63113904000).max(252423993599)
const rule = z.object({
  frequency: z.enum(['daily', 'weekly', 'monthly', 'yearly']),
  interval: z.int(),
  weekdays: z.array(z.int().min(1).max(7)),
  until: timestamp.optional(),
  remaining: z.int().optional(),
  onCompletion: z.boolean(),
  paused: z.boolean(),
  fromCompletion: z.boolean(),
  anchorDay: z.int().min(1).max(31).optional(),
})
const project = z.object({
  id,
  title: z.string(),
  color: z.string(),
  parentID: id.optional(),
  order: z.int(),
  archived: z.boolean(),
})
const task = z.object({
  id,
  title: z.string(),
  notes: z.string(),
  projectID: id.optional(),
  parentID: id.optional(),
  scheduled: timestamp.optional(),
  usesTime: z.boolean(),
  reminderMinutes: z.int().optional(),
  priority: z.int().min(0).max(2),
  tags: z.array(z.string()),
  checklist: z.array(z.object({ id, title: z.string(), checked: z.boolean() })),
  someday: z.boolean(),
  inInbox: z.boolean(),
  isNote: z.boolean(),
  created: timestamp,
  completed: timestamp.optional(),
  trashed: timestamp.optional(),
  repeatRule: rule.optional(),
  seriesID: id.optional(),
  previousID: id.optional(),
  manualOrders: z.record(z.string(), z.int()).optional(),
})
export const snapshot = z.object({
  format: z.literal('poryadok-local'),
  version: z.literal(1),
  tasks: z.array(task),
  projects: z.array(project),
})
export type Snapshot = z.infer<typeof snapshot>
export type Project = z.infer<typeof project>
export type Task = z.infer<typeof task>
export type Rule = z.infer<typeof rule>
export type Frequency = Rule['frequency']
export const empty = (): Snapshot => ({ format: 'poryadok-local', version: 1, tasks: [], projects: [] })
export const open = (t: Task) => t.trashed == null && t.completed == null
export function draft(section: string, day: number, today = midnight()): Task {
  return {
    id: uuid(),
    title: '',
    notes: '',
    priority: 0,
    usesTime: false,
    created: seconds(),
    tags: [],
    checklist: [],
    projectID: section.startsWith('project/') ? section.slice(8) : undefined,
    scheduled:
      section === 'today'
        ? today
        : section === 'tomorrow'
          ? plus(today, 1)
          : section === 'calendar'
            ? day
            : undefined,
    inInbox: section === 'inbox',
    someday: section === 'someday',
    isNote: section === 'notes',
  }
}
export function normalize(t: Task, original?: Task): Task {
  const v = { ...t, title: t.title.trim(), checklist: t.checklist.filter((c) => c.title.trim()) }
  if (v.isNote) {
    v.scheduled = undefined
    v.someday = false
    v.inInbox = false
  }
  if (v.scheduled == null) {
    v.repeatRule = undefined
    v.usesTime = false
  } else {
    v.someday = false
    v.inInbox = false
    if (!v.usesTime) v.scheduled = midnight(v.scheduled)
    if (v.repeatRule) {
      v.seriesID ??= v.id
      if (original?.scheduled !== v.scheduled || !v.repeatRule.anchorDay)
        v.repeatRule = { ...v.repeatRule, anchorDay: date(v.scheduled).getDate() }
    }
  }
  if (v.projectID) v.inInbox = false
  if (!v.usesTime) v.reminderMinutes = undefined
  return v
}
export function next(n: number, r: Rule, pivot: number) {
  if (r.paused || (r.remaining ?? 1) <= 0) return
  const interval = Math.min(366, Math.max(1, r.interval))
  const anchor = r.anchorDay ?? date(n).getDate()
  let current = r.fromCompletion ? withTime(pivot, n) : n
  for (let tries = 0; tries < 4000; tries++) {
    let candidate: number
    switch (r.frequency) {
      case 'weekly': {
        candidate = plus(current, 7 * interval)
        for (let i = 1; i <= 7 && r.weekdays.length; i++) {
          const day = plus(current, i)
          if (!r.weekdays.includes(date(day).getDay() + 1)) continue
          candidate = monday(day) === monday(current) ? day : plus(day, 7 * (interval - 1))
          break
        }
        break
      }
      case 'monthly':
      case 'yearly':
        candidate = month(current, interval * (r.frequency === 'monthly' ? 1 : 12), anchor)
        break
      default:
        candidate = plus(current, interval)
    }
    if (
      !Number.isFinite(candidate) ||
      candidate <= current ||
      (r.until != null && midnight(candidate) > midnight(r.until))
    )
      return
    if (candidate > pivot) return candidate
    current = candidate
  }
}
function duplicate(t: Task): Task {
  return {
    ...t,
    id: uuid(),
    created: seconds(),
    completed: undefined,
    trashed: undefined,
    manualOrders: undefined,
    checklist: t.checklist.map((c) => ({ id: uuid(), title: c.title, checked: false })),
  }
}
function advance(t: Task, all: Task[], pivot: number) {
  const rule = t.repeatRule,
    n = t.scheduled,
    seriesID = t.seriesID ?? t.id
  if (
    !rule ||
    n == null ||
    t.someday ||
    all.some((a) => a.seriesID === seriesID && a.trashed == null && a.scheduled != null && a.scheduled > n)
  )
    return
  const scheduled = next(n, rule, Math.max(pivot, n))
  if (scheduled == null) return
  return {
    ...duplicate(t),
    previousID: t.id,
    seriesID,
    scheduled,
    repeatRule: { ...rule, remaining: rule.remaining == null ? undefined : rule.remaining - 1 },
  }
}
export function tick(s: Snapshot, today = midnight()): Snapshot {
  const archived = new Set(s.projects.filter((p) => p.archived).map((p) => p.id))
  const latest = new Map<string, Task>()
  for (const t of s.tasks) {
    if (
      t.trashed != null ||
      t.someday ||
      t.repeatRule?.onCompletion !== false ||
      t.scheduled == null ||
      t.scheduled >= today ||
      archived.has(t.projectID ?? '')
    )
      continue
    const id = t.seriesID ?? t.id
    if ((latest.get(id)?.scheduled ?? -Infinity) < t.scheduled) latest.set(id, t)
  }
  const created: Task[] = []
  for (const t of latest.values()) {
    const following = advance(t, s.tasks, today - 1)
    if (following) created.push(following)
  }
  return created.length ? { ...s, tasks: s.tasks.concat(created) } : s
}

export type Action =
  | 'complete'
  | 'reopen'
  | 'restore'
  | 'trash'
  | 'duplicate'
  | 'inbox'
  | 'someday'
  | 'note'
  | { project?: string }
  | { priority: number }
  | { rule?: Rule }
  | { day?: number; time?: boolean }
export function apply(s: Snapshot, ids: string[], action: Action, now = seconds()): Snapshot {
  const selected = new Set(ids),
    created: Task[] = [],
    advanced = new Set<string>()
  const tasks = s.tasks.map((t) => {
    if (!selected.has(t.id) || (t.trashed != null && action !== 'restore')) return t
    if (action === 'restore') return { ...t, trashed: undefined }
    if (action === 'trash') return { ...t, trashed: now }
    if (action === 'reopen') return { ...t, completed: undefined }
    if (action === 'duplicate') {
      created.push({
        ...duplicate(t),
        parentID: undefined,
        repeatRule: undefined,
        seriesID: undefined,
        previousID: undefined,
      })
      return t
    }
    if (typeof action === 'object') {
      if ('priority' in action) return { ...t, priority: action.priority }
      if ('project' in action)
        return {
          ...t,
          projectID: action.project,
          parentID: action.project === t.projectID ? t.parentID : undefined,
          inInbox: action.project ? false : t.inInbox,
        }
    }
    if (!open(t) || t.isNote) return t
    switch (action) {
      case 'complete': {
        const series = t.seriesID ?? t.id
        if (!advanced.has(series)) {
          const following = advance(t, s.tasks, t.repeatRule?.onCompletion ? now : midnight(now) - 1)
          if (following) {
            created.push(following)
            advanced.add(series)
          }
        }
        return { ...t, completed: now }
      }
      case 'inbox':
        return normalize(
          {
            ...t,
            inInbox: true,
            projectID: undefined,
            parentID: undefined,
            scheduled: undefined,
            someday: false,
          },
          t,
        )
      case 'someday':
        return { ...t, someday: true, inInbox: false }
      case 'note':
        return normalize({ ...t, isNote: true, seriesID: undefined }, t)
      default:
        if ('rule' in action)
          return normalize(
            {
              ...t,
              repeatRule: action.rule,
              scheduled: t.scheduled ?? (action.rule ? midnight(now) : undefined),
            },
            t,
          )
        if ('day' in action) {
          const scheduled =
            action.day != null && action.time == null && t.usesTime && t.scheduled != null
              ? withTime(action.day, t.scheduled)
              : action.day
          return normalize({ ...t, scheduled, usesTime: action.time ?? t.usesTime }, t)
        }
        return t
    }
  })
  return { ...s, tasks: tasks.concat(created) }
}
