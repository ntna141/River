import assert from "node:assert/strict"
import { test } from "node:test"
import { EditorState } from "@codemirror/state"
import { markdown, markdownLanguage } from "@codemirror/lang-markdown"
import { ensureSyntaxTree } from "@codemirror/language"
import { itemAt, moveItem } from "../src/lists.js"

const open = (doc) => EditorState.create({ doc, extensions: [markdown({ base: markdownLanguage })] })

function swipe(doc, words, direction) {
  const state = open(doc)
  const move = moveItem(state, doc.indexOf(words), direction)
  return move && state.update({ changes: move.changes }).state.doc.toString()
}
const right = (doc, words) => swipe(doc, words, 1)
const left = (doc, words) => swipe(doc, words, -1)

test("a swipe nests an item under the one above it, and back", () => {
  assert.equal(right("- a\n- b\n- c", "b"), "- a\n    - b\n- c")
  assert.equal(left("- a\n    - b\n- c", "b"), "- a\n- b\n- c")
  assert.equal(right("- [ ] a\n- [x] b", "b"), "- [ ] a\n    - [x] b")
})

test("an item with nothing to nest under stays", () => {
  assert.equal(right("- a\n- b", "a"), null)
  assert.equal(right("- a\n    - b", "b"), null)
  assert.equal(left("- a\n- b", "b"), null)
  assert.equal(right("words\n\n- a", "words"), null)
})

test("an item that has no words yet moves too", () => {
  const last = (doc, direction) => {
    const state = open(doc)
    const move = moveItem(state, doc.length, direction)
    return state.update({ changes: move.changes }).state.doc.toString()
  }
  assert.equal(last("- a\n- ", 1), "- a\n    - ")
  assert.equal(last("- a\n    - ", -1), "- a\n- ")
  assert.equal(last("1. a\n2. ", 1), "1. a\n    1. ")
  assert.equal(last("- [ ] a\n- [ ] ", 1), "- [ ] a\n    - [ ] ")
})

test("nested items and continued lines come along", () => {
  assert.equal(right("- a\n- b\n    - c\n\n  more\n- d", "b"), "- a\n    - b\n        - c\n\n      more\n- d")
  assert.equal(left("- a\n    - b\n        - c\n- d", "b"), "- a\n- b\n    - c\n- d")
})

test("an item joins the indentation already in use", () => {
  assert.equal(right("- a\n  - b\n- c", "c"), "- a\n  - b\n  - c")
  assert.equal(left("- a\n  - b\n    - c\n  - d", "b"), "- a\n- b\n  - c\n  - d")
  assert.equal(right("- a\n\t- b\n\t- c", "c"), "- a\n\t- b\n        - c")
})

test("items below an outdented one nest under it", () => {
  assert.equal(left("- a\n    - b\n    - c", "b"), "- a\n- b\n    - c")
})

test("numbers follow the move", () => {
  assert.equal(right("1. a\n2. b\n3. c", "b"), "1. a\n    1. b\n2. c")
  assert.equal(right("1. a\n    1. x\n2. b\n3. c", "b"), "1. a\n    1. x\n    2. b\n2. c")
  assert.equal(left("1. a\n    1. b\n    2. c\n2. d", "b"), "1. a\n2. b\n    1. c\n3. d")
  assert.equal(left("- a\n    1. b\n    2. c", "c"), "- a\n    1. b\n- c")
  assert.equal(right("1. a\n    - b\n2. c\n3. d", "c"), "1. a\n    - b\n    - c\n2. d")
  assert.equal(left("- a\n    1. b\n        - x\n    2. c\n    3. d", "b"), "- a\n- b\n    - x\n    1. c\n    2. d")
})

test("a longer number keeps what is nested in it", () => {
  const nine = Array.from({ length: 9 }, (_, index) => `${index + 1}. n${index}`).join("\n")
  const moved = left(`${nine}\n   1. x\n10. y\n    - z`, "x")
  assert.equal(moved, `${nine}\n10. x\n11. y\n    - z`)
  const wide = left(`${nine.replace("9. n8", "9. n8\n   - q")}`.replace("8. n7", "8. n7\n   1. x"), "x")
  assert.ok(wide.endsWith("9. x\n10. n8\n    - q"))
})

test("lists in quotes move inside the quote", () => {
  assert.equal(right("> - a\n> - b", "b"), "> - a\n>     - b")
  assert.equal(left("> - a\n>     - b", "b"), "> - a\n> - b")
})

function outline(state) {
  const found = []
  ensureSyntaxTree(state, state.doc.length, 5000).iterate({
    enter: ({ name, node }) => {
      if (name !== "ListItem") return
      let level = 0
      for (let up = node.parent; up; up = up.parent) if (up.name === "ListItem") level++
      const line = state.doc.lineAt(node.from)
      found.push({ line: line.number, level, words: line.text.replace(/^[ \t]*(?:[-*]|\d+\.)[ \t]+/, "") })
    },
  })
  return found
}

function random(seed) {
  let state = seed
  return (below) => {
    state = (Math.imul(state, 1664525) + 1013904223) >>> 0
    return Math.floor((state / 4294967296) * below)
  }
}

