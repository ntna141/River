import { Annotation, EditorSelection, EditorState, StateField, Transaction } from "@codemirror/state"
import { BlockWrapper, Decoration, EditorView, WidgetType } from "@codemirror/view"
import { syntaxTree } from "@codemirror/language"
import { parseTable, splitTableRow } from "./markup.js"

const reshapes = Annotation.define()
const longTable = 40

function readRow(line) {
  const cells = splitTableRow(line.text, line.from).map(({ open, close }) => {
    const raw = line.text.slice(open - line.from, close - line.from)
    const text = raw.trim()
    if (!text) {
      const at = open + (raw ? 1 : 0)
      return { open, close, from: at, to: at, text }
    }
    const from = open + raw.length - raw.trimStart().length
    return { open, close, from, to: from + text.length, text }
  })
  const first = cells[0]
  const last = cells[cells.length - 1]
  const isFramed = line.text.slice(0, first.open - line.from).includes("|") && line.text.slice(last.close - line.from).includes("|")
  return { from: line.from, to: line.to, cells, isFramed }
}

export function readTable(doc, from, to) {
  const text = doc.sliceString(from, to)
  const parsed = parseTable(text)
  if (!parsed) return null
  const rows = []
  const first = doc.lineAt(from).number
  const last = doc.lineAt(to).number
  for (let number = first; number <= last; number += 1) {
    if (number !== first + 1) rows.push(readRow(doc.line(number)))
  }
  const rule = doc.line(first + 1)
  const columns = Math.max(...rows.map((row) => row.cells.length))
  const alignments = Array.from({ length: columns }, (_, col) => parsed.alignments[col] ?? null)
  return { from, to, text, rows, rule: { from: rule.from, to: rule.to }, columns, alignments }
}

export function tableAt(tables, pos) {
  return tables.find((table) => pos >= table.from && pos <= table.to) ?? null
}

export function cellAt(table, pos) {
  for (let row = 0; row < table.rows.length; row += 1) {
    const col = table.rows[row].cells.findIndex((cell) => pos >= cell.open && pos <= cell.close)
    if (col >= 0) return { row, col }
  }
  return null
}

export function nearestCell(table, pos) {
  const found = cellAt(table, pos)
  if (found) return found
  let place = { row: 0, col: 0 }
  table.rows.forEach((row, index) => row.cells.forEach((cell, col) => {
    if ((col ? cell.open : row.from) <= pos) place = { row: index, col }
  }))
  return place
}

export function crossesCells(tables, from, to) {
  return tables.some((table) => {
    if (from > table.to || to < table.from) return false
    const start = cellAt(table, from)
    const end = cellAt(table, to)
    return !start || !end || start.row !== end.row || start.col !== end.col
  })
}

export function cleanCell(text) {
  let clean = ""
  let isEscaped = false
  for (const character of text.replace(/\r?\n|\r/g, " ")) {
    if (character === "|" && !isEscaped) clean += "\\"
    clean += character
    isEscaped = character === "\\" && !isEscaped
  }
  return clean
}

const rowText = (cells) => `| ${cells.join(" | ")} |`
const ruleCell = { left: ":---", center: ":---:", right: "---:" }

function rowStart(cells, col) {
  let at = 2
  for (let index = 0; index < col; index += 1) at += cells[index].length + 3
  return at
}

const padded = (table, row) => Array.from({ length: table.columns }, (_, col) => row.cells[col]?.text ?? "")

function rewrite(table, rows, alignments, row, col) {
  const lines = rows.map(rowText)
  lines.splice(1, 0, rowText(alignments.map((alignment) => ruleCell[alignment] ?? "---")))
  const line = row === 0 ? 0 : row + 1
  let at = table.from
  for (let index = 0; index < line; index += 1) at += lines[index].length + 1
  return {
    changes: { from: table.from, to: table.to, insert: lines.join("\n") },
    selection: EditorSelection.cursor(at + rowStart(rows[row], col) + rows[row][col].length),
  }
}

