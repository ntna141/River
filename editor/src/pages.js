export function pageStarts(pieces, pageHeight) {
  const bottom = pieces.reduce((lowest, piece) => Math.max(lowest, piece.bottom), 0)
  const whole = pieces.filter((piece) => piece.bottom - piece.top <= pageHeight).sort((a, b) => a.top - b.top)
  const starts = [0]
  let start = 0
  while (bottom - start > pageHeight) {
    let end = start + pageHeight
    let settled = false
    while (!settled) {
      settled = true
      for (const piece of whole) {
        if (piece.top < end && piece.bottom > end && piece.top > start) {
          end = piece.top
          settled = false
        }
      }
      const last = whole.findLast((piece) => piece.top > start && piece.bottom <= end)
      if (last?.leads) {
        end = last.top
        settled = false
      }
    }
    starts.push(end)
    start = end
  }
  return { starts, bottom }
}

export function webAddress(url) {
  if (/^(https?|mailto):/i.test(url)) return url
  return /^www\./i.test(url) ? `https://${url}` : null
}
