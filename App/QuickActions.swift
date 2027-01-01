import IRichCore
import UIKit

/// What holding the app's icon offers.
enum QuickActions {
    /// Set while running, so the titles are in the app's language.
    @MainActor static func offer() {
        func item(_ link: String, _ title: String, _ icon: String) -> UIApplicationShortcutItem {
            UIApplicationShortcutItem(type: "irich://" + link, localizedTitle: title, localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: icon))
        }
        UIApplication.shared.shortcutItems = [
            item("expense", String(localized: "New expense"), "minus.circle"),
            item("income", String(localized: "New income"), "plus.circle"),
            item("smart", String(localized: "Quick entry"), "sparkles"),
            item("statement", String(localized: "Read a statement"), "doc.text.viewfinder"),
        ]
    }

    @MainActor static func follow(_ item: UIApplicationShortcutItem) {
        guard let url = URL(string: item.type), let link = Links.action(for: url, in: Store.shared.db) else { return }
        Store.shared.pendingLink = link
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        // The app was opened by one of the actions.
        if let item = options.shortcutItem { QuickActions.follow(item) }
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        QuickActions.follow(shortcutItem)
        completionHandler(true)
    }
}
