import assert from "node:assert/strict"
import test from "node:test"
import { history, undo } from "@codemirror/commands"
import { markdown, markdownLanguage } from "@codemirror/lang-markdown"
import { ensureSyntaxTree } from "@codemirror/language"
import { EditorSelection, EditorState } from "@codemirror/state"
import { parseTable } from "../src/markup.js"
import {
  cellAt, changeTable, cleanCell, crossesCells, enterCell, eraseBack, goAlong, goDown, leaveAbove, leaveBelow, nearestCell, strayHead, tableAt, tableState, tables,
} from "../src/tables.js"

const setUp = (text) => {
  const at = text.indexOf("^")
  const end = text.lastIndexOf("^")
  const doc = text.replaceAll("^", "")
  const selection = at < 0 ? EditorSelection.cursor(0) : EditorSelection.range(at, end === at ? at : end - 1)
  const state = EditorState.create({ doc, extensions: [markdown({ base: markdownLanguage }), history(), tables] })
  ensureSyntaxTree(state, doc.length, 1000)
  const ready = state.update({ changes: { from: 0, insert: "" } }).state
  return ready.update({ selection, filter: false }).state
}

const shown = (state) => {
  const { anchor, head } = state.selection.main
  const text = state.doc.toString()
  const from = Math.min(anchor, head)
  const to = Math.max(anchor, head)
  return from === to ? `${text.slice(0, from)}^${text.slice(from)}` : `${text.slice(0, from)}^${text.slice(from, to)}^${text.slice(to)}`
}

const type = (state, insert) => state.update({ ...state.replaceSelection(insert), userEvent: "input.type" }).state
const erase = (state, from, to) => state.update({ changes: { from, to }, userEvent: "delete.backward" }).state
const run = (state, change) => {
  const { head } = state.selection.main
  const table = tableAt(state.field(tableState).tables, head)
  const spec = change(state, table, nearestCell(table, head))
  return spec ? state.update(spec).state : state
}

const grid = "| a | b |\n| --- | --- |\n| 1 | 2 |"

test("typing in a cell stays plain and keeps its spaces", () => {
  assert.equal(shown(type(setUp("| a^ | b |\n| --- | --- |"), "x")), "| ax^ | b |\n| --- | --- |")
  assert.equal(shown(type(setUp("| a^ | b |\n| --- | --- |"), " ")), "| a ^ | b |\n| --- | --- |")
  assert.equal(shown(type(setUp("| a | b |\n| --- | --- |\n| ^ |  |"), "x")), "| a | b |\n| --- | --- |\n| x^ |  |")
})

test("pipes, backslashes and new lines cannot break a cell", () => {
  assert.equal(shown(type(setUp("| a^ | b |\n| --- | --- |"), "|")), "| a\\|^ | b |\n| --- | --- |")
  assert.equal(shown(type(setUp("|a^|b|\n|---|---|"), "\\")), "| a\\^ | b |\n|---|---|")
  assert.equal(shown(type(setUp("| a^ | b |\n| --- | --- |"), "x\ny | z")), "| ax y \\| z^ | b |\n| --- | --- |")
  assert.equal(cleanCell("a\\|b|c"), "a\\|b\\|c")
})

test("a table without outer pipes is framed when it is edited", () => {
  assert.equal(shown(type(setUp("a^ | b\n--- | ---\n1 | 2"), "x")), "| ax^ | b |\n--- | ---\n1 | 2")
  assert.equal(shown(erase(setUp("a | b\n--- | ---\n1^ | 2"), 16, 17)), "a | b\n--- | ---\n| ^ | 2 |")
})

test("deleting only the space inside a blank cell changes nothing", () => {
  const blank = "| a | b |\n| --- | --- |\n| ^ |  |"
  assert.equal(shown(erase(setUp(blank), 25, 26)), blank)
  const filled = "| a | b |\n| --- | --- |\n| ^1 |  |"
  assert.equal(shown(erase(setUp(filled), 25, 26)), filled)
})

