export const inlineTags = new Set([
  "sup", "sub", "i", "em", "b", "strong", "u", "s", "del", "ins",
  "mark", "kbd", "small", "code", "q", "cite", "abbr", "var", "span",
])

const tagPattern = /^<(\/?)([a-zA-Z][a-zA-Z0-9]*)(?=[\s/>])[^>]*?(\/?)>$/

export function readTag(text) {
  const match = tagPattern.exec(text)
  if (!match) return null
  const name = match[2].toLowerCase()
  if (name !== "a" && !inlineTags.has(name)) return null
  return { name, closes: match[1] === "/", empty: match[3] === "/" }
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

export function drawingSize(source) {
  const open = source.slice(0, source.indexOf(">"))
  const width = /\swidth="([\d.]+)(?:px)?"/.exec(open)
  const height = /\sheight="([\d.]+)(?:px)?"/.exec(open)
  const box = /\sviewBox="\s*[-\d.]+[\s,]+[-\d.]+[\s,]+([\d.]+)[\s,]+([\d.]+)/.exec(open)
  const size = width && height ? [parseFloat(width[1]), parseFloat(height[1])] : box ? [parseFloat(box[1]), parseFloat(box[2])] : null
  return size && size[0] > 0 && size[1] > 0 ? size : null
}
