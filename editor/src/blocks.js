import { EditorSelection } from "@codemirror/state"
import { ensureSyntaxTree, syntaxTree } from "@codemirror/language"
import { bodyStart, isInTitle } from "./heading.js"

const linePattern = /^((?:[ \t]*>[ \t]?)*)([ \t]*)(#{1,6}(?=[ \t]|$)[ \t]*|[-*+](?:[ \t]+\[[ xX]\](?=[ \t]|$)[ \t]*|[ \t]+|$)|\d{1,9}[.)](?=[ \t]|$)[ \t]*)?/
const rulePattern = /^[ \t]*([-*_])(?:[ \t]*\1){2,}[ \t]*$/
const slashPattern = /^[ \t]*\/([\p{L}\d]*)$/u

export const blockOptions = [
  { name: "title", label: "Title", hint: "#", mark: "# ", words: ["title", "h1"] },
  { name: "heading", label: "Heading", hint: "##", mark: "## ", words: ["heading", "h2"] },
  { name: "subhead", label: "Subhead", hint: "###", mark: "### ", words: ["subhead", "h3"] },
  { name: "list", label: "List", hint: "-", mark: "- ", words: ["list", "bullet"] },
  { name: "numbered", label: "Numbered", hint: "1.", mark: "1. ", words: ["numbered", "ordered", "list"] },
  { name: "checklist", label: "Checklist", hint: "- [ ]", mark: "- [ ] ", words: ["checklist", "todo", "task", "list"] },
  { name: "quote", label: "Quote", hint: ">", mark: "> ", words: ["quote"] },
  { name: "table", label: "Table", hint: "| |", words: ["table"] },
  { name: "code", label: "Code block", hint: "```", words: ["code"] },
  { name: "image", label: "Image", hint: "![]", words: ["image", "picture", "photo"] },
  { name: "divider", label: "Divider", hint: "---", words: ["divider", "rule", "line", "hr"] },
  { name: "formula", label: "Formula", hint: "$$", words: ["formula", "math", "equation"] },
]

export function matchingBlocks(query) {
  const typed = query.toLowerCase()
  const found = blockOptions.filter((option) => option.words.some((word) => word.startsWith(typed)))
  const isNamed = (option) => option.words[0].startsWith(typed)
  return [...found.filter(isNamed), ...found.filter((option) => !isNamed(option))]
}

function readLine(text) {
  const [, quote, indent, marker = ""] = linePattern.exec(text)
  const kind = !marker ? null
    : marker[0] === "#" ? marker.trimEnd()
    : /^\d/.test(marker) ? "1."
    : marker.includes("[") ? "- [ ]"
    : "-"
  return { quote, indent, marker, kind }
}

function literalBlocks(state, from, to) {
  const found = []
  const tree = ensureSyntaxTree(state, to, 100) ?? syntaxTree(state)
  tree.iterate({
    from, to,
    enter: (node) => {
      if (!/^(FencedCode|CodeBlock|HTMLBlock|BlockMath|Table)$/.test(node.name)) return
      found.push({ name: node.name, from: node.from, to: node.to, node: node.node })
      return false
    },
  })
  return found
}

export function markLines(state, mark) {
  const range = state.selection.main
  const first = state.doc.lineAt(range.from)
  let last = state.doc.lineAt(range.to)
  if (last.number > first.number && range.to === last.from) last = state.doc.line(last.number - 1)
  const literal = literalBlocks(state, first.from, last.to)
  const isIn = (line, names) => literal.some((block) => names.test(block.name) && block.from <= line.to && block.to >= line.from)
  let lines = []
  for (let number = first.number; number <= last.number; number++) {
    const line = state.doc.line(number)
    if (!rulePattern.test(line.text) && !isIn(line, /^(?!CodeBlock)/)) lines.push(line)
  }
  const filled = lines.filter((line) => line.text.trim())
  const wanted = mark.trimEnd()
  if (!filled.length) {
    lines = lines.slice(0, 1)
  } else if (wanted === ">") {
    lines = lines.filter((line) => line.from >= filled[0].from && line.to <= filled.at(-1).to)
  } else {
    lines = filled
  }
  if (!lines.length) return null

  const edits = []
  if (wanted === ">") {
    const isQuoted = (line) => /^[ \t]*>/.test(line.text)
    const removes = lines.every(isQuoted)
    for (const line of lines) {
      if (removes) {
        edits.push({ from: line.from, to: line.from + /^[ \t]*>[ \t]?/.exec(line.text)[0].length })
      } else if (!isQuoted(line)) {
        edits.push({ from: line.from, insert: "> " })
      }
    }
  } else {
    const read = lines.map((line) => ({ line, ...readLine(line.text) }))
    const removes = read.every((line) => line.kind === wanted)
    const counts = new Map()
    if (wanted === "1." && first.from > bodyStart(state)) {
      const above = readLine(state.doc.line(first.number - 1).text)
      if (above.kind === "1.") counts.set(above.indent.length, parseInt(above.marker, 10))
    }
    for (const { line, quote, indent, marker, kind } of read) {
      const start = line.from + quote.length
      const end = start + indent.length + marker.length
      const isFlat = wanted[0] === "#" || isIn(line, /^CodeBlock$/)
      const from = isFlat ? start : start + indent.length
      if (removes) {
        edits.push({ from: start + indent.length, to: end })
      } else if (wanted === "1.") {
        const depth = isFlat ? 0 : indent.length
        for (const other of counts.keys()) if (other > depth) counts.delete(other)
        const count = (counts.get(depth) ?? 0) + 1
        counts.set(depth, count)
        edits.push({ from, to: end, insert: `${count}. ` })
      } else if (kind !== wanted) {
        edits.push({ from, to: end, insert: mark })
      }
    }
  }
  const changes = state.changes(edits)
  return { changes, selection: EditorSelection.range(changes.mapPos(range.anchor, 1), changes.mapPos(range.head, 1)) }
}

function openEnding(state, { name, from, to, node }) {
  if (name === "FencedCode" && node.getChildren("CodeMark").length < 2) {
    return /(`{3,}|~{3,})/.exec(state.doc.lineAt(from).text)?.[1] ?? "```"
  }
  if (name === "BlockMath" && !/\$\$[ \t]*$/.test(state.sliceDoc(from + 2, to))) return "$$"
  return null
}

export function insertBlock(state, pos, text, { isTable = false, select } = {}) {
  const around = literalBlocks(state, pos, pos).find((block) => block.name !== "CodeBlock" && block.from <= pos && block.to >= pos)
  const line = state.doc.lineAt(around ? around.to : pos)
  const { quote, indent, marker } = readLine(line.text)
  const isEmpty = !around && quote.length + indent.length + marker.length === line.length && !rulePattern.test(line.text)
  const isBlank = (number) => !state.doc.line(number).text.trim()
  let before = isEmpty ? "" : "\n\n"
  if (isEmpty && line.from > bodyStart(state) && !isBlank(line.number - 1)) before = "\n"
  const ending = around && openEnding(state, around)
  if (ending) before = `\n${ending}\n\n`
  const isLast = line.number === state.doc.lines
  let after = ""
  if (isLast) after = isTable ? "\n\n" : "\n"
  else if (!isBlank(line.number + 1)) after = "\n"
  else if (isTable && line.number + 1 === state.doc.lines) after = "\n"
  const from = isEmpty ? line.from : line.to
  const start = from + before.length
  const [anchor, head] = select ?? [text.length + 1, text.length + 1]
  return {
    changes: { from, to: line.to, insert: before + text + after },
    selection: EditorSelection.range(start + anchor, start + head),
  }
}

function wrapInCode(state) {
  const { from, to, anchor, head } = state.selection.main
  const first = state.doc.lineAt(from)
  let last = state.doc.lineAt(to)
  if (last.number > first.number && to === last.from) last = state.doc.line(last.number - 1)
  const source = state.sliceDoc(first.from, last.to)
  if (!source.trim()) return null
  if (literalBlocks(state, first.from, last.to).some((block) => block.from < first.from || block.to > last.to)) return null
  const longest = Math.max(2, ...Array.from(source.matchAll(/`+/g), (run) => run[0].length))
  const fence = "`".repeat(longest + 1)
  const changes = state.changes([{ from: first.from, insert: `${fence}\n` }, { from: last.to, insert: `\n${fence}` }])
  const place = (pos) => Math.min(pos, last.to) + fence.length + 1
  return { changes, selection: EditorSelection.range(place(anchor), place(head)) }
}

export function blockChange(state, name) {
  const option = blockOptions.find((option) => option.name === name)
  if (!option) return null
  if (option.mark) return markLines(state, option.mark)
  const range = state.selection.main
  switch (name) {
    case "table":
      return insertBlock(state, range.to, "| Column 1 | Column 2 |\n| --- | --- |\n|  |  |", { isTable: true, select: [2, 10] })
    case "code":
      return (!range.empty && wrapInCode(state)) || insertBlock(state, range.to, "```\n\n```", { select: [4, 4] })
    case "divider":
      return insertBlock(state, range.to, "---")
    case "formula":
      return insertBlock(state, range.to, "$$\n\n$$", { select: [3, 3] })
    default:
      return null
  }
}

export function slashQuery(state, pos) {
  if (!state.selection.main.empty || isInTitle(state, pos)) return null
  const line = state.doc.lineAt(pos)
  const match = slashPattern.exec(line.text.slice(0, pos - line.from))
  if (!match || line.text.slice(pos - line.from).trim()) return null
  if (literalBlocks(state, pos, pos).some((block) => block.name !== "CodeBlock")) return null
  return { from: pos - match[1].length, line: line.from, query: match[1] }
}

export function slashChange(state, from, to, name) {
  const cut = state.update({ changes: { from, to }, selection: EditorSelection.cursor(from) })
  const change = blockChange(cut.state, name)
  if (!change) return { changes: cut.changes, selection: cut.state.selection }
  return { changes: cut.changes.compose(cut.state.changes(change.changes)), selection: change.selection }
}
