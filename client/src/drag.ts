import type { PointerEvent } from 'react'
let lastMove = -Infinity
export const moved = () => performance.now() - lastMove < 260

export function startDrag(
  event: PointerEvent,
  caption: string,
  hold: () => void,
  drop: (to: HTMLElement, after: boolean) => void,
) {
  if (!event.isPrimary || event.button !== 0) return
  const touch = event.pointerType === 'touch'
  const grip = (event.target as HTMLElement).closest('.grip')
  const x = event.clientX,
    y = event.clientY
  const hint = document.createElement('div')
  hint.className = 'drag'
  hint.textContent = caption
  let target: HTMLElement | null = null,
    after = false,
    started = false
  const timer =
    touch && !grip
      ? setTimeout(() => {
          lastMove = performance.now()
          hold()
          clean()
        }, 470)
      : undefined
  function move(e: globalThis.PointerEvent) {
    if (!started && Math.hypot(e.clientX - x, e.clientY - y) < 5) return
    if (touch && !grip) {
      clean()
      return
    }
    if (!started) {
      document.body.append(hint)
      started = true
    }
    e.preventDefault()
    hint.style.left = Math.max(8, Math.min(innerWidth - hint.offsetWidth - 8, e.clientX + 10)) + 'px'
    hint.style.top = e.clientY + 15 + 'px'
    const el = document.elementFromPoint(e.clientX, e.clientY)
    const scroll = el?.closest('main,nav')
    if (scroll) {
      const box = scroll.getBoundingClientRect()
      if (e.clientY < box.top + 40) scroll.scrollTop -= 14
      if (e.clientY > box.bottom - 40) scroll.scrollTop += 14
    }
    target?.classList.remove('before', 'after', 'drop')
    target = el?.closest<HTMLElement>('[data-day],[data-destination],[data-task]') ?? null
    if (!target) return
    const box = target.getBoundingClientRect()
    after = e.clientY > box.top + box.height / 2
    target.classList.add(target.dataset.task ? (after ? 'after' : 'before') : 'drop')
  }
  function clean() {
    clearTimeout(timer)
    target?.classList.remove('before', 'after', 'drop')
    hint.remove()
    window.removeEventListener('pointermove', move)
    window.removeEventListener('pointerup', finish)
    window.removeEventListener('pointercancel', clean)
    window.removeEventListener('blur', clean)
    window.removeEventListener('keydown', cancel)
  }
  function finish() {
    clean()
    if (started) {
      lastMove = performance.now()
      if (target) drop(target, after)
    }
  }
  function cancel(e: KeyboardEvent) {
    if (e.key === 'Escape') clean()
  }
  window.addEventListener('pointermove', move, { passive: false })
  window.addEventListener('pointerup', finish)
  window.addEventListener('pointercancel', clean)
  window.addEventListener('blur', clean)
  window.addEventListener('keydown', cancel)
}
