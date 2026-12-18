export const controlRoles = new Set([
  "button", "tab", "menuitem", "menuitemcheckbox", "menuitemradio", "checkbox", "radio", "switch", "combobox", "textbox",
  "searchbox", "slider", "spinbutton", "option", "tablist", "scrollbar",
]);
export const controlTags = new Set(["BUTTON", "INPUT", "SELECT", "TEXTAREA", "SUMMARY", "METER", "PROGRESS"]);
export const unread = new Set(["SCRIPT", "STYLE", "NOSCRIPT", "TEMPLATE", "HEAD", "IFRAME", "OBJECT", "EMBED", "CANVAS", "VIDEO", "AUDIO", "HR", "BR"]);

export function frame(box) {
  return [box.x, box.y, box.width, box.height];
}

export function words(text) {
  return (text ?? "").replace(/\s+/g, " ").trim();
}

export function isSeen(element) {
  const box = element.getBoundingClientRect();
  return box.width > 0 && box.height > 0 && element.checkVisibility({ visibilityProperty: true });
}

export function headingText(element) {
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

export function wordCount(text) {
  const plain = (text ?? "")
    .replace(/!\[[^\]]*\]\([^)]*\)/g, " ")
    .replace(/\[([^\]]*)\]\([^)]*\)/g, "$1")
    .replace(/https?:\/\/\S+/g, " ")
    .trim();
  return plain === "" ? 0 : plain.split(/\s+/).length;
}

export function posterOf(video, page) {
  const poster = page.createElement("img");
  const box = video.getBoundingClientRect();
  poster.src = video.poster;
  poster.alt = "Video";
  poster.width = Math.round(box.width);
  poster.height = Math.round(box.height);
  poster.dataset.testid = "tweet-image";
  return poster;
}

export function shownPart(element) {
  const box = element.getBoundingClientRect();
  const x = Math.max(box.left, 0);
  const y = Math.max(box.top, 0);
  const width = Math.max(0, Math.min(box.right, innerWidth) - x);
  const height = Math.max(0, Math.min(box.bottom, innerHeight) - y);
  const whole = box.width * box.height;
  return { x, y, width, height, share: whole > 0 ? (width * height) / whole : 0 };
}
