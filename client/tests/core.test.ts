import { test } from 'node:test'
import assert from 'node:assert/strict'
import {
  apply,
  date,
  draft,
  empty,
  grid,
  midnight,
  next,
  normalize,
  plus,
  seconds,
  tick,
  type Rule,
} from '../src/model.ts'
import { index, groups, reorder } from '../src/lists.ts'
import { preview } from '../src/backup.ts'
const start = seconds(new Date(2027, 0, 31))
const rule: Rule = {
  frequency: 'monthly',
  anchorDay: 31,
  interval: 1,
  weekdays: [],
  paused: false,
  fromCompletion: false,
  onCompletion: true,
}
test('month, week and calendar boundaries', () => {
  const feb = next(start, rule, start)!
  assert.equal(date(feb).getDate(), 28)
  assert.equal(date(next(feb, rule, feb)!).getDate(), 31)
  assert.equal(grid(feb).length, 28)
  assert.equal(grid(seconds(new Date(2026, 10, 1))).length, 42)
  const monday = seconds(new Date(2026, 10, 30))
  const weekly = { ...rule, frequency: 'weekly' as const, weekdays: [2, 4], interval: 2 }
  assert.equal(next(monday, weekly, monday), plus(monday, 2))
  assert.equal(next(monday, weekly, plus(monday, 2)), plus(monday, 14))
  assert.equal(next(start, { ...rule, remaining: 0 }, start), undefined)
  assert.equal(next(start, { ...rule, until: start }, start), undefined)
})
const a = normalize({
  ...draft('today', start, start),
  title: 'Подъём',
  repeatRule: rule,
  checklist: [{ id: 'one', title: 'Вещи', checked: true }],
  tags: ['работа'],
})
test('repeat, reopen and restore keep a single successor and reset its checklist', () => {
  const done = apply({ ...empty(), tasks: [a] }, [a.id], 'complete', start + 60)
  const [first, second] = done.tasks
  assert.ok(first.completed)
  assert.equal(second.previousID, a.id)
  assert.notEqual(second.id, a.id)
  assert.equal(second.checklist[0].checked, false)
  const again = apply(apply(done, [a.id], 'reopen'), [a.id], 'complete', start + 180)
  assert.equal(again.tasks.length, 2)
  const trash = apply(again, [a.id], 'trash')
  assert.equal(index(trash, start).lists.trash.length, 1)
  assert.equal(index(apply(trash, [a.id], 'restore'), start).lists.archive.length, 1)
  const state = { ...empty(), tasks: [{ ...a, repeatRule: { ...rule, onCompletion: false } }] }
  const tomorrow = plus(start, 1)
  assert.equal(tick(tick(state, tomorrow), tomorrow).tasks.length, 2)
})
test('backup uses Swift epoch, filters duplicates and rejects unknown versions', () => {
  assert.equal(seconds(new Date('2001-01-01T00:00:00Z')), 0)
  const original = { ...empty(), tasks: [a] }
  const json = JSON.stringify(original)
  assert.deepEqual(preview(json, empty()).tasks, JSON.parse(json).tasks)
  assert.equal(preview(json, original).tasks.length, 0)
  assert.throws(() => preview('{"format":"poryadok-local","version":2}', original))
  assert.throws(() => preview('{"data":{"projects":[]}}', original))
})
test('Singularity projects, notes, tags, dates and rules', () => {
  const input = {
    data: {
      projects: [{ id: 'p', title: 'Дом' }],
      notes: [{ containerId: 'a', content: 'Домой' }],
      tags: [{ id: 'tag', title: 'Магазин' }],
      tasks: [
        {
          id: 'a',
          start: '2026-03-29T11:00:00Z',
          tags: ['tag'],
          projectId: 'p',
          recurrenceGeneratorId: 'r',
          notifies: [15, 5],
          priority: 0,
        },
        { id: 'r', recurrence: { repeat: { type: 'EVERYWEEK', days: [1, 3] } } },
      ],
    },
  }
  const result = preview(JSON.stringify(input), empty())
  const task = result.tasks[0]
  assert.equal(result.projects[0].title, 'Дом')
  assert.equal(task.notes, 'Домой')
  assert.equal(task.projectID, 'p')
  assert.equal(task.reminderMinutes, 5)
  assert.deepEqual(task.tags, ['Магазин'])
  assert.deepEqual(task.repeatRule?.weekdays, [2, 4])
  assert.equal(task.scheduled, midnight(task.scheduled))
})
test('manual order follows tomorrow into today, search matches checklist and tags', () => {
  const b = { ...a, id: 'b', title: 'Утро', created: a.created + 10 }
  const input = { ...empty(), tasks: [a, b] }
  const idx = index(input, plus(start, -1))
  assert.equal(groups(idx, 'today', 'подъем вещи', 'работа', 'date', start)[0].tasks.length, 1)
  const g = groups(idx, 'tomorrow', '', '', 'manual', start)[0]
  const state = reorder(input, g, ['b'], a.id, false)
  assert.deepEqual(
    groups(index(state, start), 'today', '', '', 'manual', start)[0].tasks.map((t) => t.id),
    ['b', a.id],
  )
  assert.equal(index(apply(state, ['b', a.id], 'someday'), start).lists.someday.length, 2)
})
