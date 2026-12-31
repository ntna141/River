const skipped = new Set(["script", "style", "head", "title", "meta", "link", "template", "noscript", "svg", "img", "button", "select", "textarea"])
const paragraphs = new Set(["p", "article", "section", "header", "footer", "main", "aside", "figure", "figcaption", "dl", "details", "address"])
const lines = new Set(["div", "dt", "dd", "summary", "tr", "caption"])
const indent = "    "

const isText = (node) => node.nodeType === 3
const isElement = (node) => node.nodeType === 1
const children = (node) => [...node.childNodes]
const attribute = (node, name) => node.getAttribute(name) ?? ""

function styleOf(node, name) {
  return new RegExp(`(?:^|;)\\s*${name}\\s*:\\s*([^;]+)`, "i").exec(attribute(node, "style"))?.[1].trim().toLowerCase() ?? ""
}

function marksOf(node) {
  const name = node.localName
  const weight = styleOf(node, "font-weight")
  const slant = styleOf(node, "font-style")
  const isBold = weight ? weight === "bold" || weight === "bolder" || Number(weight) >= 600 : name === "b" || name === "strong"
  const isItalic = slant ? slant === "italic" || slant === "oblique" : name === "i" || name === "em"
  return [
    isBold && "**",
    isItalic && "*",
    (name === "s" || name === "del" || name === "strike") && "~~",
  ].filter(Boolean)
}

