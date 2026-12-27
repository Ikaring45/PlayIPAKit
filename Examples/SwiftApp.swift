import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        #if !STORY
        let window = UIWindow(frame: UIScreen.main.bounds)
        let controller = UIViewController()
        let button = UIButton(frame: window.bounds)
        button.backgroundColor = .systemIndigo
        button.setTitle("Swift button", for: .normal)
        button.addTarget(self, action: #selector(pressed(_:)), for: .touchUpInside)
        controller.view.addSubview(button)
        window.rootViewController = controller
        self.window = window
        window.makeKeyAndVisible()
        #endif
        return true
    }
    @objc func pressed(_ sender: UIButton) {
        sender.setTitle("Swift tapped", for: .normal)
        sender.backgroundColor = .systemGreen
    }
}

#if STORY
final class ViewController: UIViewController {
    #if OUTLET
    @IBOutlet weak var statusLabel: UILabel!
    override func viewDidLoad() {
        super.viewDidLoad()
        statusLabel.text = "Ready"
    }
    #endif
    @IBAction func showMessage(_ sender: UIButton) {
        sender.setTitle("Storyboard tapped", for: .normal)
        sender.backgroundColor = .systemPurple
        #if OUTLET
        statusLabel.text = "Action received"
        #endif
    }
}
#endif

