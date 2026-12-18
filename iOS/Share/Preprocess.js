var ExtensionPreprocessingJS = {
  run(args) {
    const result = { url: location.href };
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
