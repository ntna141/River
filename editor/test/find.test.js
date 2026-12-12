import assert from "node:assert/strict"
import { test } from "node:test"
import { findMatches } from "../src/find.js"

test("counts literal matches in the title and body using editor offsets", () => {
  const found = findMatches("A.b", "😀 a.B a-b", "a.b", 0, 0, false)
  assert.deepEqual(found.headings, [{ from: 0, to: 3 }])
  assert.deepEqual(found.body, [{ from: 3, to: 6 }])
  assert.equal(found.count, 2)
})

test("wraps between the title and body in both directions", () => {
  const move = (index, step) => findMatches("a", "a a", "a", index, step, false).index
  assert.equal(move(0, -1), 2)
  assert.equal(move(2, 1), 0)
  assert.equal(move(0, 1), 1)
  assert.equal(move(2, 0), 0)
})

test("retains a valid match after an edit and clears empty searches", () => {
  assert.equal(findMatches("", "x x", "x", 3, 0, true).index, 1)
  assert.equal(findMatches("x", "x x", "x", 1, 0, true).index, 1)
  for (const query of ["", ".*", "["]) {
    const found = findMatches("x", "x x", query, 1, -1, false)
    assert.equal(found.count, 0)
    assert.equal(found.index, 0)
  }
})

test("combines case and whole word options across title and body", () => {
  const search = (options) => findMatches("River riverbank", "RIVER river Riverbank (River)", "River", 0, 0, false, options)
  assert.equal(search({}).count, 6)
  assert.equal(search({ matchCase: true }).count, 3)
  assert.equal(search({ wholeWord: true }).count, 4)
  const exact = search({ matchCase: true, wholeWord: true })
  assert.deepEqual(exact.headings, [{ from: 0, to: 5 }])
  assert.deepEqual(exact.body, [{ from: 23, to: 28 }])
})

test("whole word respects Unicode letters, combining marks, numbers and underscores", () => {
  const text = "égo goé go1 go_ _go go\u0301 go-go (go)"
  const found = findMatches("Go", text, "go", 0, -1, false, { wholeWord: true })
  assert.equal(found.count, 4)
  assert.equal(found.index, 3)
  assert.equal(findMatches("", "café cafés CAFÉ", "café", 0, 0, false, { wholeWord: true }).count, 2)
})

test("whole word preserves literal punctuation and editor offsets", () => {
  const found = findMatches("", "😀 C++ C++17 C--", "C++", 0, 0, false, { wholeWord: true })
  assert.deepEqual(found.body, [{ from: 3, to: 6 }])
})
