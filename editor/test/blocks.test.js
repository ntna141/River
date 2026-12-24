import assert from "node:assert/strict"
import { test } from "node:test"
import { EditorSelection, EditorState } from "@codemirror/state"
import { history, undo } from "@codemirror/commands"
import { markdown, markdownLanguage } from "@codemirror/lang-markdown"
import { ensureSyntaxTree } from "@codemirror/language"
import { blockChange, blockOptions, insertBlock, markLines, matchingBlocks, slashChange, slashQuery } from "../src/blocks.js"
import { parseTable } from "../src/markup.js"

function open(marked) {
  const anchor = marked.indexOf("|>")
  const text = marked.replace("|>", "")
  const head = text.indexOf("<|")
  const doc = text.replace("<|", "")
  return EditorState.create({
    doc,
    selection: head < 0 ? EditorSelection.cursor(anchor) : EditorSelection.range(anchor, head),
    extensions: [history(), markdown({ base: markdownLanguage })],
  })
}

function show(state) {
  const { anchor, head } = state.selection.main
  const text = state.doc.toString()
  if (anchor === head) return `${text.slice(0, head)}|>${text.slice(head)}`
  return `${text.slice(0, anchor)}|>${text.slice(anchor, head)}<|${text.slice(head)}`
}

function applied(state, change) {
  return change ? state.update(change).state : state
}

const mark = (text, name) => {
  const state = open(text)
  return show(applied(state, markLines(state, name)))
}
const add = (text, name) => {
  const state = open(text)
  return show(applied(state, blockChange(state, name)))
}

function enclosing(state, pos) {
  const names = []
  const tree = ensureSyntaxTree(state, state.doc.length, 5000)
  for (let node = tree.resolveInner(pos, 0); node; node = node.parent) names.push(node.name)
  return names
}

test("a line changes from one kind to another without keeping the old marker", () => {
  assert.equal(mark("- mi|>lk", "- [ ] "), "- [ ] mi|>lk")
  assert.equal(mark("- [x] mi|>lk", "- "), "- mi|>lk")
  assert.equal(mark("- [ ] mi|>lk", "## "), "## mi|>lk")
  assert.equal(mark("# mi|>lk", "1. "), "1. mi|>lk")
  assert.equal(mark("12) mi|>lk", "### "), "### mi|>lk")
  assert.equal(mark("> - mi|>lk", "- [ ] "), "> - [ ] mi|>lk")
  assert.equal(mark("  * mi|>lk", "- [ ] "), "  - [ ] mi|>lk")
  assert.equal(mark("#tag mi|>lk", "## "), "## #tag mi|>lk")
})

test("the same kind twice takes the marker away", () => {
  for (const name of ["# ", "## ", "- ", "- [ ] ", "1. ", "> "]) {
    const once = mark("mi|>lk", name)
    assert.equal(once, `${name}mi|>lk`)
    assert.equal(mark(once, name), "mi|>lk")
  }
  assert.equal(mark("- [x] mi|>lk", "- [ ] "), "mi|>lk")
})

test("an empty line takes a marker with the caret after it", () => {
  assert.equal(mark("|>", "- [ ] "), "- [ ] |>")
  assert.equal(mark("- |>", "- "), "|>")
  assert.equal(mark("one\n|>\ntwo", "## "), "one\n## |>\ntwo")
})

test("several lines are marked together and blank ones are left alone", () => {
  assert.equal(mark("|>one\n\ntwo<|", "- [ ] "), "- [ ] |>one\n\n- [ ] two<|")
  assert.equal(mark("|>one\n\n- two\nthree<|", "1. "), "1. |>one\n\n2. two\n3. three<|")
  assert.equal(mark("|>- one\n  - two\n- three<|", "1. "), "|>1. one\n  1. two\n2. three<|")
  assert.equal(mark("1. one\ntw|>o", "1. "), "1. one\n2. tw|>o")
  assert.equal(mark("|>one\n\ntwo<|", "> "), "> |>one\n> \n> two<|")
  assert.equal(mark("|>one\n<|two", "- "), "- |>one\n<|two")
  assert.equal(mark("|>- [x] one\ntwo<|", "- [ ] "), "|>- [x] one\n- [ ] two<|")
})

test("code, tables and rules are not marked", () => {
  assert.equal(mark("```\nlet |>x\n```", "## "), "```\nlet |>x\n```")
  assert.equal(mark("| a | b |\n| - | - |\n| |>1 | 2 |", "- "), "| a | b |\n| - | - |\n| |>1 | 2 |")
  assert.equal(mark("-|>--", "- "), "-|>--")
  assert.equal(mark("|>one\n```\nx\n```\ntwo<|", "- "), "- |>one\n```\nx\n```\n- two<|")
})

test("a block goes on its own line with room around it", () => {
  assert.equal(add("|>", "table"), "| |>Column 1<| | Column 2 |\n| --- | --- |\n|  |  |\n\n")
  assert.equal(add("he|>llo\nworld", "table"), "hello\n\n| |>Column 1<| | Column 2 |\n| --- | --- |\n|  |  |\n\nworld")
  assert.equal(add("he|>llo", "divider"), "hello\n\n---\n|>")
  assert.equal(add("hello\n|>\nworld", "divider"), "hello\n\n---\n|>\nworld")
  assert.equal(add("- |>", "code"), "```\n|>\n```\n")
  assert.equal(add("hello\n\n|>", "formula"), "hello\n\n$$\n|>\n$$\n")
})

