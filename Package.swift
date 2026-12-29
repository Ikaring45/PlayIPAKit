// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "PlayIPAKit",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "PlayIPAKit", targets: ["PlayIPAKit"])],
    dependencies: [.package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.21")],
    targets: [
        .target(name: "GuestSIMD"),
        .target(name: "GuestSQLiteC", linkerSettings: [
            .linkedLibrary("sqlite3", .when(platforms: [.iOS, .macOS])),
            .linkedLibrary("winsqlite3", .when(platforms: [.windows]))
        ]),
        .target(name: "PlayIPAKit", dependencies: ["ZIPFoundation", "GuestSIMD", "GuestSQLiteC"],
                linkerSettings: [.linkedLibrary("bcrypt", .when(platforms: [.windows]))]),
        .testTarget(name: "PlayIPAKitTests", dependencies: ["PlayIPAKit", "ZIPFoundation"], resources: [.copy("Prism.ipa")])
    ]
)
