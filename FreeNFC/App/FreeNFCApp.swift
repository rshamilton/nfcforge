import SwiftUI
import SwiftData

@main
struct FreeNFCApp: App {
    var body: some Scene {
        WindowGroup {
            RootTabView()
        }
        .modelContainer(AppModelContainer.shared)
    }
}

/// The one SwiftData container, shared by the app's views and its Shortcuts actions.
enum AppModelContainer {
    static let shared: ModelContainer = {
        let schema = Schema(AppSchema.models)
        let configuration = ModelConfiguration(schema: schema)
        let container = try! ModelContainer(for: schema, configurations: [configuration])
        #if DEBUG
        MainActor.assumeIsolated { DemoData.seed(container.mainContext) }
        #endif
        return container
    }()
}