test("a block asked for inside another one goes after it", () => {
  assert.equal(add("```\nx|>\n```", "divider"), "```\nx\n```\n\n---\n|>")
  assert.equal(add("```js\nx|>", "divider"), "```js\nx\n```\n\n---\n|>")
  assert.equal(add("| a |\n| - |\n| 1|> |", "code"), "| a |\n| - |\n| 1 |\n\n```\n|>\n```\n")
})

test("selected lines are put inside a code block", () => {
  assert.equal(add("one\nt|>wo\nthr<|ee", "code"), "one\n```\nt|>wo\nthr<|ee\n```")
  assert.equal(add("|>```\nx\n```<|", "code"), "````\n|>```\nx\n```<|\n````")
})

test("a picture is placed like any other block", () => {
  const state = open("he|>llo")
  assert.equal(show(applied(state, insertBlock(state, 2, "![](a.png)"))), "hello\n\n![](a.png)\n|>")
})

test("a slash asks for a block only at the start of its own line", () => {
  const query = (text) => {
    const state = open(text)
    return slashQuery(state, state.selection.main.head)?.query ?? null
  }
  assert.equal(query("/|>"), "")
  assert.equal(query("one\n  /ta|>"), "ta")
  assert.equal(query("one /ta|>"), null)
  assert.equal(query("/ta|> more"), null)
  assert.equal(query("/usr/|>"), null)
  assert.equal(query("```\n/ta|>\n```"), null)
  assert.deepEqual(matchingBlocks("ta").map((option) => option.name), ["table", "checklist"])
  assert.deepEqual(matchingBlocks("H2").map((option) => option.name), ["heading"])
  assert.deepEqual(matchingBlocks("usr"), [])
  assert.equal(matchingBlocks("").length, blockOptions.length)
})

test("choosing from the slash list replaces what was typed in one step", () => {
  for (const { name } of blockOptions) {
    const state = open("one\n/ab|>\ntwo")
    const next = applied(state, slashChange(state, 4, 7, name))
    assert.ok(!next.doc.toString().includes("/ab"), name)
    let undone = next
    undo({ state: next, dispatch: (tr) => { undone = tr.state } })
    assert.equal(undone.doc.toString(), "one\n/ab\ntwo", name)
  }
})

test("fuzz: every command keeps the words, the caret and the shape it promises", () => {
  let seed = 77
  const random = (bound) => {
    seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0
    return Math.floor((seed / 4294967296) * bound)
  }
  const pick = (list) => list[random(list.length)]
  const pieces = [
    "", "", "alpha", "beta gamma", "# delta", "### eps", "- zeta", "* eta", "+ theta", "- [ ] iota", "- [x] kappa", "1. lambda", "7) mu",
    "> nu", "> > xi", "> - omicron", "  - pi", "    - rho", "---", "***", "-", ">", "#", "```", "~~~js", "| a | b |", "| - | - |", "| 1 | 2 |",
    "/ta", "café 😀", "    code", "<b>x</b>", "<svg></svg>", "title\n===", "- - -",
  ]
  const words = (text) => (text.match(/[\p{L}\p{Emoji_Presentation}]+/gu) ?? []).filter((word) => word !== "x" && word !== "Column").sort()
  const expected = { table: "Table", code: "FencedCode", divider: "HorizontalRule" }
  for (let trial = 0; trial < 6000; trial++) {
    const doc = Array.from({ length: 1 + random(8) }, () => pick(pieces)).join("\n")
    const anchor = random(doc.length + 1)
    const head = random(2) ? anchor : random(doc.length + 1)
    const state = EditorState.create({
      doc, selection: EditorSelection.range(anchor, head), extensions: [history(), markdown({ base: markdownLanguage })],
    })
    const { name, mark } = pick(blockOptions)
    const context = `trial=${trial} name=${name} anchor=${anchor} head=${head} doc=${JSON.stringify(doc)}`
    const change = blockChange(state, name)
    if (!change) continue
    const next = state.update(change).state
    const after = next.doc.toString()
    assert.deepEqual(words(after), words(doc), context)
    if (mark) {
      assert.equal(next.doc.lines, state.doc.lines, context)
      const again = markLines(next, mark)
      if (again && name !== "quote" && next.doc.lineAt(next.selection.main.from).number === next.doc.lineAt(next.selection.main.to).number) {
        const line = next.doc.lineAt(next.selection.main.head).text
        const shape = { "#": /^[\s>]*#{1,3} /, "-": /^[\s>]*-( \[[ x]\])?( |$)/, "1": /^[\s>]*\d+[.)] / }[mark[0]]
        const wasSame = !shape.test(line)
        if (wasSame) assert.ok(line.length <= state.doc.lineAt(head).text.length, context)
      }
    } else {
      if (expected[name] && state.selection.main.empty) {
        const caret = next.selection.main.head
        const at = name === "divider" ? caret - 2 : caret
        assert.ok(enclosing(next, at).includes(expected[name]), `${context}\n${after}`)
      }
      if (name === "table" && state.selection.main.empty) {
        const line = next.doc.lineAt(next.selection.main.head)
        assert.ok(parseTable([0, 1, 2].map((step) => next.doc.line(line.number + step).text).join("\n")), context)
      }
    }
    let undone = next
    undo({ state: next, dispatch: (tr) => { undone = tr.state } })
    assert.equal(undone.doc.toString(), doc, context)
  }
})
