import assert from "node:assert/strict"
import { test } from "node:test"
import { EditorState } from "@codemirror/state"
import { syntaxTree } from "@codemirror/language"
import { markdown, markdownLanguage } from "@codemirror/lang-markdown"
import { colorTransaction, highlightSyntax } from "../src/colors.js"
import { readTag } from "../src/markup.js"

const language = markdown({ base: markdownLanguage, extensions: [highlightSyntax] })

function editor(doc, selection = doc) {
  const anchor = typeof selection === "string" ? doc.indexOf(selection) : selection
  const head = typeof selection === "string" ? anchor + selection.length : anchor
  return EditorState.create({ doc, selection: { anchor, head }, extensions: [language] })
}

function apply(state, kind, color) {
  const transaction = colorTransaction(state, kind, color)
  return transaction ? state.update(transaction).state : state
}

test("only accepts palette colors and leaves other HTML attributes alone", () => {
  assert.equal(readTag('<span data-color="blue">').color, "blue")
  assert.equal(readTag("<mark data-color='pink'>").color, "pink")
  assert.equal(readTag('<span data-color="yellow">').color, undefined)
  assert.equal(readTag('<mark data-color="green" style="display:none">').color, undefined)
  assert.equal(readTag('<b data-color="red">').color, undefined)
  assert.equal(colorTransaction(editor("abc"), "span", "inherit"), null)
  assert.equal(colorTransaction(editor("abc"), "script", "blue"), null)
  const state = editor('<span class="other">hello</span>', "hello")
  assert.equal(apply(state, "span", ""), state)
})

test("recolors the same selection and clears each style independently", () => {
  let state = editor("one 🟢 two", "🟢")
  state = apply(state, "mark", "yellow")
  assert.equal(state.doc.toString(), "one <mark>🟢</mark> two")
  state = apply(state, "span", "red")
  state = apply(state, "mark", "green")
  assert.equal(state.doc.toString(), 'one <span data-color="red"><mark data-color="green">🟢</mark></span> two')
  assert.equal(state.sliceDoc(state.selection.main.from, state.selection.main.to), "🟢")
  state = apply(state, "span", "")
  assert.equal(state.doc.toString(), 'one <mark data-color="green">🟢</mark> two')
  assert.equal(apply(state, "mark", "").doc.toString(), "one 🟢 two")
})

test("changes only the selected part of an existing color", () => {
  const state = editor("<mark>one two three</mark>", "two")
  const changed = apply(state, "mark", "blue")
  assert.equal(changed.doc.toString(), '<mark>one </mark><mark data-color="blue">two</mark><mark> three</mark>')
  assert.equal(apply(changed, "mark", "").doc.toString(), "<mark>one </mark>two<mark> three</mark>")
})

test("inserts at the caret and updates the surrounding color without moving it", () => {
  let state = apply(editor(""), "mark", "yellow")
  assert.equal(state.selection.main.head, "<mark>".length)
  state = state.update(state.replaceSelection("word")).state
  state = apply(state, "mark", "pink")
  assert.equal(state.doc.toString(), '<mark data-color="pink">word</mark>')
  assert.equal(state.selection.main.head, state.doc.toString().indexOf("</mark>"))
  state = apply(state, "mark", "")
  assert.equal(state.doc.toString(), "word")
  assert.equal(state.selection.main.head, 4)
})

test("parses double equals with emphasis and preserves literal equals", () => {
  const state = editor("==**word**==", "word")
  assert.match(syntaxTree(state).toString(), /Highlight\(HighlightMark,StrongEmphasis/)
  assert.equal(apply(state, "mark", "").doc.toString(), "**word**")
  assert.equal(apply(editor("==word==", 3), "mark", "blue").doc.toString(), '<mark data-color="blue">word</mark>')
  for (const text of ["===abc===", "a == b == c", "a==b && c==d", "\\==word==", "`==literal==`", "title\n===", "~~~\n==code==\n~~~"]) {
    assert.doesNotMatch(syntaxTree(editor(text)).toString(), /Highlight/, text)
  }
})

test("preserves Markdown structure across blocks and table cells", () => {
  const doc = "## Title ##\n\n- [ ] todo\n\n> a\n> b\n\n[link](url) and `code`\n\n|A|B|\n|-|-|\n|1|2|"
  const state = apply(editor(doc), "mark", "yellow")
  assert.equal(state.doc.toString(), "## <mark>Title</mark> ##\n\n- [ ] <mark>todo</mark>\n\n> <mark>a</mark>\n> <mark>b</mark>\n\n[<mark>link</mark>](url) <mark>and</mark> `code`\n\n|<mark>A</mark>|<mark>B</mark>|\n|-|-|\n|<mark>1</mark>|<mark>2</mark>|")
  assert.equal(apply(state, "mark", "").doc.toString(), doc)
})

test("leaves code, link destinations and markup intact", () => {
  for (const state of [editor("`abc`", "abc"), editor("~~~\n\n~~~", 4), editor("[go](url)", "url"), editor('<span class="other">test</span>', "other")]) {
    assert.equal(apply(state, "mark", "yellow"), state)
  }
})
