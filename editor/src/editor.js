import { EditorSelection, EditorState, Prec, StateEffect, StateField, Transaction } from "@codemirror/state"
import { Decoration, EditorView, ViewPlugin, WidgetType, getTooltip, keymap, showTooltip, tooltips } from "@codemirror/view"
import { acceptCompletion, autocompletion, completionStatus, pickedCompletion } from "@codemirror/autocomplete"
import { defaultKeymap, history, historyKeymap, indentLess, indentMore, redo, redoDepth, selectAll, undo, undoDepth } from "@codemirror/commands"
import { markdown, markdownLanguage } from "@codemirror/lang-markdown"
import { languages } from "./languages.js"
import { HighlightStyle, forceParsing, indentUnit, syntaxHighlighting, syntaxTree } from "@codemirror/language"
import { tags as t } from "@lezer/highlight"
import katex from "katex"
import { mathSyntax } from "./math.js"
import {
  closeTag, closesMark, copiedPictures, drawingSize, firstWords, hiddenToEnd, inlineTags, mapPaste, palette, pastedLines, picturesToPaste, readTag, renamePictures,
} from "./markup.js"
import { changeTable, crossesCells, enterCell, eraseBack, goAlong, goDown, leaveAbove, leaveBelow, nearestCell, tableAt, tableState, tables } from "./tables.js"
import { blockChange, blockOptions, insertBlock, markLines, matchingBlocks, slashChange, slashQuery } from "./blocks.js"
import { colorTransaction, highlightSyntax } from "./colors.js"
import { endFind, find, findState } from "./find.js"
import { readHTML } from "./html.js"
import { bodyStart, heading, isInTitle, join, leaveTitle, moveToBody, split, titledMarkdown } from "./heading.js"
import { pageStarts, webAddress } from "./pages.js"
import { plainPunctuation } from "./punctuation.js"
import { installListSwipe, swipes } from "./swipe.js"

const post = (body) => window.webkit?.messageHandlers?.river?.postMessage(body)
const report = (error) => post({ kind: "error", message: String(error?.stack ?? error) })

window.addEventListener("error", (event) => report(event.error ?? event.message))
window.addEventListener("unhandledrejection", (event) => report(event.reason))

const tallestPicture = 460
const tallestDrawing = 520
const dragThreshold = 5

let version = 0
let titleVersion = 0
let generation = 0
let isJoined = false
let known = new Map()
let pasteCount = 0
const pastes = new Map()

const setPictures = StateEffect.define()
const hold = StateEffect.define()
const refresh = StateEffect.define()

const held = StateField.define({
  create: () => null,
  update(value, tr) {
    for (const effect of tr.effects) if (effect.is(hold)) return effect.value
    return tr.docChanged ? null : value
  },
})

const isHoldChange = (tr) => tr.effects.some((effect) => effect.is(hold))
const isRefresh = (tr) => tr.effects.some((effect) => effect.is(refresh))

const style = HighlightStyle.define([
  { tag: t.heading, fontWeight: "700", color: "var(--ink)" },
  { tag: t.strong, fontWeight: "650", color: "var(--ink)" },
  { tag: t.emphasis, fontStyle: "italic" },
  { tag: t.strikethrough, textDecoration: "line-through", color: "var(--gray)" },
  { tag: t.link, color: "var(--ink)", textDecoration: "underline", textDecorationColor: "var(--faint)", textUnderlineOffset: "3px" },
  { tag: t.url, color: "var(--gray)" },
  { tag: t.processingInstruction, color: "var(--gray)", fontWeight: "400", fontStyle: "normal" },
  { tag: t.labelName, color: "var(--gray)" },
  { tag: t.contentSeparator, color: "var(--gray)" },
  { tag: t.quote, color: "var(--ink)" },
  { tag: [t.keyword, t.operatorKeyword, t.modifier, t.controlKeyword, t.definitionKeyword], color: "var(--code-keyword)" },
  { tag: [t.string, t.special(t.string), t.regexp, t.character], color: "var(--code-string)" },
  { tag: [t.number, t.bool, t.null, t.atom], color: "var(--code-number)" },
  { tag: [t.comment, t.lineComment, t.blockComment, t.docComment], color: "var(--code-comment)", fontStyle: "italic" },
  { tag: [t.typeName, t.className, t.namespace], color: "var(--code-type)" },
  { tag: [t.function(t.variableName), t.function(t.propertyName), t.function(t.definition(t.variableName))], color: "var(--code-function)" },
  { tag: [t.tagName, t.attributeName], color: "var(--code-keyword)" },
  { tag: [t.propertyName, t.attributeValue], color: "var(--code-property)" },
  { tag: [t.punctuation, t.bracket, t.operator], color: "var(--code-punctuation)" },
])

const theme = EditorView.theme({
  "&": { color: "var(--body)", backgroundColor: "transparent", fontSize: "16px", flex: "1 0 auto" },
  "&.cm-focused": { outline: "none" },
  ".cm-scroller": { fontFamily: "inherit", lineHeight: "1.62", overflow: "visible", flex: "1 0 auto" },
  ".cm-content": { padding: "0 0 var(--bottom-inset, 120px)", caretColor: "var(--ink)", minHeight: "28px", alignSelf: "stretch" },
  ".cm-line": { padding: "0" },
  ".cm-title": { font: "700 28px/1.25 -apple-system, BlinkMacSystemFont, sans-serif", letterSpacing: "-0.8px", color: "var(--ink)", paddingBottom: "14px" },
  ".cm-untitled::before": { content: "'Untitled'", position: "absolute", color: "var(--gray)", opacity: "0.6", pointerEvents: "none" },
  ".cm-h1": { fontSize: "28px", lineHeight: "1.3", paddingTop: "14px", paddingBottom: "4px", letterSpacing: "-0.4px" },
  ".cm-h2": { fontSize: "21px", lineHeight: "1.35", paddingTop: "12px", paddingBottom: "2px", letterSpacing: "-0.2px" },
  ".cm-h3": { fontSize: "18px", lineHeight: "1.4", paddingTop: "8px" },
  ".cm-h4, .cm-h5, .cm-h6": { paddingTop: "6px" },
  ".cm-hangs": { textIndent: "calc(-1 * var(--hang, 0px))" },
  ".cm-quote": { borderLeft: "3px solid var(--faint)", paddingLeft: "14px" },
  ".cm-quote.cm-hangs-quote": { textIndent: "calc(-1 * var(--hang, 0px) - 17px)" },
  ".cm-quote .cm-hanging": { marginRight: "17px" },
  ".cm-list": {
    "--list": "max(var(--level) * var(--list-step), var(--lead, 0px))",
    paddingLeft: "var(--list)", textIndent: "calc(-1 * var(--lead, var(--list)))",
  },
  ".cm-quote.cm-list": { paddingLeft: "calc(14px + var(--list))" },
  ".cm-quote.cm-list.cm-hangs-quote": { textIndent: "calc(-1 * var(--hang, 0px) - 17px - var(--lead, var(--list)))" },
  ".cm-code": {
    position: "relative", fontFamily: "var(--mono)", fontSize: "13px", lineHeight: "1.6", color: "var(--code-text)",
    backgroundColor: "var(--code-background)", padding: "0 16px",
  },
  ".cm-code-first": { borderTopLeftRadius: "10px", borderTopRightRadius: "10px", paddingTop: "12px", marginTop: "4px" },
  ".cm-code-last": { borderBottomLeftRadius: "10px", borderBottomRightRadius: "10px", paddingBottom: "12px", marginBottom: "4px" },
  ".cm-code-fence": { color: "var(--gray)" },
  ".cm-fence-closed": { height: "0", overflow: "hidden" },
  ".cm-code-first.cm-fence-closed": { height: "0", paddingTop: "12px" },
  ".cm-code-first.cm-fence-closed[data-lang]": { paddingTop: "28px" },
  ".cm-code-last.cm-fence-closed": { height: "0", paddingBottom: "12px" },
  ".cm-code-first.cm-fence-closed[data-lang]::after": {
    content: "attr(data-lang)", position: "absolute", left: "16px", top: "9px", fontFamily: "var(--mono)", fontSize: "11px",
    lineHeight: "1", color: "var(--gray)", textTransform: "lowercase",
  },
  ".cm-inline-code": {
    fontFamily: "var(--mono)", fontSize: "0.85em", color: "var(--code-text)", backgroundColor: "var(--code-background)",
    borderRadius: "5px", padding: "2px 5px",
  },
  ".cm-bullet": { display: "inline-block", width: "var(--list, var(--list-step))", textIndent: "0", whiteSpace: "nowrap" },
  ".cm-bullet::before": {
    content: "''", display: "inline-block", boxSizing: "border-box", width: "6.5px", height: "6.5px", verticalAlign: "middle",
    marginLeft: "calc(100% - var(--list-step) * 0.58)", borderRadius: "50%", backgroundColor: "var(--ink)",
  },
  ".cm-bullet-ring::before": { backgroundColor: "transparent", border: "1.3px solid var(--ink)" },
  ".cm-bullet-square::before": { width: "5.5px", height: "5.5px", borderRadius: "0" },
  ".cm-task": {
    boxSizing: "border-box", width: "13px", height: "13px", verticalAlign: "-2px", accentColor: "var(--ink)",
    margin: "0 2px 0 calc(var(--list, 19px) - 19px)",
  },
  ".cm-task-done": { color: "var(--gray)", textDecoration: "line-through" },
  ".cm-hr": { display: "inline-block", width: "100%", height: "1px", backgroundColor: "var(--faint)", verticalAlign: "middle" },
  ".cm-hide": { display: "none" },
  ".cm-picture-source": { fontSize: "11px", color: "var(--gray)" },
  ".cm-picture": { padding: "8px 0 10px" },
  ".cm-picture img": { display: "block", width: "auto", height: "auto", maxWidth: "100%", maxHeight: `${tallestPicture}px`, borderRadius: "8px", cursor: "text" },
  ".cm-math-inline": { padding: "0 1px" },
  ".cm-math-inline .katex": { fontSize: "1.05em" },
  ".cm-math-display": { padding: "6px 0 10px", overflowX: "auto", overflowY: "hidden" },
  ".cm-math-display .katex-display": { margin: "0" },
  ".cm-math-source, .cm-math-lines": { fontFamily: "var(--mono)", fontSize: "13.5px", color: "var(--code-text)" },
  ".cm-html-tag": { color: "var(--gray)", fontFamily: "var(--mono)", fontSize: "0.82em" },
  ".cm-html-link": { color: "var(--ink)", textDecoration: "underline", textDecorationColor: "var(--faint)", textUnderlineOffset: "3px" },
  ".cm-html-sup, .cm-html-sub": { fontSize: "0.75em", lineHeight: "0" },
  ".cm-html-kbd": {
    fontFamily: "var(--mono)", fontSize: "0.82em", padding: "1px 5px", borderRadius: "4px",
    border: "1px solid var(--faint)", backgroundColor: "var(--code-background)",
  },
  ".cm-html-mark": { backgroundColor: "light-dark(#ffeb99, #50441b)", color: "inherit", borderRadius: "2px" },
  ".cm-html-mark.green": { backgroundColor: "light-dark(#c5f2d0, #17472f)" },
  ".cm-html-mark.blue": { backgroundColor: "light-dark(#cce5ff, #173e60)" },
  ".cm-html-mark.purple": { backgroundColor: "light-dark(#ead9ff, #432960)" },
  ".cm-html-mark.pink": { backgroundColor: "light-dark(#ffd8e4, #5b263b)" },
  ".cm-html-span.orange": { color: "light-dark(#8f4000, #ffbf7a)" },
  ".cm-html-span.green": { color: "light-dark(#066137, #82e9a5)" },
  ".cm-html-span.blue": { color: "light-dark(#104e9c, #98d1ff)" },
  ".cm-html-span.purple": { color: "light-dark(#69269c, #dfb7ff)" },
  ".cm-html-span.red": { color: "light-dark(#a1162e, #ffa6a6)" },
  ".cm-html-code": { fontFamily: "var(--mono)", fontSize: "0.85em" },
  ".cm-svg img": { width: "100%", maxHeight: `${tallestDrawing}px`, objectFit: "contain", objectPosition: "left top" },
  ".cm-table-scroll": { overflowX: "auto", padding: "8px 0 12px" },
  ".cm-tooltip.cm-slash": {
    border: "none", borderRadius: "13px", padding: "6px", overflow: "hidden",
    backgroundColor: "light-dark(#ffffff, #1c1c1e)",
    boxShadow: "0 5px 24px light-dark(rgba(0, 0, 0, 0.12), rgba(0, 0, 0, 0.6)), 0 0 0 1px light-dark(rgba(0, 0, 0, 0.1), rgba(255, 255, 255, 0.1))",
  },
  ".cm-tooltip.cm-slash > ul": { fontFamily: "inherit", minWidth: "220px", maxHeight: "var(--slash-height, 268px)", scrollbarWidth: "none" },
  ".cm-tooltip.cm-slash > ul > li": {
    display: "flex", alignItems: "center", gap: "9px", height: "34px", padding: "0 8px", borderRadius: "8px",
    fontSize: "14px", lineHeight: "1", color: "var(--ink)", cursor: "default",
  },
  ".cm-tooltip.cm-slash > ul > li[aria-selected]": { backgroundColor: "var(--chip)", color: "var(--ink)" },
  ".cm-slash-icon": { width: "18px", flex: "none", color: "var(--gray)", fontSize: "12px", fontWeight: "600" },
  ".cm-slash-icon svg": {
    display: "block", width: "18px", height: "18px", fill: "none", stroke: "currentColor", strokeWidth: "1.6",
    strokeLinecap: "round", strokeLinejoin: "round",
  },
  ".cm-slash .cm-completionDetail": {
    margin: "0 0 0 auto", paddingLeft: "16px", fontStyle: "normal", fontFamily: "var(--mono)", fontSize: "11px", color: "var(--gray)",
  },
  ".cm-table": {
    display: "table", boxSizing: "border-box", width: "100%", borderCollapse: "separate", borderSpacing: "0", fontSize: "14px",
    lineHeight: "1.5", fontVariantNumeric: "tabular-nums", border: "1px solid var(--faint)", borderRadius: "8px", overflow: "hidden",
  },
  ".cm-table > .cm-table-row": { display: "table-row", color: "var(--body)" },
  ".cm-table > .cm-table-head": { color: "var(--ink)", backgroundColor: "var(--code-background)" },
  ".cm-table-row > br, .cm-table-row > img, .cm-table-rule": { display: "none" },
  ".cm-table-cell": {
    display: "table-cell", boxSizing: "border-box", height: "38px", minWidth: "44px", padding: "8px 12px", textAlign: "left", verticalAlign: "top",
    borderBottom: "1px solid var(--faint)", borderRight: "1px solid var(--faint)",
  },
  ".cm-table-cell:not(:has(~ .cm-table-cell))": { borderRight: "none" },
  ".cm-table-last > .cm-table-cell": { borderBottom: "none" },
  ".cm-table-link": {
    color: "var(--ink)", textDecoration: "underline", textDecorationColor: "var(--faint)",
    textUnderlineOffset: "3px", cursor: "pointer",
  },
})

