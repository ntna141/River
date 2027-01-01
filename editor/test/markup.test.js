import assert from "node:assert/strict"
import { test } from "node:test"
import { ChangeSet, RangeSetBuilder, RangeValue, Text } from "@codemirror/state"
import {
  closeTag, closesMark, copiedPictures, drawingSize, firstWords, hiddenToEnd, mapPaste, parseTable, pastedLines, picturesToPaste, readTag, renamePictures,
} from "../src/markup.js"

test("takes the images of a paste unless it also holds words", () => {
  const files = [{ type: "image/png" }, { type: "image/svg+xml" }, { type: "application/pdf" }, { type: "image/jpeg" }]
  const images = [files[0], files[3]]
  assert.deepEqual(picturesToPaste(files, ""), images)
  assert.deepEqual(picturesToPaste(files, " \n"), images)
  assert.deepEqual(picturesToPaste(files, "https://example.com/a.png\n"), images)
  assert.deepEqual(picturesToPaste(files, "two words"), [])
  assert.deepEqual(picturesToPaste(files, "see https://example.com"), [])
  assert.deepEqual(picturesToPaste([], ""), [])
})

test("puts pasted pictures on lines of their own", () => {
  assert.equal(pastedLines(["![](a)"], ""), "![](a)\n")
  assert.equal(pastedLines(["![](a)"], "  "), "![](a)\n")
  assert.equal(pastedLines(["![](a)", "![](b)"], "some words"), "\n![](a)\n![](b)\n")
})

test("a waiting paste keeps its place while the text around it changes", () => {
  const change = (from, to, insert) => ChangeSet.of({ from, to, insert }, 20)
  const at = (from, to, changes) => mapPaste({ from, to, inTitle: false }, changes)
  assert.deepEqual(at(5, 5, change(0, 0, "abc")), { from: 8, to: 8, inTitle: false })
  assert.deepEqual(at(5, 5, change(5, 5, "abc")), { from: 5, to: 5, inTitle: false })
  assert.deepEqual(at(5, 9, change(5, 5, "abc")), { from: 8, to: 12, inTitle: false })
  assert.deepEqual(at(5, 9, change(9, 9, "abc")), { from: 5, to: 9, inTitle: false })
  assert.deepEqual(at(5, 9, change(5, 9, "abc")), { from: 8, to: 8, inTitle: false })
  assert.deepEqual(at(5, 9, change(2, 12, "")), { from: 2, to: 2, inTitle: false })
  assert.deepEqual(at(5, 9, change(6, 7, "abc")), { from: 11, to: 11, inTitle: false })
})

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

test("parses a GFM table with alignments, escaped pipes, and cell offsets", () => {
  const source = "| Name | Score | Note |\n| :--- | :---: | ---: |\n| **Ada** | 10 | a \\| b |\n| Bob |"
  const table = parseTable(source)
  assert.deepEqual(table.alignments, ["left", "center", "right"])
  assert.deepEqual(table.headers.map((cell) => cell.text), ["Name", "Score", "Note"])
  assert.deepEqual(table.rows.map((row) => row.map((cell) => cell.text)), [
    ["**Ada**", "10", "a | b"],
    ["Bob", "", ""],
  ])
  assert.equal(source.slice(table.headers[0].offset, table.headers[0].offset + 4), "Name")
  assert.equal(source.slice(table.rows[0][0].offset, table.rows[0][0].offset + 7), "**Ada**")
})

test("parses outer-pipe-free tables and rejects invalid delimiters", () => {
  const table = parseTable("a | b\n---|---:\n1 | 2 | extra")
  assert.deepEqual(table.alignments, [null, "right"])
  assert.deepEqual(table.headers.map((cell) => cell.text), ["a", "b"])
  assert.deepEqual(table.rows.map((row) => row.map((cell) => cell.text)), [["1", "2"]])
  assert.equal(parseTable("| a | b |\n| --- |"), null)
  assert.equal(parseTable("| a | b |\n| nope | --- |"), null)
  assert.equal(parseTable("just one line"), null)
})

test("detects hidden trailing syntax reaching the end of a line", () => {
  class Mark extends RangeValue {}
  const hidden = new Mark()
  const other = new Mark()
  const build = (ranges) => {
    const builder = new RangeSetBuilder()
    for (const [from, to, value] of ranges) builder.add(from, to, value)
    return builder.finish()
  }
  const single = build([[6, 8, hidden], [13, 15, hidden]])
  assert.equal(hiddenToEnd(single, 13, 0, 15, (v) => v === hidden), true)
  assert.equal(hiddenToEnd(single, 12, 0, 15, (v) => v === hidden), false)
  assert.equal(hiddenToEnd(single, 15, 0, 15, (v) => v === hidden), false)
  assert.equal(hiddenToEnd(single, 13, 0, 19, (v) => v === hidden), false)

  const nested = build([[6, 7, hidden], [7, 9, hidden], [14, 16, hidden], [16, 38, hidden]])
  assert.equal(hiddenToEnd(nested, 14, 0, 38, (v) => v === hidden), true)
  assert.equal(hiddenToEnd(nested, 13, 0, 38, (v) => v === hidden), false)

  const blockOnly = build([[0, 5, hidden]])
  assert.equal(hiddenToEnd(blockOnly, 0, 0, 5, (v) => v === hidden), false)

  const mixed = build([[10, 12, other], [12, 14, hidden]])
  assert.equal(hiddenToEnd(mixed, 10, 0, 14, (v) => v === hidden), false)
  assert.equal(hiddenToEnd(mixed, 12, 0, 14, (v) => v === hidden), true)
})

test("knows when the caret can leave a mark", () => {
  assert.equal(closesMark("a **bold", "**", "**"), true)
  assert.equal(closesMark("a **bold ", "** rest", "**"), true)
  assert.equal(closesMark("a ", "**bold**", "**"), false)
  assert.equal(closesMark("**bold", "**", "*"), false)
  assert.equal(closesMark("***both", "***", "*"), true)
  assert.equal(closesMark("***both", "***", "**"), true)
  assert.equal(closesMark("* item *slanted", "*", "*"), true)
  assert.equal(closesMark("* item ", "*slanted*", "*"), false)
  assert.equal(closesMark("a `code", "`", "`"), true)
  assert.equal(closesMark("plain", "", "**"), false)
})

test("finds the pictures in copied words and gives them new names", () => {
  const known = new Map([["image-1.png", { id: "a" }], ["my photo.png", { id: "b" }], ["image-2.png", { id: "c" }]])
  const text = "Trip\n![](image-1.png)\n![x](my%20photo.png)"
  assert.deepEqual(copiedPictures(text, known).map(([name]) => name), ["image-1.png", "my photo.png"])
  assert.equal(
    renamePictures(text, { "image-1.png": "image-9.png", "my photo.png": "image-1.png" }),
    "Trip\n![](image-9.png)\n![x](image-1.png)",
  )
})

test("starts writing below the pictures at the top", () => {
  const isPicture = (text) => text.startsWith("![")
  const start = (lines, from = 0) => firstWords(Text.of(lines), from, isPicture)
  assert.equal(start(["words", "![](a)"]), 0)
  assert.equal(start(["", "![](a)", "words"]), 0)
  assert.equal(start(["![](a)", "", "words", "more"]), 8)
  assert.equal(start(["![](a)", "![](b)", "words"]), 14)
  assert.equal(start(["Title", "![](a)", "words"], 6), 13)
  assert.equal(start(["![](a)", ""]), 7)
  assert.equal(start(["![](a)"]), 0)
  assert.equal(start([""]), 0)
})
