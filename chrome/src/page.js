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

function words(text) {
  return (text ?? "").replace(/\s+/g, " ").trim();
}

const genericTitles = new Set([
  "conversation", "your home timeline", "home", "untitled", "new tab", "document", "page", "post", "article",
  "search", "explore", "notifications", "messages", "login", "sign in", "log in",
]);
const titleSeparators = [" | ", " · ", " — ", " – ", " :: ", " / ", " - "];

function isSeen(element) {
  const box = element.getBoundingClientRect();
  return box.width > 0 && box.height > 0 && element.checkVisibility({ visibilityProperty: true });
}

function isHeadingSeen(element) {
  const box = element.getBoundingClientRect();
  if (box.width < 10 || box.height < 10 || !element.checkVisibility({ visibilityProperty: true })) return false;
  const style = getComputedStyle(element);
  if (parseFloat(style.opacity) === 0 || parseFloat(style.fontSize) < 10) return false;
  if (/^inset\(\s*50%/.test(style.clipPath ?? "")) return false;
  if (/^rect\(\s*0(?:px)?,\s*0(?:px)?,\s*0(?:px)?,\s*0(?:px)?\s*\)$/.test(style.clip ?? "")) return false;
  if (/^rect\(\s*1px,\s*1px,\s*1px,\s*1px\s*\)$/.test(style.clip ?? "")) return false;
  return !element.closest("nav, aside, footer, [role=navigation]");
}

function headingText(element) {
  const parts = [];
  function walk(node) {
    if (node.nodeType === Node.TEXT_NODE) {
      parts.push(node.data);
      return;
    }
    if (node.nodeType !== Node.ELEMENT_NODE) return;
    if (unread.has(node.tagName) || controlTags.has(node.tagName)) return;
    const role = (node.getAttribute("role") ?? "").trim().split(/\s+/)[0];
    if (controlRoles.has(role) || node.getAttribute("aria-hidden") === "true") return;
    for (const child of node.childNodes) walk(child);
  }
  walk(element);
  return words(parts.join(" "));
}

function isGenericTitle(title) {
  const normalized = words(title).toLowerCase();
  return normalized === "" || genericTitles.has(normalized);
}

function metaContent(selector) {
  return words(document.querySelector(selector)?.getAttribute("content") ?? "");
}

function jsonLdHeadline() {
  const wanted = new Set(["Article", "NewsArticle", "BlogPosting", "ScholarlyArticle", "TechArticle", "Report", "WebPage"]);
  function find(value) {
    if (!value || typeof value !== "object") return "";
    if (Array.isArray(value)) {
      for (const item of value) {
        const hit = find(item);
        if (hit) return hit;
      }
      return "";
    }
    const types = Array.isArray(value["@type"]) ? value["@type"] : value["@type"] ? [value["@type"]] : [];
    if (types.some((type) => wanted.has(type))) {
      const candidate = words(typeof value.headline === "string" ? value.headline : typeof value.name === "string" ? value.name : "");
      if (!isGenericTitle(candidate)) return candidate;
    }
    if (value["@graph"]) return find(value["@graph"]);
    return "";
  }
  for (const script of document.querySelectorAll('script[type="application/ld+json"]')) {
    try {
      const hit = find(JSON.parse(script.textContent ?? ""));
      if (hit) return hit;
    } catch {}
  }
  return "";
}

function cleanTitle(raw, siteName) {
  let value = words((raw ?? "").replace(/https?:\/\/\S+/g, ""));
  if (value === "") return "";
  const host = location.hostname.replace(/^www\./, "").toLowerCase();
  const hostStem = host.split(".")[0] ?? "";
  const site = words(siteName).toLowerCase();
  for (const separator of titleSeparators) {
    const at = value.lastIndexOf(separator);
    if (at <= 0) continue;
    const left = value.slice(0, at).trim();
    const right = value.slice(at + separator.length).trim();
    if (left === "" || right === "") continue;
    const rightLower = right.toLowerCase();
    const matchesSite = (site !== "" && rightLower === site) || rightLower === host || rightLower === hostStem;
    const rightWords = right.split(/\s+/).length;
    const maxSuffixWords = separator === " - " ? 2 : 4;
    if (matchesSite || (rightWords <= maxSuffixWords && (left.length >= right.length || rightWords <= 2))) {
      value = left;
      break;
    }
  }
  return value.trim();
}

function titleTokens(text) {
  return new Set(words(text).toLowerCase().split(/[^a-z0-9]+/).filter((token) => token.length >= 2));
}

function titlesAgree(a, b) {
  const lowerA = a.toLowerCase();
  const lowerB = b.toLowerCase();
  if (lowerA === lowerB) return true;
  if ((lowerA.includes(lowerB) || lowerB.includes(lowerA)) && Math.min(lowerA.length, lowerB.length) * 2 >= Math.max(lowerA.length, lowerB.length)) {
    return true;
  }
  const tokensA = titleTokens(a);
  const tokensB = titleTokens(b);
  const smaller = Math.min(tokensA.size, tokensB.size);
  if (smaller === 0) return false;
  let shared = 0;
  for (const token of tokensA) {
    if (tokensB.has(token)) shared += 1;
  }
  return shared * 2 >= smaller;
}

function mainHeading(headings, titles) {
  for (const title of titles) {
    const close = headings.filter(({ text }) => !isGenericTitle(text) && titlesAgree(title, text));
    if (close.length > 0) return close.reduce((best, next) => (next.text.length > best.text.length ? next : best));
  }
  if (titles.some((title) => !isGenericTitle(title))) return undefined;
  return headings.find(({ element, text }) => element.tagName === "H1" && !isGenericTitle(text));
}

function leadImage(heading) {
  const beside = heading.getBoundingClientRect();
  return [...document.querySelectorAll("img")].find((image) => {
    const box = image.getBoundingClientRect();
    return /^https?:/.test(image.currentSrc || image.src) && isSeen(image) && box.width >= 300 && box.height >= 150
      && !image.closest("nav, aside, footer, [role=navigation]")
      && box.bottom > beside.top - 200 && box.top < beside.bottom + 400;
  });
}

function wordCount(text) {
  const plain = (text ?? "")
    .replace(/!\[[^\]]*\]\([^)]*\)/g, " ")
    .replace(/\[([^\]]*)\]\([^)]*\)/g, "$1")
    .replace(/https?:\/\/\S+/g, " ")
    .trim();
  return plain === "" ? 0 : plain.split(/\s+/).length;
}

