import UIKit

@main
@MainActor
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private var seed = 7

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        let controller = UIViewController()
        controller.view.backgroundColor = .white
        let label = UILabel(frame: CGRect(x: 32, y: 180, width: 280, height: 56))
        label.textColor = .black
        label.text = "Pending"
        controller.view.addSubview(label)
        window.rootViewController = controller
        self.window = window
        window.makeKeyAndVisible()

        // A main-actor task starts after this synchronous launch callback.
        // Preserve the partial result across a suspension and read seed again.
        Task { @MainActor in
            let subtotal = self.seed * 3
            await Task.yield()
            label.text = subtotal + self.seed == 44 ? "Tasks OK" : "Failed"
        }
        seed = 11
        return true
    }
}