const finish = (spec, userEvent = "input") => ({ ...spec, annotations: reshapes.of(true), scrollIntoView: true, userEvent })

export function removeTable(state, table) {
  let { from, to } = table
  if (to < state.doc.length) to += 1
  else if (from > 0) from -= 1
  return finish({ changes: { from, to }, selection: EditorSelection.cursor(from) }, "delete")
}

export function changeTable(state, table, action, { row, col }) {
  const rows = table.rows.map((each) => padded(table, each))
  const { alignments } = table
  switch (action) {
    case "add-row":
      rows.splice(row + 1, 0, Array(table.columns).fill(""))
      return finish(rewrite(table, rows, alignments, row + 1, 0))
    case "add-col":
      return finish(rewrite(
        table, rows.map((cells) => cells.toSpliced(col + 1, 0, "")), alignments.toSpliced(col + 1, 0, null), row, col + 1,
      ))
    case "delete-row":
      if (!row) return null
      rows.splice(row, 1)
      return finish(rewrite(table, rows, alignments, Math.min(row, rows.length - 1), col), "delete")
    case "delete-col":
      if (table.columns === 1) return removeTable(state, table)
      return finish(rewrite(
        table, rows.map((cells) => cells.toSpliced(col, 1)), alignments.toSpliced(col, 1), row, Math.min(col, table.columns - 2),
      ), "delete")
    case "align-left":
    case "align-center":
    case "align-right":
      return finish(rewrite(table, rows, alignments.with(col, action.slice(6)), row, col))
    case "delete":
      return removeTable(state, table)
    default:
      return null
  }
}

export function enterCell(table, row, col) {
  const line = table.rows[row]
  const cell = line.cells[col]
  if (cell) return { selection: EditorSelection.cursor(cell.to), scrollIntoView: true, userEvent: "select" }
  return finish(rewrite(table, table.rows.map((each) => padded(table, each)), table.alignments, row, col))
}

export function leaveBelow(state, table) {
  if (table.to < state.doc.length) {
    return { selection: EditorSelection.cursor(table.to + 1), scrollIntoView: true, userEvent: "select" }
  }
  return finish({ changes: { from: table.to, insert: "\n\n" }, selection: EditorSelection.cursor(table.to + 2) })
}

export function leaveAbove(table) {
  if (table.from > 0) return { selection: EditorSelection.cursor(table.from - 1), scrollIntoView: true, userEvent: "select" }
  return finish({ changes: { from: 0, insert: "\n" }, selection: EditorSelection.cursor(0) })
}

const isBlank = (row) => row.cells.every((cell) => !cell.text)

export function goDown(state, table, { row, col }) {
  if (row < table.rows.length - 1) return enterCell(table, row + 1, col)
  if (row > 0 && isBlank(table.rows[row])) {
    const from = state.doc.lineAt(table.rows[row].from - 1).to
    const { to } = table
    const isLast = to === state.doc.length
    return finish({ changes: { from, to, insert: isLast ? "\n\n" : "" }, selection: EditorSelection.cursor(from + (isLast ? 2 : 1)) })
  }
  const added = changeTable(state, table, "add-row", { row, col })
  const text = Array(table.columns).fill("")
  const start = added.changes.from + added.changes.insert.length - rowText(text).length
  return { ...added, selection: EditorSelection.cursor(start + rowStart(text, col)) }
}

export function goAlong(state, table, { row, col }, step) {
  const at = row * table.columns + col + step
  if (at < 0) return leaveAbove(table)
  if (at >= table.rows.length * table.columns) return changeTable(state, table, "add-row", { row, col })
  const next = { row: Math.floor(at / table.columns), col: at % table.columns }
  const cell = table.rows[next.row].cells[next.col]
  const entered = enterCell(table, next.row, next.col)
  return cell?.text ? { ...entered, selection: EditorSelection.range(cell.from, cell.to) } : entered
}

