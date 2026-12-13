import { useState } from 'react'
import { ChevronLeft, ChevronRight } from 'lucide-react'
import { date, grid, month, plus } from './model.ts'
import type { Index } from './lists.ts'
import { longDate, monthLabel, weekdays } from './format.ts'
export function Calendar({ idx, day, set }: { idx: Index; day: number; set: (day: number) => void }) {
  const [mode, modeTo] = useState(0)
  const step = (n: number) => set(mode === 0 ? month(day, n) : plus(day, n * (mode === 1 ? 7 : 1)))
  return (
    <section className="calendar card">
      <div className="row wrap">
        <h3>{mode === 2 ? longDate(day) : monthLabel(day)}</h3>
        <div className="segments end">
          {['Месяц', 'Неделя', 'День'].map((m, i) => (
            <button key={m} aria-pressed={mode === i} onClick={() => modeTo(i)}>
              {m}
            </button>
          ))}
        </div>
        <div className="row">
          <button onClick={() => set(idx.today)}>Сегодня</button>
          <button aria-label="Предыдущий период" onClick={() => step(-1)}>
            <ChevronLeft />
          </button>
          <button aria-label="Следующий период" onClick={() => step(1)}>
            <ChevronRight />
          </button>
        </div>
      </div>
      {mode === 2 ? (
        <button className="day" data-day={day}>
          {longDate(day)}
        </button>
      ) : (
        <div className={'grid ' + (mode === 1 ? 'week' : '')}>
          {weekdays.map((w) => (
            <span key={w}>{w}</span>
          ))}
          {grid(day, mode === 1).map((d) => (
            <button
              key={d}
              data-day={d}
              onClick={() => set(d)}
              aria-label={longDate(d)}
              className={[
                day === d ? 'selected' : '',
                idx.today === d ? 'accent' : '',
                mode === 0 && date(day).getMonth() !== date(d).getMonth() ? 'muted' : '',
              ].join(' ')}
            >
              {date(d).getDate()}
              {idx.byDay.has(d) && <b>{idx.byDay.get(d)!.length}</b>}
            </button>
          ))}
        </div>
      )}
    </section>
  )
}
