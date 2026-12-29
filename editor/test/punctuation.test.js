import assert from "node:assert/strict"
import { test } from "node:test"
import { EditorSelection, EditorState } from "@codemirror/state"
import { markdown, markdownLanguage } from "@codemirror/lang-markdown"
import { heading } from "../src/heading.js"
import { mathSyntax } from "../src/math.js"
import { straighten } from "../src/punctuation.js"

const smart = { '"': ["“", "”"], "'": ["’", "’"] }

function type(doc, keys, extensions = [], at = doc.length) {
  let state = EditorState.create({
    doc, selection: EditorSelection.cursor(at), extensions: [markdown({ base: markdownLanguage, extensions: [mathSyntax] }), extensions],
  })
  const put = (from, to, text, key) => {
    const plain = { changes: { from, to, insert: text }, selection: EditorSelection.cursor(from + text.length) }
    state = state.update(straighten(state, from, to, text, key) ?? plain).state
  }
  let isOpen = false
  for (const key of keys) {
    const { head } = state.selection.main
    if (key === "-" && state.sliceDoc(head - 1, head) === "-") {
      state = state.update({ changes: { from: head - 1, to: head }, selection: EditorSelection.cursor(head - 1) }).state
      put(head - 1, head - 1, "—", key)
    } else if (smart[key]) {
      put(head, head, smart[key][isOpen ? 1 : 0], key)
      isOpen = !isOpen
    } else {
      put(head, head, key, key)
    }
  }
  return state.doc.toString()
}

test("a line of dashes stays a divider", () => {
  assert.equal(type("One\n\n", "---"), "One\n\n---")
  assert.equal(type("One\n\n", "-----"), "One\n\n-----")
  assert.equal(type("> ", "---"), "> ---")
  assert.equal(type("", "---\n"), "---\n")
})

test("dashes under table headings stay dashes", () => {
  assert.equal(type("| a | b |\n", "| --- | :---: |"), "| a | b |\n| --- | :---: |")
  assert.equal(type("a | b\n", "--- | ---"), "a | b\n--- | ---")
})

test("code and formulas keep what was typed", () => {
  assert.equal(type("```\n", `say "a" -- 'b'`), "```\nsay \"a\" -- 'b'")
  assert.equal(type("```\n\n```", 'x = "a"---', [], 4), '```\nx = "a"---\n```')
  assert.equal(type("run ", '`npm --save "x"`'), 'run `npm --save "x"`')
  assert.equal(type("run `a b` now", '"', [], 7), 'run `a "b` now')
  assert.equal(type("$$\n", "f'"), "$$\nf'")
  assert.equal(type("so ", "$f'(x)$ isn't"), "so $f'(x)$ isn’t")
})

test("ordinary writing keeps its quotes and dashes", () => {
  assert.equal(type("", 'say "a" -- it\'s'), "say “a” — it’s")
  assert.equal(type("", "--"), "—")
  assert.equal(type("", "$5 isn't much"), "$5 isn’t much")
  assert.equal(type("```\na\n```\n", '"a"'), "```\na\n```\n“a”")
  assert.equal(type("run `a` ", '"b"'), "run `a` “b”")
  assert.equal(type("", "a --- b"), "a —- b")
})

test("the title is left alone", () => {
  assert.equal(type("", '---`"', heading), "—-`“")
  assert.equal(type("One\n", "---", heading), "One\n---")
})

test("a dash or quote that was meant is left alone", () => {
  const state = EditorState.create({ doc: "```\n", extensions: [markdown({ base: markdownLanguage, extensions: [mathSyntax] })] })
  assert.equal(straighten(state, 4, 4, "—", "—"), null)
  assert.equal(straighten(state, 4, 4, "“", "“"), null)
  assert.equal(straighten(state, 4, 4, "“”", '"'), null)
})