export function eraseBack(state, table, { row, col }) {
  const { main } = state.selection
  if (!main.empty || main.head !== table.rows[row].cells[col].from) return null
  if (isBlank(table.rows[row])) {
    if (row === 0) return table.rows.every(isBlank) ? removeTable(state, table) : { selection: state.selection }
    const change = changeTable(state, table, "delete-row", { row, col })
    const above = table.rows[row - 1]
    if (!change) return null
    const rows = table.rows.filter((_, index) => index !== row).map((each) => padded(table, each))
    return finish(rewrite(table, rows, table.alignments, row - 1, Math.max(0, above.cells.length - 1)), "delete")
  }
  return { selection: state.selection }
}

function keepsShape(tr, table) {
  const doc = tr.newDoc
  const from = tr.changes.mapPos(table.from, 1)
  const to = tr.changes.mapPos(table.to, -1)
  if (from >= to) return false
  const first = doc.lineAt(from)
  const last = doc.lineAt(to)
  if (first.from !== from || last.to !== to || last.number - first.number !== table.rows.length) return false
  if (doc.line(first.number + 1).text !== tr.startState.doc.sliceString(table.rule.from, table.rule.to)) return false
  return table.rows.every((row, index) => {
    const line = doc.line(first.number + (index ? index + 1 : 0))
    if (line.text === tr.startState.doc.sliceString(row.from, row.to)) return true
    const next = readRow(line)
    return next.isFramed && next.cells.length === row.cells.length
  })
}

function writeCells(table, from, to, text) {
  const target = from >= table.from ? nearestCell(table, from) : { row: 0, col: 0 }
  const changes = []
  let head = null
  let shift = 0
  table.rows.forEach((row, index) => {
    const cells = row.cells.map((cell) => cell.text)
    let isChanged = false
    let caret = null
    row.cells.forEach((cell, col) => {
      const isTarget = target.row === index && target.col === col
      const isCut = to > from && from < cell.close && to > cell.open
      if (!isTarget && !isCut) return
      const start = from < cell.open ? cell.from : from > cell.close ? cell.to : from
      const end = Math.max(start, Math.min(to, cell.close))
      const base = row.from
      const line = table.text.slice(base - table.from, row.to - table.from)
      const written = (line.slice(cell.open - base, start - base) + (isTarget ? text : "")).trimStart()
      const kept = line.slice(end - base, cell.close - base).trimEnd()
      const before = cleanCell(written)
      cells[col] = cleanCell(written + kept)
      isChanged = true
      if (isTarget) caret = before.length
    })
    if (!isChanged) return
    const insert = rowText(cells)
    if (caret !== null) head = row.from + shift + rowStart(cells, target.col) + caret
    changes.push({ from: row.from, to: row.to, insert })
    shift += insert.length - (row.to - row.from)
  })
  return { changes, head }
}

function isPadding(tables, { from, to }) {
  const cells = tableAt(tables, from)?.rows.flatMap((row) => row.cells) ?? []
  return cells.some((cell) => from >= cell.open && to <= cell.from && from < to)
}

function mend(tr, tables) {
  const edits = []
  tr.changes.iterChanges((from, to, _, __, text) => edits.push({ from, to, text: text.toString() }))
  const { doc } = tr.startState
  if (edits.length === 1 && !edits[0].text && isPadding(tables, edits[0])) return { selection: tr.startState.selection }

  const broken = tables.filter((table) => (
    edits.some(({ from, to }) => from <= table.to && to >= table.from)
      && !edits.some(({ from, to }) => from <= table.from && to >= table.to)
      && !keepsShape(tr, table)
  ))
  if (!broken.length) return null
  if (edits.length > 1) return []

  const [{ from, to, text }] = edits
  const table = broken[0]
  if (text === "\n" && from >= table.from && from <= table.to) return goDown(tr.startState, table, nearestCell(table, from))

  const changes = []
  let head = null
  let shift = 0
  let isWritten = false
  const outside = (start, end, insert) => {
    if (start < end || insert) changes.push({ from: start, to: end, insert })
    shift += insert.length - (end - start)
  }
  let at = from
  for (const each of tables.filter((table) => from <= table.to && to >= table.from)) {
    if (from < to && from >= each.to) {
      at = each.to + 1
      continue
    }
    if (at < each.from) {
      if (!isWritten) head = at + shift + text.length
      outside(at, each.from - 1, isWritten ? "" : text)
      isWritten = true
      if (to === each.from) {
        at = to
        break
      }
    }
    if (from <= each.from && to >= each.to) {
      outside(each.from, Math.min(to, each.to), "")
    } else {
      const written = writeCells(each, Math.max(from, each.from), Math.min(to, each.to), isWritten ? "" : text)
      if (!isWritten) head = written.head + shift
      isWritten = true
      for (const change of written.changes) {
        changes.push(change)
        shift += change.insert.length - (change.to - change.from)
      }
    }
    at = each.to + 1
  }
  if (!isWritten) head = at + shift + text.length
  if (at < to || !isWritten) outside(at, Math.max(at, to), isWritten ? "" : text)
  return { changes, selection: EditorSelection.cursor(head) }
}

