import SwiftUI

@main
struct StreamLensApp: App {
    var body: some Scene {
        WindowGroup {
            TabView {
                CatalogView()
                    .tabItem {
                        Label("Kütüphane", systemImage: "play.rectangle.on.rectangle")
                    }

                AnalyticsView()
                    .tabItem {
                        Label("QoE Analiz", systemImage: "chart.xyaxis.line")
                    }
            }
            .tint(Color.accentColor)
        }
    }
}
