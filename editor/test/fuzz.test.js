import assert from "node:assert/strict"
import { test } from "node:test"
import { EditorSelection, EditorState, RangeSetBuilder, RangeValue } from "@codemirror/state"
import { history, redo, undo } from "@codemirror/commands"
import { markdown, markdownLanguage } from "@codemirror/lang-markdown"
import { syntaxTree } from "@codemirror/language"
import { languages } from "../src/languages.js"
import { findMatches, findState } from "../src/find.js"
import { closeTag, drawingSize, hiddenToEnd, parseTable, readTag } from "../src/markup.js"

function mulberry32(seed) {
  let state = seed >>> 0
  return () => {
    state = (state + 0x6d2b79f5) >>> 0
    let t = Math.imul(state ^ (state >>> 15), 1 | state)
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296
  }
}

const pick = (rng, list) => list[Math.floor(rng() * list.length)]
const randInt = (rng, max) => Math.floor(rng() * max)

const snippets = [
  "# ", "## ", "### ", "#### ", "##### ", "###### ", "> ", "> # ", "- ", "* ", "+ ", "1. ", "- [ ] ", "- [x] ",
  "**bold**", "*italic*", "~~strike~~", "`code`", "```js\nlet x = 1\n```\n", "```python\ndef f(): pass\n```\n",
  "$x^2 + y^2$", "$\\frac{1}{2}$", "$$\na + b\n$$\n", "$$\n\\bad{\n$$\n",
  "| A | B |\n| :--- | ---: |\n| **1** | a \\| b |\n| 2 | 3 |\n",
  "A | B\n--- | ---\n1 | 2\n",
  "| broken | table\n| --- |\n",
  "---\n",
  "<mark>hi</mark>", "<kbd>⌘K</kbd>", "<b>", "</b>", "<sup>2</sup>", "<sub>i</sub>",
  "<a href=\"https://example.com\">link</a>",
  "<svg width=\"20\" height=\"10\"></svg>",
  "<svg viewBox=\"0 0 120 60\"><rect width=\"120\" height=\"60\"/></svg>",
  "![alt](pic.png)", "[link](https://example.com)", "<https://example.com>", "\n", " ",
  "hello", "world", "ádfjk", "đêm", "ương", "你好", "café", "😀", "a\u0301", "C++", "|", "`", "*", "$",
]

const queries = ["", "a", "A", "hello", "á", "đêm", "你", "C++", "1", ".*", "[", "😀", "bold", "x", "|"]

class DummyMark extends RangeValue {
  constructor(hidden) {
    super()
    this.hidden = hidden
  }
  eq(other) {
    return this.hidden === other.hidden
  }
}

const hiddenMark = new DummyMark(true)
const visibleMark = new DummyMark(false)

const createEditorState = (doc = "") => EditorState.create({
  doc,
  selection: EditorSelection.cursor(doc.length),
  extensions: [
    history({ minDepth: 500, newGroupDelay: 0 }),
    markdown({ base: markdownLanguage, codeLanguages: languages }),
    findState,
  ],
})

const applyHistory = (state, command) => {
  let next = state
  const target = {
    get state() { return next },
    dispatch(spec) { next = next.update(spec).state },
  }
  command(target)
  return next
}

function diffPatch(current, target) {
  let start = 0
  const limit = Math.min(current.length, target.length)
  while (start < limit && current.charCodeAt(start) === target.charCodeAt(start)) start++
  let end = 0
  while (end < limit - start && current.charCodeAt(current.length - 1 - end) === target.charCodeAt(target.length - 1 - end)) end++
  return { from: start, to: current.length - end, insert: target.slice(start, target.length - end) }
}

function checkInvariants(state, title, rng, seed, step) {
  const text = state.doc.toString()
  for (const range of state.selection.ranges) {
    assert.ok(range.from >= 0 && range.from <= text.length, `seed=${seed} step=${step} range.from out of bounds`)
    assert.ok(range.to >= 0 && range.to <= text.length, `seed=${seed} step=${step} range.to out of bounds`)
  }
  const tree = syntaxTree(state)
  assert.ok(tree.length <= text.length, `seed=${seed} step=${step} syntax tree exceeds doc length`)

  const query = pick(rng, queries)
  const options = { matchCase: rng() < 0.5, wholeWord: rng() < 0.5 }
  const found = findMatches(title, text, query, randInt(rng, 5), pick(rng, [-1, 0, 1]), rng() < 0.5, options)
  assert.equal(found.count, found.headings.length + found.body.length, `seed=${seed} step=${step} count mismatch`)
  if (found.count === 0) {
    assert.equal(found.index, 0, `seed=${seed} step=${step} empty index nonzero`)
  } else {
    assert.ok(found.index >= 0 && found.index < found.count, `seed=${seed} step=${step} index out of range`)
  }
  for (const match of found.headings) {
    assert.ok(match.from >= 0 && match.to <= title.length && match.from < match.to, `seed=${seed} step=${step} bad title match`)
  }
  for (const match of found.body) {
    assert.ok(match.from >= 0 && match.to <= text.length && match.from < match.to, `seed=${seed} step=${step} bad body match`)
  }

  if (text.includes("|")) {
    const parsed = parseTable(text)
    if (parsed) {
      assert.equal(parsed.headers.length, parsed.alignments.length, `seed=${seed} step=${step} table header/alignment mismatch`)
      for (const cell of parsed.headers) {
        assert.ok(cell.offset >= 0 && cell.offset <= text.length, `seed=${seed} step=${step} bad header offset`)
      }
      for (const row of parsed.rows) {
        assert.equal(row.length, parsed.headers.length, `seed=${seed} step=${step} table row column mismatch`)
        for (const cell of row) {
          assert.ok(cell.offset >= 0 && cell.offset <= text.length, `seed=${seed} step=${step} bad cell offset`)
        }
      }
    }
  }

  const open = []
  for (const match of text.matchAll(/<[^>]{1,96}>/g)) {
    const raw = match[0]
    const tag = readTag(raw)
    if (tag && !tag.empty) {
      if (tag.closes) {
        closeTag(open, tag.name, "doc")
      } else {
        open.push({ name: tag.name, block: "doc", from: match.index, to: match.index + raw.length })
      }
    }
    if (raw.toLowerCase().startsWith("<svg")) {
      const size = drawingSize(raw)
      if (size) {
        assert.ok(Number.isFinite(size[0]) && size[0] > 0, `seed=${seed} step=${step} bad svg width`)
        assert.ok(Number.isFinite(size[1]) && size[1] > 0, `seed=${seed} step=${step} bad svg height`)
      }
    }
  }
}