test("a caret left outside a cell is brought back in", () => {
  const stray = (text) => strayHead(setUp(text))
  assert.equal(stray("| a | b |\n| --- | --- |\n|^  |  |"), 26)
  assert.equal(stray("| a | b |\n| --- | --- |\n^| 1 |  |"), 26)
  assert.equal(stray("| a | b |\n| --- | --- |\n| 1 ^ |  |"), null)
  assert.equal(stray("| a | b |\n| -^-- | --- |\n| 1 |  |"), 7)
  assert.equal(stray("| a | b |\n| --- | --- |\n\nx^"), null)
})

test("typing outside the cells lands in the nearest one", () => {
  assert.equal(shown(type(setUp(`^${grid}`), "x")), `| x^a | b |${grid.slice(9)}`)
  assert.equal(shown(type(setUp(`${grid}^`), "x")), `${grid.slice(0, -2)}x^ |`)
})

test("deleting across cells empties them and keeps the table", () => {
  assert.equal(shown(type(setUp("| ^a | b |\n| --- | --- |\n| 1^ | 2 |"), "")), "| ^ |  |\n| --- | --- |\n|  | 2 |")
  assert.equal(shown(type(setUp("| ^a | b |\n| --- | --- |\n| 1^1 | 2 |"), "z")), "| z^ |  |\n| --- | --- |\n| 1 | 2 |")
  assert.equal(shown(type(setUp(`ab^cd\n\n| a^ | b |\n| --- | --- |`), "")), "ab^\n|  | b |\n| --- | --- |")
  assert.equal(shown(type(setUp(`| a | b |\n| --- | --- |\n| 1 | ^2 |\n\nab^cd`), "")), "| a | b |\n| --- | --- |\n| 1 | ^ |\n\ncd")
})

test("a whole table can be selected and removed", () => {
  assert.equal(shown(type(setUp(`x\n\n^${grid}^\n\ny`), "")), "x\n\n^\n\ny")
  const all = setUp(grid).update({ selection: EditorSelection.range(0, grid.length), userEvent: "select" }).state
  assert.equal(shown(all), `^${grid}^`)
  assert.equal(shown(type(all, "")), "^")
})

test("lines around a table cannot be glued to it", () => {
  assert.equal(shown(erase(setUp(`above^\n${grid}`), 5, 6)), `above^\n${grid}`)
  assert.equal(shown(erase(setUp(`\n^${grid}`), 0, 1)), `^${grid}`)
  assert.equal(shown(type(setUp(`${grid}\n^`), "x")), `${grid}\n\nx^`)
  assert.equal(shown(type(setUp(`${grid}\n^\nend`), "x")), `${grid}\n\nx^\nend`)
})

test("the caret steps from cell to cell", () => {
  const move = (text, head) => shown(setUp(text).update({ selection: EditorSelection.cursor(head), userEvent: "select" }).state)
  assert.equal(move(`| a^ | b |${grid.slice(9)}`, 4), `| a | ^b |${grid.slice(9)}`)
  assert.equal(move(`| a | ^b |${grid.slice(9)}`, 5), `| a^ | b |${grid.slice(9)}`)
  assert.equal(move(`| a | b^ |${grid.slice(9)}`, 8), `${grid.slice(0, 26)}^${grid.slice(26)}`)
  assert.equal(move(`x\n^${grid}\n`, 1), `x^\n${grid}\n`)
})

test("Enter goes down, then adds a row, then leaves", () => {
  let state = run(setUp(`| a^ | b |${grid.slice(9)}`), goDown)
  assert.equal(shown(state), `${grid.slice(0, 27)}^${grid.slice(27)}`)
  state = run(state, goDown)
  assert.equal(shown(state), `${grid}\n| ^ |  |`)
  state = run(state, goDown)
  assert.equal(shown(state), `${grid}\n\n^`)
  assert.equal(shown(run(setUp(`${grid}\n| ^ |  |\n\nend`), goDown)), `${grid}\n^\nend`)
  assert.equal(shown(type(setUp(`| a^ | b |${grid.slice(9)}`), "\n")), `${grid.slice(0, 27)}^${grid.slice(27)}`)
})

