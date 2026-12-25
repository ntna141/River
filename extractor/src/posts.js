import Defuddle from "defuddle/full";
import { frame, headingText, isSeen, posterOf, shownPart, uncovered, wordCount, words } from "./dom.js";

const sites = [
  { host: /(^|\.)(x|twitter)\.com$/, post: /^\/\w{1,15}\/status\/\d+(?=\/|$)/ },
  { host: /(^|\.)instagram\.com$/, post: /^\/(?:[\w.]+\/)?(?:p|reels?|tv)\/[\w-]+\/?/ },
  { host: /(^|\.)bsky\.app$/, post: /^\/profile\/[^/]+\/post\/\w+(?=\/|$)/, entry: '[data-testid^="feedItem-by-"]' },
  { host: /(^|\.)threads\.(com|net)$/, post: /^\/@[\w.]+\/post\/[\w-]+(?=\/|$)/, entry: "[data-pressable-container]" },
];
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

function sitePost(url) {
  const site = sites.find(({ host }) => host.test(url.hostname));
  const path = site && url.pathname.match(site.post)?.[0];
  return path ? { path, isHere: site.host.test(location.hostname) } : undefined;
}

function isFromElsewhere(link) {
  const found = address(link);
  return found !== "" && sitePost(new URL(found))?.isHere === false;
}

function postAddress(link, whole) {
  const found = address(link);
  if (found === "") return "";
  const url = new URL(found);
  const { path, isHere } = sitePost(url) ?? {};
  if (!isHere) return "";
  if (whole && url.pathname.slice(path.length).replace(/^\//, "") !== "") return "";
  url.pathname = path;
  url.search = "";
  return url.href;
}

function permalink(entry, entrySelector) {
  const own = (link) => link.closest(entrySelector) === entry;
  const all = [...entry.querySelectorAll("a[href]")].filter(own);
  const lead = (link) => all.slice(0, all.indexOf(link) + 1).map((one) => words(one.textContent)).filter((text) => text !== "");
  const stamped = [...entry.querySelectorAll("a[href] time")].map((time) => time.closest("a[href]"))
    .find((link) => own(link) && !isFromElsewhere(link));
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
  const entrySelector = ["article", '[role="article"]', ...sites.filter(({ host, entry }) => entry && host.test(location.hostname)).map(({ entry }) => entry)].join(", ");
  const all = [...document.querySelectorAll(entrySelector)].filter((entry) => !entry.closest(besideSelector) && isSeen(entry));
  const linked = all.map((element) => ({ element, ...permalink(element, entrySelector) })).filter(({ url }) => url !== "");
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
  const open = uncovered(entries.map(({ element }) => element));
  const shown = entries
    .map((entry) => ({ ...entry, box: shownPart(entry.element, open) }))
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

export function posts() {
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