class Bullet extends WidgetType {
  constructor(shape) { super(); this.shape = shape }
  eq(other) { return other.shape === this.shape }
  toDOM() {
    const dot = document.createElement("span")
    dot.className = `cm-bullet cm-bullet-${this.shape}`
    return dot
  }
  ignoreEvent() { return false }
}

class Task extends WidgetType {
  constructor(done) { super(); this.done = done }
  eq(other) { return other.done === this.done }
  toDOM(view) {
    const box = document.createElement("input")
    box.type = "checkbox"
    box.className = "cm-task"
    box.checked = this.done
    const toggle = (event) => {
      event.preventDefault()
      const from = view.posAtDOM(box)
      const mark = view.state.sliceDoc(from, from + 3)
      if (/^\[[ xX]\]$/.test(mark)) {
        view.dispatch({ changes: { from: from + 1, to: from + 2, insert: this.done ? " " : "x" }, userEvent: "input" })
      }
    }
    box.addEventListener("pointerdown", toggle)
    return box
  }
  ignoreEvent() { return false }
}

class Rule extends WidgetType {
  eq() { return true }
  toDOM() {
    const rule = document.createElement("span")
    rule.className = "cm-hr"
    return rule
  }
  ignoreEvent() { return false }
}

const images = new Map()

function readPicture(value) {
  if (Array.isArray(value)) return { id: String(generation), size: value }
  if (value && typeof value === "object") return { id: value.id ?? String(generation), size: value.size ?? null }
  return { id: String(generation), size: null }
}

function loadPicture(name) {
  const info = known.get(name)
  const key = info?.id ?? String(generation)
  let image = images.get(name)
  if (!image || image.dataset.key !== key) {
    image = new Image()
    image.decoding = "async"
    image.draggable = false
    image.dataset.key = key
    image.src = `river://picture/${encodeURIComponent(name)}?k=${encodeURIComponent(key)}`
    image.decode().then(() => view.requestMeasure(), () => {})
    images.set(name, image)
  }
  return image
}

const contentWidth = () => view.contentDOM.clientWidth || 596

function pictureSize(name, size) {
  if (size) return size
  const image = images.get(name)
  return image?.naturalWidth ? [image.naturalWidth, image.naturalHeight] : null
}

function shownWidth([width, height]) {
  return Math.min(width, contentWidth(), (tallestPicture * width) / height)
}

class Picture extends WidgetType {
  constructor(name, info) { super(); this.name = name; this.info = info }
  eq(other) {
    return other.name === this.name && other.info?.id === this.info?.id
      && other.info?.size?.[0] === this.info?.size?.[0] && other.info?.size?.[1] === this.info?.size?.[1]
  }
  get estimatedHeight() {
    const size = pictureSize(this.name, this.info?.size ?? null)
    if (!size) return 240
    return (shownWidth(size) * size[1]) / size[0] + 18
  }
  toDOM(view) {
    const frame = document.createElement("div")
    frame.className = "cm-picture"
    let image = loadPicture(this.name)
    if (image.isConnected) image = image.cloneNode()
    const size = this.info?.size
    if (size) {
      const [width, height] = size
      image.width = Math.round(width)
      image.height = Math.round(height)
      image.style.width = `min(100%, ${width}px, ${(tallestPicture * width) / height}px)`
      image.style.aspectRatio = `${width} / ${height}`
    }
    if (!image.complete) image.addEventListener("load", () => view.requestMeasure(), { once: true })
    frame.appendChild(image)
    return frame
  }
  ignoreEvent() { return false }
}

const drawings = new Map()

function drawing(source) {
  let address = drawings.get(source)
  if (!address) {
    const open = source.slice(0, source.indexOf(">"))
    let standalone = source
    if (!/\sxmlns=/.test(open)) standalone = standalone.replace(/^\s*<svg/, '<svg xmlns="http://www.w3.org/2000/svg"')
    if (source.includes("xlink:") && !/\sxmlns:xlink=/.test(open)) {
      standalone = standalone.replace(/^\s*<svg/, '<svg xmlns:xlink="http://www.w3.org/1999/xlink"')
    }
    address = URL.createObjectURL(new Blob([standalone], { type: "image/svg+xml" }))
    drawings.set(source, address)
  }
  return address
}

const drawingSizes = new Map()

function sizeOfDrawing(source) {
  if (!drawingSizes.has(source)) drawingSizes.set(source, drawingSize(source))
  return drawingSizes.get(source)
}

class Drawing extends WidgetType {
  constructor(source) { super(); this.source = source }
  eq(other) { return other.source === this.source }
  get estimatedHeight() {
    const size = sizeOfDrawing(this.source)
    return size ? Math.min(tallestDrawing, (contentWidth() * size[1]) / size[0]) + 18 : 280
  }
  toDOM(view) {
    const frame = document.createElement("div")
    frame.className = "cm-picture cm-svg"
    const image = new Image()
    image.decoding = "async"
    image.draggable = false
    image.alt = /aria-label="([^"]*)"/.exec(this.source.slice(0, 2000))?.[1] ?? ""
    const size = sizeOfDrawing(this.source)
    if (size) image.style.aspectRatio = `${size[0]} / ${size[1]}`
    image.addEventListener("load", () => view.requestMeasure(), { once: true })
    image.src = drawing(this.source)
    frame.appendChild(image)
    return frame
  }
  ignoreEvent() { return false }
}

