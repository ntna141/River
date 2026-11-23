import RiverKit
import SwiftUI

struct ContentView: View {
    var body: some View {
        NavigationSplitView {
            List {}
        } detail: {
            Text(RiverKit.name)
        }
        .frame(minWidth: 700, minHeight: 450)
    }
}

#Preview {
    ContentView()
}
