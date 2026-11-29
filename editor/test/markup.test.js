import assert from "node:assert/strict"
import { test } from "node:test"
import { closeTag, drawingSize, readTag } from "../src/markup.js"

test("reads the inline tags it renders", () => {
  assert.deepEqual(readTag("<b>"), { name: "b", closes: false, empty: false })
  assert.deepEqual(readTag("</KBD>"), { name: "kbd", closes: true, empty: false })
  assert.deepEqual(readTag('<a href="https://example.com">'), { name: "a", closes: false, empty: false })
  assert.deepEqual(readTag('<span class="x"/>'), { name: "span", closes: false, empty: true })
})

test("leaves every other tag alone", () => {
  for (const text of ["<constructor>", "</constructor>", "<toString>", "<__proto__>", "<div>", "<br/>", "<b-card>", "<code-block>", "<a-x>", "<b", "b>"]) {
    assert.equal(readTag(text), null, text)
  }
})

test("pairs a closing tag with the nearest opener in the same block", () => {
  const open = [
    { name: "b", block: "Paragraph:0", from: 0, to: 3 },
    { name: "i", block: "Paragraph:0", from: 4, to: 7 },
    { name: "b", block: "Paragraph:0", from: 8, to: 11 },
  ]
  assert.equal(closeTag(open, "b", "Paragraph:0").from, 8)
  assert.equal(open.length, 2)
  assert.equal(closeTag(open, "b", "Paragraph:0").from, 0)
  assert.equal(open.length, 0)
})

test("does not pair across blocks or with nothing open", () => {
  const open = [{ name: "b", block: "Paragraph:0", from: 0, to: 3 }]
  assert.equal(closeTag(open, "b", "ATXHeading2:40"), null)
  assert.equal(closeTag(open, "i", "Paragraph:0"), null)
  assert.equal(open.length, 1)
  assert.equal(closeTag([], "b", "Paragraph:0"), null)
})

test("sizes a drawing the way the browser does", () => {
  assert.deepEqual(drawingSize('<svg width="800" height="200" viewBox="0 0 100 100"><path/></svg>'), [800, 200])
  assert.deepEqual(drawingSize('<svg viewBox="0 0 120 60"><path/></svg>'), [120, 60])
  assert.deepEqual(drawingSize('<svg viewBox="-10,-10,300.5,150"><path/></svg>'), [300.5, 150])
  assert.deepEqual(drawingSize('<svg width="24px" height="12px"></svg>'), [24, 12])
  assert.deepEqual(drawingSize('<svg width="100%" viewBox="0 0 50 25"></svg>'), [50, 25])
})

test("has no size for a drawing that does not state one", () => {
  assert.equal(drawingSize("<svg><path/></svg>"), null)
  assert.equal(drawingSize('<svg width="100%" height="100%"></svg>'), null)
  assert.equal(drawingSize('<svg viewBox="0 0 0 40"></svg>'), null)
})