export function placeIn(tables, pos, old, length) {
  const table = tableAt(tables, pos)
  if (!table || pos === old) return pos
  const cells = table.rows.flatMap((row) => row.cells)
  const found = cells.find((cell) => pos >= cell.open && pos <= cell.close)
  if (found && pos >= found.from && pos <= found.to) {
    const at = pos - found.from
    const isSplit = found.text[at] === "|" && found.text[at - 1] === "\\"
    return isSplit ? pos + (pos > old ? 1 : -1) : pos
  }
  if (pos > old) {
    if (found && pos < found.from) return found.from
    const next = cells.find((cell) => cell.from >= pos)
    if (next) return next.from
    return table.to < length ? table.to + 1 : cells[cells.length - 1].to
  }
  if (found && pos > found.to) return found.to
  const previous = cells.findLast((cell) => cell.to <= pos)
  if (previous) return previous.to
  return table.from > 0 ? table.from - 1 : cells[0].from
}

const isOutside = (tr) => tr.annotation(Transaction.remote) || tr.isUserEvent("undo") || tr.isUserEvent("redo")

function swallowsTable(doc, number) {
  for (let at = number; at > 0; at -= 1) {
    const { text } = doc.line(at)
    if (!text.trim()) return false
    if (/^\s*<|\|/.test(text)) return true
  }
  return false
}

const spacing = EditorState.transactionFilter.of((tr) => {
  if (!tr.docChanged || isOutside(tr)) return tr
  const { tables } = tr.startState.field(tableState)
  if (!tables.length) return tr
  const before = tr.startState.doc
  const after = tr.newDoc
  const breaks = []
  for (const table of tables) {
    const from = tr.changes.mapPos(table.from, 1)
    const to = tr.changes.mapPos(table.to, -1)
    if (from >= to) continue
    if (from > 0) {
      const above = after.lineAt(from - 1)
      const old = table.from > 0 ? before.lineAt(table.from - 1).text : ""
      if (above.to === from - 1 && above.text !== old && swallowsTable(after, above.number)) breaks.push(above.to)
    }
    if (to < after.length) {
      const below = after.lineAt(to + 1)
      const old = table.to < before.length ? before.lineAt(table.to + 1).text : ""
      if (below.from === to + 1 && below.text.trim() && !old.trim()) breaks.push(below.from)
    }
  }
  if (!breaks.length) return tr
  return [tr, { changes: [...new Set(breaks)].map((from) => ({ from, insert: "\n" })), sequential: true }]
})

