import { openDB } from 'idb'
import { type Snapshot, empty, date, open, snapshot } from './model.ts'

interface Alarm {
  id: string
  title: string
  at: number
}
type Command = 'load' | 'save' | 'reminders' | 'permission' | 'export' | 'copy' | 'theme'
interface Bridge {
  send: (name: Command, data: string) => Promise<string> | string
}
declare global {
  interface Window {
    planner?: Bridge
    AndroidPlanner?: Bridge
    webkit?: {
      messageHandlers?: {
        planner?: { postMessage: (command: { name: Command; data: string }) => Promise<string> }
      }
    }
    plannerBack?: () => boolean
  }
}
const ios = window.webkit?.messageHandlers?.planner
const native = window.planner ?? window.AndroidPlanner
export const installed = !!(native || ios)
export async function send(name: Command, data = '') {
  if (ios) return ios.postMessage({ name, data })
  const result = await native?.send(name, data)
  if (result === 'error') throw new Error('Не удалось выполнить действие на устройстве.')
  return result
}

const database = () =>
  openDB('poryadok', 1, {
    upgrade(db) {
      db.createObjectStore('tasks', { keyPath: 'id' })
      db.createObjectStore('projects', { keyPath: 'id' })
      db.createObjectStore('state')
    },
  })
export async function load() {
  if (ios) {
    const text = await send('load')
    return text ? snapshot.parse(JSON.parse(text)) : empty()
  }
  const db = await database()
  try {
    const tx = db.transaction(['tasks', 'projects', 'state'])
    const [tasks, projects, revision] = await Promise.all([
      tx.objectStore('tasks').getAll(),
      tx.objectStore('projects').getAll(),
      tx.objectStore('state').get('revision'),
    ])
    await tx.done
    version = revision ?? 0
    return snapshot.parse({ ...empty(), tasks, projects })
  } finally {
    db.close()
  }
}
let version = 0
export async function persist(previous: Snapshot, next: Snapshot) {
  if (ios) {
    await send('save', JSON.stringify(next))
    return
  }
  const db = await database()
  try {
    const tx = db.transaction(['tasks', 'projects', 'state'], 'readwrite')
    const state = tx.objectStore('state')
    if (((await state.get('revision')) ?? 0) !== version)
      throw new Error('Данные изменились в другом окне. Обновите страницу.')
    const requests: Promise<unknown>[] = []
    for (const table of ['tasks', 'projects'] as const) {
      const store = tx.objectStore(table)
      next[table].forEach((value, i) => {
        if (previous[table][i] !== value) requests.push(store.put(value))
      })
    }
    await Promise.all([...requests, state.put(version + 1, 'revision'), tx.done])
    version++
  } finally {
    db.close()
  }
}
export function alarms(s: Snapshot) {
  const archived = new Set(s.projects.filter((p) => p.archived).map((p) => p.id))
  const result: Alarm[] = []
  for (const t of s.tasks)
    if (
      open(t) &&
      !t.isNote &&
      !t.someday &&
      t.usesTime &&
      t.scheduled != null &&
      t.reminderMinutes != null &&
      !archived.has(t.projectID ?? '')
    ) {
      const at = date(t.scheduled).getTime() - t.reminderMinutes * 60000
      if (at > Date.now()) result.push({ id: t.id, title: t.title, at })
    }
  return result.sort((a, b) => a.at - b.at).slice(0, 48)
}
export async function backup(s: Snapshot) {
  const text = JSON.stringify(s)
  if (ios || window.AndroidPlanner) {
    await send('export', text)
    return
  }
  const link = document.createElement('a')
  link.download = 'Poryadok-' + new Date().toISOString().slice(0, 10) + '.json'
  link.href = URL.createObjectURL(new Blob([text], { type: 'application/json' }))
  link.click()
  setTimeout(() => URL.revokeObjectURL(link.href), 60000)
}
export async function copy(text: string) {
  if (installed) await send('copy', text)
  else await navigator.clipboard.writeText(text)
}
