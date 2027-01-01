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

export function isMarkOpen(before, mark) {
  const text = before.replace(/^\s*(?:>\s?)*(?:[*+-]\s+)?/, "")
  let isOpen = false
  for (const [run] of text.matchAll(mark[0] === "*" ? /(?<!\\)\*+/g : mark === "~~" ? /~~/g : /`+/g)) {
    const isHeld = mark === "**" ? run.length >= 2 : mark === "*" ? run.length % 2 === 1 : run === mark
    if (isHeld) isOpen = !isOpen
  }
  return isOpen
}

export function closesMark(before, after, mark) {
  if (!isMarkOpen(before, mark)) return false
  const run = new RegExp(`^\\${mark[0]}*`).exec(after)[0].length
  return mark === "**" ? run >= 2 : mark === "*" ? run % 2 === 1 : run === mark.length
}

export function copiedPictures(text, known) {
  return [...known].filter(([name]) => pictureAddresses(name).some((address) => text.includes(`](${address})`)))
}

export function renamePictures(text, names) {
  const addresses = new Map(Object.entries(names).flatMap(([old, name]) => pictureAddresses(old).map((address) => [address, encodeURI(name)])))
  return text.replace(/\]\(([^()\s]+)\)/g, (whole, address) => (addresses.has(address) ? `](${addresses.get(address)})` : whole))
}

const pictureAddresses = (name) => [...new Set([name, encodeURI(name)])]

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

export function splitTableRow(line, lineStart) {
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
    cells.push({
      text: line.slice(left, right).replace(/\\\|/g, "|"), offset: lineStart + left,
      open: lineStart + cellStart, close: lineStart + cellEnd,
    })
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

export function firstWords(doc, start, isPicture) {
  const first = doc.lineAt(start)
  if (!isPicture(first.text)) return start
  let place = start
  for (let number = first.number + 1; number <= doc.lines; number++) {
    const line = doc.line(number)
    if (isPicture(line.text)) continue
    place = line.from
    if (line.text.trim()) break
  }
  return place
}