const guard = EditorState.transactionFilter.of((tr) => {
  const { tables } = tr.startState.field(tableState)
  if (!tables.length || tr.annotation(reshapes)) return tr
  if (tr.docChanged) {
    if (isOutside(tr)) return tr
    const mended = mend(tr, tables)
    if (!mended) return tr
    if (Array.isArray(mended)) return mended
    return { annotations: reshapes.of(true), scrollIntoView: true, userEvent: tr.annotation(Transaction.userEvent), ...mended }
  }
  if (!tr.selection) return tr
  const { length } = tr.startState.doc
  const { main } = tr.startState.selection
  let isMoved = false
  const ranges = tr.selection.ranges.map((range) => {
    const holds = (table) => range.from <= table.from && range.to >= table.to
    const place = (pos) => {
      const table = tableAt(tables, pos)
      return table && !range.empty && holds(table) ? pos : placeIn(tables, pos, main.head, length)
    }
    const head = place(range.head)
    const anchor = range.empty ? head : range.anchor === main.anchor ? range.anchor : place(range.anchor)
    if (head === range.head && anchor === range.anchor) return range
    isMoved = true
    return range.empty ? EditorSelection.cursor(head) : EditorSelection.range(anchor, head)
  })
  return isMoved ? [tr, { selection: EditorSelection.create(ranges, tr.selection.mainIndex) }] : tr
})

export function strayHead(state) {
  const { tables } = state.field(tableState)
  const { main } = state.selection
  const table = main.empty && tableAt(tables, main.head)
  if (!table) return null
  const { row, col } = nearestCell(table, main.head)
  const cell = table.rows[row].cells[col]
  if (main.head >= cell.from && main.head <= cell.close) return null
  return main.head < cell.from ? cell.from : cell.to
}

const settleHead = EditorView.updateListener.of(({ view, state, docChanged, selectionSet }) => {
  if (!(docChanged || selectionSet) || view.composing) return
  const head = strayHead(state)
  if (head !== null && head !== state.selection.main.head) view.dispatch({ selection: { anchor: head } })
})

class Folded extends WidgetType {
  eq() { return true }
  get estimatedHeight() { return 0 }
  toDOM() {
    const holder = document.createElement("div")
    holder.className = "cm-table-rule"
    return holder
  }
}

class Missing extends WidgetType {
  constructor(col) { super(); this.col = col }
  eq(other) { return other.col === this.col }
  toDOM() {
    const holder = document.createElement("span")
    holder.className = "cm-table-cell"
    holder.dataset.missing = String(this.col)
    return holder
  }
  ignoreEvent() { return false }
}

class LineBreak extends WidgetType {
  eq() { return true }
  get lineBreaks() { return 1 }
  toDOM() { return document.createElement("br") }
  ignoreEvent() { return false }
}

const outerWrap = BlockWrapper.create({ tagName: "div", attributes: { class: "cm-table-scroll" }, rank: 60 })
const innerWrap = BlockWrapper.create({ tagName: "div", attributes: { class: "cm-table", role: "table" }, rank: 40 })
const folded = Decoration.replace({ widget: new Folded(), block: true })
const concealed = Decoration.replace({})
const lineBreak = Decoration.replace({ widget: new LineBreak() })
const headLine = Decoration.line({ class: "cm-table-row cm-table-head", attributes: { role: "row" } })
const bodyLine = Decoration.line({ class: "cm-table-row", attributes: { role: "row" } })
const lastLine = Decoration.line({ class: "cm-table-row cm-table-last", attributes: { role: "row" } })
const cellMarks = new Map()

function cellMark(col, isHead, alignment, width) {
  const key = `${col} ${isHead} ${alignment} ${width}`
  if (!cellMarks.has(key)) {
    const style = [alignment && `text-align: ${alignment}`, width && `width: ${width}%`].filter(Boolean).join("; ")
    cellMarks.set(key, Decoration.mark({
      class: "cm-table-cell",
      attributes: { role: isHead ? "columnheader" : "cell", "data-col": String(col), ...(style && { style }) },
      inclusive: true,
    }))
  }
  return cellMarks.get(key)
}

function columnWidths(table) {
  if (table.rows.length <= longTable) return []
  const longest = Array.from({ length: table.columns }, (_, col) => (
    Math.min(60, Math.max(6, ...table.rows.map((row) => row.cells[col]?.text.length ?? 0)))
  ))
  const total = longest.reduce((sum, width) => sum + width, 0)
  return longest.map((width) => Math.round((width / total) * 100))
}

