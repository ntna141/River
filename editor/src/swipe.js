import { StateEffect, StateField } from "@codemirror/state"
import { Decoration, EditorView } from "@codemirror/view"
import { isolateHistory } from "@codemirror/commands"
import { itemAt, itemLines, moveItem } from "./lists.js"

const slop = 10
const holdAfter = 400
const edge = 30
const caretReach = 20
const flickSpeed = 0.5
const settles = 220

const setSwiped = StateEffect.define()
const swipedLine = Decoration.line({ class: "cm-swiped" })

const swiped = StateField.define({
  create: () => null,
  update(value, tr) {
    for (const effect of tr.effects) {
      if (!effect.is(setSwiped)) continue
      if (!effect.value) return null
      const { first, last } = effect.value
      const lines = Array.from({ length: last - first + 1 }, (_, index) => tr.state.doc.line(first + index))
      return Decoration.set(lines.map((line) => swipedLine.range(line.from)))
    }
    return tr.docChanged ? null : value
  },
  provide: (field) => EditorView.decorations.from(field, (value) => value ?? Decoration.none),
})

export const swipes = [
  swiped,
  EditorView.theme({
    ".cm-swiped": { transform: "translateX(var(--swipe, 0px))", transition: "transform var(--swipe-time, 0ms) cubic-bezier(0.2, 0.9, 0.3, 1)" },
  }),
]

function isNearCaret(view, { clientX, clientY }) {
  if (!view.hasFocus) return false
  const { main } = view.state.selection
  if (!main.empty) return true
  const rect = view.coordsAtPos(main.head)
  return Boolean(rect) && Math.abs(clientX - rect.left) < caretReach && clientY > rect.top - 4 && clientY < rect.bottom + 4
}

export function installListSwipe(view, tick) {
  let start = null
  let drag = null
  let settling = 0

  const slide = (offset, time = 0) => {
    view.dom.style.setProperty("--swipe", `${offset}px`)
    view.dom.style.setProperty("--swipe-time", `${time}ms`)
  }

  const settle = () => {
    drag = null
    view.contentDOM.getBoundingClientRect()
    slide(0, settles)
    clearTimeout(settling)
    settling = setTimeout(() => view.dispatch({ effects: setSwiped.of(null) }), settles)
  }

  const begin = () => {
    const line = start.line.isConnected ? view.posAtDOM(start.line) : null
    const item = line === null ? null : itemAt(view.state, line)
    if (!item) return false
    clearTimeout(settling)
    slide(0)
    drag = {
      line, x: start.x, step: parseFloat(getComputedStyle(view.dom).getPropertyValue("--list-step")) || 26,
      canGo: {},
      offset: 0, direction: 0, distance: 0, isArmed: false, speed: 0, at: start.at, last: start.x,
    }
    view.dispatch({ effects: setSwiped.of(itemLines(view.state, item)) })
    return true
  }

  const follow = (touch, now) => {
    const moved = touch.clientX - drag.x
    const direction = Math.sign(moved)
    const distance = Math.max(0, Math.abs(moved) - slop)
    const { step } = drag
    if (distance && view.state.field(swiped)) drag.canGo[direction] ??= Boolean(moveItem(view.state, drag.line, direction))
    const isAllowed = distance > 0 && drag.canGo[direction]
    const reach = !isAllowed ? Math.min(8, distance * 0.15) : distance <= step ? distance : step + Math.min(10, (distance - step) * 0.15)
    const isArmed = isAllowed && distance >= step * 0.9
    if (isArmed && !drag.isArmed) tick()
    if (now > drag.at) drag.speed = (touch.clientX - drag.last) / (now - drag.at)
    Object.assign(drag, { direction, isArmed, distance, offset: direction * reach, at: now, last: touch.clientX })
    slide(drag.offset)
  }

  const finish = (now) => {
    const { line, direction, isArmed, offset, step, canGo, distance, speed, at } = drag
    const isFlick = canGo[direction] && distance >= step * 0.3 && speed * direction >= flickSpeed && now - at < 80
    const move = (isArmed || isFlick) && view.state.field(swiped) ? moveItem(view.state, line, direction) : null
    if (move) {
      if (!isArmed) tick()
      view.dispatch({
        changes: move.changes, selection: view.state.selection.map(move.changes, 1), effects: setSwiped.of(move.lines),
        annotations: isolateHistory.of("full"), userEvent: "input.indent",
      })
      slide(offset - direction * step)
    }
    settle()
  }

  const giveUp = () => {
    start = null
    if (drag) settle()
  }

  view.contentDOM.addEventListener("touchstart", (event) => {
    if (drag || event.touches.length !== 1) return giveUp()
    const touch = event.touches[0]
    const target = event.target instanceof Element ? event.target : event.target?.parentElement
    const line = target?.closest(".cm-line")
    start = line && !target.closest("input, .cm-table-cell") && touch.clientX >= edge && !isNearCaret(view, touch)
      ? { line, x: touch.clientX, y: touch.clientY, at: event.timeStamp } : null
  }, { passive: true })

  view.contentDOM.addEventListener("touchmove", (event) => {
    if (event.touches.length !== 1) return giveUp()
    const touch = event.touches[0]
    if (!drag) {
      if (!start) return
      const across = Math.abs(touch.clientX - start.x)
      const down = Math.abs(touch.clientY - start.y)
      if (Math.max(across, down) < slop) return
      const isSwipe = event.cancelable && across > down * 1.5 && event.timeStamp - start.at < holdAfter
      if (!isSwipe || !begin()) {
        start = null
        return
      }
    }
    event.preventDefault()
    follow(touch, event.timeStamp)
  }, { passive: false })

  view.contentDOM.addEventListener("touchcancel", giveUp, { passive: true })
  view.contentDOM.addEventListener("touchend", (event) => {
    start = null
    if (!drag) return
    event.preventDefault()
    event.stopPropagation()
    finish(event.timeStamp)
  }, { passive: false })
}