function article() {
  const stamp = `riverheading${Date.now()}x`;
  const headings = [...document.querySelectorAll("h1, h2")]
    .filter((heading) => isHeadingSeen(heading))
    .map((element, place) => ({ element, text: headingText(element), mark: `${stamp}${place}x`, marker: document.createElement("p") }))
    .filter(({ text }) => text !== "");
  const offStamp = `riveroff${Date.now()}x`;
  const offCandidates = [...document.querySelectorAll("p, li, h1, h2, h3, h4, h5, h6, pre, blockquote, figure, td")]
    .filter((element) => isSeen(element) && words(element.textContent) !== "" && !isOnScreen(element));
  const offSet = new Set(offCandidates);
  const offScreen = offCandidates
    .filter((element) => {
      for (let parent = element.parentElement; parent; parent = parent.parentElement) {
        if (offSet.has(parent)) return false;
      }
      return true;
    })
    .map((element, place) => ({
      element, mark: `${offStamp}${place}x`, words: wordCount(element.textContent), marker: document.createElement("span"),
    }));
  const videos = [...document.querySelectorAll("video[poster]")]
    .filter((video) => isSeen(video) && /^https?:/.test(video.poster));
  for (const heading of headings) {
    heading.marker.textContent = heading.mark;
    heading.element.after(heading.marker);
  }
  for (const item of offScreen) {
    item.marker.textContent = item.mark;
    item.element.prepend(item.marker);
  }
  const posters = videos.map((video) => {
    const poster = posterOf(video, document);
    video.after(poster);
    return poster;
  });
  let found;
  try {
    found = new Defuddle(document, { markdown: true, url: location.href }).parse();
  } finally {
    for (const heading of headings) heading.marker.remove();
    for (const item of offScreen) item.marker.remove();
    for (const poster of posters) poster.remove();
  }
  const offPattern = new RegExp(`${offStamp}\\d+x`, "g");
  found.content = found.content.replace(/<video\b[\s\S]*?<\/video>/gi, "").replace(/\n{3,}/g, "\n\n");
  found.title = (found.title ?? "").replace(offPattern, "");
  const siteName = metaContent('meta[property="og:site_name"]') || found.site || "";
  const rawTitles = [
    jsonLdHeadline(),
    metaContent('meta[name="citation_title"]'),
    cleanTitle(metaContent('meta[property="og:title"]'), siteName),
    cleanTitle(metaContent('meta[name="twitter:title"]'), siteName),
    cleanTitle(found.title, siteName),
    cleanTitle(document.title, siteName),
  ];
  const titles = [...new Set(rawTitles.filter((title) => title !== ""))];
  const heading = mainHeading(headings, titles);
  const at = heading ? found.content.indexOf(heading.mark) : -1;
  let body = (at < 0 ? found.content : found.content.slice(at + heading.mark.length))
    .replace(new RegExp(`\\n*${stamp}\\d+x\\n*`, "g"), "\n\n").trim();
  let offScreenWords = 0;
  for (const item of offScreen) {
    if (body.includes(item.mark)) offScreenWords += item.words;
  }
  body = body.replace(offPattern, "");
  const bodyWords = wordCount(body);
  offScreenWords = Math.min(offScreenWords, bodyWords);
  const spills = offScreenWords > 0;
  const preferred = titles.find((title) => !isGenericTitle(title)) ?? titles[0] ?? "";
  const title = heading
    ? (titles.find((candidate) => !isGenericTitle(candidate) && candidate.toLowerCase().includes(heading.text.toLowerCase()) && candidate.length <= heading.text.length + 40) ?? heading.text)
    : preferred;
  if (!/^# /.test(body) && title !== "") body = `# ${title}\n\n${body}`;
  const image = heading && leadImage(heading.element);
  const address = image && (image.currentSrc || image.src);
  if (address && !body.includes(new URL(address).pathname)) {
    const [first, ...rest] = body.split("\n");
    const picture = `![${words(image.alt).replace(/[\[\]]/g, "")}](${address})`;
    body = (/^# /.test(first) ? [first, "", picture, ...rest] : [picture, "", first, ...rest]).join("\n");
  }
  return { ...found, content: body.trim(), words: bodyWords, offScreenWords, spills };
}

function posterOf(video, page) {
  const poster = page.createElement("img");
  const box = video.getBoundingClientRect();
  poster.src = video.poster;
  poster.alt = "Video";
  poster.width = Math.round(box.width);
  poster.height = Math.round(box.height);
  poster.dataset.testid = "tweet-image";
  return poster;
}

function shownPart(element) {
  const box = element.getBoundingClientRect();
  const x = Math.max(box.left, 0);
  const y = Math.max(box.top, 0);
  const width = Math.max(0, Math.min(box.right, innerWidth) - x);
  const height = Math.max(0, Math.min(box.bottom, innerHeight) - y);
  const whole = box.width * box.height;
  return { x, y, width, height, share: whole > 0 ? (width * height) / whole : 0 };
}

function isOnScreen(element) {
  return shownPart(element).share >= 0.5;
}

const sites = [
  { host: /(^|\.)(x|twitter)\.com$/, post: /^\/\w{1,15}\/status\/\d+(?=\/|$)/ },
  { host: /(^|\.)instagram\.com$/, post: /^\/(?:[\w.]+\/)?(?:p|reels?|tv)\/[\w-]+\/?/ },
  { host: /(^|\.)bsky\.app$/, post: /^\/profile\/[^/]+\/post\/\w+(?=\/|$)/, entry: '[data-testid^="feedItem-by-"]' },
  { host: /(^|\.)threads\.(com|net)$/, post: /^\/@[\w.]+\/post\/[\w-]+(?=\/|$)/, entry: "[data-pressable-container]" },
];
const entrySelector = ["article", '[role="article"]', ...sites.filter(({ host, entry }) => entry && host.test(location.hostname)).map(({ entry }) => entry)].join(", ");
const besideSelector = 'nav, aside, footer, [role="navigation"], [role="complementary"]';
const headedSelector = "h1 a[href], h2 a[href], h3 a[href], h4 a[href], a[href]:has(h1, h2, h3, h4)";
const labelLength = 80;
const smallestPicture = 33;
const smallestPostPicture = 100;

function address(link) {
  try {
    const url = new URL(link.getAttribute("href"), location.href);
    if (!/^https?:$/.test(url.protocol)) return "";
    url.hash = "";
    return url.href;
  } catch {
    return "";
  }
}

function postAddress(link, whole) {
  const found = address(link);
  if (found === "") return "";
  const url = new URL(found);
  const path = url.pathname.match(sites.find(({ host }) => host.test(url.hostname))?.post)?.[0];
  if (!path) return "";
  if (whole && url.pathname.slice(path.length).replace(/^\//, "") !== "") return "";
  url.pathname = path;
  url.search = "";
  return url.href;
}

function permalink(entry) {
  const own = (link) => link.closest(entrySelector) === entry;
  const all = [...entry.querySelectorAll("a[href]")].filter(own);
  const lead = (link) => all.slice(0, all.indexOf(link) + 1).map((one) => words(one.textContent)).filter((text) => text !== "");
  const stamped = [...entry.querySelectorAll("a[href] time")].map((time) => time.closest("a[href]")).find(own);
  if (stamped) return { url: postAddress(stamped, false) || address(stamped), lead: lead(stamped), headline: "" };
  const posted = all.find((link) => postAddress(link, true) !== "");
  if (posted) return { url: postAddress(posted, true), lead: lead(posted), headline: "" };
  const headed = [...entry.querySelectorAll(headedSelector)].filter(own);
  const links = new Set(headed.map(address));
  return { url: links.size === 1 ? [...links][0] : "", lead: [], headline: headed.map(headingText).find((text) => text !== "") ?? "" };
}

function writer(entry, url) {
  const named = [...entry.querySelectorAll("a[href]")].filter((link) => {
    const text = words(link.textContent);
    return text !== "" && text.length <= 50 && !link.querySelector("time") && address(link) !== url;
  });
  const profile = named.find((link) => {
    const found = address(link);
    return found !== "" && new URL(found).pathname.length > 1 && url.startsWith(found.replace(/\/?$/, "/"));
  });
  const chosen = profile ?? named[0];
  return chosen ? words(chosen.textContent) : "";
}

function said(text, lead) {
  let rest = text;
  for (let again = true; again; ) {
    again = false;
    for (const part of lead) {
      if (part !== "" && rest.startsWith(part)) {
        rest = rest.slice(part.length).trimStart();
        again = true;
      }
    }
    const handle = rest.match(/^(?:@\S+|[•·|,-])\s*/);
    if (handle) {
      rest = rest.slice(handle[0].length);
      again = true;
    }
  }
  return rest;
}

function pathParts(path) {
  return path.split("/").filter(Boolean).map((part) => (/^\d+$/.test(part) ? "#" : part));
}

function isPostAddress(links) {
  const paths = links.map((link) => new URL(link)).filter((url) => url.origin === location.origin).map((url) => url.pathname);
  const under = (path) => location.pathname === path || location.pathname.startsWith(path.replace(/\/?$/, "/"));
  if (paths.some((path) => path.length > 1 && under(path))) return true;
  const here = pathParts(location.pathname);
  const alike = paths.map(pathParts).filter((parts) => parts.length === here.length);
  if (here.length === 0 || alike.length === 0) return false;
  return here.every((part, at) => alike.some((parts) => parts[at] !== alike[0][at]) || alike[0][at] === part);
}

function covered(spans) {
  let total = 0;
  let end = -Infinity;
  for (const [from, to] of spans.toSorted((a, b) => a[0] - b[0])) {
    total += Math.max(0, to - Math.max(from, end));
    end = Math.max(end, to);
  }
  return total;
}

function feed() {
  const all = [...document.querySelectorAll(entrySelector)].filter((entry) => !entry.closest(besideSelector) && isSeen(entry));
  const linked = all.map((element) => ({ element, ...permalink(element) })).filter(({ url }) => url !== "");
  const holders = new Set(linked.map(({ element }) => element));
  const entries = linked.filter(({ element }) => {
    for (let parent = element.parentElement?.closest(entrySelector); parent; parent = parent.parentElement?.closest(entrySelector)) {
      if (holders.has(parent)) return false;
    }
    return true;
  });
  const links = [...new Set(entries.map(({ url }) => url))];
  const outermost = all.filter((entry) => !entry.parentElement?.closest(entrySelector)).length;
  if (links.length === 0 || (links.length === 1 && outermost < 3) || isPostAddress(links)) return [];
  const seen = new Set();
  const shown = entries
    .map((entry) => ({ ...entry, box: shownPart(entry.element) }))
    .filter(({ url, box }) => box.width > 0 && box.height > 0 && !seen.has(url) && seen.add(url));
  if (covered(shown.map(({ box }) => [box.y, box.y + box.height])) * 2 < innerHeight) return [];
  const whole = shown.filter(({ box }) => box.share >= 0.5 || box.height * 2.5 >= innerHeight);
  if (whole.length > 0) return whole;
  return [shown.reduce((best, next) => (next.box.width * next.box.height > best.box.width * best.box.height ? next : best))];
}

function plain(markdown) {
  return words(
    (markdown ?? "")
      .replace(/!\[[^\]]*\]\([^)]*\)/g, " ")
      .replace(/\[([^\]]*)\]\([^)]*\)/g, "$1")
      .replace(/https?:\/\/\S+/g, " ")
      .replace(/^\s*(?:#{1,6}|>|[-*+]|\d+\.)\s+/gm, "")
      .replace(/[*_`~]+/g, ""),
  );
}

function clipped(text) {
  if (text.length <= labelLength) return text;
  const cut = text.slice(0, labelLength);
  const space = cut.lastIndexOf(" ");
  return `${(space > labelLength / 2 ? cut.slice(0, space) : cut).replace(/[\s.,;:!?-]+$/, "")}…`;
}

function post(entry) {
  const page = document.implementation.createHTMLDocument(document.title);
  const base = page.createElement("base");
  base.href = location.href;
  page.head.append(base);
  const copy = page.importNode(entry.element, true);
  page.body.append(copy);
  const pictures = [...entry.element.querySelectorAll("img, svg, video[poster]")];
  for (const [place, made] of [...copy.querySelectorAll("img, svg, video[poster]")].entries()) {
    const original = pictures[place];
    if (!original) break;
    if (original.tagName === "VIDEO") {
      if (/^https?:/.test(original.poster)) made.after(posterOf(original, page));
      continue;
    }
    const box = original.getBoundingClientRect();
    if (box.width <= 0 || box.height <= 0) continue;
    const longest = Math.max(box.width, box.height);
    if (original.tagName === "IMG" && longest >= smallestPicture && longest < smallestPostPicture) {
      made.remove();
      continue;
    }
    made.setAttribute("width", Math.round(box.width));
    made.setAttribute("height", Math.round(box.height));
    if (original.tagName === "IMG" && /^https?:/.test(original.currentSrc)) made.setAttribute("src", original.currentSrc);
  }
  const found = new Defuddle(page, { markdown: true, url: entry.url }).parse();
  const content = (found.content ?? "").replace(/<video\b[\s\S]*?<\/video>/gi, "").replace(/\n{3,}/g, "\n\n").trim();
  const author = words(found.author) || (entry.headline === "" ? writer(entry.element, entry.url) : "");
  const text = entry.headline || plain(found.description) || said(plain(content), [author, ...entry.lead].toSorted((a, b) => b.length - a.length))
    || words(content.match(/!\[([^\]]+)\]/)?.[1]);
  const short = clipped(text);
  const title = author !== "" && short !== "" ? `${author}: ${short}` : short || author || new URL(entry.url).hostname;
  return { url: entry.url, title, content, author, published: found.published, site: found.site, frame: frame(entry.box) };
}

function posts() {
  const found = feed().map(post).filter(({ content }) => content !== "");
  if (found.length === 0) return undefined;
  const title = found.length === 1 ? found[0].title : `${found[0].title} and ${found.length - 1} more`;
  const body = found.length === 1 ? found[0].content : found.map((one) => `## ${one.title}\n\n${one.content}`).join("\n\n");
  return {
    content: `# ${title}\n\n${body}`, words: wordCount(body), offScreenWords: 0, spills: false,
    author: found.length === 1 ? found[0].author : "", published: found.length === 1 ? found[0].published : "",
    site: found[0].site, posts: found.map(({ url, title, frame }) => ({ url, title, frame })),
  };
}

globalThis.riverPage = () => {
  const root = read();
  const found = posts() ?? article();
  const images = [...new Set([...found.content.matchAll(/!\[[^\]]*\]\((\S+?)(?:\s+"[^"]*")?\)/g)].map((match) => match[1]))]
    .filter((url) => /^https?:/.test(url));
  return {
    url: location.href, title: document.title, view: [0, 0, innerWidth, innerHeight], root,
    markdown: found.content, words: found.words, offScreenWords: found.offScreenWords, spills: found.spills,
    author: found.author, published: found.published, site: found.site, images, posts: found.posts ?? [],
  };
};
