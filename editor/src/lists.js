import { countColumn } from "@codemirror/state"
import { language } from "@codemirror/language"

const nestedStep = 4
const isList = (node) => node?.name === "BulletList" || node?.name === "OrderedList"
const trees = new WeakMap()

function treeOf(state) {
  if (!trees.has(state.doc)) trees.set(state.doc, state.facet(language).parser.parse(state.doc.toString()))
  return trees.get(state.doc)
}

function quoteEnd(item, text) {
  let end = 0
  for (let up = item.parent; up; up = up.parent) {
    if (up.name === "Blockquote") end += /^[ \t]*>[ \t]?|^/.exec(text.slice(end))[0].length
  }
  return end
}

function readMark(state, item) {
  const mark = item.getChild("ListMark")
  const line = state.doc.lineAt(mark.from)
  const quote = quoteEnd(item, line.text)
  const columnAt = (offset) => countColumn(line.text, nestedStep, offset) - countColumn(line.text, nestedStep, quote)
  const start = mark.from - line.from
  const end = mark.to - line.from
  const space = /^[ \t]*/.exec(line.text.slice(end))[0].length
  const gap = columnAt(end + space) - columnAt(end)
  const isBlank = end + space === line.length
  return {
    line, start, column: columnAt(start),
    width: columnAt(end) - columnAt(start) + (isBlank || gap > nestedStep ? 1 : gap),
    leads: !line.text.slice(quote, start).trim(),
  }
}

const itemsOf = (list) => list.getChildren("ListItem")
const childLists = (item) => [...item.getChildren("BulletList"), ...item.getChildren("OrderedList")].sort((a, b) => a.from - b.from)

export function itemAt(state, pos) {
  const line = state.doc.lineAt(pos)
  let found = null
  treeOf(state).iterate({
    from: line.from, to: line.to,
    enter: ({ name, from, to, node }) => {
      if (name === "ListItem" && from <= line.to && to >= line.from && readMark(state, node).leads) found = node
    },
  })
  return found
}

export function itemLines(state, item) {
  return { first: state.doc.lineAt(item.from).number, last: state.doc.lineAt(item.to).number }
}

function beside(node, side) {
  let next = node[side]
  while (next?.name === "QuoteMark") next = next[side]
  return next
}

function itemAbove(item) {
  const above = beside(item, "prevSibling")
  if (above?.name === "ListItem") return above
  const list = beside(item.parent, "prevSibling")
  return isList(list) ? itemsOf(list).at(-1) : null
}

function itemBelow(item) {
  const below = beside(item, "nextSibling")
  if (below?.name === "ListItem") return below
  const list = beside(item.parent, "nextSibling")
  return isList(list) ? itemsOf(list)[0] : null
}

function shift(state, item, first, last, by, changes) {
  if (!by) return
  for (let number = first; number <= last; number++) {
    const line = state.doc.line(number)
    const quote = quoteEnd(item, line.text)
    const space = /^[ \t]*/.exec(line.text.slice(quote))[0]
    if (quote + space.length === line.length) continue
    const from = line.from + quote
    if (space.includes("\t")) {
      const column = countColumn(line.text, nestedStep, quote + space.length) - countColumn(line.text, nestedStep, quote)
      changes.push({ from, to: from + space.length, insert: " ".repeat(Math.max(0, column + by)) })
    } else if (by > 0) {
      changes.push({ from, insert: " ".repeat(by) })
    } else {
      changes.push({ from, to: from + Math.min(space.length, -by) })
    }
  }
}

const lineOf = (state, item) => state.doc.lineAt(item.from).number
const lastChild = (item) => itemsOf(childLists(item).at(-1) ?? item).at(-1) ?? null

function markOf(state, item) {
  const { from, to } = item.getChild("ListMark")
  return state.sliceDoc(from, to)
}

const numberOf = (state, item) => parseInt(markOf(state, item), 10)
const numbered = (state, item, number) => `${number}${markOf(state, item).at(-1)}`
const isAlike = (state, item, other) => item.parent.name === other.parent.name
  && markOf(state, item).at(-1) === markOf(state, other).at(-1)

function place(state, item, by, mark, changes) {
  const { from, to } = item.getChild("ListMark")
  const { first, last } = itemLines(state, item)
  const { column, width } = readMark(state, item)
  const grown = mark.length - (to - from)
  const child = childLists(item)[0]
  const nested = child && readMark(state, itemsOf(child)[0])
  let isTight = false
  for (let number = first + 1; number <= last; number++) {
    const { text } = state.doc.line(number)
    const quote = quoteEnd(item, text)
    const lead = quote + /^[ \t]*/.exec(text.slice(quote))[0].length
    const at = countColumn(text, nestedStep, lead) - countColumn(text, nestedStep, quote)
    if (lead < text.length && at >= column + width && at < column + width + grown) isTight = true
  }
  const extra = isTight || nested && !nested.leads ? grown : 0
  shift(state, item, first, first, by, changes)
  shift(state, item, first + 1, last, by + extra, changes)
  if (mark !== state.sliceDoc(from, to)) changes.push({ from, to, insert: mark })
  return { extra, width: width + grown }
}

