import RiverKit
import SwiftUI

struct ContentView: View {
    var body: some View {
        NavigationStack {
            Text(RiverKit.name)
                .navigationTitle(RiverKit.name)
        }
    }
}

#Preview {
    ContentView()
}