const bullets = ["dot", "ring", "square"].map((shape) => Decoration.replace({ widget: new Bullet(shape) }))
const hide = Decoration.mark({ class: "cm-hide" })
const hideInline = Decoration.replace({})
const isHidden = (value) => value === hideInline || value === hide
const hanging = Decoration.mark({ class: "cm-hanging" })
const rule = Decoration.replace({ widget: new Rule() })
const inlineCode = Decoration.mark({ class: "cm-inline-code" })
const fence = Decoration.mark({ class: "cm-code-fence" })
const done = Decoration.mark({ class: "cm-task-done" })
const htmlTag = Decoration.mark({ class: "cm-html-tag" })
const htmlClass = (name, color) => name === "a" ? "cm-html-link" : `cm-html-${name}${color ? " " + color : ""}`
const htmlWrap = new Map()
for (const name of [...inlineTags, "a"]) {
  for (const color of [null, ...(palette.get(name) ?? [])]) {
    const cls = htmlClass(name, color)
    htmlWrap.set(cls, Decoration.mark({ tagName: name === "a" ? "span" : name, class: cls }))
  }
}

const lineClass = (name, attributes) => Decoration.line(attributes ? { class: name, attributes } : { class: name })

function cursors(state) {
  const frozen = state.field(held, false)
  if (frozen) return frozen
  const heads = state.selection.ranges.map((range) => range.head)
  return { heads, lines: new Set(heads.map((head) => state.doc.lineAt(head).number)) }
}

const markerWidths = new Map()
const smallestMarker = 9
let markerProbe = null
let gutter = 32

const headingFont = (level) => ({ 1: [28, "-0.4px"], 2: [21, "-0.2px"], 3: [18, "0px"] })[level] ?? [16, "0px"]

function measureMarker(mark, hasSpace, level, isQuote = false, markSize = null) {
  const key = `${level}:${isQuote ? 1 : 0}:${mark}:${hasSpace ? 1 : 0}:${markSize ?? ""}`
  const cached = markerWidths.get(key)
  if (cached !== undefined) return cached
  if (!markerProbe) {
    markerProbe = document.createElement("span")
    markerProbe.style.cssText = "position:fixed;top:-9999px;left:-9999px;visibility:hidden;white-space:pre;tab-size:4;pointer-events:none;"
    document.body.appendChild(markerProbe)
  }
  const [size, tracking] = headingFont(level)
  markerProbe.style.fontSize = `${size}px`
  markerProbe.style.letterSpacing = tracking
  markerProbe.textContent = ""
  const prefix = document.createElement("span")
  prefix.style.fontWeight = "400"
  if (markSize) prefix.style.fontSize = `${markSize}px`
  prefix.textContent = mark
  markerProbe.appendChild(prefix)
  if (hasSpace) {
    const space = document.createElement("span")
    space.style.fontWeight = !isQuote && level > 0 ? "700" : "400"
    space.textContent = " "
    markerProbe.appendChild(space)
  }
  const width = markerProbe.getBoundingClientRect().width
  markerWidths.set(key, width)
  return width
}

function fitMarker(mark, hasSpace, level) {
  const room = Math.max(0, gutter - 3)
  const width = measureMarker(mark, hasSpace, level)
  if (width <= room) return { width, style: null }
  const space = hasSpace ? measureMarker("", true, level) : 0
  const fitted = (headingFont(level)[0] * (room - space)) / (width - space)
  const size = Math.max(smallestMarker, Math.floor(fitted * 10) / 10)
  const fittedWidth = measureMarker(mark, hasSpace, level, false, size)
  const pull = Math.max(0, Math.min(fittedWidth - room, space - 1.5))
  return { width: Math.min(room, fittedWidth - pull), style: `font-size: ${size}px; margin-right: ${-pull}px` }
}

function listLevel(node) {
  let level = 0
  for (let up = node.parent; up; up = up.parent) if (up.name === "ListItem") level++
  return level
}

function livePreview(view) {
  const { state } = view
  const isEditing = document.activeElement === view.contentDOM
  const { heads, lines } = cursors(state)
  const onLine = (pos) => lines.has(state.doc.lineAt(pos).number)
  const touches = (from, to) => heads.some((head) => head >= from && head <= to)
  const found = []
  const add = (from, to, decoration) => found.push(decoration.range(from, to))
  const withSpace = (to) => (state.sliceDoc(to, to + 1) === " " ? to + 1 : to)
  const conceal = (from, to) => {
    add(from, to, state.doc.lineAt(from).number === state.doc.lineAt(to).number ? hideInline : hide)
  }
  const hideMarks = (node, mark) => {
    for (const child of node.node.getChildren(mark)) conceal(child.from, child.to)
  }
  const linkInTable = (node) => {
    const url = node.node.getChild("URL")
    if (!url || node.node.parent?.name !== "TableCell") return
    add(node.from, node.to, Decoration.mark({
      tagName: "a", class: "cm-table-link", attributes: { "data-href": state.sliceDoc(url.from, url.to) },
    }))
  }
  const hang = (from, to, level, isQuote = false) => {
    const end = withSpace(to)
    if (!isEditing || !onLine(from)) return add(from, end, hide)
    const line = state.doc.lineAt(from)
    if (from !== line.from) return
    const hasSpace = end > to
    const mark = state.sliceDoc(from, to)
    if (!isQuote) {
      const { width, style } = fitMarker(mark, hasSpace, level)
      add(line.from, line.from, lineClass("cm-hangs", { style: `--hang: ${width}px` }))
      if (style) add(from, to, Decoration.mark({ attributes: { style } }))
    } else if (hasSpace) {
      const width = measureMarker(mark, hasSpace, level, true)
      add(line.from, line.from, lineClass("cm-hangs-quote", { style: `--hang: ${width}px` }))
      add(from, to, hanging)
    }
  }

  const listLead = (line) => /^(?:[ \t]*>[ \t]?)*/.exec(line.text)[0].length + line.from
  const listLine = (line, level, lead = null) => {
    const width = lead === null ? "" : `; --lead: ${lead ? measureMarker(lead, false, 0) : 0}px`
    add(line.from, line.from, lineClass("cm-list", { style: `--level: ${level}${width}` }))
  }

  for (const { from, to } of view.visibleRanges) {
    const open = []
    const headingLevels = new Map()
    const quoteMarks = []
    syntaxTree(state).iterate({
      from, to,
      enter: (node) => {
        const name = node.name
        const heading = /^(ATXHeading|SetextHeading)(\d)$/.exec(name)
        if (heading) {
          const level = Number(heading[2])
          const line = state.doc.lineAt(node.from)
          headingLevels.set(line.number, level)
          add(line.from, line.from, lineClass(`cm-h${level}`))
          if (name.startsWith("ATX")) {
            const mark = node.node.firstChild
            if (mark?.name === "HeaderMark" && mark.from === line.from) hang(mark.from, mark.to, level)
          }
          return
        }
        switch (name) {
          case "Emphasis":
          case "StrongEmphasis":
            if (!touches(node.from, node.to)) hideMarks(node, "EmphasisMark")
            return
          case "Highlight":
            add(node.from + 2, node.to - 2, htmlWrap.get("cm-html-mark"))
            if (!touches(node.from, node.to)) hideMarks(node, "HighlightMark")
            return
          case "Strikethrough":
            if (!touches(node.from, node.to)) hideMarks(node, "StrikethroughMark")
            return
          case "InlineCode":
            add(node.from, node.to, inlineCode)
            if (!touches(node.from, node.to)) hideMarks(node, "CodeMark")
            return
          case "FencedCode":
          case "CodeBlock": {
            const first = state.doc.lineAt(node.from).number
            const last = state.doc.lineAt(node.to).number
            const inside = touches(node.from, node.to)
            const fenced = name === "FencedCode"
            const info = fenced ? /^\s*(?:```|~~~)\s*([\w#+.-]+)/.exec(state.doc.line(first).text)?.[1] : undefined
            for (let number = first; number <= last; number++) {
              const line = state.doc.line(number)
              const classes = ["cm-code"]
              if (number === first) classes.push("cm-code-first")
              if (number === last) classes.push("cm-code-last")
              const isFence = fenced && (number === first || (number === last && /^\s*(```|~~~)/.test(line.text)))
              if (isFence && !inside) classes.push("cm-fence-closed")
              add(line.from, line.from, lineClass(classes.join(" "), number === first && info ? { "data-lang": info } : undefined))
              if (isFence && line.to > line.from) add(line.from, line.to, inside ? fence : hide)
            }
            return false
          }
          case "Blockquote": {
            const first = state.doc.lineAt(node.from).number
            const last = state.doc.lineAt(node.to).number
            for (let number = first; number <= last; number++) {
              const line = state.doc.line(number)
              add(line.from, line.from, lineClass("cm-quote"))
            }
            return
          }
          case "QuoteMark":
            quoteMarks.push([node.from, node.to])
            return
          case "ListMark": {
            const line = state.doc.lineAt(node.from)
            const end = withSpace(node.to)
            const level = listLevel(node.node)
            const start = listLead(line)
            const leads = !state.sliceDoc(start, node.from).trim()
            const from = leads ? start : node.from
            const task = node.node.nextSibling?.name === "Task" ? node.node.nextSibling.firstChild : null
            if (task) {
              const taskEnd = withSpace(task.to)
              const isRaw = isEditing && touches(from, taskEnd)
              if (leads) listLine(line, level, isRaw ? state.sliceDoc(from, taskEnd) : null)
              if (!isRaw) add(from, task.from, hide)
              return
            }
            // Without its space a marker may still turn out to be emphasis or a plain number.
            if (end === node.to && isEditing && touches(from, end)) return
            const isRaw = !/^[-*+]$/.test(state.sliceDoc(node.from, node.to))
              || isEditing && heads.some((head) => head >= from && head < end)
            if (leads) listLine(line, level, isRaw ? state.sliceDoc(from, end) : null)
            if (!isRaw) add(from, end, bullets[(level - 1) % bullets.length])
            return
          }
          case "Task":
          case "Paragraph": {
            if (node.node.parent?.name !== "ListItem") return
            const level = listLevel(node.node)
            const marked = state.doc.lineAt(node.node.parent.from).number
            const last = state.doc.lineAt(Math.min(node.to, to)).number
            for (let number = state.doc.lineAt(Math.max(node.from, from)).number; number <= last; number++) {
              if (number === marked) continue
              const line = state.doc.line(number)
              const start = listLead(line)
              listLine(line, level, /^[ \t]*/.exec(state.sliceDoc(start, line.to))[0])
            }
            return
          }
          case "TaskMarker": {
            const checked = /x/i.test(state.sliceDoc(node.from, node.to))
            if (checked) {
              const line = state.doc.lineAt(node.from)
              if (node.to + 1 < line.to) add(node.to + 1, line.to, done)
            }
            const end = withSpace(node.to)
            const list = node.node.parent?.prevSibling
            const line = state.doc.lineAt(node.from)
            const start = listLead(line)
            const from = list?.name === "ListMark" ? (state.sliceDoc(start, list.from).trim() ? list.from : start) : node.from
            if (isEditing && touches(from, end)) return
            // The space stays in the text: an input method composing beside it keeps it in the page.
            add(node.from, node.to, Decoration.replace({ widget: new Task(checked) }))
            return
          }
          case "HorizontalRule":
            if (!onLine(node.from)) add(node.from, node.to, rule)
            return
          case "TableCell":
            for (const { index } of state.sliceDoc(node.from, node.to).matchAll(/\\\|/g)) {
              add(node.from + index, node.from + index + 1, hideInline)
            }
            return
          case "Image":
            return false
          case "Link": {
            if (touches(node.from, node.to)) return
            linkInTable(node)
            const marks = node.node.getChildren("LinkMark")
            if (marks.length >= 2) {
              conceal(marks[0].from, marks[0].to)
              conceal(marks[1].from, node.to)
            }
            return
          }
          case "Autolink":
            if (touches(node.from, node.to)) return
            linkInTable(node)
            hideMarks(node, "LinkMark")
            return
          case "InlineMath": {
            const source = state.sliceDoc(node.from + 1, node.to - 1)
            if (touches(node.from, node.to)) {
              add(node.from, node.to, mathSource)
            } else {
              add(node.from, node.to, Decoration.replace({ widget: new Formula(source, false) }))
            }
            return false
          }
          case "HTMLTag": {
            const tag = readTag(state.sliceDoc(node.from, node.to))
            if (!tag || tag.empty) return
            const parent = node.node.parent
            const block = parent ? `${parent.name}:${parent.from}` : ""
            if (!tag.closes) {
              open.push({ name: tag.name, color: tag.color, block, from: node.from, to: node.to })
              return
            }
            const start = closeTag(open, tag.name, block)
            if (!start) return
            if (node.from > start.to) add(start.to, node.from, htmlWrap.get(htmlClass(tag.name, start.color)))
            const shown = touches(start.from, node.to)
            if (shown) {
              add(start.from, start.to, htmlTag)
              add(node.from, node.to, htmlTag)
            } else {
              conceal(start.from, start.to)
              conceal(node.from, node.to)
            }
            return
          }
        }
      },
    })
    for (const [qFrom, qTo] of quoteMarks) {
      hang(qFrom, qTo, headingLevels.get(state.doc.lineAt(qFrom).number) ?? 0, true)
    }
  }
  return Decoration.set(found, true)
}

