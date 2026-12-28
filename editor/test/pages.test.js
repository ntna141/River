import assert from "node:assert/strict"
import { test } from "node:test"
import { pageStarts, webAddress } from "../src/pages.js"

const lines = (count, height, from = 0) =>
  Array.from({ length: count }, (_, index) => ({ top: from + index * height, bottom: from + (index + 1) * height }))

test("keeps a short note on one page", () => {
  assert.deepEqual(pageStarts([], 100), { starts: [0], bottom: 0 })
  assert.deepEqual(pageStarts(lines(5, 20), 100), { starts: [0], bottom: 100 })
})

test("never cuts through a line", () => {
  const { starts, bottom } = pageStarts(lines(12, 30), 100)
  assert.deepEqual(starts, [0, 90, 180, 270])
  assert.equal(bottom, 360)
})

test("moves a whole table row with the lines inside it", () => {
  const row = { top: 80, bottom: 140 }
  assert.deepEqual(pageStarts([...lines(4, 20), row, ...lines(3, 20, 80), ...lines(2, 20, 140)], 100).starts, [0, 80])
})

test("keeps headings with the text that follows", () => {
  const pieces = [...lines(3, 20), { top: 60, bottom: 75, leads: true }, { top: 78, bottom: 90, leads: true }, { top: 95, bottom: 115 }]
  assert.deepEqual(pageStarts(pieces, 100).starts, [0, 60])
})

test("cuts through what is taller than a page and still ends", () => {
  assert.deepEqual(pageStarts([{ top: 10, bottom: 260 }], 100).starts, [0, 100, 200])
  assert.deepEqual(pageStarts([{ top: 0, bottom: 95, leads: true }, { top: 95, bottom: 190 }], 100).starts, [0, 95])
})

test("links only to addresses that open outside the note", () => {
  assert.equal(webAddress("https://example.org"), "https://example.org")
  assert.equal(webAddress("www.example.org"), "https://www.example.org")
  assert.equal(webAddress("mailto:a@example.org"), "mailto:a@example.org")
  for (const url of ["image.png", "javascript:alert(1)", "#part"]) assert.equal(webAddress(url), null)
})
