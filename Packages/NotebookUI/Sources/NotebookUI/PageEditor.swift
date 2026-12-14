// PageEditor.swift: the shared page editor (NotebookEditor's PageBridge) on a file in
// the notebooks folder, through a PageSession.
//
// The page's file is the only thing that crosses: the editor asks for it with "load",
// sends each change with "changed", and the session writes it to disk. Its title is
// the first line of the page; leaving it renames the file ("rename").

import NotebookEditor
import NotebookKit
import SwiftUI
import WebKit

#if os(macOS)
typealias PageRepresentable = NSViewRepresentable
#else
typealias PageRepresentable = UIViewRepresentable
#endif

public struct PageEditor: PageRepresentable {
  let session: PageSession
  @Environment(\.colorScheme) private var colorScheme
  @ScaledMetric private var textSize = 16.0

  public init(session: PageSession) { self.session = session }

  public func makeCoordinator() -> FilePageBridge { FilePageBridge(session: session) }
  #if os(macOS)
  public func makeNSView(context: Context) -> WKWebView { context.coordinator.makeView() }
  public func updateNSView(_ view: WKWebView, context: Context) { context.coordinator.presentation = presentation }
  public static func dismantleNSView(_ view: WKWebView, coordinator: FilePageBridge) { coordinator.dismantle(view) }
  #else
  public func makeUIView(context: Context) -> WKWebView { context.coordinator.makeView() }
  public func updateUIView(_ view: WKWebView, context: Context) { context.coordinator.presentation = presentation }
  public static func dismantleUIView(_ view: WKWebView, coordinator: FilePageBridge) { coordinator.dismantle(view) }
  #endif

  private var presentation: PagePresentation {
    PagePresentation(dark: colorScheme == .dark, textSize: textSize, fullScreen: true, status: session.status)
  }
}

/// The page editor on one file. Recording and chat aren't in Just Maple yet.
@MainActor
public final class FilePageBridge: PageBridge {
  private let session: PageSession

  init(session: PageSession) {
    self.session = session
    super.init()
    session.onReload = { [weak self] file in self?.reload(content: file.content, sha256: file.sha256) }
    session.onPlace = { [weak self] in self?.place() }
  }

  public override var opensLinksOutside: Bool { true }

  /// Closing: a title still being typed renames the page and saves on their way land.
  /// The page is let go after that, two seconds at most.
  public override func dismantle(_ view: WKWebView) {
    let session = session
    Task { @MainActor in
      await settle()
      await session.settle()
      super.dismantle(view)
    }
  }

  /// The web process stopped: open the page again.
  public override func contentProcessStopped(_ view: WKWebView) {
    view.load(URLRequest(url: Self.origin))
  }

  public override func load() async throws -> [String: Any] {
    let file = try await session.open()
    place()
    return ["kind": "memo", "folder": session.folderAddress, "title": session.page.title,
            "content": file.content, "sha256": file.sha256, "nativePagePosition": true,
            "fullScreen": true, "chat": NSNull()]
  }

  public override func changed(_ content: String, base: String?) async throws {
    session.save(content)
  }

  public override func rename(to title: String) async throws -> String {
    try await session.rename(to: title).title
  }

  public override func turn(_ direction: Int) async throws {
    await session.settle()
    await session.store?.turn(from: session.page, by: direction)
  }

  public override func search(_ query: String) async throws -> [[String: String]] {
    let query = query.lowercased()
    guard let store = session.store else { return [] }
    return store.pages
      .filter { $0.pageID != nil && $0.id != session.page.id && (query.isEmpty || $0.title.lowercased().contains(query)) }
      .map { ["pageId": $0.pageID!, "title": $0.title, "type": "memo", "detail": $0.notebook] }
  }

  public override func openLink(_ id: String) async throws {
    guard let store = session.store else { throw CancellationError() }
    await session.settle()
    guard await store.openLink(id) else { throw NotebookError.notFound("That page") }
  }

  public override func image(at address: String) async throws -> Data? {
    guard address.hasPrefix("jm:"), let library = session.library else { throw URLError(.badURL) }
    return try await library.file(at: address.dropFirst(3).split(separator: "/").map(String.init))
  }

  public override func insertImage(_ bytes: Data, mime: String, extension ext: String) async throws -> Any {
    guard let library = session.library else { throw CancellationError() }
    return try await library.insertImage(bytes, extension: ext, beside: session.page)
  }

  public override func record(_ type: String, _ body: [String: Any]) async throws -> Any {
    throw NotYet(feature: "Recording")
  }

  public override func openChat() throws { throw NotYet(feature: "Chat") }

  private func place() {
    Task { @MainActor [weak self] in
      guard let self else { return }
      let found = await session.place()
      tellPlace(at: found.at, of: found.of, previous: found.previous, next: found.next)
    }
  }
}

private struct NotYet: LocalizedError {
  let feature: String
  var errorDescription: String? { "\(feature) isn’t in Just Maple yet." }
}
