import { EditorSelection, EditorState, Facet } from "@codemirror/state"
import { Decoration, EditorView } from "@codemirror/view"
import { markdown } from "@codemirror/lang-markdown"

export const joinsTitle = Facet.define({ combine: (values) => values.includes(true) })

export const join = (title, body) => (body ? `${title}\n${body}` : title)

export function split(doc) {
  return { title: doc.line(1).text, body: doc.lines > 1 ? doc.sliceString(doc.line(2).from) : "" }
}

export function bodyStart(state) {
  if (!state.facet(joinsTitle)) return 0
  return state.doc.lines > 1 ? state.doc.line(2).from : state.doc.length + 1
}

export const isInTitle = (state, pos) => pos < bodyStart(state)

const ownLine = (state) => ({
  changes: { from: state.doc.length, insert: "\n" },
  selection: EditorSelection.cursor(state.doc.length + 1),
  userEvent: "input",
})

export function leaveTitle(state) {
  if (!isInTitle(state, state.selection.main.to)) return null
  if (state.doc.lines === 1) return ownLine(state)
  return { selection: EditorSelection.cursor(bodyStart(state)), userEvent: "select" }
}

export function moveToBody(state) {
  const start = bodyStart(state)
  const { main } = state.selection
  if (main.from >= start) return null
  if (state.doc.lines === 1) return ownLine(state)
  if (main.to < start) return { selection: EditorSelection.cursor(state.doc.length), userEvent: "select" }
  return {
    selection: EditorSelection.range(Math.max(main.anchor, start), Math.max(main.head, start)),
    userEvent: "select",
  }
}

const keepApart = EditorState.transactionFilter.of((tr) => {
  const { doc, selection } = tr.startState
  if (!tr.docChanged || !tr.isUserEvent("delete") || !selection.main.empty || doc.lines === 1) return tr
  const end = doc.line(1).to
  let joins = false
  tr.changes.iterChanges((from, to) => {
    joins ||= from <= end && to > end && doc.lineAt(to).to > to
  })
  if (!joins) return tr
  return selection.main.head > end ? { selection: EditorSelection.cursor(end), scrollIntoView: true } : []
})

const plain = Decoration.line({ class: "cm-title" })
const untitled = Decoration.line({ class: "cm-title cm-untitled" })

export const heading = [
  joinsTitle.of(true),
  keepApart,
  EditorView.decorations.compute(["doc"], ({ doc }) => Decoration.set((doc.line(1).length ? plain : untitled).range(0))),
]

const titleSyntax = {
  defineNodes: [{ name: "NoteTitle", block: true }],
  parseBlock: [{
    name: "NoteTitle",
    before: "LinkReference",
    parse(cx, line) {
      if (cx.lineStart !== 0) return false
      cx.addElement(cx.elt("NoteTitle", 0, line.text.length))
      cx.nextLine()
      return true
    },
  }],
}

export function titledMarkdown(config) {
  const support = markdown({ ...config, extensions: [...config.extensions, titleSyntax] })
  const { parser } = support.language
  const { createParse } = parser
  parser.createParse = (input, fragments, ranges) => {
    const isMoved = fragments.some(({ from, offset }) => from === 0 && offset !== 0)
    return createParse.call(parser, input, isMoved ? [] : fragments, ranges)
  }
  return support
}
