import SwiftUI
import UIKit

@main
struct LastTrainApp: App {
    @UIApplicationDelegateAdaptor(LastTrainAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
                .tint(Palette.amberColor)
        }
    }
}

/// Locks the game to portrait so the diorama framing stays predictable.
final class LastTrainAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        .portrait
    }
}
