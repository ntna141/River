var ExtensionPreprocessingJS = {
  run(args) {
    const result = { url: location.href };
    if (/^(?:(?:www|m)\.)?instagram\.com$/.test(location.hostname)
        && /^\/(?:share\/|(?:[\w.]+\/)?(?:p|reels?|tv)\/[\w-]+)/.test(location.pathname)) {
      args.completionFunction(result);
      return;
    }
    try {
      const page = RiverExtractor.extractForShare();
      if (document.contentType === "application/pdf" || document.contentType.startsWith("image/")) {
        page.mimeType = document.contentType;
      }
      result.page = JSON.stringify(page);
    } catch {}
    args.completionFunction(result);
  },
};
