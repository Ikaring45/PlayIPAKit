import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let font = UIFont.boldSystemFont(ofSize: 24)
        let color = UIColor.systemBlue
        var attributes: [NSAttributedString.Key: Any] = [:]
        attributes[.font] = font
        attributes[.foregroundColor] = color
        UINavigationBar.appearance().titleTextAttributes = attributes
        let stored = UINavigationBar.appearance().titleTextAttributes
        let matches = (stored?[.font] as? UIFont) === font &&
                      (stored?[.foregroundColor] as? UIColor) === color

        let window = UIWindow(frame: UIScreen.main.bounds)
        let controller = UIViewController()
        controller.view.backgroundColor = .white
        let label = UILabel(frame: CGRect(x: 32, y: 180, width: 280, height: 56))
        label.font = font
        label.textColor = color
        label.text = matches ? "Title OK" : "Title FAILED"
        controller.view.addSubview(label)
        window.rootViewController = controller
        self.window = window
        window.makeKeyAndVisible()
        return true
    }
}
