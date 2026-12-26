const host = "app.river.catch";
const imageLimit = 40;
const imageBytes = 15 * 1024 * 1024;
const imageSeconds = 8;
const pdfBytes = 32 * 1024 * 1024;
const pdfSeconds = 12;
const pdfShare = 0.5;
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
    const target = { tabId: tab.id };
    if (request.only === "info") {
      let url = tab.url ?? "";
      let title = tab.title ?? "";
      let posts = [];
      try {
        await chrome.scripting.executeScript({ target, files: ["dist/extractor.js"] });
        const [{ result }] = await chrome.scripting.executeScript({
          target,
          func: () => {
            const page = RiverExtractor.extract();
            return { url: page.url, title: page.title, posts: page.posts };
          },
        });
        if (result) {
          url = result.url || url;
          title = result.title || title;
          posts = result.posts ?? [];
        }
      } catch {}
      link.postMessage({ type: "info", id, url, title, posts });
      link.postMessage({ type: "done", id });
      return;
    }
    const picture = await chrome.tabs.captureVisibleTab(tab.windowId, { format: "png" });
    await chrome.scripting.executeScript({ target, files: ["dist/extractor.js"] });
    const [{ result: page }] = await chrome.scripting.executeScript({
      target,
      func: () => {
        const root = RiverExtractor.accessibilityTree((element) => chrome.dom?.openOrClosedShadowRoot?.(element) ?? element.shadowRoot);
        return { ...RiverExtractor.extract(), root };
      },
    });
    const pdf = await openPDF(target);
    if (pdf) link.postMessage({ type: "pdf", id, data: base64(pdf) });
    const images = pdf ? [] : page.images.slice(0, imageLimit);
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

async function openPDF(target) {
  try {
    const frames = await chrome.scripting.executeScript({
      target: { ...target, allFrames: true },
      injectImmediately: true,
      func: () => ({ url: location.href, type: document.contentType, width: innerWidth, height: innerHeight }),
    });
    const found = frames.filter((frame) => frame.result);
    const tab = found.find((frame) => frame.frameId === 0).result;
    const area = ({ width, height }) => Math.min(width, tab.width) * Math.min(height, tab.height);
    const [shown] = found.map((frame) => frame.result)
      .filter((frame) => frame.type === "application/pdf" && area(frame) >= area(tab) * pdfShare)
      .sort((a, b) => area(b) - area(a));
    if (!shown) return;
    const response = await fetch(shown.url, { credentials: "include", signal: AbortSignal.timeout(pdfSeconds * 1000) });
    if (!response.ok) throw new Error(`the server answered ${response.status}`);
    if (Number(response.headers.get("content-length")) > pdfBytes) throw new Error("the file is too large");
    const bytes = await response.arrayBuffer();
    if (bytes.byteLength > pdfBytes) throw new Error("the file is too large");
    if (!new TextDecoder("latin1").decode(bytes.slice(0, 1024)).includes("%PDF-")) throw new Error("the answer was not a PDF");
    return bytes;
  } catch (error) {
    console.warn("River could not read the PDF:", String(error?.message ?? error));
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
