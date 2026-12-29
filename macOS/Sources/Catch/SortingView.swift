import SwiftUI

struct SortingView: View {
    private static let faint = Color.secondary.opacity(0.35)
    private static let scale = 0.7

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            sample(isLong: false)
            sample(isLong: true)
        }
        .accessibilityHidden(true)
    }

    private func sample(isLong: Bool) -> some View {
        VStack(spacing: 16) {
            Pill(symbol: isLong ? "doc.text" : "photo", title: isLong ? "Docs" : "Screens")
            WindowShape(text: .still, outline: CatchVisual.red, hasBar: true)
                .background(alignment: .top) {
                    if isLong {
                        rest.offset(y: 204)
                    }
                }
                .frame(height: 334, alignment: .top)
                .scaleEffect(Self.scale)
                .frame(width: 352 * Self.scale, height: 334 * Self.scale)
        }
    }

    private var rest: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach([244, 262, 198] as [CGFloat], id: \.self) { width in
                Capsule()
                    .fill(Self.faint)
                    .frame(width: width, height: 10)
            }
        }
        .padding(EdgeInsets(top: 34, leading: 36, bottom: 0, trailing: 0))
        .frame(width: 352, height: 130, alignment: .topLeading)
        .overlay {
            UnevenRoundedRectangle(bottomLeadingRadius: 16, bottomTrailingRadius: 16)
                .strokeBorder(Self.faint, style: StrokeStyle(lineWidth: 2, dash: [6, 6]))
        }
        .mask(alignment: .bottom) {
            Rectangle().frame(height: 112)
        }
    }
}
