// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "PlayIPAKit",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "PlayIPAKit", targets: ["PlayIPAKit"])],
    dependencies: [.package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.21")],
    targets: [
        .target(name: "GuestSIMD"),
        .target(name: "PlayIPAKit", dependencies: ["ZIPFoundation", "GuestSIMD"],
                linkerSettings: [.linkedLibrary("bcrypt", .when(platforms: [.windows]))]),
        .testTarget(name: "PlayIPAKitTests", dependencies: ["PlayIPAKit"], resources: [.copy("Prism.ipa")])
    ]
)
