import { EditorSelection } from "@codemirror/state"
import { EditorView } from "@codemirror/view"
import { ensureSyntaxTree, syntaxTree } from "@codemirror/language"
import { isInTitle } from "./heading.js"

const straight = new Map([["—", "-"], ["–", "-"], ["“", '"'], ["”", '"'], ["„", '"'], ["‘", "'"], ["’", "'"], ["‚", "'"]])
const blocks = /^(FencedCode|CodeBlock|BlockMath)$/
const inline = /^(InlineCode|InlineMath)$/
const ruleLine = /^([ \t>]*)([-—–]+)$/
const tableRule = /^[ \t>:|—–-]*\|[ \t>:|—–-]*$/
const openFormula = /(?:^|[^\w$\\])\$(?![\s\d$])[^$]*$/
const keyLasts = 500

const dashes = (text) => text.replace(/—/g, "--").replace(/–/g, "-")

function isLiteral(state, pos) {
  let found = false
  const tree = ensureSyntaxTree(state, pos, 100) ?? syntaxTree(state)
  tree.iterate({
    from: pos, to: pos,
    enter({ name, from, to }) {
      found ||= blocks.test(name) || (inline.test(name) && from < pos && pos < to)
      return !found
    },
  })
  if (found) return true
  const line = state.doc.lineAt(pos)
  const before = line.text.slice(0, pos - line.from)
  return before.split("`").length % 2 === 0 || openFormula.test(before)
}

export function straighten(state, from, to, text, key) {
  const isDash = key === "-" && (text === "-" || straight.get(text) === "-")
  if (!isDash && (text === key || straight.get(text) !== key)) return null
  if (isInTitle(state, from)) return null
  const change = (start, insert) => ({
    changes: { from: start, to, insert },
    selection: EditorSelection.cursor(start + insert.length),
    scrollIntoView: true,
    userEvent: "input.type",
  })
  if (text !== key && isLiteral(state, from)) return change(from, isDash ? dashes(text) : key)
  if (!isDash) return null
  const line = state.doc.lineAt(from)
  const before = line.text.slice(0, from - line.from) + text
  const after = to < line.to ? line.text.slice(to - line.from) : ""
  if (tableRule.test(before + after)) return text === key ? null : change(from, dashes(text))
  const rule = after.trim() ? null : ruleLine.exec(before)
  const typed = rule && dashes(rule[2])
  if (!rule || typed.length < 3 || typed === rule[2]) return null
  return change(line.from + rule[1].length, typed)
}

export function plainPunctuation() {
  let key = null
  let pressedAt = 0
  return [
    EditorView.domEventObservers({
      keydown(event) {
        key = event.key
        pressedAt = performance.now()
      },
    }),
    EditorView.inputHandler.of((view, from, to, text) => {
      if (performance.now() - pressedAt > keyLasts) return false
      const spec = straighten(view.state, from, to, text, key)
      if (spec) view.dispatch(spec)
      return Boolean(spec)
    }),
  ]
}
