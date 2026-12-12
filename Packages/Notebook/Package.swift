// swift-tools-version: 6.0
// Notebook: the Just Maple notebook, shared by Just Maple (iCloud, no server) and
// Japanese Maple (server-backed).
//
// - NotebookKit: notebooks as plain folders of Markdown pages (docs/notebook-files.md
//   in Japanese Maple), the page stack and a store over any folder. Foundation only.
// - NotebookUI: the notebook list, the page list and the TipTap page editor, built on
//   Maple's design system (MapleUI from vendor/maple).

import PackageDescription

let package = Package(
  name: "Notebook",
  platforms: [.macOS(.v14), .iOS(.v17)],
  products: [
    .library(name: "NotebookKit", targets: ["NotebookKit"]),
    .library(name: "NotebookUI", targets: ["NotebookUI"]),
  ],
  dependencies: [
    .package(path: "../../vendor/maple/src/apple/Packages/MapleUI"),
  ],
  targets: [
    .target(name: "NotebookKit", swiftSettings: [.swiftLanguageMode(.v5)]),
    .target(
      name: "NotebookUI",
      dependencies: ["NotebookKit", .product(name: "MapleUI", package: "MapleUI")],
      resources: [.copy("Resources/NotebookEditor"), .copy("Resources/Fonts")],
      swiftSettings: [.swiftLanguageMode(.v5)]
    ),
    .testTarget(name: "NotebookKitTests", dependencies: ["NotebookKit"]),
  ]
)
