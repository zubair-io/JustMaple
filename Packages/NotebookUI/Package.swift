// swift-tools-version: 6.0
// NotebookUI: Just Maple's own screens (the notebooks as paper stacks, a notebook open
// on its page), on the shared Notebook package and Maple's design system (MapleUI from
// vendor/maple). Japanese Maple doesn't take this package: it has its own screens and
// its own copy of Maple.

import PackageDescription

let package = Package(
  name: "NotebookUI",
  platforms: [.macOS("27.0"), .iOS("27.0")],  // Just Maple only: on-device models and Private Cloud Compute
  products: [
    .library(name: "NotebookUI", targets: ["NotebookUI"]),
  ],
  dependencies: [
    .package(path: "../Notebook"),
    .package(path: "../../vendor/maple/src/apple/Packages/MapleUI"),
  ],
  targets: [
    .target(
      name: "NotebookUI",
      dependencies: [
        .product(name: "NotebookKit", package: "Notebook"),
        .product(name: "NotebookEditor", package: "Notebook"), .product(name: "NotebookPaper", package: "Notebook"), .product(name: "NotebookRecording", package: "Notebook"),
        .product(name: "MapleUI", package: "MapleUI"),
      ],
      resources: [.copy("Resources/Fonts")],
      swiftSettings: [.swiftLanguageMode(.v5)]
    ),
    .testTarget(
      name: "NotebookUITests",
      dependencies: ["NotebookUI", .product(name: "NotebookKit", package: "Notebook"),
                     .product(name: "NotebookRecording", package: "Notebook")]
    ),
  ]
)
