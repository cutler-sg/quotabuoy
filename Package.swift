// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "QuotaBuoy", platforms: [.macOS(.v14)],
  targets: [
    .target(name: "QuotaCore", path: "Core"),
    .testTarget(name: "QuotaTests", dependencies: ["QuotaCore"], path: "Tests"),
  ])
