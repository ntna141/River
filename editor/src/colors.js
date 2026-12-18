import { EditorSelection } from "@codemirror/state"
import { ensureSyntaxTree } from "@codemirror/language"
import { tags as t } from "@lezer/highlight"
import { palette, readTag } from "./markup.js"

const delimiter = { resolve: "Highlight", mark: "HighlightMark" }

export const highlightSyntax = {
  defineNodes: ["Highlight", { name: "HighlightMark", style: t.processingInstruction }],
  parseInline: [{
    name: "Highlight",
    parse(cx, next, pos) {
      if (next !== 61 || cx.char(pos + 1) !== 61 || cx.char(pos - 1) === 61 || cx.char(pos + 2) === 61) return -1
      const before = cx.slice(pos - 1, pos)
      const after = cx.slice(pos + 2, pos + 3)
      if (/\w/.test(before) && /\w/.test(after)) return -1
      return cx.addDelimiter(delimiter, pos, pos + 2, /\S/.test(after), /\S/.test(before))
    },
  }],
}

function colorRanges(state, tree, kind, range) {
  const runs = []
  const spans = []
  let canInsert = !state.doc.lineAt(range.from).length
  function gap(from, to) {
    if (from < to) runs.push({ from, to })
    if (from <= range.from && range.from <= to) canInsert = true
  }
  function visit(node) {
    const stack = []
    let at = node.from
    for (let child = node.firstChild; child; child = child.nextSibling) {
      gap(at, child.from)
      at = child.to
      if (child.name === "HTMLTag") {
        const raw = state.sliceDoc(child.from, child.to)
        const tag = readTag(raw)
        if (tag?.name !== kind || tag.empty) continue
        if (!tag.closes) {
          stack.push({ node: child, color: tag.color ?? (/^<mark\s*>$/i.test(raw) ? "yellow" : null) })
        } else {
          const start = stack.pop()
          if (start?.color) spans.push({ open: start.node, close: child, color: start.color })
        }
      } else if (/^(Highlight|StrongEmphasis|Emphasis|Strikethrough|Link)$/.test(child.name)) {
        if (child.name === "Highlight" && kind === "mark") {
          spans.push({ open: child.firstChild, close: child.lastChild, color: "yellow" })
        }
        visit(child)
      }
    }
    gap(at, node.to)
  }
  tree.iterate({
    from: range.from, to: range.to,
    enter(node) {
      if (/^(FencedCode|CodeBlock|HTMLBlock|BlockMath)$/.test(node.name)) {
        canInsert = false
        return false
      }
      if (/^(Paragraph|ATXHeading\d|SetextHeading\d|Task|TableCell)$/.test(node.name)) {
        visit(node.node)
        return false
      }
    },
  })
  return { runs, spans, canInsert }
}

function opening(kind, color) {
  return color === "yellow" ? "<mark>" : `<${kind} data-color="${color}">`
}

export function colorTransaction(state, kind, color) {
  if (!palette.has(kind) || (color !== "" && !palette.get(kind).includes(color))) return null
  const range = state.selection.main
  const tree = ensureSyntaxTree(state, range.to, 100)
  if (!tree) return null
  const { runs, spans, canInsert } = colorRanges(state, tree, kind, range)
  const close = `</${kind}>`
  const open = color ? opening(kind, color) : ""
  if (range.empty) {
    const span = spans.find(({ open, close }) => open.to <= range.from && range.to <= close.from)
    if (span) {
      if (span.color === color) return null
      return {
        changes: [
          { from: span.open.from, to: span.open.to, insert: open },
          { from: span.close.from, to: span.close.to, insert: color ? close : "" },
        ],
        selection: EditorSelection.cursor(range.from - span.open.to + span.open.from + open.length),
      }
    }
    if (!color || !canInsert) return null
    return {
      changes: { from: range.from, insert: open + close },
      selection: EditorSelection.cursor(range.from + open.length),
    }
  }

  const affected = spans.filter(({ open, close }) => open.to < range.to && close.from > range.from)
  if (!affected.length && !color) return null
  const partial = affected.filter(({ open, close }) => open.to < range.from || close.from > range.to)
  const edits = []
  for (const { open, close } of affected) {
    edits.push({ from: open.from, to: open.to }, { from: close.from, to: close.to })
  }
  function wrap(from, to, shade, preserve = false) {
    if (!shade || from >= to) return
    if (!preserve) {
      const text = state.sliceDoc(from, to)
      from += text.length - text.trimStart().length
      to -= text.length - text.trimEnd().length
      if (from >= to) return
    }
    edits.push({ from, insert: opening(kind, shade) }, { from: to, insert: close })
  }
  for (const { from, to } of runs) {
    const previous = partial.find(span => span.open.to <= from && to <= span.close.from)
    if (previous) wrap(from, Math.min(to, range.from), previous.color, true)
    wrap(Math.max(from, range.from), Math.min(to, range.to), color)
    if (previous) wrap(Math.max(from, range.to), to, previous.color, true)
  }
  if (!edits.length) return null
  const changes = state.changes(edits)
  const start = changes.mapPos(range.from, 1)
  const end = changes.mapPos(range.to, -1)
  const selection = range.anchor < range.head ? EditorSelection.range(start, end) : EditorSelection.range(end, start)
  return { changes, selection }
}
