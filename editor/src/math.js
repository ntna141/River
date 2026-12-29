import { tags as t } from "@lezer/highlight"

const dollar = 36
const isSpace = (code) => code === 32 || code === 9 || code === 10

export const mathSyntax = {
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
