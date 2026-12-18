const host = "app.river.catch";
const imageLimit = 40;
const imageBytes = 15 * 1024 * 1024;
const imageSeconds = 8;
let port;

function connect() {
  if (port) return;
  port = chrome.runtime.connectNative(host);
  port.onMessage.addListener(answer);
  port.onDisconnect.addListener(() => {
    void chrome.runtime.lastError;
    port = undefined;
  });
}

chrome.alarms.create("link", { periodInMinutes: 0.5 });
chrome.alarms.onAlarm.addListener(connect);
chrome.runtime.onStartup.addListener(connect);
chrome.runtime.onInstalled.addListener(connect);
connect();

async function answer(request) {
  if (request.type !== "catch") return;
  const link = port;
  const id = request.id;
  try {
    const [tab] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
    const picture = await chrome.tabs.captureVisibleTab(tab.windowId, { format: "png" });
    const target = { tabId: tab.id };
    await chrome.scripting.executeScript({ target, files: ["dist/extractor.js"] });
    const [{ result: page }] = await chrome.scripting.executeScript({
      target,
      func: () => {
        const root = RiverExtractor.accessibilityTree((element) => chrome.dom?.openOrClosedShadowRoot?.(element) ?? element.shadowRoot);
        return { ...RiverExtractor.extract(), root };
      },
    });
    const images = page.images.slice(0, imageLimit);
    link.postMessage({ type: "page", id, ...page, images: images.length });
    link.postMessage({ type: "picture", id, data: picture.slice(picture.indexOf(",") + 1) });
    const deadline = AbortSignal.timeout(imageSeconds * 1000);
    await Promise.all(images.map(async (url) => {
      try {
        const response = await fetch(url, { credentials: "include", signal: deadline });
        const bytes = await response.arrayBuffer();
        const type = (response.headers.get("content-type") ?? "").split(";")[0].trim();
        if (response.ok && bytes.byteLength <= imageBytes && type.startsWith("image/")) {
          link.postMessage({ type: "image", id, url, mime: type, data: base64(bytes) });
        }
      } catch {}
    }));
    link.postMessage({ type: "done", id });
  } catch (error) {
    link.postMessage({ type: "failed", id, reason: String(error?.message ?? error) });
  }
}

function base64(buffer) {
  const bytes = new Uint8Array(buffer);
  let binary = "";
  for (let at = 0; at < bytes.length; at += 0x8000) {
    binary += String.fromCharCode(...bytes.subarray(at, at + 0x8000));
  }
  return btoa(binary);
}