const preview = ViewPlugin.fromClass(class {
  constructor(view) { this.decorations = livePreview(view) }
  update(update) {
    if (update.docChanged || update.selectionSet || update.viewportChanged || update.transactions.some((tr) => isHoldChange(tr) || isRefresh(tr)) || syntaxTree(update.startState) !== syntaxTree(update.state)) {
      this.decorations = livePreview(update.view)
    }
  }
}, { decorations: (plugin) => plugin.decorations })

const pictureLine = /^\s*!\[[^\]]*\]\((\S+?)(?:\s+"[^"]*")?\)\s*$/

function pictureName(text) {
  const match = pictureLine.exec(text)
  if (!match) return null
  try { return decodeURIComponent(match[1]) } catch { return match[1] }
}

const isDrawing = (text) => /^\s*<svg[\s>]/.test(text) && /<\/svg>\s*$/.test(text)

const isShownPicture = (text) => isDrawing(text) || known.has(pictureName(text))

const isWriting = () => hasCaret || document.activeElement === view?.contentDOM

function pictureDecorations(state) {
  const found = []
  const ranges = []
  const lines = isWriting() ? cursors(state).lines : new Set()
  for (let number = isInTitle(state, 0) ? 2 : 1; number <= state.doc.lines; number++) {
    const line = state.doc.line(number)
    if (line.text.startsWith("<svg") || line.text.trimStart().startsWith("<svg")) {
      if (isDrawing(line.text)) {
        ranges.push(number)
        found.push(Decoration.replace({ widget: new Drawing(line.text), block: true }).range(line.from, line.to))
      }
      continue
    }
    if (!line.text.includes("![")) continue
    const name = pictureName(line.text)
    if (!name || !known.has(name)) continue
    ranges.push(number)
    const widget = new Picture(name, known.get(name))
    if (lines.has(number)) {
      found.push(Decoration.line({ class: "cm-picture-source" }).range(line.from))
      found.push(Decoration.widget({ widget, block: true, side: 1 }).range(line.to))
    } else {
      found.push(Decoration.replace({ widget, block: true }).range(line.from, line.to))
    }
  }
  return { decorations: Decoration.set(found, true), lines: ranges }
}

const pictures = StateField.define({
  create: pictureDecorations,
  update(value, tr) {
    if (tr.docChanged || tr.effects.some((effect) => effect.is(setPictures))) {
      return pictureDecorations(tr.state)
    }
    if (isRefresh(tr)) {
      const { lines } = cursors(tr.state)
      return value.lines.some((number) => lines.has(number)) ? pictureDecorations(tr.state) : value
    }
    if (tr.selection || isHoldChange(tr)) {
      if (!value.lines.length) return value
      const before = cursors(tr.startState).lines
      const after = cursors(tr.state).lines
      for (const number of value.lines) {
        if (before.has(number) !== after.has(number)) return pictureDecorations(tr.state)
      }
    }
    return value
  },
  provide: (field) => EditorView.decorations.from(field, (value) => value.decorations),
})

const typeset = new Map()

function rendered(source, display) {
  const key = `${display ? "D" : "I"}${source}`
  let html = typeset.get(key)
  if (html === undefined) {
    html = katex.renderToString(source, { displayMode: display, throwOnError: false, strict: "ignore", trust: false, output: "html" })
    if (typeset.size > 2000) typeset.clear()
    typeset.set(key, html)
  }
  return html
}

class Formula extends WidgetType {
  constructor(source, display) { super(); this.source = source; this.display = display }
  eq(other) { return other.source === this.source && other.display === this.display }
  get estimatedHeight() { return this.display ? 56 : -1 }
  toDOM() {
    const holder = document.createElement(this.display ? "div" : "span")
    holder.className = this.display ? "cm-math-display" : "cm-math-inline"
    holder.innerHTML = rendered(this.source, this.display)
    return holder
  }
  ignoreEvent() { return false }
}

const mathSource = Decoration.mark({ class: "cm-math-source" })

function blockSource(state, node) {
  const text = state.sliceDoc(node.from, node.to).trim()
  return text.replace(/^\$\$/, "").replace(/\$\$$/, "").trim()
}

function rangesTouched(ranges, heads) {
  for (const [from, to] of ranges) {
    for (const head of heads) {
      if (head >= from && head <= to) return true
    }
  }
  return false
}

function mathDecorations(state) {
  const found = []
  const ranges = []
  const { heads } = cursors(state)
  const touches = (from, to) => heads.some((head) => head >= from && head <= to)
  syntaxTree(state).iterate({
    enter: (node) => {
      if (node.name === "BlockMath") {
        const first = state.doc.lineAt(node.from)
        const last = state.doc.lineAt(node.to)
        ranges.push([first.from, last.to])
        const widget = new Formula(blockSource(state, node), true)
        if (touches(first.from, last.to)) {
          for (let number = first.number; number <= last.number; number++) {
            found.push(Decoration.line({ class: "cm-math-lines" }).range(state.doc.line(number).from))
          }
          found.push(Decoration.widget({ widget, block: true, side: 1 }).range(last.to))
        } else {
          found.push(Decoration.replace({ widget, block: true }).range(first.from, last.to))
        }
        return false
      }
      if (/^(FencedCode|CodeBlock|InlineCode|HTMLBlock|Table)$/.test(node.name)) return false
    },
  })
  return { decorations: Decoration.set(found, true), ranges }
}

const math = StateField.define({
  create: mathDecorations,
  update(value, tr) {
    if (tr.docChanged || syntaxTree(tr.startState) !== syntaxTree(tr.state)) {
      return mathDecorations(tr.state)
    }
    if (tr.selection || isHoldChange(tr)) {
      if (!value.ranges.length) return value
      if (rangesTouched(value.ranges, cursors(tr.startState).heads) || rangesTouched(value.ranges, cursors(tr.state).heads)) {
        return mathDecorations(tr.state)
      }
    }
    return value
  },
  provide: (field) => EditorView.decorations.from(field, (value) => value.decorations),
})

const drawingsAreAtomic = EditorView.atomicRanges.of((view) => {
  const ranges = []
  const decorations = view.state.field(pictures).decorations
  decorations.between(0, view.state.doc.length, (from, to, value) => {
    if (value.spec.widget instanceof Drawing) ranges.push(Decoration.mark({}).range(from, to))
  })
  return Decoration.set(ranges)
})

function goToBody() {
  const spec = moveToBody(view.state)
  if (spec) view.dispatch(spec)
}

function isTitlePicked() {
  const { main } = view.state.selection
  return !main.empty && isInTitle(view.state, main.to)
}

function color(kind, color) {
  if (isAcrossCells() || isTitlePicked()) return
  goToBody()
  const transaction = colorTransaction(view.state, kind, color)
  if (transaction) view.dispatch({ ...transaction, userEvent: "input" })
  view.focus()
}

const isAcrossCells = () => {
  const { from, to } = view.state.selection.main
  return from < to && crossesCells(view.state.field(tableState).tables, from, to)
}

function wrap(mark) {
  if (isAcrossCells() || isTitlePicked()) return true
  goToBody()
  const { state } = view
  const range = state.selection.main
  const size = mark.length
  const before = state.sliceDoc(range.from - size, range.from)
  const after = state.sliceDoc(range.to, range.to + size)
  if (before === mark && after === mark) {
    view.dispatch({
      changes: [{ from: range.from - size, to: range.from }, { from: range.to, to: range.to + size }],
      selection: EditorSelection.range(range.from - size, range.to - size),
      userEvent: "input",
    })
  } else if (range.empty && leaveMark(mark)) {
    view.focus()
    return true
  } else {
    view.dispatch({
      changes: { from: range.from, to: range.to, insert: mark + state.sliceDoc(range.from, range.to) + mark },
      selection: EditorSelection.range(range.from + size, range.to + size),
      userEvent: "input",
    })
  }
  view.focus()
  return true
}

function leaveMark(mark) {
  const { state } = view
  const { head } = state.selection.main
  const line = state.doc.lineAt(head)
  const before = state.sliceDoc(line.from, head)
  if (!closesMark(before, state.sliceDoc(head, line.to), mark)) return false
  const spaces = /[ \t]*$/.exec(before)[0]
  const end = head + mark.length
  view.dispatch({
    changes: spaces ? { from: head - spaces.length, to: end, insert: mark + spaces } : undefined,
    selection: EditorSelection.cursor(end),
    scrollIntoView: true,
    userEvent: "input",
  })
  return true
}

function link() {
  if (isAcrossCells() || isTitlePicked()) return true
  goToBody()
  const { state } = view
  const range = state.selection.main
  const picked = state.sliceDoc(range.from, range.to)
  const start = range.from + picked.length + 3
  view.dispatch({
    changes: { from: range.from, to: range.to, insert: `[${picked}](url)` },
    selection: EditorSelection.range(start, start + 3),
    userEvent: "input",
  })
  view.focus()
  return true
}

function apply(change, userEvent = "input") {
  if (change) view.dispatch({ ...change, scrollIntoView: true, userEvent })
  view.focus()
  return Boolean(change)
}

function prefix(mark) {
  goToBody()
  return apply(markLines(view.state, mark))
}

function startAtEnd() {
  if (hasCaret || document.activeElement === view.contentDOM) return
  view.dispatch({ selection: EditorSelection.cursor(view.state.doc.length) })
}

function insert(name) {
  startAtEnd()
  goToBody()
  if (name === "image") {
    pickPictures()
    return true
  }
  const isApplied = apply(blockChange(view.state, name))
  if (isApplied) showCaret()
  return isApplied
}

function pickPictures() {
  const id = ++pasteCount
  const { head } = view.state.selection.main
  pastes.set(id, { from: head, to: head, inTitle: false, isBlock: true })
  post({ kind: "pickImages", id })
}

function tableAtCaret(state) {
  return tableAt(state.field(tableState).tables, state.selection.main.head)
}

function inTable(change) {
  return (view) => {
    const table = tableAtCaret(view.state)
    const spec = table && change(view.state, table, nearestCell(table, view.state.selection.main.head))
    if (spec) view.dispatch(spec)
    return Boolean(spec)
  }
}

function table(action) {
  const isChanged = inTable((state, table, place) => changeTable(state, table, action, place))(view)
  if (isChanged) {
    view.focus()
    showCaret()
  }
  return isChanged
}

function closestIn(cell, x, y) {
  let best = { pos: cell.to, distance: Infinity }
  for (let pos = cell.from; pos <= cell.to; pos += 1) {
    const rect = view.coordsAtPos(pos)
    if (!rect) continue
    const away = y < rect.top ? rect.top - y : y > rect.bottom ? y - rect.bottom : 0
    const distance = away * 1000 + Math.abs(rect.left - x)
    if (distance < best.distance) best = { pos, distance }
  }
  return best.pos
}

function step(isDown) {
  return inTable((state, table, { row, col }) => {
    const { main } = state.selection
    if (!main.empty) return null
    const cell = table.rows[row].cells[col]
    const caret = view.coordsAtPos(main.head)
    const edge = view.coordsAtPos(isDown ? cell.to : cell.from)
    if (caret && edge && (isDown ? edge.top > caret.bottom - 2 : edge.bottom < caret.top + 2)) return null
    const next = row + (isDown ? 1 : -1)
    if (next < 0) return leaveAbove(table)
    if (next >= table.rows.length) return leaveBelow(state, table)
    const target = table.rows[next].cells[col]
    if (!target || !caret) return enterCell(table, next, col)
    const near = view.coordsAtPos(isDown ? target.from : target.to)
    const pos = near ? closestIn(target, caret.left, (near.top + near.bottom) / 2) : target.to
    return { selection: EditorSelection.cursor(pos), scrollIntoView: true, userEvent: "select" }
  })
}

function startBody(view) {
  const spec = leaveTitle(view.state)
  if (spec) view.dispatch({ ...spec, scrollIntoView: true })
  return Boolean(spec)
}

const titleKeys = Prec.high(keymap.of([{ key: "Enter", run: startBody, shift: startBody }]))

const breakInCell = inTable((state) => ({ ...state.replaceSelection("<br>"), scrollIntoView: true, userEvent: "input" }))

const tableKeys = Prec.highest(keymap.of([
  { key: "Enter", run: inTable(goDown), shift: breakInCell },
  { key: "Tab", run: inTable((state, table, place) => goAlong(state, table, place, 1)), shift: inTable((state, table, place) => goAlong(state, table, place, -1)) },
  { key: "ArrowDown", run: step(true) },
  { key: "ArrowUp", run: step(false) },
  { key: "Backspace", run: inTable(eraseBack) },
]))

function pressMissing(target) {
  const holder = target instanceof Element ? target.closest("[data-missing]") : null
  if (!holder) return false
  const table = tableAt(view.state.field(tableState).tables, view.posAtDOM(holder))
  if (!table) return false
  view.dispatch(enterCell(table, nearestCell(table, view.posAtDOM(holder)).row, Number(holder.dataset.missing)))
  return true
}

function pressBelowTable(y) {
  const { doc } = view.state
  const table = view.state.field(tableState).tables.find(({ to }) => to === doc.length)
  if (!table) return false
  const last = view.contentDOM.querySelector(".cm-table-scroll:last-child")
  if (!last || y <= last.getBoundingClientRect().bottom) return false
  view.dispatch(leaveBelow(view.state, table))
  return true
}

const slashMark = document.createElementNS("http://www.w3.org/2000/svg", "svg")
slashMark.setAttribute("viewBox", "0 0 18 18")
const slashIcons = {
  title: "H1",
  heading: "H2",
  subhead: "H3",
  list: "M7 4.5h8M7 9h8M7 13.5h8M3 4.5h.01M3 9h.01M3 13.5h.01",
  numbered: "M8 4.5h7M8 9h7M8 13.5h7M3 3.5l1-.5v3.5M2.8 11.5h2l-2 3h2",
  checklist: "M6 3h6a3 3 0 0 1 3 3v6a3 3 0 0 1-3 3H6a3 3 0 0 1-3-3V6a3 3 0 0 1 3-3zM6 9l2.2 2.2L12 7",
  quote: "M3 3.5v11M7 6h8M7 11h6",
  table: "M4.5 3.5h9a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2h-9a2 2 0 0 1-2-2v-7a2 2 0 0 1 2-2zM2.5 7.5h13M9 7.5v7",
  code: "M6 5L2.5 9 6 13M12 5l3.5 4L12 13",
  image: "M4.5 3.5h9a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2h-9a2 2 0 0 1-2-2v-7a2 2 0 0 1 2-2zM3 13l4-4 3 3 2-2 3 3",
  divider: "M2.5 9h13",
  formula: "M13 4H5l4.5 5L5 14h8",
}

function renderSlashIcon({ name }) {
  const holder = document.createElement("span")
  holder.className = "cm-slash-icon"
  holder.setAttribute("aria-hidden", "true")
  if (/^H\d$/.test(slashIcons[name])) {
    holder.textContent = slashIcons[name]
    return holder
  }
  const icon = slashMark.cloneNode()
  const path = document.createElementNS("http://www.w3.org/2000/svg", "path")
  path.setAttribute("d", slashIcons[name])
  icon.appendChild(path)
  holder.appendChild(icon)
  return holder
}

function applySlash(view, completion, from, to) {
  const start = view.state.doc.lineAt(from).from
  view.dispatch({
    ...slashChange(view.state, start, to, completion.name),
    annotations: pickedCompletion.of(completion),
    scrollIntoView: true,
    userEvent: "input.complete",
  })
  if (completion.name === "image") pickPictures()
}

const slashCompletions = new Map(
  blockOptions.map(({ name, label, hint }) => [name, { name, label, detail: hint, apply: applySlash }]),
)

function menuSpace() {
  const shown = window.visualViewport
  const top = shown ? shown.pageTop - window.scrollY : 0
  return {
    top: top + 4,
    left: 8,
    right: document.documentElement.clientWidth - 8,
    bottom: top + (shown?.height ?? window.innerHeight) - 72,
  }
}

function fitSlashMenu(pos) {
  const caret = view.coordsAtPos(pos)
  if (!caret) return
  const { top, bottom } = menuSpace()
  const room = Math.max(caret.top - top, bottom - caret.bottom) - 18
  document.documentElement.style.setProperty("--slash-height", `${Math.max(72, Math.min(268, room))}px`)
}

function slashSource({ state, pos }) {
  const found = slashQuery(state, pos)
  if (!found) return null
  const options = matchingBlocks(found.query)
    .filter(({ name }) => name !== "image" || canPickImages)
    .map(({ name }) => slashCompletions.get(name))
  if (options.length) fitSlashMenu(pos)
  return options.length ? { from: found.from, options, filter: false } : null
}

const slashMenu = [
  autocompletion({
    override: [slashSource],
    icons: false,
    activateOnTypingDelay: 0,
    tooltipClass: () => "cm-slash",
    addToOptions: [{ render: renderSlashIcon, position: 20 }],
  }),
  tooltips({
    tooltipSpace: ({ state }) => {
      if (completionStatus(state) === "active") fitSlashMenu(state.selection.main.head)
      return menuSpace()
    },
  }),
  EditorView.updateListener.of(({ view, state }) => {
    for (const tooltip of state.facet(showTooltip)) {
      const menu = tooltip && getTooltip(view, tooltip)
      if (menu) menu.resize = false
    }
  }),
]

function linkAt(pos) {
  for (let node = syntaxTree(view.state).resolveInner(pos, 1); node; node = node.parent) {
    if (node.name === "Link" || node.name === "Autolink") {
      const url = node.getChild("URL")
      return url ? view.state.sliceDoc(url.from, url.to) : null
    }
    if (node.name === "URL") return view.state.sliceDoc(node.from, node.to)
  }
  return null
}

const title = document.getElementById("title")
const cover = document.getElementById("cover")
let coverName = null
let bottomInset = 120

function setBottomInset(value) {
  bottomInset = Number.isFinite(value) && value >= 0 ? value : 120
  document.documentElement.style.setProperty("--bottom-inset", `${bottomInset}px`)
}
const titlePast = []
const titleFuture = []
const titlePause = 500
let knownTitle = ""
let titleEditedAt = -Infinity
let shownHistory = ""
let shownContext = ""
let hasCaret = false
let canPickImages = true

function renderCover(name) {
  coverName = name || null
  if (!cover) return
  cover.replaceChildren()
  if (!coverName || !known.has(coverName)) return
  const info = known.get(coverName)
  let image = loadPicture(coverName)
  if (image.isConnected) image = image.cloneNode()
  const size = info?.size
  if (size) {
    const [width, height] = size
    image.width = Math.round(width)
    image.height = Math.round(height)
    image.style.width = `min(100%, ${width}px, ${(tallestPicture * width) / height}px)`
    image.style.aspectRatio = `${width} / ${height}`
  }
  image.addEventListener("click", () => post({ kind: "openCover" }))
  cover.appendChild(image)
}

function reportHistory() {
  const inTitle = document.activeElement === title
  const canUndo = inTitle ? titlePast.length > 0 : undoDepth(view.state) > 0
  const canRedo = inTitle ? titleFuture.length > 0 : redoDepth(view.state) > 0
  const history = `${canUndo} ${canRedo}`
  if (history === shownHistory) return
  shownHistory = history
  post({ kind: "history", canUndo, canRedo })
}

function reportContext() {
  const isEditing = document.activeElement === view.contentDOM
  const isInTable = isEditing && Boolean(tableAtCaret(view.state))
  const isMenuOpen = isEditing && completionStatus(view.state) === "active"
  const context = `${isInTable} ${isMenuOpen}`
  if (context === shownContext) return
  shownContext = context
  post({ kind: "context", isInTable, isMenuOpen })
}

function fitTitle() {
  title.style.height = "auto"
  title.style.height = `${title.scrollHeight}px`
}

function postText(text) {
  version += 1
  post({ kind: "text", text, version })
}

function postTitle(title) {
  titleVersion += 1
  post({ kind: "title", title, version: titleVersion })
}

function postEdit({ startState, state }) {
  if (!isJoined) return postText(state.doc.toString())
  const before = split(startState.doc)
  const after = split(state.doc)
  if (after.title !== before.title) postTitle(after.title)
  if (after.body !== before.body) postText(after.body)
}

const bridge = EditorView.updateListener.of((update) => {
  if (update.docChanged) {
    for (const [id, place] of pastes) pastes.set(id, mapPaste(place, update.changes))
  }
  if (update.docChanged && update.transactions.some((tr) => !tr.annotation(Transaction.remote))) {
    postEdit(update)
  }
  if (update.docChanged || update.focusChanged) reportHistory()
  reportContext()
})

const readFile = (file) => new Promise((resolve, reject) => {
  const reader = new FileReader()
  reader.onload = () => resolve(reader.result.slice(reader.result.indexOf(",") + 1))
  reader.onerror = () => reject(reader.error)
  reader.readAsDataURL(file)
})

function pastePictures(event, place) {
  const data = event.clipboardData
  if (!data) return false
  const files = picturesToPaste([...data.files], data.getData("text/plain"))
  if (!files.length) return false
  event.preventDefault()
  const id = ++pasteCount
  pastes.set(id, place)
  Promise.all(files.map(readFile)).then(
    (images) => post({ kind: "images", id, images }),
    (error) => {
      pastes.delete(id)
      report(error)
    },
  )
  return true
}

const picturesType = "application/x-river-pictures"
let copying = []

function noteCopied() {
  const { state } = view
  const picked = state.selection.ranges.map((range) => (range.empty ? state.doc.lineAt(range.head).text : state.sliceDoc(range.from, range.to)))
  copying = copiedPictures(picked.join("\n"), known).map(([name, picture]) => [name, picture.id])
}

function markCopied(event) {
  if (copying.length) event.clipboardData?.setData(picturesType, JSON.stringify(Object.fromEntries(copying)))
  copying = []
}

function pasteCopied(event, place) {
  const text = event.clipboardData?.getData("text/plain")
  const copied = event.clipboardData?.getData(picturesType)
  if (!text || !copied) return false
  const pictures = Object.fromEntries(Object.entries(JSON.parse(copied)).filter(([name, id]) => known.get(name)?.id !== id))
  if (!Object.keys(pictures).length) return false
  event.preventDefault()
  const id = ++pasteCount
  pastes.set(id, place)
  post({ kind: "copyImages", id, text, images: pictures })
  return true
}

function pasteFormatted(event) {
  const html = event.clipboardData?.getData("text/html")
  if (!html || event.clipboardData.getData(picturesType)) return false
  const { main } = view.state.selection
  for (let node = syntaxTree(view.state).resolveInner(main.from, -1); node; node = node.parent) {
    if (/Code/.test(node.name)) return false
  }
  const text = readHTML(new DOMParser().parseFromString(html, "text/html").body)
  if (!text) return false
  event.preventDefault()
  insertCopied({ from: main.from, to: main.to }, text)
  return true
}

function insertCopied({ from, to }, text) {
  const { doc } = view.state
  const line = doc.lineAt(from)
  const isBlock = /^(#{1,6} |> |\||`{3}|- |\d+\. |---)/.test(text)
  const insert = (isBlock && doc.sliceString(line.from, from).trim() ? "\n" : "") + text
  view.dispatch({
    changes: { from, to, insert }, selection: EditorSelection.cursor(from + insert.length), scrollIntoView: true, userEvent: "input.paste",
  })
}

function insertCopy(id, text, names) {
  const place = pastes.get(id)
  if (!place) return false
  pastes.delete(id)
  insertCopied(place, renamePictures(text, names))
  return true
}

function insertPictures(id, lines) {
  const place = pastes.get(id)
  if (!place) return false
  pastes.delete(id)
  if (!lines.length) return true
  const { inTitle, isBlock } = place
  let { from, to } = place
  if (isInTitle(view.state, from)) {
    if (view.state.doc.lines === 1) {
      view.dispatch({ changes: { from: view.state.doc.length, insert: "\n" }, userEvent: "input.paste" })
    }
    from = to = bodyStart(view.state)
  }
  if (isBlock) {
    const { main } = view.state.selection
    const { changes, selection } = insertBlock(view.state, from, lines.join("\n"))
    const follows = main.empty && main.head === from
    view.dispatch({ changes, selection: follows ? selection : undefined, scrollIntoView: follows, userEvent: "input.paste" })
    if (follows) showCaret()
    return true
  }
  const { doc, selection } = view.state
  const insert = pastedLines(lines, doc.sliceString(doc.lineAt(from).from, from))
  const { main } = selection
  const follows = selection.ranges.length === 1 && main.from === from && main.to === to
  view.dispatch({
    changes: { from, to, insert },
    selection: follows ? EditorSelection.cursor(from + insert.length) : undefined,
    scrollIntoView: follows && !inTitle,
    userEvent: "input.paste",
  })
  return true
}

function snapToEnd(state, decorations, pos) {
  if (!decorations) return pos
  const line = state.doc.lineAt(pos)
  return hiddenToEnd(decorations, pos, line.from, line.to, isHidden) ? line.to : pos
}

function pointerAt(view, event) {
  const target = event.target instanceof Element ? event.target : event.target?.parentElement
  const holder = target ? target.closest(".cm-table-cell[data-col]") : null
  const found = view.posAndSideAtCoords({ x: event.clientX, y: event.clientY }, false)
  const table = holder && tableAt(view.state.field(tableState).tables, view.posAtDOM(holder))
  if (table) {
    const { row, col } = nearestCell(table, view.posAtDOM(holder))
    const cell = table.rows[row].cells[col]
    if (found.pos >= cell.from && found.pos <= cell.to) return found
    return { pos: closestIn(cell, event.clientX, event.clientY), assoc: 1 }
  }
  const snapped = snapToEnd(view.state, view.plugin(preview)?.decorations, found.pos)
  return snapped === found.pos ? found : { pos: snapped, assoc: -1 }
}

function postCaretRect(rect, focus = false, immediate = false) {
  if (!rect) return
  const payload = { kind: "caret", top: rect.top, bottom: rect.bottom, scrollY: window.scrollY }
  if (focus) payload.focus = true
  if (immediate) payload.immediate = true
  post(payload)
}

const keyboardSettles = 600

function showCaret() {
  if (!navigator.maxTouchPoints) return
  const { main } = view.state.selection
  const show = () => {
    if (!view.state.selection.main.eq(main)) return
    view.requestMeasure({
      read: () => view.coordsAtPos(main.head),
      write: (rect) => postCaretRect(rect),
    })
  }
  show()
  setTimeout(show, keyboardSettles)
}

const toolbarClearance = 76
const scrollSettles = 350
let uncovering = 0

function uncoverCaret() {
  const shown = window.visualViewport
  if (!shown || window.innerHeight - shown.height <= 1) return
  const rect = view.coordsAtPos(view.state.selection.main.head)
  const limit = shown.pageTop - window.scrollY + shown.height - toolbarClearance
  if (rect && rect.bottom > limit + 1) postCaretRect(rect)
}

const keepUncovered = EditorView.scrollHandler.of(() => {
  if (!navigator.maxTouchPoints) return false
  requestAnimationFrame(uncoverCaret)
  clearTimeout(uncovering)
  uncovering = setTimeout(uncoverCaret, scrollSettles)
  return false
})

let tapCursor = null
let tapExpires = 0

function touchSelection() {
  if (!navigator.maxTouchPoints) return []
  return [
    EditorView.domEventObservers({
      keydown() { tapCursor = null },
      blur() { tapCursor = null },
    }),
    EditorState.transactionFilter.of((tr) => {
      const nativeMove = !tr.docChanged && tr.selection?.main.empty && tr.annotation(Transaction.userEvent) === "select"
      return nativeMove && tr.startState.selection.main === tapCursor && performance.now() < tapExpires ? [] : tr
    }),
  ]
}

function installTouchFocus() {
  if (!navigator.maxTouchPoints) return
  let tapStart = null
  let tapPoint = null
  let tapScrollY = 0

  document.body.addEventListener("touchstart", (event) => {
    clearTimeout(uncovering)
    tapCursor = null
    if (event.touches.length !== 1) {
      tapStart = null
      tapPoint = null
      return
    }
    const touch = event.touches[0]
    const target = event.target instanceof Element ? event.target : event.target?.parentElement
    if (target?.closest("#title, #cover, .cm-tooltip, a[data-href], input.cm-task")) {
      tapStart = null
      tapPoint = null
      return
    }
    if (touch.clientY < title.getBoundingClientRect().bottom) {
      tapStart = null
      tapPoint = null
      return
    }
    tapStart = event.timeStamp
    tapPoint = { x: touch.clientX, y: touch.clientY }
    tapScrollY = window.scrollY
  }, { passive: true })

  document.body.addEventListener("touchmove", (event) => {
    if (!tapPoint || event.touches.length !== 1) {
      tapStart = null
      return
    }
    const touch = event.touches[0]
    if (Math.hypot(touch.clientX - tapPoint.x, touch.clientY - tapPoint.y) > 16) tapStart = null
  }, { passive: true })

  document.body.addEventListener("touchcancel", () => {
    tapStart = null
    tapPoint = null
  }, { passive: true })

  document.body.addEventListener("touchend", (event) => {
    const start = tapStart
    tapStart = null
    tapPoint = null
    if (start == null || event.timeStamp - start >= 500 || Math.abs(window.scrollY - tapScrollY) > 2) return
    const touch = event.changedTouches[0]
    if (!touch) return
    const targetEl = touch.target instanceof Element ? touch.target : touch.target?.parentElement
    const wasEditable = Boolean(targetEl?.isContentEditable)
    const isPlaced = pressMissing(targetEl) || pressBelowTable(touch.clientY)
    const bounds = view.contentDOM.getBoundingClientRect()
    const clientX = Math.min(Math.max(touch.clientX, bounds.left + 1), bounds.right - 1)
    const { pos, assoc } = isPlaced ? { pos: view.state.selection.main.head, assoc: 1 }
      : pointerAt(view, { target: touch.target, clientX, clientY: touch.clientY })
    view.dispatch({ selection: EditorSelection.cursor(pos, assoc), userEvent: "select.pointer" })
    tapCursor = view.state.selection.main
    tapExpires = performance.now() + 600
    const immediate = !wasEditable || !targetEl?.isConnected
    const rect = view.coordsAtPos(pos, assoc)
    if (rect) {
      postCaretRect(rect, true, immediate)
    } else {
      const block = view.lineBlockAt(pos)
      const top = bounds.top + block.top
      postCaretRect({ top, bottom: top + block.height }, true, immediate)
    }
    if (immediate && document.activeElement !== view.contentDOM) view.contentDOM.focus({ preventScroll: true })
  }, { passive: true })
}

let view

const extensions = (joinsTitle) => [
  history(),
  EditorView.exceptionSink.of(report),
  indentUnit.of("    "),
  EditorView.lineWrapping,
  EditorView.contentAttributes.of({
    spellcheck: "true", autocorrect: joinsTitle ? "on" : "off", autocapitalize: joinsTitle ? "sentences" : "off",
  }),
  joinsTitle ? [heading, titleKeys] : [],
  keymap.of([
    { key: "Mod-b", run: () => wrap("**") },
    { key: "Mod-i", run: () => wrap("*") },
    { key: "Mod-e", run: () => wrap("`") },
    { key: "Mod-k", run: link },
    { key: "Tab", run: acceptCompletion },
    { key: "Tab", run: indentMore, shift: indentLess },
    ...historyKeymap,
    ...defaultKeymap,
  ]),
  (joinsTitle ? titledMarkdown : markdown)({ base: markdownLanguage, codeLanguages: languages, extensions: [mathSyntax, highlightSyntax] }),
  syntaxHighlighting(style),
  theme,
  preview,
  held,
  pictures,
  drawingsAreAtomic,
  math,
  Prec.lowest(tables),
  slashMenu,
  findState,
  tableKeys,
  bridge,
  EditorView.scrollMargins.of(() => {
    if (!navigator.maxTouchPoints) return { top: 40, bottom: bottomInset }
    const covered = window.visualViewport ? Math.max(0, window.innerHeight - window.visualViewport.height) : 0
    return { top: 12, bottom: covered + toolbarClearance }
  }),
  keepUncovered,
  EditorView.mouseSelectionStyle.of((view, event) => {
    if (event.button !== 0 || event.detail !== 1) return null
    const down = { x: event.clientX, y: event.clientY }
    const start = pointerAt(view, event)
    let startSel = view.state.selection
    let dragging = false
    return {
      update(update) {
        if (update.docChanged) {
          start.pos = update.changes.mapPos(start.pos)
          startSel = startSel.map(update.changes)
        }
      },
      get(event, extend) {
        if (!dragging && Math.max(Math.abs(event.clientX - down.x), Math.abs(event.clientY - down.y)) >= dragThreshold) {
          dragging = true
          if (!view.state.field(held)) view.dispatch({ effects: hold.of(cursors(view.state)) })
        }
        const cur = dragging ? pointerAt(view, event) : start
        if (extend) return startSel.replaceRange(startSel.main.extend(cur.pos, cur.pos, cur.assoc))
        if (start.pos !== cur.pos) return EditorSelection.create([EditorSelection.range(start.pos, cur.pos, cur.assoc)])
        return EditorSelection.create([EditorSelection.cursor(cur.pos, cur.assoc)])
      },
    }
  }),
  EditorState.transactionFilter.of((tr) => {
    if (tr.docChanged || !tr.selection || !tr.isUserEvent("select") || tr.isUserEvent("select.pointer")) return tr
    const decorations = view?.plugin(preview)?.decorations
    if (!decorations) return tr
    let changed = false
    const ranges = tr.selection.ranges.map((range) => {
      const head = snapToEnd(tr.startState, decorations, range.head)
      if (head === range.head) return range
      changed = true
      return range.empty ? EditorSelection.cursor(head, -1) : EditorSelection.range(range.anchor, head, -1)
    })
    return changed ? [tr, { selection: EditorSelection.create(ranges, tr.selection.mainIndex) }] : tr
  }),
  touchSelection(),
  navigator.maxTouchPoints ? swipes : [],
  plainPunctuation(),
  EditorView.domEventHandlers({
    paste(event, view) {
      const { from, to } = view.state.selection.main
      if (isInTitle(view.state, to)) return pastePictures(event, { from, to: from, inTitle: true })
      const isBlock = Boolean(tableAtCaret(view.state))
      if (pastePictures(event, { from: isBlock ? to : from, to, inTitle: false, isBlock })) return true
      return !isBlock && (pasteCopied(event, { from, to, inTitle: false }) || pasteFormatted(event))
    },
    beforeinput(event, view) {
      if (navigator.maxTouchPoints || !/^insert(LineBreak|Paragraph)$/.test(event.inputType)) return false
      if (!inTable(goDown)(view)) return false
      event.preventDefault()
      return true
    },
    pointerdown(event) {
      if (event.pointerType === "mouse" && !event.metaKey) return false
      const anchor = event.target instanceof Element ? event.target.closest("a[data-href]") : null
      if (!anchor) return false
      event.preventDefault()
      event.stopPropagation()
      post({ kind: "open", url: anchor.dataset.href })
      return true
    },
    mousedown(event, view) {
      if (event.button === 0 && !event.metaKey && !event.shiftKey && (pressMissing(event.target) || pressBelowTable(event.clientY))) {
        event.preventDefault()
        view.focus()
        return true
      }
      if (!event.metaKey) return false
      if (event.target instanceof Element && event.target.closest("a[data-href]")) return true
      const pos = view.posAtCoords({ x: event.clientX, y: event.clientY })
      if (pos == null) return false
      const snapped = snapToEnd(view.state, view.plugin(preview)?.decorations, pos)
      if (snapped === view.state.doc.lineAt(pos).to) {
        const edge = view.coordsAtPos(pos, -1)
        if (edge && event.clientX > edge.right) return false
      }
      const url = linkAt(pos)
      if (!url) return false
      event.preventDefault()
      post({ kind: "open", url })
      return true
    },
  }),
]

const separate = extensions(false)

const createState = (doc = "") => EditorState.create({
  doc,
  selection: EditorSelection.cursor(0),
  extensions: isJoined ? extensions(true) : separate,
})

function joinTitle(value) {
  isJoined = value
  document.documentElement.classList.toggle("joined", value)
}

view = new EditorView({
  parent: document.getElementById("editor"),
  state: createState(""),
})
installTouchFocus()
if (navigator.maxTouchPoints) installListSwipe(view, () => post({ kind: "tick" }))

const redraw = () => queueMicrotask(() => view.dispatch({ effects: refresh.of(null) }))
view.contentDOM.addEventListener("focus", () => {
  hasCaret = true
  redraw()
})
view.contentDOM.addEventListener("blur", redraw)

function measureGutter() {
  const left = view.contentDOM.getBoundingClientRect().left
  if (left === gutter) return
  gutter = left
  view.dispatch({ effects: refresh.of(null) })
}
new ResizeObserver(measureGutter).observe(document.body)

const release = () => {
  if (view.state.field(held)) view.dispatch({ effects: hold.of(null) })
}
window.addEventListener("mouseup", release)
window.addEventListener("blur", release)
window.addEventListener("mousemove", (event) => {
  if (event.buttons === 0) release()
})

function forgetTitleEdits() {
  titlePast.length = 0
  titleFuture.length = 0
  titleEditedAt = -Infinity
  knownTitle = title.value
}

function titleChanged() {
  knownTitle = title.value
  fitTitle()
  postTitle(title.value)
  reportHistory()
}

function stepTitle(from, to) {
  if (!from.length) return
  to.push(title.value)
  title.value = from.pop()
  titleEditedAt = -Infinity
  title.setSelectionRange(title.value.length, title.value.length)
  titleChanged()
}

title.addEventListener("input", () => {
  if (title.value.includes("\n")) title.value = title.value.replace(/\s*\n\s*/g, " ")
  const now = performance.now()
  if (now - titleEditedAt > titlePause) titlePast.push(knownTitle)
  titleEditedAt = now
  titleFuture.length = 0
  titleChanged()
})
title.addEventListener("keydown", (event) => {
  if (event.key === "Enter" && !event.isComposing) {
    event.preventDefault()
    focus(true)
    const first = tableAt(view.state.field(tableState).tables, 0)
    if (first) view.dispatch(leaveAbove(first))
  } else if (event.key === "ArrowDown" && title.selectionStart === title.value.length) {
    event.preventDefault()
    focus(true)
  }
})
title.addEventListener("paste", (event) => pastePictures(event, { from: 0, to: 0, inTitle: true }))
document.addEventListener("copy", noteCopied, true)
document.addEventListener("cut", noteCopied, true)
document.addEventListener("copy", markCopied)
document.addEventListener("cut", markCopied)
title.addEventListener("focus", reportHistory)
title.addEventListener("touchend", () => {
  if (navigator.maxTouchPoints > 0) postCaretRect(title.getBoundingClientRect())
}, { passive: true })
title.addEventListener("blur", reportHistory)
new ResizeObserver(fitTitle).observe(title)

function replaceNote(text) {
  const current = view.state.doc.toString()
  if (current === text) return
  let start = 0
  const limit = Math.min(current.length, text.length)
  while (start < limit && current.charCodeAt(start) === text.charCodeAt(start)) start++
  let end = 0
  while (end < limit - start && current.charCodeAt(current.length - 1 - end) === text.charCodeAt(text.length - 1 - end)) end++
  view.dispatch({
    changes: { from: start, to: current.length - end, insert: text.slice(start, text.length - end) },
    annotations: [Transaction.remote.of(true), Transaction.addToHistory.of(false)],
  })
}

function set(text, basedOn) {
  if (basedOn !== version) return false
  if (!isJoined) {
    replaceNote(text)
    return true
  }
  const { title, body } = split(view.state.doc)
  if (body !== text) replaceNote(join(title, text))
  return true
}

function focus(atStart) {
  view.focus()
  if (atStart) {
    const { doc } = view.state
    const start = firstWords(doc, Math.min(bodyStart(view.state), doc.length), isShownPicture)
    view.dispatch({ selection: EditorSelection.cursor(start), scrollIntoView: false })
  }
}

function focusTitle() {
  if (!isJoined) return title.focus()
  view.focus()
  view.dispatch({ selection: EditorSelection.cursor(view.state.doc.line(1).to), scrollIntoView: false })
}

function show(pictures, nextCover) {
  known = new Map(Object.entries(pictures).map(([name, value]) => [name, readPicture(value)]))
  for (const [name, image] of images) {
    const info = known.get(name)
    if (!info || image.dataset.key !== info.id) images.delete(name)
  }
  if (nextCover !== undefined) coverName = nextCover || null
  renderCover(coverName)
  view.dispatch({ effects: setPictures.of(null) })
}

function setTitle(text, basedOn) {
  if (basedOn !== titleVersion) return false
  if (isJoined) {
    const shown = split(view.state.doc)
    if (shown.title !== text) replaceNote(join(text, shown.body))
  } else if (title.value !== text) {
    title.value = text
    fitTitle()
    forgetTitleEdits()
    reportHistory()
  }
  return true
}

const painted = () => new Promise((resolve) => {
  const fallback = setTimeout(resolve, 120)
  requestAnimationFrame(() => requestAnimationFrame(() => {
    clearTimeout(fallback)
    resolve()
  }))
})

const nextFrame = () => new Promise((resolve) => {
  const fallback = setTimeout(resolve, 60)
  requestAnimationFrame(() => {
    clearTimeout(fallback)
    resolve()
  })
})

function clearResources() {
  pastes.clear()
  document.getElementById("titleMatches").replaceChildren()
  known.clear()
  images.clear()
  for (const url of drawings.values()) URL.revokeObjectURL(url)
  drawings.clear()
  drawingSizes.clear()
  typeset.clear()
}

function reset() {
  generation += 1
  version = 0
  titleVersion = 0
  shownHistory = ""
  hasCaret = false
  if (document.activeElement instanceof HTMLElement) document.activeElement.blur()
  clearResources()
  setBottomInset(120)
  renderCover(null)
  title.value = ""
  joinTitle(false)
  forgetTitleEdits()
  fitTitle()
  view.setState(createState(""))
  window.scrollTo(0, 0)
  reportHistory()
  reportContext()
}

async function load({ pictures: picData, title: titleText, text, cover: coverPic, bottomInset: nextBottomInset, joinsTitle = false }) {
  const token = ++generation
  version = 0
  titleVersion = 0
  shownHistory = ""
  hasCaret = false
  clearResources()
  setBottomInset(nextBottomInset)
  for (const [name, value] of Object.entries(picData)) known.set(name, readPicture(value))
  joinTitle(joinsTitle)
  title.value = isJoined ? "" : titleText
  forgetTitleEdits()
  fitTitle()
  renderCover(coverPic)
  view.setState(createState(isJoined ? join(titleText, text) : text))
  const parsedTo = view.viewport.to
  forceParsing(view, parsedTo, 50)
  window.scrollTo(0, 0)
  const visible = [...document.querySelectorAll("#cover img, .cm-picture img")]
  const waits = visible.map((image) => image.decode().catch(() => {}))
  if (document.fonts && document.fonts.status !== "loaded") waits.push(document.fonts.ready.catch(() => {}))
  if (waits.length) {
    await Promise.race([
      Promise.all(waits),
      new Promise((resolve) => setTimeout(resolve, 350)),
    ])
  }
  if (token !== generation) return false
  if (view.viewport.to > parsedTo) forceParsing(view, view.viewport.to, 50)
  if (waits.length) view.requestMeasure()
  await nextFrame()
  if (token !== generation) return false
  reportHistory()
  reportContext()
  return true
}

async function picturesShown() {
  const waits = [...document.querySelectorAll("#cover img, .cm-picture img")].map((image) => image.decode().catch(() => {}))
  if (document.fonts) waits.push(document.fonts.ready.catch(() => {}))
  await Promise.race([Promise.all(waits), new Promise((resolve) => setTimeout(resolve, 10000))])
}

function shrinkToFit() {
  for (const wide of document.querySelectorAll(".cm-table-scroll, .cm-math-display")) {
    if (wide.scrollWidth > wide.clientWidth + 1) wide.style.zoom = String(wide.clientWidth / wide.scrollWidth)
  }
}

function printedPieces() {
  const pieces = []
  const add = (rect, leads = false) => {
    if (rect.width > 0 && rect.height > 0) pieces.push({ top: rect.top + window.scrollY, bottom: rect.bottom + window.scrollY, leads })
  }
  add(title.getBoundingClientRect(), true)
  for (const line of view.contentDOM.querySelectorAll(".cm-h1, .cm-h2, .cm-h3, .cm-h4, .cm-h5, .cm-h6")) add(line.getBoundingClientRect(), true)
  for (const whole of document.querySelectorAll("#cover img, .cm-picture img, .cm-table-row, .cm-math-display, .cm-math-inline")) {
    add(whole.getBoundingClientRect())
  }
  const walker = document.createTreeWalker(view.contentDOM, NodeFilter.SHOW_TEXT)
  const range = document.createRange()
  while (walker.nextNode()) {
    range.selectNodeContents(walker.currentNode)
    for (const rect of range.getClientRects()) add(rect)
  }
  return pieces
}

function printedLinks() {
  const links = []
  const add = (address, rects) => {
    const url = webAddress(address)
    if (!url) return
    for (const rect of rects) {
      if (rect.width > 1 && rect.height > 1) links.push({ url, x: rect.left, y: rect.top + window.scrollY, width: rect.width, height: rect.height })
    }
  }
  for (const anchor of document.querySelectorAll("a[data-href]")) add(anchor.dataset.href, anchor.getClientRects())
  const range = document.createRange()
  syntaxTree(view.state).iterate({
    enter(node) {
      if (node.name === "Image" || node.name === "Table") return false
      if (node.name !== "Link" && node.name !== "Autolink" && node.name !== "URL") return true
      const address = linkAt(node.from)
      if (address) {
        const from = view.domAtPos(node.from, 1)
        const to = view.domAtPos(node.to, -1)
        range.setStart(from.node, from.offset)
        range.setEnd(to.node, to.offset)
        add(address, range.getClientRects())
      }
      return false
    },
  })
  return links
}

async function paginate(pageHeight) {
  document.documentElement.classList.add("paper")
  fitTitle()
  view.viewState.printing = true
  forceParsing(view, view.state.doc.length, 10000)
  view.measure()
  await picturesShown()
  await nextFrame()
  view.measure()
  await picturesShown()
  shrinkToFit()
  return { ...pageStarts(printedPieces(), pageHeight), links: printedLinks() }
}

function run(command) {
  view.focus()
  command(view)
}

window.river = {
  load, reset, set, setTitle, wrap, color, link, prefix, insert, table, focus, show, insertPictures, insertCopy, painted, paginate, view,
  allowImages: (isAllowed) => { canPickImages = isAllowed },
  focusContent: () => {
    if (document.activeElement === view.contentDOM) view.contentDOM.blur()
    view.contentDOM.focus({ preventScroll: true })
  },
  find: (query, step, refresh, options) => find(view, title, query, step, refresh, options),
  endFind: () => endFind(view, title),
  focusTitle,
  undo: () => (document.activeElement === title ? stepTitle(titlePast, titleFuture) : run(undo)),
  redo: () => (document.activeElement === title ? stepTitle(titleFuture, titlePast) : run(redo)),
  selectAll: () => (document.activeElement === title ? title.select() : run(selectAll)),
}
post({ kind: "ready" })