test("deterministic editor state fuzzer maintains parser, find, markup, sync, and history invariants", () => {
  const explicitSeed = process.env.FUZZ_SEED ? Number(process.env.FUZZ_SEED) : null
  const seeds = explicitSeed !== null && Number.isFinite(explicitSeed)
    ? [explicitSeed]
    : Array.from({ length: 60 }, (_, index) => 1000 + index)

  for (const seed of seeds) {
    const rng = mulberry32(seed)
    let state = createEditorState("")
    let expected = ""
    let title = ""

    for (let step = 0; step < 200; step++) {
      const op = rng()
      if (op < 0.50) {
        const len = state.doc.length
        const from = randInt(rng, len + 1)
        const to = Math.min(len, from + randInt(rng, Math.min(16, len - from + 1)))
        const insert = pick(rng, snippets)
        state = state.update({
          changes: { from, to, insert },
          selection: EditorSelection.cursor(from + insert.length),
          userEvent: "input.type",
        }).state
        expected = expected.slice(0, from) + insert + expected.slice(to)
        assert.equal(state.doc.toString(), expected, `seed=${seed} step=${step} doc diverged on edit`)
      } else if (op < 0.66) {
        const len = state.doc.length
        const anchor = randInt(rng, len + 1)
        const head = randInt(rng, len + 1)
        state = state.update({ selection: EditorSelection.range(anchor, head) }).state
      } else if (op < 0.85) {
        const len = state.doc.length
        if (len > 0) {
          const from = randInt(rng, len)
          const to = Math.min(len, from + 1 + randInt(rng, Math.min(20, len - from)))
          state = state.update({
            changes: { from, to, insert: "" },
            selection: EditorSelection.cursor(from),
            userEvent: "delete.backward",
          }).state
          expected = expected.slice(0, from) + expected.slice(to)
          assert.equal(state.doc.toString(), expected, `seed=${seed} step=${step} doc diverged on delete`)
        }
      } else if (op < 0.91) {
        title = pick(rng, snippets).replace(/\n/g, " ")
      } else if (op < 0.96) {
        state = applyHistory(state, undo)
        expected = state.doc.toString()
      } else {
        state = applyHistory(state, redo)
        expected = state.doc.toString()
      }

      checkInvariants(state, title, rng, seed, step)
    }

    const finalDoc = state.doc.toString()
    let undone = 0
    while (undone < 500) {
      const prev = state
      state = applyHistory(state, undo)
      if (state === prev) break
      undone++
    }
    assert.equal(state.doc.toString(), "", `seed=${seed} full undo did not return to empty doc`)
    for (let i = 0; i < undone; i++) {
      state = applyHistory(state, redo)
    }
    assert.equal(state.doc.toString(), finalDoc, `seed=${seed} redo did not restore final doc`)
  }
})

test("deterministic hiddenToEnd fuzzer matches brute-force coverage model", () => {
  const rng = mulberry32(4242)
  for (let trial = 0; trial < 200; trial++) {
    const lineLen = 1 + randInt(rng, 40)
    const covered = new Array(lineLen).fill(false)
    const ranges = []
    const count = randInt(rng, 10)
    for (let i = 0; i < count; i++) {
      const a = randInt(rng, lineLen)
      const b = a + 1 + randInt(rng, lineLen - a)
      const isHide = rng() < 0.65
      ranges.push({ from: a, to: b, mark: isHide ? hiddenMark : visibleMark })
      if (isHide) {
        for (let p = a; p < b; p++) covered[p] = true
      }
    }
    ranges.sort((x, y) => x.from - y.from || x.to - y.to)
    const builder = new RangeSetBuilder()
    for (const r of ranges) builder.add(r.from, r.to, r.mark)
    const set = builder.finish()
    for (let pos = 0; pos <= lineLen; pos++) {
      let brute = pos > 0 && pos < lineLen
      for (let p = pos; p < lineLen; p++) {
        if (!covered[p]) {
          brute = false
          break
        }
      }
      assert.equal(
        hiddenToEnd(set, pos, 0, lineLen, (v) => v.hidden),
        brute,
        `trial=${trial} pos=${pos} lineLen=${lineLen}`
      )
    }
  }
})

test("deterministic remote diff-patch fuzzer always converges to exact target string", () => {
  const rng = mulberry32(9001)
  let state = createEditorState("")
  for (let step = 0; step < 300; step++) {
    const current = state.doc.toString()
    const cutA = randInt(rng, current.length + 1)
    const cutB = Math.min(current.length, cutA + randInt(rng, Math.min(24, current.length - cutA + 1)))
    const target = current.slice(0, cutA) + pick(rng, snippets) + current.slice(cutB)
    const patch = diffPatch(current, target)
    state = state.update({ changes: patch }).state
    assert.equal(state.doc.toString(), target, `step=${step} diffPatch failed to converge`)
  }
})