test("Tab goes along and adds a row at the end", () => {
  const forward = (state, table, place) => goAlong(state, table, place, 1)
  const back = (state, table, place) => goAlong(state, table, place, -1)
  assert.equal(shown(run(setUp(`| a^ | b |${grid.slice(9)}`), forward)), `| a | ^b^ |${grid.slice(9)}`)
  assert.equal(shown(run(setUp(`${grid.slice(0, -2)}^ |`), forward)), `${grid}\n| ^ |  |`)
  assert.equal(shown(run(setUp(`x\n| a^ | b |${grid.slice(9)}`), back)), `x^\n${grid}`)
})

test("Backspace removes an empty row and never joins cells", () => {
  assert.equal(shown(run(setUp(`${grid}\n| ^ |  |`), eraseBack)), `${grid.slice(0, -2)}^ |`)
  assert.equal(shown(run(setUp(`| a | ^b |${grid.slice(9)}`), eraseBack)), `| a | ^b |${grid.slice(9)}`)
  assert.equal(shown(run(setUp("x\n\n| ^ |  |\n| --- | --- |\n|  |  |\n\ny"), eraseBack)), "x\n\n^\ny")
})

test("rows and columns change around the caret", () => {
  const change = (text, action) => shown(run(setUp(text), (state, table, place) => changeTable(state, table, action, place)))
  const at = "| a | b^ |\n| :-- | --: |\n| 1 | 2 |"
  assert.equal(change(at, "add-row"), "| a | b |\n| :--- | ---: |\n| ^ |  |\n| 1 | 2 |")
  assert.equal(change(at, "add-col"), "| a | b | ^ |\n| :--- | ---: | --- |\n| 1 | 2 |  |")
  assert.equal(change(at, "delete-col"), "| a^ |\n| :--- |\n| 1 |")
  assert.equal(change(at, "delete-row"), at)
  assert.equal(change("| a | b |\n| --- | --- |\n| 1 | 2^ |", "delete-row"), "| a | b^ |\n| --- | --- |")
  assert.equal(change(at, "align-center"), "| a | b^ |\n| :--- | :---: |\n| 1 | 2 |")
  assert.equal(change("| a^ |\n| --- |", "delete-col"), "^")
  assert.equal(change(`x\n\n| a^ | b |${grid.slice(9)}\n\ny`, "delete"), "x\n\n^\ny")
})

test("short rows are completed when a missing cell is entered, and long rows stay visible", () => {
  const state = setUp("| a | b^ |\n| --- | --- |\n| 1 |\n| 1 | 2 | 3 |")
  const [table] = state.field(tableState).tables
  assert.equal(table.columns, 3)
  assert.equal(state.update(enterCell(table, 1, 1)).state.doc.line(3).text, "| 1 |  |  |")
  assert.equal(state.update(enterCell(table, 0, 2)).state.doc.toString(), "| a | b |  |\n| --- | --- | --- |\n| 1 |  |  |\n| 1 | 2 | 3 |")
})

test("leaving a table at either end of the note makes room", () => {
  assert.equal(shown(run(setUp(`| a^ | b |${grid.slice(9)}`), (_, table) => leaveAbove(table))), `^\n${grid}`)
  assert.equal(shown(run(setUp(`| a^ | b |${grid.slice(9)}`), leaveBelow)), `${grid}\n\n^`)
})

test("undo puts back what a cell held", () => {
  let state = type(setUp("| a^ | b |\n| --- | --- |"), "|")
  undo({ state, dispatch: (tr) => { state = tr.state } })
  assert.equal(state.doc.toString(), "| a | b |\n| --- | --- |")
})

const random = (seed) => () => {
  seed = (seed + 0x6d2b79f5) | 0
  let value = Math.imul(seed ^ (seed >>> 15), 1 | seed)
  value = (value + Math.imul(value ^ (value >>> 7), 61 | value)) ^ value
  return ((value ^ (value >>> 14)) >>> 0) / 4294967296
}

