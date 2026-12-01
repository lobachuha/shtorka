// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Shtorka", platforms: [.macOS(.v14)], products: [.executable(name: "Shtorka", targets: ["Shtorka"])], targets: [.executableTarget(name: "Shtorka"), .testTarget(name: "ShtorkaTests", dependencies: ["Shtorka"])])
