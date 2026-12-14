// swift-tools-version: 6.0
// Notebook: the parts of the Just Maple notebook that Just Maple (iCloud, no server) and
// Japanese Maple (server-backed) share. No dependencies, so either app can take it
// beside its own copy of Maple's packages.
//
// - NotebookKit: notebooks as plain folders of Markdown pages (docs/notebook-files.md
//   in Japanese Maple), the page stack and a store over any folder. Foundation only.
// - NotebookEditor: the TipTap page in a web view (PageBridge). Each app subclasses
//   the bridge to read and write its pages where it keeps them.
// - NotebookRecording: a recording's audio on the device before anything else happens
//   to it (RecordingJournal, in 2 s pieces from PageAudioWriter), so a recording is
//   never lost (Japanese Maple issue #97).
// - NotebookPaper: pages drawn as paper, and paper stacks (SwiftUI only; colours come
//   from each app's theme).

import PackageDescription

let package = Package(
  name: "Notebook",
  platforms: [.macOS(.v14), .iOS(.v17)],
  products: [
    .library(name: "NotebookKit", targets: ["NotebookKit"]),
    .library(name: "NotebookEditor", targets: ["NotebookEditor"]),
    .library(name: "NotebookPaper", targets: ["NotebookPaper"]),
    .library(name: "NotebookRecording", targets: ["NotebookRecording"]),
  ],
  targets: [
    .target(name: "NotebookKit", swiftSettings: [.swiftLanguageMode(.v5)]),
    .target(
      name: "NotebookEditor",
      resources: [.copy("Resources/NotebookEditor")],
      swiftSettings: [.swiftLanguageMode(.v5)]
    ),
    .target(name: "NotebookPaper", swiftSettings: [.swiftLanguageMode(.v5)]),
    .target(name: "NotebookRecording", swiftSettings: [.swiftLanguageMode(.v5)]),
    .testTarget(name: "NotebookRecordingTests", dependencies: ["NotebookRecording"]),
    .testTarget(name: "NotebookKitTests", dependencies: ["NotebookKit"]),
    .testTarget(name: "NotebookEditorTests", dependencies: ["NotebookEditor"]),
  ]
)
