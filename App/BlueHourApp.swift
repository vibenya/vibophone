import SwiftUI

@main
struct BlueHourApp: App {
    var body: some Scene {
        WindowGroup { InstrumentScreen().preferredColorScheme(.dark) }
    }
}