test("fuzz: every swipe moves one item and what it holds by one level", () => {
  for (let seed = 1; seed <= 400; seed++) {
    const below = random(seed)
    const lines = []
    const counts = []
    let level = 0
    const isNumbered = [below(2), below(2), below(2), below(2)]
    for (let index = 0; index < 4 + below(14); index++) {
      level = index ? Math.min(3, below(level + 2)) : 0
      counts.length = level + 1
      counts[level] = (counts[level] ?? 0) + 1
      lines.push(`${"    ".repeat(level)}${isNumbered[level] ? `${counts[level]}.` : "-"} ${below(4) ? "" : "[ ] "}item ${index}`)
    }
    let state = open(lines.join("\n"))
    for (let step = 0; step < 12; step++) {
      const before = outline(state)
      const number = 1 + below(state.doc.lines)
      const direction = below(2) ? 1 : -1
      const at = before.findIndex((entry) => entry.line === number)
      const move = moveItem(state, state.doc.line(number).to, direction)
      const context = `seed ${seed} step ${step} line ${number} by ${direction}\n${state.doc}`
      if (!move) {
        assert.ok(direction < 0 ? before[at].level === 0 : before[at - 1]?.level === undefined || before[at - 1].level < before[at].level, context)
        continue
      }
      let end = at + 1
      while (before[end]?.level > before[at].level) end++
      const wanted = before.map((entry, index) => index >= at && index < end ? { ...entry, level: entry.level + direction } : entry)
      state = state.update({ changes: move.changes }).state
      assert.deepEqual(outline(state), wanted, `${context}\n---\n${state.doc}`)
      assert.deepEqual(move.lines, { first: before[at].line, last: before[end - 1].line }, context)
    }
  }
})

test("the item under a line is the innermost one", () => {
  const state = open("- a\n    - b\n      more\n\nend")
  const at = (words) => itemAt(state, state.doc.toString().indexOf(words))
  assert.equal(state.doc.lineAt(at("more").from).number, 2)
  assert.equal(at("end"), null)
})

const messyWords = ["words", "**bold** x", "`code`", "[ ] task", "[x] done", "a - b", "1. inner", "- inner", "# head", "link](x)", "đêm 😀"]

function messyList(below) {
  const unit = ["  ", "   ", "    ", "    ", "\t"][below(5)]
  const quote = below(5) ? "" : "> "
  const kinds = Array.from({ length: 5 }, () => ["-", "*", "+", "1.", "1)"][below(5)])
  const first = [0, 0, 0, 7, 95][below(5)]
  const counts = []
  const lines = below(2) ? ["Intro", ""] : []
  let level = 0
  for (let index = 0; index < 3 + below(14); index++) {
    level = index ? Math.min(4, below(level + 2)) : 0
    counts.length = level + 1
    counts[level] = (counts[level] ?? (level ? 0 : first)) + 1
    if (!below(12)) kinds[level] = ["-", "1."][below(2)]
    const mark = kinds[level][0] === "1" ? `${counts[level]}${kinds[level][1]}` : kinds[level]
    const lead = unit.repeat(level)
    const inside = lead + " ".repeat(mark.length + 1)
    lines.push(`${lead}${mark} ${below(9) ? `${messyWords[below(messyWords.length)]} ${index}` : ""}`)
    lines.push(...[
      [""], [`${inside}continued`], ["lazy"], ["", `${inside}para`], [`${inside}\`\`\``, `${inside}let x`, `${inside}\`\`\``], ["", ""],
    ][below(14)] ?? [])
  }
  if (below(2)) lines.push("", "Outro")
  return lines.map((line) => quote + line).join("\n")
}

test("fuzz: a swipe in a messy note moves only its item and keeps every word", () => {
  const levels = (doc) => {
    const state = open(doc)
    const found = []
    let level = -1
    ensureSyntaxTree(state, doc.length, 5000).iterate({
      enter: ({ name, from }) => { if (name === "ListItem") found.push([state.doc.lineAt(from).number, ++level]) },
      leave: ({ name }) => { if (name === "ListItem") level-- },
    })
    return found
  }
  const words = (doc) => doc.split("\n").map((line) => line.replace(/^[ \t>]*(?:(?:[-*+]|\d+[.)])(?=[ \t]|$)[ \t]*)?/, ""))
  let moves = 0
  for (let seed = 1; seed <= 1500; seed++) {
    const below = random(seed * 7919)
    let state = open(messyList(below))
    for (let step = 0; step < 8; step++) {
      const direction = below(2) ? 1 : -1
      const pos = state.doc.line(1 + below(state.doc.lines)).to
      const move = moveItem(state, pos, direction)
      if (!move) continue
      moves++
      const before = state.doc.toString()
      state = state.update({ changes: move.changes }).state
      const after = state.doc.toString()
      const context = `seed ${seed} step ${step} by ${direction}\n${before}\n---\n${after}`
      const { first, last } = move.lines
      assert.deepEqual(words(after), words(before), context)
      assert.deepEqual(levels(after), levels(before).map(([line, level]) => [line, line >= first && line <= last ? level + direction : level]), context)
    }
  }
  assert.ok(moves > 3000, `only ${moves} swipes moved something`)
})
