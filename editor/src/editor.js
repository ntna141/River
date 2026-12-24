import { EditorSelection, EditorState, StateEffect, StateField, Transaction } from "@codemirror/state"
import { Decoration, EditorView, ViewPlugin, WidgetType, keymap } from "@codemirror/view"
import { defaultKeymap, history, historyKeymap, indentLess, indentMore, redo, redoDepth, selectAll, undo, undoDepth } from "@codemirror/commands"
import { markdown, markdownLanguage } from "@codemirror/lang-markdown"
import { languages } from "./languages.js"
import { HighlightStyle, forceParsing, indentUnit, syntaxHighlighting, syntaxTree } from "@codemirror/language"
import { tags as t } from "@lezer/highlight"
import katex from "katex"
import { addTableColumn, addTableRow, closeTag, drawingSize, hiddenToEnd, inlineTags, mapPaste, palette, parseTable, pastedLines, picturesToPaste, readTag } from "./markup.js"
import { colorTransaction, highlightSyntax } from "./colors.js"
import { endFind, find, findState } from "./find.js"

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
let known = new Map()
let pasteCount = 0
const pastes = new Map()

const setPictures = StateEffect.define()
const hold = StateEffect.define()

const held = StateField.define({
  create: () => null,
  update(value, tr) {
    for (const effect of tr.effects) if (effect.is(hold)) return effect.value
    return tr.docChanged ? null : value
  },
})

const isHoldChange = (tr) => tr.effects.some((effect) => effect.is(hold))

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
  ".cm-h1": { fontSize: "28px", lineHeight: "1.3", paddingTop: "14px", paddingBottom: "4px", letterSpacing: "-0.4px" },
  ".cm-h2": { fontSize: "21px", lineHeight: "1.35", paddingTop: "12px", paddingBottom: "2px", letterSpacing: "-0.2px" },
  ".cm-h3": { fontSize: "18px", lineHeight: "1.4", paddingTop: "8px" },
  ".cm-h4, .cm-h5, .cm-h6": { paddingTop: "6px" },
  ".cm-hangs": { textIndent: "calc(-1 * var(--hang, 0px))" },
  ".cm-quote": { borderLeft: "3px solid var(--faint)", paddingLeft: "14px" },
  ".cm-quote.cm-hangs-quote": { textIndent: "calc(-1 * var(--hang, 0px) - 17px)" },
  ".cm-quote .cm-hanging": { marginRight: "17px" },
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
  ".cm-bullet": { color: "var(--gray)", display: "inline-block", width: "1.1em" },
  ".cm-task": { verticalAlign: "-2px", margin: "0 6px 0 1px", accentColor: "var(--ink)" },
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
  ".cm-table-wrap": { position: "relative", padding: "8px 0 12px" },
  ".cm-table-scroll": { overflowX: "auto" },
  ".cm-table-actions": {
    position: "absolute", top: "14px", right: "6px", display: "flex", alignItems: "center", gap: "2px",
    padding: "2px", borderRadius: "7px", backgroundColor: "var(--page)", border: "1px solid var(--faint)",
    boxShadow: "0 2px 8px rgba(0, 0, 0, 0.08)", opacity: "0", pointerEvents: "none",
    transition: "opacity 0.14s ease", zIndex: "2",
  },
  ".cm-table-wrap:hover .cm-table-actions, .cm-table-wrap:focus-within .cm-table-actions": {
    opacity: "1", pointerEvents: "auto",
  },
  ".cm-table-action": {
    appearance: "none", border: "none", background: "transparent", color: "var(--gray)",
    font: "500 11.5px/1 -apple-system, BlinkMacSystemFont, sans-serif",
    padding: "5px 7px", borderRadius: "5px", cursor: "pointer", whiteSpace: "nowrap",
  },
  ".cm-table-action:hover": { backgroundColor: "var(--chip)", color: "var(--ink)" },
  ".cm-table-action[data-action='delete']:hover": { backgroundColor: "rgba(255, 59, 48, 0.12)", color: "#d70015" },
  ".cm-table": {
    width: "100%", borderCollapse: "separate", borderSpacing: "0", fontSize: "14px", lineHeight: "1.5",
    fontVariantNumeric: "tabular-nums", border: "1px solid var(--faint)", borderRadius: "8px", overflow: "hidden",
  },
  ".cm-table th, .cm-table td": {
    padding: "8px 12px", textAlign: "left", verticalAlign: "top",
    borderBottom: "1px solid var(--faint)", borderRight: "1px solid var(--faint)",
  },
  ".cm-table th:last-child, .cm-table td:last-child": { borderRight: "none" },
  ".cm-table tbody tr:last-child td": { borderBottom: "none" },
  ".cm-table:not(:has(tbody tr)) thead th": { borderBottom: "none" },
  ".cm-table th": { fontWeight: "600", color: "var(--ink)", backgroundColor: "var(--code-background)" },
  ".cm-table td": { color: "var(--body)" },
  ".cm-table strong": { fontWeight: "650", color: "var(--ink)" },
  ".cm-table del": { color: "var(--gray)" },
  ".cm-table-link": {
    color: "var(--ink)", textDecoration: "underline", textDecorationColor: "var(--faint)",
    textUnderlineOffset: "3px", cursor: "pointer",
  },
  ".cm-table-source": { fontFamily: "var(--mono)", fontSize: "13px", lineHeight: "1.6", color: "var(--code-text)" },
})

