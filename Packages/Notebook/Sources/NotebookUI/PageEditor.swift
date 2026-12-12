// PageEditor.swift: the TipTap page (the same editor as the web, built by Japanese
// Maple's scripts/build-apple-notebook.ts) in a web view, wired to a PageSession.
//
// The page's file is the only thing that crosses: the editor asks for it with "load",
// sends each change with "changed", and the session writes it to disk. Its title is
// the first line of the page; leaving it renames the file ("rename").

import NotebookKit
import OSLog
import SwiftUI
import UniformTypeIdentifiers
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

  public func makeCoordinator() -> Coordinator { Coordinator(session: session) }
  #if os(macOS)
  public func makeNSView(context: Context) -> WKWebView { context.coordinator.makeView() }
  public func updateNSView(_ view: WKWebView, context: Context) { context.coordinator.update(self) }
  public static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) { coordinator.dismantle(view) }
  #else
  public func makeUIView(context: Context) -> WKWebView { context.coordinator.makeView() }
  public func updateUIView(_ view: WKWebView, context: Context) { context.coordinator.update(self) }
  public static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) { coordinator.dismantle(view) }
  #endif

  @MainActor
  public final class Coordinator: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate, WKUIDelegate, WKURLSchemeHandler {
    private static let log = Logger(subsystem: "NotebookUI", category: "PageEditor")
    private static let origin = URL(string: "maple-notebook://editor/index.html")!
    private let session: PageSession
    private weak var view: WKWebView?
    private var loaded = false
    private var dismantled = false
    private var lastAppearance = ""
    private var lastStatus: String?

    init(session: PageSession) {
      self.session = session
      super.init()
      session.onReload = { [weak self] file in self?.reload(file) }
      session.onPlace = { [weak self] in self?.tellPlace() }
    }

    func makeView() -> WKWebView {
      let config = WKWebViewConfiguration()
      #if os(macOS)
      config.preferences.tabFocusesLinks = true
      #endif
      config.websiteDataStore = .nonPersistent()
      config.setURLSchemeHandler(self, forURLScheme: "maple-notebook")
      config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "notebook")
      let view = WKWebView(frame: .zero, configuration: config)
      view.navigationDelegate = self
      view.uiDelegate = self
      #if os(iOS)
      // The page's own pinch zooms its ink, so the web view never zooms itself.
      view.scrollView.minimumZoomScale = 1
      view.scrollView.maximumZoomScale = 1
      view.scrollView.bouncesZoom = false
      view.isOpaque = false
      view.backgroundColor = .clear
      #else
      view.allowsMagnification = false
      view.setValue(false, forKey: "drawsBackground")
      view.setAccessibilityLabel("Page editor")
      #endif
      self.view = view
      view.load(URLRequest(url: Self.origin))
      return view
    }

    /// Closing: a title still being typed renames the page and saves on their way land.
    /// The page is let go after that, two seconds at most.
    func dismantle(_ view: WKWebView) {
      dismantled = true
      let session = session
      view.callAsyncJavaScript("await window.notebookSettle?.()", arguments: [:], in: nil, in: .page) { _ in }
      Task { @MainActor in
        try? await Task.sleep(for: .seconds(2))
        await session.settle()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "notebook", contentWorld: .page)
        view.navigationDelegate = nil
        view.stopLoading()
      }
    }

    private var appearance = ("light", 16.0)

    func update(_ editor: PageEditor) {
      appearance = (editor.colorScheme == .dark ? "dark" : "light", editor.textSize)
      present()
    }

    /// Sends the theme, text size and status to the page when they change (and once it loads).
    private func present() {
      guard let view, loaded, !dismantled else { return }
      let (appearance, textSize) = self.appearance
      let key = "\(appearance)/\(textSize)"
      if key != lastAppearance {
        lastAppearance = key
        view.callAsyncJavaScript(
          "document.documentElement.dataset.airportTheme = theme; document.documentElement.style.fontSize = size + 'px'; window.dispatchEvent(new CustomEvent('notebookpresentation', { detail: true }))",
          arguments: ["theme": appearance, "size": textSize], in: nil, in: .page) { Self.logFailure($0, "Apply appearance") }
      }
      if session.status != lastStatus {
        lastStatus = session.status
        view.callAsyncJavaScript("window.dispatchEvent(new CustomEvent('notebookstatus', { detail: status }))",
                                 arguments: ["status": session.status ?? ""], in: nil, in: .page) { Self.logFailure($0, "Show status") }
      }
    }

    private func reload(_ file: PageFile) {
      guard let view, loaded, !dismantled else { return }
      view.callAsyncJavaScript("window.dispatchEvent(new CustomEvent('notebookreload', {detail: file}))",
                               arguments: ["file": ["content": file.content, "sha256": file.sha256]],
                               in: nil, in: .page) { Self.logFailure($0, "Reload page") }
    }

    private func tellPlace() {
      Task { @MainActor [weak self] in
        guard let self else { return }
        let place = await session.place()
        guard let view, loaded, !dismantled else { return }
        view.callAsyncJavaScript("window.dispatchEvent(new CustomEvent('notebookplace', { detail: place }))",
                                 arguments: ["place": place], in: nil, in: .page) { Self.logFailure($0, "Tell the page its place") }
      }
    }

    private static func logFailure(_ result: Result<Any, Error>, _ operation: String) {
      if case .failure(let error) = result {
        let failure = error as NSError
        log.error("\(operation, privacy: .public) failed (\(failure.domain, privacy: .public) \(failure.code))")
      }
    }

    // MARK: Web view

    /// The page never gets the microphone or camera.
    public func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                        initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
      decisionHandler(.deny)
    }

    public func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
      if action.request.url == Self.origin, action.targetFrame?.isMainFrame == true {
        decisionHandler(.allow)
        return
      }
      // A link the reader taps opens in the browser.
      if action.navigationType == .linkActivated, let url = action.request.url, ["http", "https", "mailto"].contains(url.scheme) {
        #if os(iOS)
        UIApplication.shared.open(url)
        #else
        NSWorkspace.shared.open(url)
        #endif
      }
      decisionHandler(.cancel)
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
      guard !dismantled else { return }
      Self.log.error("Editor web content process stopped; reloading")
      loaded = false
      webView.load(URLRequest(url: Self.origin))
    }

    private static let resourceTypes = [
      "/index.html": "text/html", "/editor.js": "application/javascript", "/editor.css": "text/css",
      "/Lato-Regular.woff2": "font/woff2", "/Lato-Bold.woff2": "font/woff2",
      "/Lato-Light.woff2": "font/woff2", "/Lato-Black.woff2": "font/woff2",
    ]

    public func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
      guard let url = task.request.url, url.host == "editor", url.query == nil,
            let mime = Self.resourceTypes[url.path],
            let asset = Bundle.module.url(forResource: url.lastPathComponent, withExtension: nil, subdirectory: "NotebookEditor"),
            let data = try? Data(contentsOf: asset) else {
        task.didFailWithError(URLError(.fileDoesNotExist))
        return
      }
      task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count,
                                  textEncodingName: mime.hasPrefix("font/") ? nil : "utf-8"))
      task.didReceive(data)
      task.didFinish()
    }

    public func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    // MARK: Messages from the page

    public func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                                      replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
      guard message.frameInfo.isMainFrame, message.frameInfo.request.url == Self.origin,
            let body = message.body as? [String: Any], let type = body["type"] as? String else {
        replyHandler(nil, "Invalid editor request")
        return
      }
      Task { @MainActor in
        do { replyHandler(try await respond(type, body), nil) }
        catch { replyHandler(nil, error.localizedDescription) }
      }
    }

    private func respond(_ type: String, _ body: [String: Any]) async throws -> Any {
      switch type {
      case "load":
        let file = try await session.open()
        loaded = true
        lastAppearance = ""
        lastStatus = nil
        present()
        tellPlace()
        return ["kind": "memo", "folder": session.folderAddress, "title": session.page.title,
                "content": file.content, "sha256": file.sha256, "nativePagePosition": true,
                "fullScreen": true, "chat": NSNull()] as [String: Any]
      case "ready":
        if let view {
          _ = try? await view.callAsyncJavaScript("await document.fonts.ready; return true", arguments: [:], in: nil, contentWorld: .page)
        }
        lastAppearance = ""
        present()
        return NSNull()
      case "changed":
        guard let content = body["content"] as? String else { throw URLError(.cannotDecodeContentData) }
        session.save(content)
        return NSNull()
      case "rename":
        guard let title = body["title"] as? String else { throw URLError(.badURL) }
        let renamed = try await session.rename(to: title)
        return ["title": renamed.title]
      case "turn":
        guard let direction = body["direction"] as? Int, direction == 1 || direction == -1 else { throw URLError(.badURL) }
        await session.settle()
        await session.store?.turn(from: session.page, by: direction)
        return NSNull()
      case "search":
        let query = ((body["q"] as? String) ?? "").lowercased()
        guard let store = session.store else { return [] as [Any] }
        return store.pages.filter { $0.pageID != nil && $0.id != session.page.id && (query.isEmpty || $0.title.lowercased().contains(query)) }
          .prefix(8).map { ["pageId": $0.pageID!, "title": $0.title, "type": "memo", "detail": $0.notebook] }
      case "openLink":
        guard let id = body["id"] as? String, let store = session.store else { throw URLError(.badURL) }
        await session.settle()
        guard await store.openLink(id) else { throw NotebookError.notFound("That page") }
        return NSNull()
      case "image":
        guard let address = body["address"] as? String, address.hasPrefix("jm:"), let library = session.library else {
          throw URLError(.badURL)
        }
        let parts = address.dropFirst(3).split(separator: "/").map(String.init)
        guard let leaf = parts.last, let mime = UTType(filenameExtension: (leaf as NSString).pathExtension),
              mime.conforms(to: .image) || mime.conforms(to: .audio) else { throw URLError(.badURL) }
        guard let bytes = try await library.file(at: parts) else { return NSNull() }
        return ["mime": mime.preferredMIMEType ?? "application/octet-stream", "bytes": bytes.base64EncodedString()]
      case "insertImage":
        guard let encoded = body["bytes"] as? String, encoded.utf8.count <= 28_000_000,
              let bytes = Data(base64Encoded: encoded), let library = session.library else {
          throw ImageTooLarge()
        }
        guard bytes.count <= 20_000_000 else { throw ImageTooLarge() }
        let ext = (body["extension"] as? String)
          ?? (body["mime"] as? String).flatMap { UTType(mimeType: $0)?.preferredFilenameExtension } ?? "png"
        return try await library.insertImage(bytes, extension: ext, beside: session.page)
      case "recordStart", "recordStop", "recordState", "recordSettled", "recordTranscript":
        throw NotYet(feature: "Recording")
      case "openChat":
        throw NotYet(feature: "Chat")
      default:
        throw URLError(.unsupportedURL)
      }
    }
  }
}

private struct ImageTooLarge: LocalizedError {
  var errorDescription: String? { "This image is too large to paste. Choose an image under 20 MB." }
}

private struct NotYet: LocalizedError {
  let feature: String
  var errorDescription: String? { "\(feature) isn’t in Just Maple yet." }
}