const ownMark = (state, item) => item.parent.name === "OrderedList" ? numbered(state, item, 1) : markOf(state, item)
const markAfter = (state, item) => item.parent.name === "OrderedList" ? numbered(state, item, numberOf(state, item) + 1) : markOf(state, item)

function indented(state, item, below, adopts) {
  const above = itemAbove(item)
  let ending = above.lastChild
  while (ending?.name === "QuoteMark") ending = ending.prevSibling
  const sibling = isList(ending) ? lastChild(above) : null
  const { column, width } = readMark(state, above)
  const target = sibling ? readMark(state, sibling).column : column + Math.max(nestedStep, width)
  const mark = sibling && adopts ? markAfter(state, sibling) : ownMark(state, item)
  const changes = []
  place(state, item, target - readMark(state, item).column, mark, changes)
  if (below?.parent.name === "OrderedList" && !isAlike(state, above, below)) {
    const { from, to } = below.getChild("ListMark")
    changes.push({ from, to, insert: numbered(state, below, isAlike(state, item, below) ? numberOf(state, item) : 1) })
  }
  return changes
}

function outdented(state, item, below, adopts) {
  const parent = item.parent.parent
  const { column } = readMark(state, item)
  const target = readMark(state, parent).column
  const mark = adopts ? markAfter(state, parent) : ownMark(state, item)
  const changes = []
  const { extra, width } = place(state, item, target - column, mark, changes)
  if (below) {
    const child = lastChild(item)
    const nested = target + (child ? readMark(state, child).column - column + extra : Math.max(nestedStep, width))
    shift(state, item, itemLines(state, item).last + 1, itemLines(state, parent).last, nested - readMark(state, below).column, changes)
    if (below.parent.name === "OrderedList" && !(child && isAlike(state, child, below))) {
      const { from, to } = below.getChild("ListMark")
      changes.push({ from, to, insert: numbered(state, below, 1) })
    }
  }
  return changes
}

function renumber(state, lineNumber) {
  const list = itemAt(state, state.doc.line(lineNumber).from)?.parent
  const changes = []
  if (list?.name !== "OrderedList") return changes
  const items = itemsOf(list)
  const start = numberOf(state, items[0])
  items.forEach((item, index) => place(state, item, 0, numbered(state, item, start + index), changes))
  return changes
}

function outline(state) {
  const items = []
  const blocks = []
  let level = -1
  treeOf(state).iterate({
    enter: ({ name, from, node }) => {
      if (name === "ListItem") items.push({ line: state.doc.lineAt(from).number, level: ++level })
      else if (/^(Document|ListItem|Blockquote)$/.test(node.parent?.name) && !/(List|Mark)$/.test(name)) blocks.push(name)
    },
    leave: ({ name }) => { if (name === "ListItem") level-- },
  })
  return { items, blocks: blocks.join() }
}

function isSound(before, after, { first, last }, direction) {
  return before.blocks === after.blocks && before.items.length === after.items.length
    && before.items.every(({ line, level }, index) => {
      const next = after.items[index]
      return next.line === line && next.level === level + (line >= first && line <= last ? direction : 0)
    })
}

export function moveItem(state, pos, direction) {
  const item = itemAt(state, pos)
  if (!item || !canMoveItem(item, direction)) return null
  const before = outline(state)
  const below = itemBelow(item)
  const lines = itemLines(state, item)
  const firsts = below ? [lineOf(state, item), lineOf(state, below)] : [lineOf(state, item)]
  for (const adopts of [true, false]) {
    const moved = state.changes((direction > 0 ? indented : outdented)(state, item, below, adopts))
    const start = state.update({ changes: moved, filter: false }).state
    let changes = moved
    let next = start
    for (const line of firsts) {
      const more = next.changes(renumber(next, line))
      changes = changes.compose(more)
      next = next.update({ changes: more, filter: false }).state
    }
    if (isSound(before, outline(next), lines, direction)) return { changes, lines }
    if (isSound(before, outline(start), lines, direction)) return { changes: moved, lines }
  }
  return null
}

function canMoveItem(item, direction) {
  return direction > 0 ? Boolean(itemAbove(item)) : item.parent.parent?.name === "ListItem"
}
