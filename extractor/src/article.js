import Defuddle from "defuddle/full";
import { headingText, isSeen, posterOf, shownPart, wordCount, words } from "./dom.js";

const genericTitles = new Set([
  "conversation", "your home timeline", "home", "untitled", "new tab", "document", "page", "post", "article",
  "search", "explore", "notifications", "messages", "login", "sign in", "log in",
]);
const titleSeparators = [" | ", " · ", " — ", " – ", " :: ", " / ", " - "];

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

function isOnScreen(element) {
  return shownPart(element).share >= 0.5;
}

export function article() {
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
  return { ...found, content: body.trim(), words: bodyWords, offScreenWords, spills, leadImageURL: address };
}