test("fuzz: no typing, deleting or moving breaks a table", () => {
  const samples = [
    `above\n\n${grid}\n\nbelow`, grid, "a | b\n:-: | --\n1 | 2\n3 |  ", "|a|b|c|\n|-|-|-|\n|1|\n|1|2|3|4|\n||||",
    "| `x\\|y` | **b** |\n|---|---|\n| [l](u) | $x^2$ |\ntail", `${grid}\n\n${grid}`,
  ]
  const typed = ["x", " ", "|", "\\", "\n", "a|b", "- ", "# ", "é", "one\ntwo", "`", "**", "<br>", "\\|", "😀", ""]
  const actions = ["add-row", "add-col", "delete-row", "delete-col", "align-left", "align-center"]
  for (let seed = 0; seed < 4000; seed += 1) {
    const next = random(seed)
    const pick = (list) => list[Math.floor(next() * list.length)]
    let state = setUp(pick(samples))
    for (let step = 0; step < 14; step += 1) {
      const before = state
      const { length } = state.doc
      const found = state.field(tableState).tables
      const at = Math.floor(next() * (length + 1))
      const other = next() < 0.6 ? at : Math.min(length, at + Math.floor(next() * 14))
      const roll = next()
      let isEdit = false
      let context = `seed=${seed} step=${step} at=${at}-${other} ${JSON.stringify(before.doc.toString())}`
      if (roll < 0.4) {
        const text = pick(typed)
        context += ` type ${JSON.stringify(text)}`
        state = state.update({ selection: EditorSelection.range(at, other), userEvent: "select" }).state
        const table = tableAt(found, state.selection.main.head)
        state = type(state, text)
        isEdit = Boolean(table)
      } else if (roll < 0.6) {
        context += " erase"
        state = erase(state, at, other)
        isEdit = true
      } else if (roll < 0.75) {
        state = state.update({ selection: EditorSelection.cursor(at), userEvent: "select" }).state
        const table = tableAt(found, state.selection.main.head)
        if (table && state.selection.main.head !== before.selection.main.head) {
          const place = cellAt(table, state.selection.main.head)
          assert.ok(place, `${context} caret outside a cell`)
          const cell = table.rows[place.row].cells[place.col]
          const { head } = state.selection.main
          assert.ok(head >= cell.from && head <= cell.to, `${context} caret in hidden text`)
        }
      } else if (tableAt(found, state.selection.main.head)) {
        const action = pick([...actions, "enter", "tab", "back", "erase"])
        context += ` ${action} caret=${state.selection.main.head}`
        state = run(state, (state, table, place) => (
          action === "enter" ? goDown(state, table, place)
            : action === "tab" ? goAlong(state, table, place, 1)
            : action === "back" ? goAlong(state, table, place, -1)
            : action === "erase" ? eraseBack(state, table, place)
            : changeTable(state, table, action, place)
        ))
      }
      ensureSyntaxTree(state, state.doc.length, 1000)
      const after = state.field(tableState).tables
      if (isEdit) {
        const covered = found.filter((table) => Math.min(at, other) <= table.from && Math.max(at, other) >= table.to).length
        assert.ok(after.length >= found.length - covered, `${context}\nlost a table ${JSON.stringify(state.doc.toString())}`)
      }
      for (const table of after) {
        const parsed = parseTable(table.text)
        assert.ok(parsed, context)
        assert.ok(table.columns >= parsed.headers.length, context)
        assert.ok(table.rows.length === parsed.rows.length + 1, `${context} row count ${JSON.stringify(state.doc.toString())}`)
      }
      const { head } = state.selection.main
      assert.ok(head >= 0 && head <= state.doc.length, context)
    }
  }
})

test("a selection inside one cell does not cross", () => {
  const { tables } = setUp(grid).field(tableState)
  assert.equal(crossesCells(tables, 2, 3), false)
  assert.equal(crossesCells(tables, 2, 7), true)
})