const escaped = (text) => text.replace(/[\\*`]/g, "\\$&")

function surround(text, mark) {
  const inner = text.trim()
  if (!inner || inner.includes("\n")) return text
  if (inner.startsWith(mark) && inner.endsWith(mark)) return text
  const start = text.indexOf(inner)
  return text.slice(0, start) + mark + inner + mark + text.slice(start + inner.length)
}

function codeSpan(text) {
  const inner = text.replace(/\s+/g, " ").trim()
  if (!inner) return ""
  return inner.includes("`") ? `\`\` ${inner} \`\`` : `\`${inner}\``
}

export function readHTML(root) {
  let isRich = false

  function inline(node) {
    if (isText(node)) return escaped(node.data.replace(/[ \t\r\n\f]+/g, " "))
    if (!isElement(node) || skipped.has(node.localName)) return ""
    if (node.localName === "br") return "\n"
    if (node.localName === "code" || node.localName === "kbd" || node.localName === "samp") {
      isRich = true
      return codeSpan(node.textContent)
    }
    let text = children(node).map(inline).join("")
    if (!text.trim()) return text
    for (const mark of marksOf(node)) {
      isRich = true
      text = surround(text, mark)
    }
    if (node.localName === "a") {
      const address = attribute(node, "href").trim()
      const label = text.trim()
      if (/^(https?|mailto):/i.test(address) && label && !label.includes("\n") && node.textContent.trim() !== address) {
        isRich = true
        const at = text.indexOf(label)
        const target = address.replace(/[()\s]/g, encodeURIComponent).replace(/\(/g, "%28").replace(/\)/g, "%29")
        return `${text.slice(0, at)}[${label.replace(/[[\]]/g, "\\$&")}](${target})${text.slice(at + label.length)}`
      }
    }
    return text
  }

  function table(node) {
    const rows = []
    const collect = (parent) => {
      for (const child of children(parent).filter(isElement)) {
        if (child.localName === "tr") {
          rows.push(children(child).filter((cell) => isElement(cell) && (cell.localName === "td" || cell.localName === "th")))
        } else if (["thead", "tbody", "tfoot"].includes(child.localName)) {
          collect(child)
        }
      }
    }
    collect(node)
    const filled = rows.filter((row) => row.length)
    const width = Math.max(0, ...filled.map((row) => row.length))
    if (width < 2 || filled.length < 2) return null
    isRich = true
    const read = (row) => {
      const cells = row.map((cell) => children(cell).map(inline).join("").replace(/\s+/g, " ").trim().replace(/\|/g, "\\|"))
      while (cells.length < width) cells.push("")
      return `| ${cells.join(" | ")} |`
    }
    return [read(filled[0]), `|${" --- |".repeat(width)}`, ...filled.slice(1).map(read)].join("\n")
  }

  function list(node, depth) {
    const isOrdered = node.localName === "ol"
    let number = Number.parseInt(attribute(node, "start"), 10) || 1
    const out = []
    for (const child of children(node).filter(isElement)) {
      if (child.localName === "ul" || child.localName === "ol") {
        out.push(...list(child, depth + 1))
        continue
      }
      if (child.localName !== "li") continue
      const box = findBox(child)
      const mark = box ? `- [${box.getAttribute("checked") === null ? " " : "x"}] ` : isOrdered ? `${number++}. ` : "- "
      const nested = []
      const own = []
      for (const part of children(child)) {
        if (isElement(part) && (part.localName === "ul" || part.localName === "ol")) nested.push(...list(part, depth + 1))
        else own.push(part)
      }
      const text = blocks(own).map((block) => block.text).join("\n").trim().replace(/\s*\n\s*/g, " ")
      out.push(indent.repeat(depth) + mark + text, ...nested)
    }
    return out
  }

  function findBox(item) {
    for (const child of children(item).filter(isElement)) {
      if (child.localName === "input" && attribute(child, "type").toLowerCase() === "checkbox") return child
      if (["label", "p", "span", "div"].includes(child.localName)) {
        const found = findBox(child)
        if (found) return found
      }
    }
    return null
  }

  function blocks(nodes) {
    const out = []
    let run = ""
    const end = (gap = false) => {
      const text = run.split("\n").map((line) => line.trim()).join("\n").replace(/^\n+|\n+$/g, "")
      if (text) out.push({ text, gap })
      run = ""
    }
    const add = (text) => {
      end()
      if (text) out.push({ text, gap: true })
    }
    for (const node of nodes) {
      if (!isElement(node)) {
        if (isText(node)) run += inline(node)
        continue
      }
      const name = node.localName
      if (skipped.has(name)) continue
      if (/^h[1-6]$/.test(name)) {
        const text = children(node).map(inline).join("").replace(/\s+/g, " ").trim().replace(/^\*\*(.*)\*\*$/, "$1")
        if (text) isRich = true
        add(text && `${"#".repeat(Number(name[1]))} ${text}`)
      } else if (name === "ul" || name === "ol") {
        const items = list(node, 0)
        if (items.length) isRich = true
        add(items.join("\n"))
      } else if (name === "blockquote") {
        const text = join(blocks(children(node)))
        if (text) isRich = true
        add(text && text.split("\n").map((line) => (line ? `> ${line}` : ">")).join("\n"))
      } else if (name === "pre") {
        const text = node.textContent.replace(/\n$/, "")
        if (text) isRich = true
        const fence = "`".repeat(Math.max(3, ...(text.match(/`+/g) ?? []).map((ticks) => ticks.length + 1)))
        add(text && `${fence}\n${text}\n${fence}`)
      } else if (name === "hr") {
        isRich = true
        add("---")
      } else if (name === "table") {
        const text = table(node)
        if (text) {
          add(text)
        } else {
          end()
          out.push(...blocks(children(node)))
        }
      } else if (paragraphs.has(name)) {
        end()
        const inner = blocks(children(node))
        if (inner.length) inner[inner.length - 1].gap = true
        if (out.length && inner.length) out[out.length - 1].gap = true
        out.push(...inner)
      } else if (lines.has(name) || holdsBlocks(node)) {
        end()
        out.push(...blocks(children(node)))
      } else {
        run += inline(node)
      }
    }
    end()
    return out
  }

  function holdsBlocks(node) {
    return children(node).some((child) => isElement(child) && (
      paragraphs.has(child.localName) || lines.has(child.localName) || /^(h[1-6]|ul|ol|blockquote|pre|hr|table)$/.test(child.localName) ||
      holdsBlocks(child)
    ))
  }

  function join(parts) {
    return parts.map((part, index) => {
      const next = parts[index + 1]
      if (!next) return part.text
      return part.text + (part.gap || (next.gap && /^(#|>|\||`{3}|---|- |\d+\. )/.test(next.text)) ? "\n\n" : "\n")
    }).join("")
  }

  if (isPreformatted(root)) return null
  const text = join(blocks(children(root))).trim()
  return isRich && text ? text : null
}

function isPreformatted(root) {
  const first = children(root).filter((node) => isElement(node) && !skipped.has(node.localName))
  return first.length === 1 && first[0].localName === "div" && styleOf(first[0], "white-space").startsWith("pre")
}
