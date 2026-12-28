import assert from "node:assert/strict"
import { test } from "node:test"
import { EditorSelection, EditorState } from "@codemirror/state"
import { deleteCharBackward, deleteCharForward, history, undo } from "@codemirror/commands"
import { markdownLanguage } from "@codemirror/lang-markdown"
import { ensureSyntaxTree } from "@codemirror/language"
import { blockChange, slashQuery } from "../src/blocks.js"
import { heading, join, leaveTitle, moveToBody, split, titledMarkdown } from "../src/heading.js"

function open(marked) {
  const anchor = Math.max(0, marked.indexOf("|>"))
  const text = marked.replace("|>", "")
  const head = text.indexOf("<|")
  return EditorState.create({
    doc: text.replace("<|", ""),
    selection: head < 0 ? EditorSelection.cursor(anchor) : EditorSelection.range(anchor, head),
    extensions: [history(), titledMarkdown({ base: markdownLanguage, extensions: [] }), heading],
  })
}

function show(state) {
  const { anchor, head } = state.selection.main
  const text = state.doc.toString()
  if (anchor === head) return `${text.slice(0, head)}|>${text.slice(head)}`
  return `${text.slice(0, anchor)}|>${text.slice(anchor, head)}<|${text.slice(head)}`
}

function blocks(state) {
  const names = []
  const tree = ensureSyntaxTree(state, state.doc.length, 10000)
  for (let node = tree.topNode.firstChild; node; node = node.nextSibling) names.push(`${node.name} ${node.from}`)
  return names
}

function press(command, state) {
  let next = state
  command({ state, dispatch: (tr) => { next = tr.state } })
  return next
}

const applied = (state, spec) => (spec ? state.update(spec).state : state)

test("a title and a body are joined and split again", () => {
  for (const [title, body] of [["", ""], ["One", ""], ["One", "two\n\nthree"], ["", "two"], ["One", "\ntwo"]]) {
    assert.deepEqual(split(open(join(title, body)).doc), { title, body })
  }
  assert.deepEqual(split(open("One\n").doc), { title: "One", body: "" })
})

test("the title is never read as Markdown", () => {
  const cases = {
    "# one\n---\ntwo": ["NoteTitle 0", "HorizontalRule 6", "Paragraph 10"],
    "- one\n- two": ["NoteTitle 0", "BulletList 6"],
    "```\ncode": ["NoteTitle 0", "Paragraph 4"],
    "One\n| a | b |\n| --- | --- |": ["NoteTitle 0", "Table 4"],
    "\n# two": ["ATXHeading1 1"],
  }
  for (const [doc, names] of Object.entries(cases)) assert.deepEqual(blocks(open(doc)), names, doc)
})

test("a line that becomes the title is read again", () => {
  const body = `**bold** ${"word ".repeat(200)}\n\n## Head\n\n${"more ".repeat(200)}`
  const state = open(`Title\n${body}`)
  blocks(state)
  const removed = state.update({ changes: { from: 0, to: 6 } }).state
  assert.deepEqual(blocks(removed), blocks(open(body)))
  const above = state.update({ changes: { from: 0, insert: "New\n" } }).state
  assert.deepEqual(blocks(above), blocks(open(`New\nTitle\n${body}`)))
})

test("Return moves from the title into the body", () => {
  assert.equal(show(applied(open("One|>"), leaveTitle(open("One|>")))), "One\n|>")
  assert.equal(show(applied(open("O|>ne"), leaveTitle(open("O|>ne")))), "One\n|>")
  assert.equal(show(applied(open("One|>\ntwo"), leaveTitle(open("One|>\ntwo")))), "One\n|>two")
  assert.equal(show(applied(open("|>"), leaveTitle(open("|>")))), "\n|>")
  assert.equal(leaveTitle(open("One\ntw|>o")), null)
  assert.equal(leaveTitle(open("O|>ne\ntw<|o")), null)
})

test("deleting never pulls the body into the title", () => {
  assert.equal(show(press(deleteCharBackward, open("One\n|>two"))), "One|>\ntwo")
  assert.equal(show(press(deleteCharForward, open("One|>\ntwo"))), "One|>\ntwo")
  assert.equal(show(press(deleteCharBackward, open("One\n|>"))), "One|>")
  assert.equal(show(press(deleteCharBackward, open("One\n|>\ntwo"))), "One|>\ntwo")
  assert.equal(show(press(deleteCharBackward, open("One\nt|>wo"))), "One\n|>wo")
  assert.equal(show(press(deleteCharBackward, open("On|>e\ntw<|o"))), "On|>o")
})

test("tools work in the body when the caret is in the title", () => {
  const moved = (marked) => show(applied(open(marked), moveToBody(open(marked))))
  assert.equal(moved("On|>e"), "One\n|>")
  assert.equal(moved("On|>e\ntwo"), "One\ntwo|>")
  assert.equal(moved("On|>e\ntw<|o"), "One\n|>tw<|o")
  assert.equal(moveToBody(open("One\nt|>wo")), null)
})

test("blocks start on the first line of the body", () => {
  const state = open("1. One\n|>")
  assert.equal(show(applied(state, blockChange(state, "numbered"))), "1. One\n1. |>")
  assert.equal(applied(state, blockChange(state, "divider")).doc.toString(), "1. One\n---\n")
})

test("a slash opens the menu in the body only", () => {
  assert.equal(slashQuery(open("/|>"), 1), null)
  assert.deepEqual(slashQuery(open("One\n/ta|>"), 7), { from: 5, line: 4, query: "ta" })
})

test("undo covers the title and the body", () => {
  let state = open("|>")
  state = state.update({ changes: { from: 0, insert: "One" }, selection: { anchor: 3 }, userEvent: "input" }).state
  state = applied(state, leaveTitle(state))
  assert.equal(show(state), "One\n|>")
  while (true) {
    const next = press(undo, state)
    if (next === state) break
    state = next
  }
  assert.equal(state.doc.toString(), "")
})
