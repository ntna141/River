import RiverCore
import SwiftUI

struct ContentView: View {
    let river: River

    var body: some View {
        NavigationSplitView {
            List {}
                .safeAreaInset(edge: .bottom) {
                    ModelStatus(river: river)
                }
        } detail: {
            Text("River")
        }
        .frame(minWidth: 700, minHeight: 450)
    }
}
