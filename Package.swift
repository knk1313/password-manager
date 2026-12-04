// swift-tools-version:5.10
import PackageDescription

var products: [Product] = [
    .executable(name: "pm", targets: ["pm"]),
]

var targets: [Target] = [
    .target(
        name: "PasswordManagerCore",
        dependencies: [
            .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
        ]
    ),
    .target(name: "PMCLI", dependencies: ["PasswordManagerCore"]),
    .executableTarget(name: "pm", dependencies: ["PMCLI", "PasswordManagerCore"]),
    .testTarget(name: "PasswordManagerCoreTests", dependencies: [
        "PasswordManagerCore",
        .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
    ]),
    .testTarget(name: "PMCLITests", dependencies: ["PMCLI", "PasswordManagerCore"]),
]

let package = Package(
    name: "password-manager",
    platforms: [.macOS(.v14)],
    products: products,
    dependencies: [
        .package(url: "https://github.com/apple/swift-crypto.git", "3.0.0"..<"5.0.0"),
    ],
    targets: targets
)
