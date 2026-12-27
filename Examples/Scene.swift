import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        let button = UIButton(frame: window.bounds)
        button.setTitle("Scene connected", for: .normal)
        button.backgroundColor = .systemTeal
        button.addTarget(self, action: #selector(selectButton(_:)), for: .touchUpInside)
        controller.view.addSubview(button)
        window.rootViewController = controller
        self.window = window
        window.makeKeyAndVisible()
    }
    @objc func selectButton(_ sender: UIButton) {
        sender.setTitle("Scene tapped", for: .normal)
        sender.backgroundColor = .systemOrange
    }
}
