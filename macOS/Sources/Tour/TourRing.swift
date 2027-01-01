import SwiftUI

struct TourRing: View {
    let radius: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .stroke(CatchVisual.red, lineWidth: 2.5)
            .accessibilityHidden(true)
    }
}
