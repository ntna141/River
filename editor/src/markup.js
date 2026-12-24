export const inlineTags = new Set([
  "sup", "sub", "i", "em", "b", "strong", "u", "s", "del", "ins",
  "mark", "kbd", "small", "code", "q", "cite", "abbr", "var", "span",
])

export const palette = new Map([
  ["mark", ["yellow", "green", "blue", "purple", "pink"]],
  ["span", ["orange", "green", "blue", "purple", "red"]],
])

const tagPattern = /^<(\/?)([a-zA-Z][a-zA-Z0-9]*)(?=[\s/>])[^>]*?(\/?)>$/

export function readTag(text) {
  const match = tagPattern.exec(text)
  if (!match) return null
  const name = match[2].toLowerCase()
  if (name !== "a" && !inlineTags.has(name)) return null
  const tag = { name, closes: match[1] === "/", empty: match[3] === "/" }
  if (palette.has(name)) {
    const color = /^<\w+\s+data-color=(["'])([a-z]+)\1\s*>$/i.exec(text)?.[2]?.toLowerCase()
    if (palette.get(name).includes(color)) tag.color = color
  }
  return tag
}

export function closeTag(open, name, block) {
  for (let at = open.length - 1; at >= 0; at--) {
    if (open[at].name === name && open[at].block === block) {
      const start = open[at]
      open.length = at
      return start
    }
  }
  return null
}

export function picturesToPaste(files, words) {
  const text = words.trim()
  if (text && !/^[a-z][a-z0-9+.-]*:\S+$/i.test(text)) return []
  return files.filter((file) => file.type.startsWith("image/") && file.type !== "image/svg+xml")
}

export function pastedLines(lines, before) {
  return `${before.trim() ? "\n" : ""}${lines.join("\n")}\n`
}

export function mapPaste(place, changes) {
  let isEdited = false
  changes.iterChanges((from, to) => { isEdited ||= from < place.to && to > place.from })
  if (isEdited || place.from === place.to) {
    const at = changes.mapPos(place.to, isEdited ? 1 : -1)
    return { ...place, from: at, to: at }
  }
  return { ...place, from: changes.mapPos(place.from, 1), to: changes.mapPos(place.to, -1) }
}

export function drawingSize(source) {
  const open = source.slice(0, source.indexOf(">"))
  const width = /\swidth="([\d.]+)(?:px)?"/.exec(open)
  const height = /\sheight="([\d.]+)(?:px)?"/.exec(open)
  const box = /\sviewBox="\s*[-\d.]+[\s,]+[-\d.]+[\s,]+([\d.]+)[\s,]+([\d.]+)/.exec(open)
  const size = width && height ? [parseFloat(width[1]), parseFloat(height[1])] : box ? [parseFloat(box[1]), parseFloat(box[2])] : null
  return size && size[0] > 0 && size[1] > 0 ? size : null
}

function splitTableRow(line, lineStart) {
  let start = 0
  let end = line.length
  while (start < end && (line[start] === " " || line[start] === "\t")) start += 1
  while (end > start && (line[end - 1] === " " || line[end - 1] === "\t")) end -= 1
  if (start < end && line[start] === "|") start += 1
  if (end > start && line[end - 1] === "|") {
    let slashes = 0
    for (let at = end - 2; at >= start && line[at] === "\\"; at -= 1) slashes += 1
    if (slashes % 2 === 0) end -= 1
  }
  const cells = []
  let cellStart = start
  let escaped = false
  const push = (cellEnd) => {
    let left = cellStart
    let right = cellEnd
    while (left < right && (line[left] === " " || line[left] === "\t")) left += 1
    while (right > left && (line[right - 1] === " " || line[right - 1] === "\t")) right -= 1
    cells.push({ text: line.slice(left, right).replace(/\\\|/g, "|"), offset: lineStart + left })
  }
  for (let at = start; at < end; at += 1) {
    const ch = line[at]
    if (escaped) {
      escaped = false
    } else if (ch === "\\") {
      escaped = true
    } else if (ch === "|") {
      push(at)
      cellStart = at + 1
    }
  }
  push(end)
  return cells
}

export function parseTable(source) {
  const rawLines = source.split("\n")
  if (rawLines.length < 2) return null
  const lines = []
  let offset = 0
  for (const text of rawLines) {
    lines.push({ text, offset })
    offset += text.length + 1
  }
  const headers = splitTableRow(lines[0].text, lines[0].offset)
  const delimiters = splitTableRow(lines[1].text, lines[1].offset)
  if (!headers.length || delimiters.length !== headers.length) return null
  const alignments = []
  for (const cell of delimiters) {
    if (!/^:?-+:?$/.test(cell.text)) return null
    const left = cell.text.startsWith(":")
    const right = cell.text.endsWith(":")
    alignments.push(left && right ? "center" : right ? "right" : left ? "left" : null)
  }
  const rows = []
  for (let index = 2; index < lines.length; index += 1) {
    const line = lines[index]
    if (!line.text.trim()) continue
    const cells = splitTableRow(line.text, line.offset).slice(0, headers.length)
    while (cells.length < headers.length) cells.push({ text: "", offset: line.offset + line.text.length })
    rows.push(cells)
  }
  return { headers, alignments, rows }
}

export function addTableRow(source) {
  const table = parseTable(source)
  if (!table) return null
  const cols = table.headers.length
  const outer = source.trimStart().startsWith("|")
  const row = outer
    ? `| ${Array(cols).fill("").join(" | ")} |`
    : Array(cols).fill(" ").join("|")
  const cursorOffset = source.length + 1 + (outer ? 2 : 0)
  return { text: `${source}\n${row}`, cursorOffset }
}

export function addTableColumn(source) {
  const table = parseTable(source)
  if (!table) return null
  const lines = source.split("\n")
  const outer = source.trimStart().startsWith("|")
  let cursorOffset = 0
  const next = lines.map((line, index) => {
    const trimmed = line.trimEnd()
    if (!trimmed) return line
    const cell = index === 1 ? "---" : (!outer && index === 0 ? "Col" : " ")
    if (outer) {
      const base = trimmed.endsWith("|") ? trimmed : `${trimmed} |`
      if (index === 0) cursorOffset = base.length + 1
      return `${base} ${cell} |`
    }
    if (index === 0) cursorOffset = trimmed.length + 3
    return `${trimmed} | ${cell}`
  })
  return { text: next.join("\n"), cursorOffset }
}

export function hiddenToEnd(decorations, pos, lineFrom, lineTo, isHidden) {
  if (pos <= lineFrom || pos >= lineTo) return false
  const spans = []
  decorations.between(pos, lineTo, (from, to, value) => {
    if (isHidden(value) && to > pos && from < lineTo) spans.push([from, to])
  })
  spans.sort((a, b) => a[0] - b[0] || a[1] - b[1])
  let covered = pos
  for (const [from, to] of spans) {
    if (from > covered) return false
    if (to > covered) covered = to
  }
  return covered >= lineTo
}
