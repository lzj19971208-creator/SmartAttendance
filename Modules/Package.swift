// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "Modules", platforms: [.iOS(.v17), .macOS(.v13)],
  products: [
    .library(name: "Rules", targets: ["Rules"]),
    .library(name: "LabUI", targets: ["LabUI"]),
  ],
  targets: [
    .target(name: "Rules"), .target(name: "Playback"),
    .target(name: "LabUI", dependencies: ["Playback"]),
    .testTarget(name: "CoreTests", dependencies: ["Rules", "Playback"]),
  ])
