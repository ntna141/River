import assert from "node:assert/strict"
import { test } from "node:test"
import { readHTML } from "../src/html.js"

const text = (data) => ({ nodeType: 3, data, childNodes: [], textContent: data })
const el = (localName, attributes, ...parts) => {
  const childNodes = parts.map((part) => (typeof part === "string" ? text(part) : part))
  return {
    nodeType: 1, localName, childNodes,
    textContent: childNodes.map((child) => child.textContent).join(""),
    getAttribute: (name) => attributes[name] ?? null,
  }
}
const read = (...parts) => readHTML(el("body", {}, ...parts))

test("leaves words without formatting to the plain paste", () => {
  assert.equal(read(el("p", {}, "two words")), null)
  assert.equal(read(el("div", {}, "a"), el("div", {}, "b")), null)
  assert.equal(read(el("a", { href: "https://example.com" }, "https://example.com")), null)
  assert.equal(read(el("div", { style: "white-space: pre;" }, el("div", {}, el("span", { style: "font-style: italic" }, "code")))), null)
})

test("keeps headings, paragraphs and marks", () => {
  assert.equal(
    read(el("h2", {}, el("b", {}, "Soup")), el("p", {}, "Use ", el("strong", {}, "two leeks "), "and ", el("em", {}, "cream"), "."), el("p", {}, "Serve.")),
    "## Soup\n\nUse **two leeks** and *cream*.\n\nServe.",
  )
  assert.equal(read(el("p", {}, el("s", {}, "old"), " ", el("code", {}, "x = 1"))), "~~old~~ `x = 1`")
})

test("reads weight and slant from styles, as Google Docs writes them", () => {
  assert.equal(
    read(el("b", { style: "font-weight:normal;" }, el("p", {}, el("span", { style: "font-weight:700" }, "Bold"), " plain ", el("span", { style: "font-style:italic" }, "slanted")))),
    "**Bold** plain *slanted*",
  )
})

test("keeps links, and leaves other schemes as words", () => {
  assert.equal(read(el("p", {}, "See ", el("a", { href: "https://example.com/a_(b)" }, "the page"), ".")), "See [the page](https://example.com/a_%28b%29).")
  assert.equal(read(el("p", {}, el("a", { href: "javascript:alert(1)" }, "press"))), null)
})

test("keeps nested, numbered and ticked lists", () => {
  assert.equal(
    read(el("ul", {}, el("li", {}, el("p", {}, "Apples")), el("li", {}, "Pears", el("ol", {}, el("li", {}, "Wash"), el("li", {}, "Peel"))))),
    "- Apples\n- Pears\n    1. Wash\n    2. Peel",
  )
  assert.equal(
    read(el("ul", {}, el("li", {}, el("input", { type: "checkbox", checked: "" }), "Bread"), el("li", {}, el("input", { type: "checkbox" }), "Milk"))),
    "- [x] Bread\n- [ ] Milk",
  )
})

test("keeps tables, quotes and code blocks", () => {
  const row = (tag, ...cells) => el("tr", {}, ...cells.map((cell) => el(tag, {}, cell)))
  assert.equal(
    read(el("table", {}, el("thead", {}, row("th", "Name", "Count")), el("tbody", {}, row("td", "a|b", "2"), row("td", "c")))),
    "| Name | Count |\n| --- | --- |\n| a\\|b | 2 |\n| c |  |",
  )
  assert.equal(read(el("blockquote", {}, el("p", {}, "one"), el("p", {}, "two"))), "> one\n>\n> two")
  assert.equal(read(el("pre", {}, "let a = `b`\n")), "```\nlet a = `b`\n```")
})

test("drops scripts and pictures and keeps literal marks literal", () => {
  assert.equal(read(el("p", {}, el("b", {}, "2 * 3"), el("img", { src: "https://example.com/a.png" }), el("script", {}, "bad()"))), "**2 \\* 3**")
})