class Bullet extends WidgetType {
  eq() { return true }
  toDOM() {
    const dot = document.createElement("span")
    dot.className = "cm-bullet"
    dot.textContent = "•"
    return dot
  }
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

const bullet = Decoration.replace({ widget: new Bullet() })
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
let markerProbe = null

function measureMarker(mark, hasSpace, level, isQuote = false) {
  const key = `${level}:${isQuote ? 1 : 0}:${mark}:${hasSpace ? 1 : 0}`
  const cached = markerWidths.get(key)
  if (cached !== undefined) return cached
  if (!markerProbe) {
    markerProbe = document.createElement("span")
    markerProbe.style.cssText = "position:fixed;top:-9999px;left:-9999px;visibility:hidden;white-space:pre;pointer-events:none;"
    document.body.appendChild(markerProbe)
  }
  const sizes = { 1: ["28px", "-0.4px"], 2: ["21px", "-0.2px"], 3: ["18px", "0px"] }
  const [size, tracking] = sizes[level] ?? ["16px", "0px"]
  markerProbe.style.fontSize = size
  markerProbe.style.letterSpacing = tracking
  markerProbe.textContent = ""
  const prefix = document.createElement("span")
  prefix.style.fontWeight = "400"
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

function livePreview(view) {
  const { state } = view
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
  const hang = (from, to, level, isQuote = false) => {
    const end = withSpace(to)
    if (!onLine(from)) return add(from, end, hide)
    const line = state.doc.lineAt(from)
    if (from !== line.from) return
    const hasSpace = end > to
    const width = measureMarker(state.sliceDoc(from, to), hasSpace, level, isQuote)
    if (!isQuote) {
      add(line.from, line.from, lineClass("cm-hangs", { style: `--hang: ${width}px` }))
    } else if (hasSpace) {
      add(line.from, line.from, lineClass("cm-hangs-quote", { style: `--hang: ${width}px` }))
      add(from, to, hanging)
    }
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
            const end = Math.min(node.to + 1, state.doc.lineAt(node.from).to)
            if (touches(node.from, end)) return
            const mark = state.sliceDoc(node.from, node.to)
            if (node.node.nextSibling?.name === "Task") {
              add(node.from, end, hide)
            } else if (/^[-*+]$/.test(mark)) {
              add(node.from, end, bullet)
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
            if (touches(list?.name === "ListMark" ? list.from : node.from, end)) return
            add(node.from, end, Decoration.replace({ widget: new Task(checked) }))
            return
          }
          case "HorizontalRule":
            if (!onLine(node.from)) add(node.from, node.to, rule)
            return
          case "Image":
          case "Table":
            return false
          case "Link": {
            if (touches(node.from, node.to)) return
            const marks = node.node.getChildren("LinkMark")
            if (marks.length >= 2) {
              conceal(marks[0].from, marks[0].to)
              conceal(marks[1].from, node.to)
            }
            return
          }
          case "Autolink":
            if (!touches(node.from, node.to)) hideMarks(node, "LinkMark")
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
    if (update.docChanged || update.selectionSet || update.viewportChanged || update.transactions.some(isHoldChange) || syntaxTree(update.startState) !== syntaxTree(update.state)) {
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

function pictureDecorations(state) {
  const found = []
  const ranges = []
  const { lines } = cursors(state)
  for (let number = 1; number <= state.doc.lines; number++) {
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

const dollar = 36
const isSpace = (code) => code === 32 || code === 9 || code === 10

const mathSyntax = {
  defineNodes: [
    { name: "InlineMath" },
    { name: "BlockMath", block: true },
    { name: "MathMark", style: t.processingInstruction },
  ],
  parseInline: [{
    name: "InlineMath",
    before: "Emphasis",
    parse(cx, next, pos) {
      if (next !== dollar || cx.char(pos + 1) === dollar) return -1
      const previous = cx.char(pos - 1)
      if (previous === dollar || previous === 92 || (previous >= 48 && previous <= 57) || /\w/.test(String.fromCharCode(previous))) return -1
      if (isSpace(cx.char(pos + 1)) || cx.char(pos + 1) === -1) return -1
      for (let end = pos + 1; end < cx.end; end++) {
        const code = cx.char(end)
        if (code === 10) return -1
        if (code === 92) {
          end += 1
          continue
        }
        if (code !== dollar || end === pos + 1 || isSpace(cx.char(end - 1))) continue
        const after = cx.char(end + 1)
        if (after === dollar || (after >= 48 && after <= 57)) continue
        return cx.addElement(cx.elt("InlineMath", pos, end + 1, [cx.elt("MathMark", pos, pos + 1), cx.elt("MathMark", end, end + 1)]))
      }
      return -1
    },
  }],
  parseBlock: [{
    name: "BlockMath",
    before: "FencedCode",
    parse(cx, line) {
      const text = line.text.slice(line.pos)
      if (!text.startsWith("$$")) return false
      const start = cx.lineStart + line.pos
      const rest = text.slice(2).trimEnd()
      if (rest.length > 2 && rest.endsWith("$$")) {
        cx.addElement(cx.elt("BlockMath", start, cx.lineStart + line.text.length))
        cx.nextLine()
        return true
      }
      if (rest.length > 0) return false
      let end = cx.lineStart + line.text.length
      while (cx.nextLine()) {
        end = cx.lineStart + line.text.length
        if (/^\s*\$\$\s*$/.test(line.text)) {
          cx.nextLine()
          break
        }
      }
      cx.addElement(cx.elt("BlockMath", start, end))
      return true
    },
  }],
}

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

const inlineParser = markdownLanguage.parser.configure([mathSyntax, highlightSyntax])

function renderInlineRange(text, parent, from, to, node) {
  let cursor = from
  const stack = [{ el: parent, name: null }]
  const current = () => stack[stack.length - 1].el
  const appendText = (end) => {
    if (end > cursor) current().appendChild(document.createTextNode(text.slice(cursor, end)))
  }
  const renderInlineNode = (src, target, item) => {
    switch (item.name) {
      case "StrongEmphasis":
      case "Emphasis":
      case "Strikethrough":
      case "Highlight": {
        const tags = { StrongEmphasis: "strong", Emphasis: "em", Strikethrough: "del", Highlight: "mark" }
        const el = document.createElement(tags[item.name])
        if (item.name === "Highlight") el.className = "cm-html-mark"
        renderInlineRange(src, el, item.firstChild.to, item.lastChild.from, item)
        target.appendChild(el)
        return
      }
      case "InlineCode": {
        const marks = item.getChildren("CodeMark")
        const innerFrom = marks[0] ? marks[0].to : item.from
        const innerTo = marks.length > 1 ? marks[marks.length - 1].from : item.to
        const el = document.createElement("code")
        el.className = "cm-inline-code"
        el.textContent = src.slice(innerFrom, innerTo)
        target.appendChild(el)
        return
      }
      case "Link": {
        const marks = item.getChildren("LinkMark")
        const urlNode = item.getChild("URL")
        const el = document.createElement("a")
        el.className = "cm-table-link"
        if (urlNode) el.dataset.href = src.slice(urlNode.from, urlNode.to)
        const closeBracket = marks.length >= 2 ? marks[1].from : item.to
        const openEnd = marks[0] ? marks[0].to : item.from
        renderInlineRange(src, el, openEnd, closeBracket, item)
        target.appendChild(el)
        return
      }
      case "Autolink": {
        const urlNode = item.getChild("URL")
        const url = urlNode ? src.slice(urlNode.from, urlNode.to) : src.slice(item.from, item.to).replace(/^<|>$/g, "")
        const el = document.createElement("a")
        el.className = "cm-table-link"
        el.dataset.href = url
        el.textContent = url
        target.appendChild(el)
        return
      }
      case "InlineMath": {
        const holder = document.createElement("span")
        holder.className = "cm-math-inline"
        holder.innerHTML = rendered(src.slice(item.from + 1, item.to - 1), false)
        target.appendChild(holder)
        return
      }
      case "Escape": {
        target.appendChild(document.createTextNode(src.slice(item.from + 1, item.to)))
        return
      }
      default: {
        target.appendChild(document.createTextNode(src.slice(item.from, item.to)))
      }
    }
  }
  for (let child = node.firstChild; child; child = child.nextSibling) {
    if (child.to <= from || child.from >= to) continue
    if (child.name === "HTMLTag") {
      const raw = text.slice(child.from, child.to)
      if (/^<br\s*\/?>$/i.test(raw)) {
        appendText(child.from)
        current().appendChild(document.createElement("br"))
        cursor = child.to
        continue
      }
      const tag = readTag(raw)
      if (tag && !tag.empty) {
        appendText(child.from)
        if (!tag.closes) {
          const el = document.createElement(tag.name === "a" ? "span" : tag.name)
          el.className = htmlClass(tag.name, tag.color)
          current().appendChild(el)
          stack.push({ el, name: tag.name })
        } else {
          for (let at = stack.length - 1; at > 0; at -= 1) {
            if (stack[at].name === tag.name) {
              stack.length = at
              break
            }
          }
        }
        cursor = child.to
        continue
      }
    }
    appendText(child.from)
    renderInlineNode(text, current(), child)
    cursor = child.to
  }
  appendText(to)
}

function fillCell(element, text) {
  if (!text) return
  const tree = inlineParser.parse(text)
  const root = tree.topNode
  const block = root.firstChild
  if (block && block.from === 0 && block.to === text.length && block.name === "Paragraph") {
    renderInlineRange(text, element, 0, text.length, block)
  } else {
    renderInlineRange(text, element, 0, text.length, root)
  }
}

class TableWidget extends WidgetType {
  constructor(table, source, basePos, endPos, isEditing) {
    super()
    this.table = table
    this.source = source
    this.basePos = basePos
    this.endPos = endPos
    this.isEditing = isEditing
  }
  eq(other) {
    return other.source === this.source && other.basePos === this.basePos
      && other.endPos === this.endPos && other.isEditing === this.isEditing
  }
  get estimatedHeight() { return (1 + this.table.rows.length) * 37 + 20 }
  toDOM(view) {
    const wrap = document.createElement("div")
    wrap.className = "cm-table-wrap"
    const scroll = document.createElement("div")
    scroll.className = "cm-table-scroll"
    const el = document.createElement("table")
    el.className = "cm-table"
    const thead = document.createElement("thead")
    const headRow = document.createElement("tr")
    this.table.headers.forEach((cell, col) => {
      const th = document.createElement("th")
      if (this.table.alignments[col]) th.style.textAlign = this.table.alignments[col]
      th.dataset.pos = String(this.basePos + cell.offset)
      fillCell(th, cell.text)
      headRow.appendChild(th)
    })
    thead.appendChild(headRow)
    el.appendChild(thead)
    if (this.table.rows.length) {
      const tbody = document.createElement("tbody")
      for (const row of this.table.rows) {
        const tr = document.createElement("tr")
        row.forEach((cell, col) => {
          const td = document.createElement("td")
          if (this.table.alignments[col]) td.style.textAlign = this.table.alignments[col]
          td.dataset.pos = String(this.basePos + cell.offset)
          fillCell(td, cell.text)
          tr.appendChild(td)
        })
        tbody.appendChild(tr)
      }
      el.appendChild(tbody)
    }
    el.addEventListener("pointerdown", (event) => {
      if (event.pointerType === "mouse" && !event.metaKey) return
      const anchor = event.target instanceof Element ? event.target.closest("a[data-href]") : null
      if (!anchor) return
      event.preventDefault()
      event.stopPropagation()
      post({ kind: "open", url: anchor.dataset.href })
    })
    scroll.appendChild(el)
    wrap.appendChild(scroll)

    const actions = document.createElement("div")
    actions.className = "cm-table-actions"
    actions.contentEditable = "false"
    const buttons = [
      { id: "add-row", label: "+ Row" },
      { id: "add-col", label: "+ Col" },
      { id: this.isEditing ? "done" : "edit", label: this.isEditing ? "Done" : "Edit" },
      { id: "delete", label: "Delete" },
    ]
    for (const item of buttons) {
      const button = document.createElement("button")
      button.type = "button"
      button.className = "cm-table-action"
      button.dataset.action = item.id
      button.textContent = item.label
      button.addEventListener("pointerdown", (event) => {
        event.preventDefault()
        event.stopPropagation()
        this.perform(view, item.id)
      })
      actions.appendChild(button)
    }
    wrap.appendChild(actions)
    return wrap
  }
  perform(view, action) {
    const doc = view.state.doc
    const from = this.basePos
    const to = this.endPos
    if (from < 0 || to > doc.length || doc.sliceString(from, to) !== this.source) return
    if (action === "edit") {
      const target = Math.min(from + (this.table.headers[0]?.offset ?? 0), doc.length)
      view.dispatch({ selection: EditorSelection.cursor(target), scrollIntoView: true })
      view.focus()
      return
    }
    if (action === "done") {
      if (to < doc.length) {
        view.dispatch({ selection: EditorSelection.cursor(Math.min(to + 1, doc.length)), scrollIntoView: true })
      } else {
        view.dispatch({
          changes: { from: to, to, insert: "\n" },
          selection: EditorSelection.cursor(to + 1),
          userEvent: "input",
        })
      }
      view.focus()
      return
    }
    if (action === "add-row") {
      const updated = addTableRow(this.source)
      if (!updated) return
      view.dispatch({
        changes: { from, to, insert: updated.text },
        selection: EditorSelection.cursor(from + updated.cursorOffset),
        userEvent: "input",
        scrollIntoView: true,
      })
      view.focus()
      return
    }
    if (action === "add-col") {
      const updated = addTableColumn(this.source)
      if (!updated) return
      view.dispatch({
        changes: { from, to, insert: updated.text },
        selection: EditorSelection.cursor(from + updated.cursorOffset),
        userEvent: "input",
        scrollIntoView: true,
      })
      view.focus()
      return
    }
    if (action === "delete") {
      let delFrom = from
      let delTo = to
      if (delTo < doc.length && doc.sliceString(delTo, delTo + 1) === "\n") {
        delTo += 1
      } else if (delFrom > 0 && doc.sliceString(delFrom - 1, delFrom) === "\n") {
        delFrom -= 1
      }
      view.dispatch({
        changes: { from: delFrom, to: delTo, insert: "" },
        selection: EditorSelection.cursor(Math.min(delFrom, doc.length - (delTo - delFrom))),
        userEvent: "delete",
      })
      view.focus()
    }
  }
  ignoreEvent(event) {
    return event.target instanceof Element && Boolean(event.target.closest(".cm-table-actions"))
  }
}

const parsedTables = new Map()

function cachedTable(source) {
  if (!parsedTables.has(source)) {
    if (parsedTables.size > 500) parsedTables.clear()
    parsedTables.set(source, parseTable(source))
  }
  return parsedTables.get(source)
}

function tableDecorations(state) {
  const found = []
  const ranges = []
  const { heads } = cursors(state)
  const touches = (from, to) => heads.some((head) => head >= from && head <= to)
  syntaxTree(state).iterate({
    enter: (node) => {
      if (node.name === "Table") {
        const first = state.doc.lineAt(node.from)
        const last = state.doc.lineAt(node.to)
        const source = state.sliceDoc(first.from, last.to)
        const parsed = cachedTable(source)
        if (!parsed) return false
        ranges.push([first.from, last.to])
        const isEditing = touches(first.from, last.to)
        const widget = new TableWidget(parsed, source, first.from, last.to, isEditing)
        if (isEditing) {
          for (let number = first.number; number <= last.number; number += 1) {
            found.push(Decoration.line({ class: "cm-table-source" }).range(state.doc.line(number).from))
          }
          found.push(Decoration.widget({ widget, block: true, side: 1 }).range(last.to))
        } else {
          found.push(Decoration.replace({ widget, block: true }).range(first.from, last.to))
        }
        return false
      }
      if (/^(FencedCode|CodeBlock|HTMLBlock)$/.test(node.name)) return false
    },
  })
  return { decorations: Decoration.set(found, true), ranges }
}

const tables = StateField.define({
  create: tableDecorations,
  update(value, tr) {
    if (tr.docChanged || syntaxTree(tr.startState) !== syntaxTree(tr.state)) {
      return tableDecorations(tr.state)
    }
    if (tr.selection || isHoldChange(tr)) {
      if (!value.ranges.length) return value
      if (rangesTouched(value.ranges, cursors(tr.startState).heads) || rangesTouched(value.ranges, cursors(tr.state).heads)) {
        return tableDecorations(tr.state)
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

function color(kind, color) {
  const transaction = colorTransaction(view.state, kind, color)
  if (transaction) view.dispatch({ ...transaction, userEvent: "input" })
  view.focus()
}

function wrap(mark) {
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

function link() {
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

function prefix(mark) {
  const { state } = view
  const range = state.selection.main
  const first = state.doc.lineAt(range.from)
  const last = state.doc.lineAt(range.to)
  const lines = []
  for (let number = first.number; number <= last.number; number++) lines.push(state.doc.line(number))
  const isHeading = mark.startsWith("#")
  const marked = lines.every((line) => line.text.startsWith(mark))
  const changes = state.changes(lines.map((line) => {
    if (marked) return { from: line.from, to: line.from + mark.length }
    const bare = isHeading ? /^#*\s*/.exec(line.text)[0].length : 0
    return { from: line.from, to: line.from + bare, insert: mark }
  }))
  view.dispatch({
    changes,
    selection: EditorSelection.range(changes.mapPos(first.from, -1), changes.mapPos(last.to, 1)),
    userEvent: "input",
  })
  view.focus()
  return true
}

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
let shownHistory = ""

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
  const canUndo = inTitle || undoDepth(view.state) > 0
  const canRedo = inTitle || redoDepth(view.state) > 0
  const history = `${canUndo} ${canRedo}`
  if (history === shownHistory) return
  shownHistory = history
  post({ kind: "history", canUndo, canRedo })
}

function fitTitle() {
  title.style.height = "auto"
  title.style.height = `${title.scrollHeight}px`
}

const bridge = EditorView.updateListener.of((update) => {
  if (update.docChanged) {
    for (const [id, place] of pastes) pastes.set(id, mapPaste(place, update.changes))
  }
  if (update.docChanged && update.transactions.some((tr) => !tr.annotation(Transaction.remote))) {
    version += 1
    post({ kind: "text", text: update.state.doc.toString(), version })
  }
  if (update.docChanged || update.focusChanged) reportHistory()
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

function insertPictures(id, lines) {
  const place = pastes.get(id)
  if (!place) return false
  pastes.delete(id)
  if (!lines.length) return true
  const { from, to, inTitle } = place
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
  const cell = target ? target.closest("th[data-pos], td[data-pos]") : null
  if (cell) {
    const pos = Math.min(Number(cell.dataset.pos), view.state.doc.length)
    if (!Number.isNaN(pos)) return { pos, assoc: 1 }
  }
  const found = view.posAndSideAtCoords({ x: event.clientX, y: event.clientY }, false)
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
    tapCursor = null
    if (event.touches.length !== 1) {
      tapStart = null
      tapPoint = null
      return
    }
    const touch = event.touches[0]
    const target = event.target instanceof Element ? event.target : event.target?.parentElement
    if (target?.closest("#title, #cover, .cm-table-actions, a[data-href], input.cm-task")) {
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
    const bounds = view.contentDOM.getBoundingClientRect()
    const clientX = Math.min(Math.max(touch.clientX, bounds.left + 1), bounds.right - 1)
    const { pos, assoc } = pointerAt(view, { target: touch.target, clientX, clientY: touch.clientY })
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

const editorExtensions = [
  history(),
  EditorView.exceptionSink.of(report),
  indentUnit.of("    "),
  EditorView.lineWrapping,
  EditorView.contentAttributes.of({ spellcheck: "true", autocorrect: "off", autocapitalize: "off" }),
  keymap.of([
    { key: "Mod-b", run: () => wrap("**") },
    { key: "Mod-i", run: () => wrap("*") },
    { key: "Mod-e", run: () => wrap("`") },
    { key: "Mod-k", run: link },
    { key: "Tab", run: indentMore, shift: indentLess },
    ...historyKeymap,
    ...defaultKeymap,
  ]),
  markdown({ base: markdownLanguage, codeLanguages: languages, extensions: [mathSyntax, highlightSyntax] }),
  syntaxHighlighting(style),
  theme,
  preview,
  held,
  pictures,
  drawingsAreAtomic,
  math,
  tables,
  findState,
  bridge,
  EditorView.scrollMargins.of(() => {
    if (!navigator.maxTouchPoints) return { top: 40, bottom: bottomInset }
    const covered = window.visualViewport ? Math.max(0, window.innerHeight - window.visualViewport.height) : 0
    return { top: 12, bottom: covered + 76 }
  }),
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
  EditorView.domEventHandlers({
    paste(event, view) {
      const { from, to } = view.state.selection.main
      return pastePictures(event, { from, to, inTitle: false })
    },
    mousedown(event, view) {
      if (!event.metaKey) return false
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

const createState = (doc = "") => EditorState.create({
  doc,
  selection: EditorSelection.cursor(0),
  extensions: editorExtensions,
})

view = new EditorView({
  parent: document.getElementById("editor"),
  state: createState(""),
})
installTouchFocus()

const release = () => {
  if (view.state.field(held)) view.dispatch({ effects: hold.of(null) })
}
window.addEventListener("mouseup", release)
window.addEventListener("blur", release)
window.addEventListener("mousemove", (event) => {
  if (event.buttons === 0) release()
})

title.addEventListener("input", () => {
  if (title.value.includes("\n")) title.value = title.value.replace(/\s*\n\s*/g, " ")
  fitTitle()
  titleVersion += 1
  post({ kind: "title", title: title.value, version: titleVersion })
})
title.addEventListener("keydown", (event) => {
  if (event.key === "Enter" && !event.isComposing) {
    event.preventDefault()
    focus(true)
  } else if (event.key === "ArrowDown" && title.selectionStart === title.value.length) {
    event.preventDefault()
    focus(true)
  }
})
title.addEventListener("paste", (event) => pastePictures(event, { from: 0, to: 0, inTitle: true }))
title.addEventListener("focus", reportHistory)
title.addEventListener("touchend", () => {
  if (navigator.maxTouchPoints > 0) postCaretRect(title.getBoundingClientRect())
}, { passive: true })
title.addEventListener("blur", reportHistory)
new ResizeObserver(fitTitle).observe(title)

function set(text, basedOn) {
  if (basedOn !== version) return false
  const current = view.state.doc.toString()
  if (current === text) return true
  let start = 0
  const limit = Math.min(current.length, text.length)
  while (start < limit && current.charCodeAt(start) === text.charCodeAt(start)) start++
  let end = 0
  while (end < limit - start && current.charCodeAt(current.length - 1 - end) === text.charCodeAt(text.length - 1 - end)) end++
  view.dispatch({
    changes: { from: start, to: current.length - end, insert: text.slice(start, text.length - end) },
    annotations: [Transaction.remote.of(true), Transaction.addToHistory.of(false)],
  })
  return true
}

function focus(atStart) {
  view.focus()
  if (atStart) view.dispatch({ selection: EditorSelection.cursor(0), scrollIntoView: false })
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
  if (title.value !== text) {
    title.value = text
    fitTitle()
  }
  return true
}

function inTitle(command) {
  if (document.activeElement !== title) return false
  document.execCommand(command)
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
  parsedTables.clear()
}

function reset() {
  generation += 1
  version = 0
  titleVersion = 0
  shownHistory = ""
  if (document.activeElement instanceof HTMLElement) document.activeElement.blur()
  clearResources()
  setBottomInset(120)
  renderCover(null)
  title.value = ""
  fitTitle()
  view.setState(createState(""))
  window.scrollTo(0, 0)
  reportHistory()
}

async function load({ pictures: picData, title: titleText, text, cover: coverPic, bottomInset: nextBottomInset }) {
  const token = ++generation
  version = 0
  titleVersion = 0
  shownHistory = ""
  clearResources()
  setBottomInset(nextBottomInset)
  for (const [name, value] of Object.entries(picData)) known.set(name, readPicture(value))
  title.value = titleText
  fitTitle()
  renderCover(coverPic)
  view.setState(createState(text))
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
  return true
}

function run(command) {
  view.focus()
  command(view)
}

window.river = {
  load, reset, set, setTitle, wrap, color, link, prefix, focus, show, insertPictures, painted, view,
  focusContent: () => {
    if (document.activeElement === view.contentDOM) view.contentDOM.blur()
    view.contentDOM.focus({ preventScroll: true })
  },
  find: (query, step, refresh, options) => find(view, title, query, step, refresh, options),
  endFind: () => endFind(view, title),
  focusTitle: () => title.focus(),
  undo: () => inTitle("undo") || run(undo),
  redo: () => inTitle("redo") || run(redo),
  selectAll: () => (document.activeElement === title ? title.select() : run(selectAll)),
}
post({ kind: "ready" })
