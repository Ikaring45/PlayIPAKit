import UIKit

// Let the optimized literal escape its producer and read it in a separate call.
@inline(never)
private func samples() -> [Int] {
    [17, 3, 81, 29, 46, 72, 8, 91, 54, 63, 15, 24, 39, 60, 12, 78]
}

@inline(never)
private func sample(_ values: [Int], at index: Int) -> Int {
    values[index]
}

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    var selectedIndex = 5

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let value = sample(samples(), at: selectedIndex)
        let window = UIWindow(frame: UIScreen.main.bounds)
        let controller = UIViewController()
        controller.view.backgroundColor = .white
        let label = UILabel(frame: CGRect(x: 32, y: 180, width: 280, height: 56))
        label.textColor = .black
        label.text = value == 72 ? "Static OK" : "Static FAILED"
        controller.view.addSubview(label)
        window.rootViewController = controller
        self.window = window
        window.makeKeyAndVisible()
        return true
    }
}
