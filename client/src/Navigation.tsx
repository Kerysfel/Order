import {
  Sun,
  Sunrise,
  Inbox,
  List,
  CalendarDays,
  SquareDashed,
  MoonStar,
  NotepadText,
  Archive,
  Trash2,
  Settings,
  HardDrive,
  Plus,
  type LucideIcon,
} from 'lucide-react'
import type { Index } from './lists.ts'
export const sections: Record<string, [string, LucideIcon]> = {
  today: ['Сегодня', Sun],
  tomorrow: ['Завтра', Sunrise],
  inbox: ['Входящие', Inbox],
  plans: ['Планы', List],
  calendar: ['Календарь', CalendarDays],
  unassigned: ['Без проекта', SquareDashed],
  someday: ['Когда-нибудь', MoonStar],
  notes: ['Заметки', NotepadText],
  archive: ['Архив', Archive],
  trash: ['Корзина', Trash2],
}
export function Navigation({
  idx,
  current,
  go,
  add,
  settings,
  backup,
  visible,
  close,
}: {
  idx: Index
  current: string
  go: (s: string) => void
  add: () => void
  settings: () => void
  backup: () => void
  visible: boolean
  close: () => void
}) {
  const counts: Record<string, number> = {
    today: idx.lists.today.length + idx.lists.late.length,
    tomorrow: idx.byDay.get(idx.tomorrow)?.length ?? 0,
    inbox: idx.lists.inbox.length,
  }
  function link(key: string) {
    const [label, Icon] = sections[key]
    return (
      <button
        key={key}
        className={current === key ? 'active' : ''}
        onClick={() => go(key)}
        data-destination={
          ['today', 'tomorrow', 'inbox', 'someday', 'unassigned'].includes(key) ? key : undefined
        }
      >
        <Icon />
        <span>{label}</span>
        {counts[key] > 0 && <small className="end">{counts[key]}</small>}
      </button>
    )
  }
  return (
    <>
      {visible && <div className="shade" onClick={close} />}
      <aside className={visible ? 'show' : ''}>
        <div className="brand">
          <div className="mark">
            <i />
            <i />
            <i />
          </div>
          Порядок
        </div>
        <nav>
          <h4>Планирование</h4>
          {Object.keys(sections).slice(0, 5).map(link)}
          <h4>
            Проекты
            <button onClick={add} aria-label="Новый проект" className="bare">
              <Plus />
            </button>
          </h4>
          {idx.active.map((p) => {
            const key = 'project/' + p.id
            return (
              <button
                key={key}
                className={current === key ? 'active' : ''}
                onClick={() => go(key)}
                data-destination={key}
              >
                <i className="dot" style={{ backgroundColor: p.color, marginLeft: p.parentID ? 14 : 4 }} />
                <span>{p.title}</span>
              </button>
            )
          })}
          <h4>Хранилище</h4>
          {Object.keys(sections).slice(5).map(link)}
        </nav>
        <div className="sideFoot row">
          <button className="bare" onClick={settings}>
            <Settings />
            Настройки
          </button>
          <button className="bare end" aria-label="Резервные копии" onClick={backup}>
            <HardDrive />
          </button>
        </div>
      </aside>
    </>
  )
}
