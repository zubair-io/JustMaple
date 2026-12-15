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

/// The page editor on one file. Chat isn't in Just Maple yet.
@MainActor
public final class FilePageBridge: PageBridge {
  private let session: PageSession

  init(session: PageSession) {
    self.session = session
    super.init()
    session.onReload = { [weak self] file in self?.reload(content: file.content, sha256: file.sha256) }
    session.onPlace = { [weak self] in self?.place() }
    session.onHome = { [weak self] in self?.goHome() }
  }

  public override func zoomed(percent: Int, home: Bool) {
    session.zoomPercent = percent
    session.atHome = home
  }

  public override var opensLinksOutside: Bool { true }

  /// Closing: a title still being typed renames the page and saves on their way land.
  /// The page is let go after that, two seconds at most.
  public override func dismantle(_ view: WKWebView) {
    let session = session
    Task { @MainActor in
      await settle()
      await session.settle()
      self.recorderWatch?.cancel()
      self.recorderWatch = nil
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
    // A page opened to record (Siri): ask once its editor is listening.
    session.onRecordNow = nil
    Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(700))
      guard let self, !self.isDismantled else { return }
      self.session.onRecordNow = { [weak self] in self?.send("notebookrecordnow", detail: NSNull()) }
    }
    return ["kind": "memo", "folder": session.folderAddress, "title": session.page.title,
            "content": file.content, "sha256": file.sha256, "nativePagePosition": true,
            "fullScreen": true, "chat": NSNull(), "nativeHome": true]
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

  // MARK: Recording: the app's recorder (PageRecorder), as in Japanese Maple.

  public override func record(_ type: String, _ body: [String: Any]) async throws -> Any {
    let page = session.page
    switch type {
    case "recordStart":
      let live = try await PageRecorder.shared.start(notebook: page.notebook, folder: page.folder)
      followRecorder()
      return Self.recording(live)
    case "recordStop":
      do {
        let (id, done) = try await PageRecorder.shared.stop()
        return ["id": id, "src": done.src, "duration": done.duration] as [String: Any]
      } catch PageRecorder.RecorderError.waiting {
        // Safe on this device and still being saved: not a failure the page reports.
        return ["waiting": true] as [String: Any]
      }
    case "recordState":
      // A block that waits for audio this page's recorder is not making: where it stands.
      if body["ask"] as? String == "status" {
        guard let id = body["id"] as? String else { throw URLError(.badURL) }
        guard let done = PageRecorder.shared.known(id) else { return NSNull() }
        return ["chunks": 1, "seconds": done.duration, "idleMs": 0, "src": done.src] as [String: Any]
      }
      // Pieces kept by a server: Just Maple has none, its pieces are all on this device.
      if body["ask"] as? String == "keep" { throw URLError(.unsupportedURL) }
      if let library = session.library { PageRecorder.shared.resume(library: library) }
      followRecorder()
      return Self.recorderState()
    case "recordSettled":
      guard let id = body["id"] as? String else { throw URLError(.badURL) }
      PageRecorder.shared.settled(id)
      return NSNull()
    case "recordTranscript":
      // `jm:<notebook>/<folder>/assets/<hash>.m4a`
      guard let address = body["address"] as? String, address.hasPrefix("jm:"), let library = session.library else {
        throw URLError(.badURL)
      }
      let parts = address.dropFirst(3).split(separator: "/").map(String.init)
      guard parts.count >= 2 else { throw URLError(.badURL) }
      let src = parts.suffix(2).joined(separator: "/")
      switch await PageTranscriber.shared.state(notebook: parts[0], src: src, in: library) {
      case .ready(let found):
        // The panel lights each word as it is said: the segments, with their words' times.
        let segments = found.segments.map { segment -> [String: Any] in
          var out: [String: Any] = ["start": segment.start, "end": segment.end, "text": segment.text]
          if let words = segment.words {
            out["words"] = words.map { ["text": $0.text, "start": $0.start, "end": $0.end] as [String: Any] }
          }
          return out
        }
        return ["state": "ready", "text": found.text, "segments": segments] as [String: Any]
      case .pending: return ["state": "pending", "text": NSNull()] as [String: Any]
      case .none:
        // Made on the device: start it now if it was never made (an older recording).
        PageTranscriber.shared.transcribe(notebook: parts[0], folder: parts.dropFirst().dropLast(2).joined(separator: "/"),
                                          src: src, in: library)
        return ["state": "pending", "text": NSNull()] as [String: Any]
      }
    default: throw URLError(.unsupportedURL)
    }
  }

  private var recorderWatch: Task<Void, Never>?

  /// Tells the page how the app's recording is going whenever it changes (and four
  /// times a second while it runs), so a page opened mid-recording shows it too.
  private func followRecorder() {
    guard recorderWatch == nil else { return }
    recorderWatch = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        guard let self, !self.isDismantled, self.view != nil else { return }
        self.send("notebookrecording", detail: Self.recorderState())
        if PageRecorder.shared.busy {
          try? await Task.sleep(for: .milliseconds(250))
        } else {
          await withCheckedContinuation { (resume: CheckedContinuation<Void, Never>) in
            withObservationTracking {
              _ = PageRecorder.shared.live
              _ = PageRecorder.shared.finished
              _ = PageRecorder.shared.stopping
              _ = PageRecorder.shared.pending
            } onChange: { resume.resume() }
          }
        }
      }
    }
  }

  private static func recording(_ live: PageRecorder.Live) -> [String: Any] {
    ["id": live.id, "title": live.title, "startedAt": live.startedAt.timeIntervalSince1970 * 1000]
  }

  private static func recorderState() -> [String: Any] {
    let recorder = PageRecorder.shared
    return [
      "live": recorder.live.map(recording) ?? NSNull(),
      "elapsed": recorder.elapsed,
      "levels": recorder.levels,
      "stopping": recorder.stopping,
      "finished": recorder.finished.mapValues { ["src": $0.src, "duration": $0.duration] as [String: Any] },
      // On this device, not in the notebook yet: true once writing it there failed.
      "pending": recorder.pending,
    ]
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
