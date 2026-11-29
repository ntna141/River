import Defuddle from "defuddle/full";

const landmarks = {
  main: "AXLandmarkMain", navigation: "AXLandmarkNavigation", banner: "AXLandmarkBanner", contentinfo: "AXLandmarkContentInfo",
  complementary: "AXLandmarkComplementary", search: "AXLandmarkSearch", form: "AXLandmarkForm", region: "AXLandmarkRegion",
  article: "AXDocumentArticle", dialog: "AXApplicationDialog", alertdialog: "AXApplicationDialog", group: "AXApplicationGroup",
  status: "AXApplicationStatus",
};
const controlRoles = new Set([
  "button", "tab", "menuitem", "menuitemcheckbox", "menuitemradio", "checkbox", "radio", "switch", "combobox", "textbox",
  "searchbox", "slider", "spinbutton", "option", "tablist", "scrollbar",
]);
const controlTags = new Set(["BUTTON", "INPUT", "SELECT", "TEXTAREA", "SUMMARY", "METER", "PROGRESS"]);
const unread = new Set(["SCRIPT", "STYLE", "NOSCRIPT", "TEMPLATE", "HEAD", "IFRAME", "OBJECT", "EMBED", "CANVAS", "VIDEO", "AUDIO", "HR", "BR"]);
const sectioning = "article, aside, main, nav, section";
const nodeLimit = 60000;

function frame(box) {
  return [box.x, box.y, box.width, box.height];
}

function labelled(element) {
  return element.hasAttribute("aria-label") || element.hasAttribute("aria-labelledby");
}

function isDataTable(table) {
  if (table.querySelector(":scope > caption, :scope > thead, :scope > tfoot, :scope > colgroup, :scope > col, th")) return true;
  if (table.hasAttribute("summary") || table.hasAttribute("rules")) return true;
  const rows = [...table.rows];
  const cells = rows.flatMap((row) => [...row.cells]);
  if (cells.length <= 1) return false;
  if (rows.length >= 20) return true;
  const surface = getComputedStyle(table).backgroundColor;
  let bordered = 0;
  let coloured = 0;
  for (const cell of cells) {
    const style = getComputedStyle(cell);
    if (parseFloat(style.borderTopWidth) > 0 && parseFloat(style.borderLeftWidth) > 0) bordered += 1;
    if (style.backgroundColor !== surface && style.backgroundColor !== "rgba(0, 0, 0, 0)") coloured += 1;
  }
  return bordered * 2 >= cells.length || coloured * 2 >= cells.length;
}

function kind(element, inDataTable) {
  const role = (element.getAttribute("role") ?? "").trim().split(/\s+/)[0];
  const tag = element.tagName;
  if (role === "presentation" || role === "none") return {};
  if (role === "heading" || /^H[1-6]$/.test(tag)) return { role: "AXHeading" };
  if (role === "link" || (tag === "A" && element.hasAttribute("href"))) return { role: "AXLink" };
  if (role === "img" || role === "image" || tag === "IMG" || tag === "svg") {
    const text = element.getAttribute("aria-label") ?? element.getAttribute("alt") ?? element.querySelector?.(":scope > title")?.textContent ?? "";
    const named = text.trim() !== "" || (tag === "IMG" && !element.hasAttribute("alt"));
    return named ? { role: "AXImage", text, leaf: true } : { skip: true };
  }
  if (controlRoles.has(role) || controlTags.has(tag)) return { role: tag === "INPUT" || tag === "TEXTAREA" ? "AXTextField" : "AXButton", leaf: true };
  if (landmarks[role]) return { role: "AXGroup", subrole: landmarks[role] };
  if (role === "list" || role === "listbox") return { role: "AXList", subrole: role === "list" ? "AXContentList" : undefined };
  if (role === "listitem") return { role: "AXGroup" };
  if (role === "table" || role === "grid") return { role: "AXTable", table: true };
  if (role === "row") return { role: "AXRow" };
  if (["cell", "gridcell", "columnheader", "rowheader"].includes(role)) return { role: "AXCell" };
  switch (tag) {
    case "MAIN": return { role: "AXGroup", subrole: "AXLandmarkMain" };
    case "NAV": return { role: "AXGroup", subrole: "AXLandmarkNavigation" };
    case "ASIDE": return { role: "AXGroup", subrole: "AXLandmarkComplementary" };
    case "SEARCH": return { role: "AXGroup", subrole: "AXLandmarkSearch" };
    case "ARTICLE": return { role: "AXGroup", subrole: "AXDocumentArticle" };
    case "DIALOG": return { role: "AXGroup", subrole: "AXApplicationDialog" };
    case "HEADER": return { role: "AXGroup", subrole: element.closest(sectioning) ? "AXSectionHeader" : "AXLandmarkBanner" };
    case "FOOTER": return { role: "AXGroup", subrole: element.closest(sectioning) ? "AXSectionFooter" : "AXLandmarkContentInfo" };
    case "SECTION": return { role: "AXGroup", subrole: labelled(element) ? "AXLandmarkRegion" : undefined };
    case "FORM": return { role: "AXGroup", subrole: labelled(element) ? "AXLandmarkForm" : undefined };
    case "BLOCKQUOTE": case "FIELDSET": case "DETAILS": return { role: "AXGroup" };
    case "UL": case "OL": case "MENU": return { role: "AXList", subrole: "AXContentList" };
    case "DL": return { role: "AXList", subrole: "AXDefinitionList" };
    case "DT": return { role: "AXGroup", subrole: "AXTerm" };
    case "DD": return { role: "AXGroup", subrole: "AXDefinition" };
    case "LI": return { role: "AXGroup", marker: getComputedStyle(element).listStyleType !== "none" };
    case "FIGURE": case "FIGCAPTION": return { role: "AXGroup" };
    case "TABLE": return isDataTable(element) ? { role: "AXTable", table: true } : { role: "AXGroup", table: false };
    case "THEAD": case "TBODY": case "TFOOT": return {};
    case "TR": return { role: inDataTable ? "AXRow" : "AXGroup" };
    case "TD": case "TH": return { role: inDataTable ? "AXCell" : "AXGroup" };
    default: return { generic: true };
  }
}

