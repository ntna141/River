import { article } from "./article.js";
import { posts } from "./posts.js";

export { accessibilityTree } from "./tree.js";

export function extract() {
  return format(posts() ?? article());
}

function format(found) {
  const matches = found.content.matchAll(/!\[(?:\\.|[^\]\\])*\]\(((?:[^\s()]|\([^\s()]*\))+)(?:\s+"[^"]*")?\)/g);
  const images = [...new Set([...matches].map((match) => match[1]))]
    .filter((url) => /^https?:/.test(url));
  return {
    url: location.href, title: document.title, view: [0, 0, innerWidth, innerHeight],
    markdown: found.content, words: found.words, offScreenWords: found.offScreenWords, spills: found.spills,
    author: found.author, published: found.published, site: found.site, images, posts: found.posts ?? [],
  };
}

export function extractForShare() {
  const meta = (name) => document.querySelector(`meta[property="${name}"], meta[name="${name}"]`)?.content.trim();
  const title = meta("og:title") || meta("twitter:title") || document.title;
  const summary = meta("og:description") || meta("description") || meta("twitter:description");
  let page;
  let lead;
  try {
    const found = posts() ?? article();
    page = format(found);
    lead = found.leadImageURL;
  } catch {}
  const previews = [meta("og:image"), meta("twitter:image"), meta("twitter:image:src"), lead];
  const previewURLs = [...new Set(previews.flatMap((value) => {
    const url = value && URL.parse(value, document.baseURI);
    return url && /^https?:$/.test(url.protocol) ? [url.href] : [];
  }))];
  const markdown = page?.words || page?.images.length ? page.markdown
    : document.querySelector("article, main")?.innerText?.trim() || summary || page?.markdown || "";
  return {
    url: location.href, title, markdown,
    images: page?.images ?? [], previewURLs, summary, author: page?.author, published: page?.published, site: page?.site,
  };
}
