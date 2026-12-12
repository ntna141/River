import { StateEffect, StateField } from "@codemirror/state"
import { Decoration, EditorView } from "@codemirror/view"

const setFind = StateEffect.define()
const empty = { marks: Decoration.none, index: 0 }
const matchMark = Decoration.mark({ class: "find-match" })
const currentMark = Decoration.mark({ class: "find-current" })

export const findState = StateField.define({
  create: () => empty,
  update(value, tr) {
    for (const effect of tr.effects) if (effect.is(setFind)) return effect.value
    if (tr.docChanged && value !== empty) return { ...empty, index: value.index }
    return value
  },
  provide: (field) => EditorView.decorations.from(field, (value) => value.marks),
})

export function findMatches(title, text, query, previous, step, refresh, { matchCase, wholeWord } = {}) {
  if (!query) return { headings: [], body: [], count: 0, index: 0 }
  const literal = query.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
  const word = String.raw`[\p{L}\p{M}\p{N}_]`
  const source = wholeWord ? `(?<!${word})${literal}(?!${word})` : literal
  const pattern = new RegExp(source, matchCase ? "gu" : "giu")
  const ranges = (source) => Array.from(source.matchAll(pattern), (match) => ({ from: match.index, to: match.index + match[0].length }))
  const headings = ranges(title)
  const body = ranges(text)
  const count = headings.length + body.length
  let index = 0
  if (count && refresh) index = Math.min(previous, count - 1)
  else if (count && step) index = (previous + step + count) % count
  return { headings, body, count, index }
}

function highlightTitle(title, ranges, index) {
  const layer = document.getElementById("titleMatches")
  layer.replaceChildren()
  if (!ranges.length) return
  let end = 0
  for (const [i, range] of ranges.entries()) {
    const mark = document.createElement("span")
    mark.className = i === index ? "find-current" : "find-match"
    mark.textContent = title.value.slice(range.from, range.to)
    layer.append(title.value.slice(end, range.from), mark)
    end = range.to
  }
  layer.append(title.value.slice(end))
}

export function find(view, title, query, step, refresh, options) {
  const previous = view.state.field(findState).index
  const { headings, body, count, index } = findMatches(title.value, view.state.doc.toString(), query, previous, step, refresh, options)
  const marks = Decoration.set(body.map(({ from, to }, i) =>
    (i + headings.length === index ? currentMark : matchMark).range(from, to)))
  highlightTitle(title, headings, index)
  const inTitle = count && !refresh ? index < headings.length : undefined
  const effects = setFind.of({ marks, index, inTitle })
  if (inTitle) {
    const { from, to } = headings[index]
    title.setSelectionRange(from, to)
    title.scrollIntoView({ block: "nearest" })
  }
  if (inTitle === false) {
    const { from, to } = body[index - headings.length]
    view.dispatch({ effects, selection: { anchor: from, head: to }, scrollIntoView: true })
  } else {
    view.dispatch({ effects })
  }
  return [count ? index + 1 : 0, count]
}

export function endFind(view, title) {
  const inTitle = view.state.field(findState).inTitle ?? (document.activeElement === title)
  document.getElementById("titleMatches").replaceChildren()
  view.dispatch({ effects: setFind.of(empty) })
  if (inTitle) title.focus({ preventScroll: true })
  else view.focus()
}