export function layOut(state, table, heads) {
  const found = []
  const hidden = []
  const conceal = (from, to) => {
    if (from >= to) return
    found.push(concealed.range(from, to))
    hidden.push(concealed.range(from, to))
  }
  const touches = (from, to) => heads.some((head) => head > from && head < to)
  const widths = columnWidths(table)
  table.rows.forEach((row, index) => {
    const line = index === 0 ? headLine : index === table.rows.length - 1 ? lastLine : bodyLine
    found.push(line.range(row.from))
    row.cells.forEach((cell, col) => {
      const isLast = col === row.cells.length - 1
      const start = col === 0 ? row.from : cell.open
      const end = isLast ? row.to : cell.close + 1
      if (start === end) {
        found.push(Decoration.widget({ widget: new Missing(col), side: 1 }).range(row.to))
        return
      }
      let { from, to } = cell
      for (const head of heads) {
        if (head < cell.open || head > cell.close) continue
        from = cell.text ? Math.min(from, head) : head
        to = cell.text ? Math.max(to, head) : head
      }
      found.push(cellMark(col, index === 0, table.alignments[col], widths[col]).range(start, end))
      conceal(start, from)
      conceal(to, end)
      for (const { index: at } of cell.text.matchAll(/\\\|/g)) {
        hidden.push(concealed.range(cell.from + at, cell.from + at + 1))
      }
      for (const match of cell.text.matchAll(/<br\s*\/?>/gi)) {
        const at = cell.from + match.index
        if (!touches(at, at + match[0].length)) {
          found.push(lineBreak.range(at, at + match[0].length))
          hidden.push(concealed.range(at, at + match[0].length))
        }
      }
    })
    for (let col = row.cells.length; col < table.columns; col += 1) {
      found.push(Decoration.widget({ widget: new Missing(col), side: col + 1 }).range(row.to))
    }
  })
  found.push(folded.range(table.rule.from, table.rule.to))
  return { found, hidden }
}

function readTables(state) {
  const tables = []
  syntaxTree(state).iterate({
    enter: (node) => {
      if (node.name === "Table") {
        const from = state.doc.lineAt(node.from).from
        const { to } = state.doc.lineAt(node.to)
        const table = readTable(state.doc, from, to)
        if (table) tables.push(table)
        return false
      }
      if (/^(FencedCode|CodeBlock|HTMLBlock)$/.test(node.name)) return false
    },
  })
  return tables
}

const headsIn = (state) => state.selection.ranges.map((range) => range.head)

function build(state, tables) {
  if (!tables.length) return { tables, decorations: Decoration.none, hidden: Decoration.none, wrappers: BlockWrapper.set([]) }
  const found = []
  const hidden = []
  const wrappers = []
  const heads = headsIn(state)
  for (const table of tables) {
    const layout = layOut(state, table, heads)
    found.push(...layout.found)
    hidden.push(...layout.hidden)
    wrappers.push(outerWrap.range(table.from, table.to), innerWrap.range(table.from, table.to))
  }
  return {
    tables, decorations: Decoration.set(found, true), hidden: Decoration.set(hidden, true), wrappers: BlockWrapper.set(wrappers, true),
  }
}

export const tableState = StateField.define({
  create: (state) => build(state, readTables(state)),
  update(value, tr) {
    if (tr.docChanged || syntaxTree(tr.startState) !== syntaxTree(tr.state)) return build(tr.state, readTables(tr.state))
    if (!tr.selection || !value.tables.length) return value
    const isIn = (state) => headsIn(state).some((head) => tableAt(value.tables, head))
    return isIn(tr.startState) || isIn(tr.state) ? build(tr.state, value.tables) : value
  },
  provide: (field) => [
    EditorView.decorations.from(field, (value) => value.decorations),
    EditorView.blockWrappers.from(field, (value) => value.wrappers),
    EditorView.atomicRanges.of((view) => view.state.field(field).hidden),
  ],
})

export const tables = [tableState, spacing, guard, settleHead]
