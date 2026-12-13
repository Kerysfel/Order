import {
  date,
  draft,
  empty,
  midnight,
  seconds,
  snapshot,
  type Frequency,
  type Rule,
  type Snapshot,
  type Task,
} from './model.ts'
import { z } from 'zod'

const row = z.record(z.string(), z.unknown())
const source = z.object({
  created: z.string().optional(),
  data: z.object({
    projects: z.array(row),
    tasks: z.array(row),
    notes: z.array(row).default([]),
    tags: z.array(row).default([]),
  }),
})
type Row = z.infer<typeof row>
function string(v: unknown) {
  return typeof v === 'string' ? v : ''
}
function stamp(v: unknown) {
  const d = new Date(string(v))
  return Number.isFinite(d.getTime()) ? seconds(d) : undefined
}
function reminder(v: unknown) {
  const values = Array.isArray(v) ? v.filter((x) => Number.isSafeInteger(x) && x >= 0) : []
  return values.length ? Math.min(...values) : undefined
}
function convertRule(raw: Row): Rule | undefined {
  const repeat = row.safeParse(raw.repeat).data
  if (!repeat) return
  const types = new Map<string, Frequency>([
    ['EVERYDAY', 'daily'],
    ['EVERYWEEK', 'weekly'],
    ['EVERYMONTH', 'monthly'],
    ['EVERYYEAR', 'yearly'],
  ])
  const frequency = types.get(string(repeat.type))
  if (!frequency) return
  const ending = row.safeParse(raw.ending).data
  const start = stamp(raw.startTime)
  return {
    frequency,
    interval: Math.max(Number(repeat.interval) || 1, 1),
    weekdays:
      frequency === 'weekly' && Array.isArray(repeat.days)
        ? repeat.days.filter((i) => i >= 0 && i <= 6).map((i) => Number(i) + 1)
        : [],
    until: ending?.type === 'DATE' ? stamp(ending.date) : undefined,
    remaining:
      ending?.type === 'ITERATION' && ending.limit != null
        ? Math.max(0, Number(ending.limit) - Number(ending.iterations ?? 0))
        : undefined,
    onCompletion: !!raw.onlyOnComplete,
    paused: !!raw.paused,
    fromCompletion: !!raw.startAfterComplete,
    anchorDay: start != null ? date(start).getDate() : undefined,
  }
}
function singularity(input: unknown) {
  const { created, data } = source.parse(input)
  const projects = data.projects
    .filter((p) => !p._removed && string(p.id) && string(p.title).trim())
    .map((p) => ({
      id: string(p.id),
      title: string(p.title),
      color: string(p.color) || '#7C5CE5',
      parentID: string(p.parent) || undefined,
      order: Number(p.parentOrder) || 0,
      archived: stamp(p.deleteDate) != null,
    }))
  const projectIds = new Set(projects.map((p) => p.id))
  const notes = new Map<string, Set<string>>()
  for (const n of data.notes) {
    const id = string(n.containerId),
      text = string(n.content)
    if (!id || n._removed || !text.trim()) continue
    if (!notes.has(id)) notes.set(id, new Set())
    notes.get(id)!.add(text)
  }
  const tags = new Map(data.tags.map((r) => [string(r.id), string(r.title)]))
  const rows = data.tasks.filter((r) => !r._removed && string(r.id))
  const known = new Set(rows.map((r) => string(r.id)))
  const templates = new Map(rows.filter((r) => r.recurrence).map((r) => [string(r.id), r]))
  const tasks: Task[] = []
  let unsupported = 0
  for (const r of rows) {
    if (r.recurrence) continue
    const id = string(r.id),
      time = stamp(r.start),
      generator = string(r.recurrenceGeneratorId)
    const createdAt = stamp(r.createdDate) ?? stamp(created) ?? seconds()
    tasks.push({
      ...draft('', 0),
      id,
      title: string(r.title).trim() || 'Без названия',
      created: createdAt,
      projectID: projectIds.has(string(r.projectId)) ? string(r.projectId) : undefined,
      parentID: string(r.parentId) || undefined,
      notes: notes.has(id) ? [...notes.get(id)!].join('\n\n') : string(r.note),
      scheduled: time != null && !r.useTime ? midnight(time) : time,
      usesTime: !!r.useTime,
      reminderMinutes: reminder(r.notifies),
      tags: Array.isArray(r.tags) ? r.tags.flatMap((k) => tags.get(k) || []) : [],
      someday: !!r.deferred,
      inInbox: !!r.showInBasket,
      priority: r.priority === 0 ? 2 : 0,
      trashed: stamp(r.deleteDate),
      completed:
        r.checked || r.complete ? (stamp(r.journalDate) ?? stamp(r.modificatedDate) ?? createdAt) : undefined,
      seriesID: templates.has(generator) ? generator : undefined,
    })
  }
  for (const [id, r] of templates) {
    if (stamp(r.deleteDate) != null) continue
    const raw = row.parse(r.recurrence),
      rule = convertRule(raw)
    if (!rule) {
      unsupported++
      continue
    }
    const members = tasks
      .filter((t) => t.seriesID === id && t.trashed == null)
      .sort((a, b) => (b.scheduled ?? -Infinity) - (a.scheduled ?? -Infinity) || b.id.localeCompare(a.id))
    if (members[0]?.scheduled != null) {
      for (const t of members) if (t === members[0] || t.completed == null) t.repeatRule = rule
    } else {
      const n = stamp(raw.nextTime) ?? stamp(raw.startTime)
      if (
        n == null ||
        rule.paused ||
        (rule.remaining ?? 1) <= 0 ||
        (rule.until != null && midnight(n) > midnight(rule.until))
      )
        continue
      tasks.push({
        ...draft('', 0),
        id,
        title: string(r.title) || 'Повторяющаяся задача',
        seriesID: id,
        repeatRule: rule,
        scheduled: r.useTime ? n : midnight(n),
        usesTime: !!r.useTime,
        reminderMinutes: reminder(raw.notifies),
        projectID: projectIds.has(string(r.projectId)) ? string(r.projectId) : undefined,
        notes: notes.has(id) ? [...notes.get(id)!].join('\n\n') : string(r.note),
      })
    }
  }
  for (const [id, text] of notes)
    if (!known.has(id)) {
      const body = [...text].join('\n\n')
      tasks.push({
        ...draft('notes', 0),
        id: 'imported-note-' + id,
        title: body.split('\n')[0].slice(0, 120) || 'Заметка',
        notes: body,
        projectID: projectIds.has(id) ? id : undefined,
      })
    }
  return { data: snapshot.parse({ ...empty(), tasks, projects }), unsupported }
}
export function preview(text: string, existing: Snapshot) {
  const input = JSON.parse(text)
  const native = input?.format === 'poryadok-local'
  const { data, unsupported } = native ? { data: snapshot.parse(input), unsupported: 0 } : singularity(input)
  function fresh<T extends { id: string; title: string }>(items: T[], old: T[]) {
    const ids = new Set(old.map((i) => i.id))
    return items.filter((i) => {
      if (!i.title.trim() || ids.has(i.id)) return false
      ids.add(i.id)
      return true
    })
  }
  return {
    native,
    unsupported,
    tasks: fresh(data.tasks, existing.tasks),
    projects: fresh(data.projects, existing.projects),
  }
}
