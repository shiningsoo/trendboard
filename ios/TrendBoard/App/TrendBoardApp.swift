import SwiftUI

@main
struct TrendBoardApp: App {
    @State private var model = DashboardModel()

    var body: some Scene {
        WindowGroup {
            DashboardView()
                .environment(model)
        }
    }
}
