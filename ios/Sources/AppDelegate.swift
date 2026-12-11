import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        Notifier.shared.configure() // musí být hned, ať dorazí i klepnutí na oznámení, které aplikaci spustilo
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Terminal", sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var controller: MainViewController?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let theme = Theme.current
        let controller = MainViewController()
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = controller
        window.overrideUserInterfaceStyle = Preferences.shared.appearance == "system" ? .unspecified : theme.userInterfaceStyle
        window.tintColor = theme.accent
        window.backgroundColor = UIColor(hex: theme.tone.atmosphere(dark: theme.isDark).base)
        window.makeKeyAndVisible()
        self.window = window
        self.controller = controller
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        controller?.appBecameActive()
    }

    func sceneWillResignActive(_ scene: UIScene) {
        controller?.appWillResignActive()
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        controller?.appEnteredBackground()
    }
}