function isReferenced(element) {
  return element.id !== "" || element.hasAttribute("title") || element.hasAttribute("lang") || element.hasAttribute("tabindex")
    || element.getAttributeNames().some((name) => name.startsWith("aria-"));
}

function generated(element, which) {
  const found = getComputedStyle(element, which).content.match(/^"((?:[^"\\]|\\.)*)"(?:\s*\/\s*"((?:[^"\\]|\\.)*)")?$/);
  const text = (found?.[2] ?? found?.[1] ?? "").replaceAll('\\"', '"');
  return text.trim() === "" ? [] : [{ role: "AXStaticText", text }];
}

function read() {
  let count = 0;
  const range = document.createRange();
  const nothing = { nodes: [], inline: true };

  function children(parent, inDataTable) {
    const shadow = parent instanceof HTMLElement ? globalThis.chrome?.dom?.openOrClosedShadowRoot?.(parent) ?? parent.shadowRoot : null;
    const nodes = parent.tagName === "SLOT" ? parent.assignedNodes({ flatten: true }) : (shadow ?? parent).childNodes;
    const made = parent.nodeType === Node.ELEMENT_NODE && !shadow && parent.tagName !== "SLOT";
    const out = made ? generated(parent, "::before") : [];
    let inline = true;
    for (const node of nodes) {
      if (count >= nodeLimit) break;
      if (node.nodeType === Node.TEXT_NODE) {
        if (node.data.trim() === "") continue;
        const holder = node.parentElement?.getBoundingClientRect();
        range.selectNodeContents(node);
        count += 1;
        out.push({
          role: "AXStaticText", text: node.data,
          frame: frame(holder && (holder.width <= 1 || holder.height <= 1) ? holder : range.getBoundingClientRect()),
        });
      } else if (node.nodeType === Node.ELEMENT_NODE) {
        const made = element(node, inDataTable);
        out.push(...made.nodes);
        inline &&= made.nodes.length === 0 || made.inline;
      }
    }
    if (made) out.push(...generated(parent, "::after"));
    return { nodes: out, inline };
  }

  function element(node, inDataTable) {
    if (unread.has(node.tagName) || node.getAttribute("aria-hidden") === "true") return nothing;
    const display = getComputedStyle(node).display;
    if (display !== "contents" && !node.checkVisibility({ visibilityProperty: true })) return nothing;
    const found = kind(node, inDataTable);
    if (found.skip) return nothing;
    const inline = display.startsWith("inline");
    const inside = found.leaf ? nothing : children(node, found.table ?? inDataTable);
    if (display === "contents" && !found.role) return inside;
    const referenced = found.generic && isReferenced(node);
    const group = referenced || (found.generic && !inline && inside.nodes.length > 0 && inside.inline);
    if (!found.role && !group) return { nodes: inside.nodes, inline };
    if (!found.leaf && !found.subrole && found.role === "AXGroup" && inside.nodes.length === 0) return nothing;
    count += 1;
    const made = { role: found.role ?? "AXGroup", children: inside.nodes, frame: frame(node.getBoundingClientRect()) };
    if (found.subrole) made.subrole = found.subrole;
    if (found.text !== undefined) made.text = found.text;
    if (referenced && inside.nodes.length === 0) made.subrole = "AXEmptyGroup";
    if (found.marker) made.children.unshift({ role: "AXListMarker" });
    return { nodes: [made], inline };
  }

  return { role: "AXWebArea", children: children(document.body, false).nodes };
}

globalThis.riverPage = () => {
  const root = read();
  const article = new Defuddle(document, { markdown: true, url: location.href }).parse();
  const images = [...new Set([...article.content.matchAll(/!\[[^\]]*\]\((\S+?)(?:\s+"[^"]*")?\)/g)].map((match) => match[1]))]
    .filter((url) => /^https?:/.test(url));
  return {
    url: location.href, title: document.title, view: [0, 0, innerWidth, innerHeight], root,
    markdown: article.content, author: article.author, published: article.published, site: article.site, images,
  };
};
