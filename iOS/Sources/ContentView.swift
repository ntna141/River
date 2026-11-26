import RiverCore
import SwiftUI

struct ContentView: View {
    let river: River

    var body: some View {
        NavigationStack {
            Text("River")
                .navigationTitle("River")
        }
        .safeAreaInset(edge: .bottom) {
            ModelStatus(river: river)
        }
    }
}
