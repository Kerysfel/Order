import { date, seconds } from './model.ts'
export const first = (text: string) => text[0].toUpperCase() + text.slice(1)
const long = new Intl.DateTimeFormat('ru-RU', { weekday: 'long', day: 'numeric', month: 'long' })
const short = new Intl.DateTimeFormat('ru-RU', { day: 'numeric', month: 'short' })
const month = new Intl.DateTimeFormat('ru-RU', { month: 'long', year: 'numeric' })
export const longDate = (n: number) => first(long.format(date(n)))
export const shortDate = (n: number) => short.format(date(n))
export const monthLabel = (n: number) => first(month.format(date(n))).replace(/\sг\.$/, '')
const padded = (v: number) => String(v).padStart(2, '0')
export function iso(n: number) {
  const d = date(n)
  return [d.getFullYear(), padded(d.getMonth() + 1), padded(d.getDate())].join('-')
}
export function clock(n: number) {
  const d = date(n)
  return padded(d.getHours()) + ':' + padded(d.getMinutes())
}
export const parse = (day: string, time = '00:00') => seconds(new Date(day + 'T' + (time || '00:00')))
export const weekdays = ['ПН', 'ВТ', 'СР', 'ЧТ', 'ПТ', 'СБ', 'ВС']
export const priorities = ['Обычный', 'Средний', 'Высокий']
