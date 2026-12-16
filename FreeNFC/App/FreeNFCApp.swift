import SwiftUI
import SwiftData

@main
struct FreeNFCApp: App {
    let modelContainer: ModelContainer = {
        let schema = Schema(AppSchema.models)
        let configuration = ModelConfiguration(schema: schema)
        let container = try! ModelContainer(for: schema, configurations: [configuration])
        #if DEBUG
        MainActor.assumeIsolated { DemoData.seed(container.mainContext) }
        #endif
        return container
    }()

    var body: some Scene {
        WindowGroup {
            RootTabView()
        }
        .modelContainer(modelContainer)
    }
}
