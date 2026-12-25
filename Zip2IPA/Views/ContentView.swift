import SwiftUI

struct ContentView: View {
    @StateObject private var storage = ExportedStorage()
    @State private var selectedTab: Int = 0
    @State private var incomingExternalURL: URL?

    var body: some View {
        TabView(selection: $selectedTab) {
            ConverterView(
                storage: storage,
                incomingExternalURL: $incomingExternalURL
            )
            .tabItem {
                Label("Chuyển đổi", systemImage: "doc.zipper")
            }
            .tag(0)

            LibraryView(storage: storage)
                .tabItem {
                    Label("Kho IPA", systemImage: "shippingbox.fill")
                }
                .badge(storage.items.count)
                .tag(1)
        }
        .onOpenURL { url in
            selectedTab = 0
            incomingExternalURL = url
        }
    }
}
