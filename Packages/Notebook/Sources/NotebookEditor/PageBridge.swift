// PageBridge.swift: the TipTap page (the editor built by Japanese Maple's
// scripts/build-apple-notebook.ts) in a web view, and the messages between the two.
//
// The bridge owns everything both apps do the same way: the web view and its
// settings, serving the editor's files, the page's theme, text size, status and chat
// button, telling the page where it is in its notebook, a new version from elsewhere,
// pasted images, and what happens when the editor fails or closes. What a page *is*
// (a file in iCloud Drive, or a page on the server with an offline copy) belongs to
// the app: each app subclasses PageBridge and answers the page's requests (load,
// changed, rename, turn, search, image, …) where it keeps its pages.
//
// The message protocol (the page's `window.webkit.messageHandlers.notebook`):
//   requests  load, ready, changed, rename, settleName, turn, search, openLink, image,
//             insertImage, memoPagePosition, record*, openChat
//   events    notebookpresentation, notebookstatus, notebookchat, notebookreload,
//             notebookplace, notebookrecording (sent with `send(_:detail:)`)

import OSLog
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// How the page looks: sent to it whenever it changes.
public struct PagePresentation: Equatable {
  public var dark: Bool
  public var textSize: Double
  public var fullScreen: Bool
  /// Shown under the page's title (Offline, Changed elsewhere, Not saved: …).
  public var status: String?
  /// The footer's chat button: its label and unread count. Nil, no button.
  public var chat: PageChat?

  public init(dark: Bool = false, textSize: Double = 16, fullScreen: Bool = true, status: String? = nil, chat: PageChat? = nil) {
    self.dark = dark
    self.textSize = textSize
    self.fullScreen = fullScreen
    self.status = status
    self.chat = chat
  }
}

public struct PageChat: Equatable {
  public var label: String
  public var unread: Int

  public init(label: String, unread: Int) {
    self.label = label
    self.unread = unread
  }
}

/// A request the page made that this app can't answer.
public struct PageUnsupported: LocalizedError {
  public let what: String
  public init(_ what: String) { self.what = what }
  public var errorDescription: String? { "\(what) isn’t available here." }
}

@MainActor
open class PageBridge: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate, WKUIDelegate, WKURLSchemeHandler {
  public static let origin = URL(string: "maple-notebook://editor/index.html")!
  private static let log = Logger(subsystem: "NotebookEditor", category: "PageBridge")

  public private(set) weak var view: WKWebView?
  /// The page has asked for its content: events reach it from now on.
  public private(set) var loaded = false
  public private(set) var isDismantled = false
  private var readyPending = false
  private var readyRequested = false
  private var shownPresentation: PagePresentation?
  private var shownChat: PageChat??

  /// How the page looks. Setting it tells the page what changed.
  public var presentation: PagePresentation {
    didSet { present() }
  }

  public init(presentation: PagePresentation = PagePresentation()) {
    self.presentation = presentation
    super.init()
  }

  // MARK: What each app decides

  /// The bundle whose `NotebookEditor` folder holds index.html, editor.js, editor.css
  /// and the Lato web fonts. Each app ships the editor it builds.
  open var editorBundle: Bundle { .module }
  /// The page's name for VoiceOver on the Mac.
  open var accessibilityName: String { "Page editor" }
  /// A link tapped in the page opens in the browser. Off, every navigation is refused.
  open var opensLinksOutside: Bool { false }
  /// Where the page remembers which of its inner pages was open (one per account).
  open var pagePositionScope: String { "local" }
  /// The page's own paper shows through the web view (a full-screen page). Off, the web
  /// view keeps the system's background (a page inside a card).
  open var transparentBackground: Bool { true }
  /// The largest image that can be pasted.
  open var imageByteLimit: Int { 20_000_000 }

  /// The page and its content: kind, folder, title, content, sha256, and what else the
  /// page should know (bodyOnly, chat, fullScreen, nativePagePosition).
  open func load() async throws -> [String: Any] { throw PageUnsupported("Opening a page") }
  /// The editor's content after an edit, and the version it was made on.
  open func changed(_ content: String, base: String?) async throws { throw PageUnsupported("Saving") }
  /// The title (the page's first line) was left: rename the page. Returns the title it got.
  open func rename(to title: String) async throws -> String { throw PageUnsupported("Renaming") }
  /// The writer left the page: the file name may follow the title now.
  open func settleName() async throws {}
  /// Turn to the next (1) or previous (−1) page. The page saved what was waiting first.
  open func turn(_ direction: Int) async throws { throw PageUnsupported("Turning the page") }
  /// Pages to link to: pageId, title, type and detail.
  open func search(_ query: String) async throws -> [[String: String]] { [] }
  open func openLink(_ id: String) async throws { throw PageUnsupported("Opening a link") }
  /// The bytes of an image or recording the page shows, by its address; nil when it is missing.
  open func image(at address: String) async throws -> Data? { nil }
  /// Keeps a pasted image beside the page. Returns what the page puts in its Markdown.
  open func insertImage(_ bytes: Data, mime: String, extension ext: String) async throws -> Any {
    throw PageUnsupported("Pasting an image")
  }
  /// Recording on the page (recordStart, recordStop, recordState, recordSettled, recordTranscript).
  open func record(_ type: String, _ body: [String: Any]) async throws -> Any { throw PageUnsupported("Recording") }
  open func openChat() throws { throw PageUnsupported("Chat") }
  /// The page's zoom in whole percent, and whether it is at Home: the app's Home button.
  open func zoomed(percent: Int, home: Bool) {}
  /// A request answered at once, before SwiftUI can take the page down. Nil: answer it
  /// with the async methods above.
  open func respondNow(_ type: String, _ body: [String: Any]) throws -> Any? { nil }

  /// The page is on screen with its fonts.
  open func ready() {}
  /// Something went wrong that the page can't show itself, in words.
  open func failed(_ message: String) {}
  /// A request was refused for a reason the reader should see (an image too large).
  open func explain(_ message: String) {}
  /// The editor's web process stopped.
  open func contentProcessStopped(_ view: WKWebView) { failed("The editor stopped. Reload it to continue.") }

  // MARK: The web view

  public func makeView() -> WKWebView {
    let config = WKWebViewConfiguration()
    #if os(macOS)
    config.preferences.tabFocusesLinks = true
    #endif
    config.websiteDataStore = .nonPersistent()
    config.setURLSchemeHandler(self, forURLScheme: "maple-notebook")
    config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "notebook")
    let view = PageWebView(frame: .zero, configuration: config)
    #if os(macOS)
    view.setAccessibilityLabel(accessibilityName)
    view.allowsMagnification = false
    if transparentBackground { view.setValue(false, forKey: "drawsBackground") }
    #else
    // The page's own pinch zooms its ink canvas (memo-pages design §3.3): the web view
    // never zooms itself, so the pinch reaches the page.
    view.scrollView.minimumZoomScale = 1
    view.scrollView.maximumZoomScale = 1
    view.scrollView.bouncesZoom = false
    if transparentBackground {
      view.isOpaque = false
      view.backgroundColor = .clear
    }
    #endif
    view.navigationDelegate = self
    view.uiDelegate = self
    self.view = view
    view.load(URLRequest(url: Self.origin))
    revealIfReady()
    viewMade(view)
    return view
  }

  /// The web view is made and loading the editor.
  open func viewMade(_ view: WKWebView) {}

  /// Lets the page go at once.
  open func dismantle(_ view: WKWebView) {
    isDismantled = true
    view.configuration.userContentController.removeScriptMessageHandler(forName: "notebook", contentWorld: .page)
    view.navigationDelegate = nil
    view.stopLoading()
    if self.view === view { self.view = nil }
  }

  /// Before the page closes: a title still being typed is saved and saves on their way
  /// reach the app. Never waits more than two seconds.
  public func settle() async {
    guard let view, loaded, !isDismantled else { return }
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
      var waiting = true
      let finish = { if waiting { waiting = false; done.resume() } }
      view.callAsyncJavaScript("await window.notebookSettle?.()", arguments: [:], in: nil, in: .page) { _ in finish() }
      Task { @MainActor in
        try? await Task.sleep(for: .seconds(2))
        finish()
      }
    }
  }

  // MARK: Telling the page

  /// Sends an event to the page (`window` CustomEvent with `detail`).
  public func send(_ event: String, detail: Any) {
    guard let view, loaded, !isDismantled else { return }
    view.callAsyncJavaScript("window.dispatchEvent(new CustomEvent(name, { detail }))",
                             arguments: ["name": event, "detail": detail], in: nil, in: .page) { Self.logFailure($0, event) }
  }

  /// Back to Home: the page fits the screen again (the app's Home button).
  public func goHome() {
    send("notebookhome", detail: true)
  }

  /// A version of the page from elsewhere: the editor shows it.
  public func reload(content: String, sha256: String) {
    send("notebookreload", detail: ["content": content, "sha256": sha256])
  }

  /// Where the page is in its notebook, and its neighbours' titles and text: the footer's
  /// "2 of 5" and its arrows, and the page under an edge drag.
  public func tellPlace(at: Int, of: Int, previous: (title: String, content: String)?, next: (title: String, content: String)?) {
    func sheet(_ found: (title: String, content: String)?) -> Any {
      found.map { ["title": $0.title, "content": $0.content] } ?? NSNull()
    }
    send("notebookplace", detail: ["at": at, "of": of, "previous": sheet(previous), "next": sheet(next)] as [String: Any])
  }

  private func present() {
    guard let view, loaded, !isDismantled else { return }
    let latest = presentation
    if shownChat == nil || shownChat! != latest.chat {
      shownChat = .some(latest.chat)
      send("notebookchat", detail: ["label": latest.chat?.label ?? NSNull(), "unread": latest.chat?.unread ?? 0] as [String: Any])
    }
    guard latest != shownPresentation else { return }
    if latest.status != shownPresentation?.status || shownPresentation == nil {
      send("notebookstatus", detail: latest.status ?? "")
    }
    shownPresentation = latest
    view.callAsyncJavaScript(
      "document.documentElement.dataset.airportTheme = theme; document.documentElement.style.fontSize = size + 'px'; window.dispatchEvent(new CustomEvent('notebookpresentation', { detail: fullScreen }))",
      arguments: ["theme": latest.dark ? "dark" : "light", "size": latest.textSize, "fullScreen": latest.fullScreen],
      in: nil, in: .page) { Self.logFailure($0, "Apply appearance") }
  }

  /// Tells the page everything again (it has just loaded).
  private func presentAgain() {
    shownPresentation = nil
    shownChat = nil
    present()
  }

  private func revealIfReady() {
    guard !isDismantled, readyPending, !readyRequested, let view else { return }
    readyRequested = true
    view.callAsyncJavaScript("await document.fonts.ready; return true", arguments: [:], in: nil, in: .page) { [weak self] result in
      guard let self, !self.isDismantled else { return }
      Self.logFailure(result, "Prepare editor fonts")
      switch result {
      case .success:
        self.presentAgain()
        self.ready()
      case .failure: self.failed("The editor couldn’t finish opening.")
      }
    }
  }

  public static func logFailure(_ result: Result<Any, Error>, _ operation: String) {
    if case .failure(let error) = result {
      let failure = error as NSError
      log.error("\(operation, privacy: .public) failed (\(failure.domain, privacy: .public) \(failure.code))")
    }
  }

  // MARK: Web view delegate

  /// The app records a page's audio itself. The page never gets the microphone or camera:
  /// an older page that asked took the whole app down (Zubair 2026-12-11, pressing Record).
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
    if opensLinksOutside, action.navigationType == .linkActivated, let url = action.request.url,
       ["http", "https", "mailto"].contains(url.scheme) {
      #if os(iOS)
      UIApplication.shared.open(url)
      #else
      NSWorkspace.shared.open(url)
      #endif
    }
    decisionHandler(.cancel)
  }

  public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    navigationFailed(error)
  }

  public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    navigationFailed(error)
  }

  public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    guard !isDismantled else { return }
    Self.log.error("Editor web content process stopped")
    loaded = false
    readyPending = false
    readyRequested = false
    contentProcessStopped(webView)
  }

  private func navigationFailed(_ error: Error) {
    guard !isDismantled, (error as? URLError)?.code != .cancelled else { return }
    Self.logFailure(.failure(error), "Open editor")
    failed("The editor couldn’t open.")
  }

  private static let resourceTypes = [
    "/index.html": "text/html", "/editor.js": "application/javascript", "/editor.css": "text/css",
    "/Lato-Regular.woff2": "font/woff2", "/Lato-Bold.woff2": "font/woff2",
    "/Lato-Light.woff2": "font/woff2", "/Lato-Black.woff2": "font/woff2",
  ]

  public func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
    guard let url = task.request.url, url.host == "editor", url.query == nil,
          let mime = Self.resourceTypes[url.path],
          let asset = editorBundle.url(forResource: url.lastPathComponent, withExtension: nil, subdirectory: "NotebookEditor") else {
      task.didFailWithError(URLError(.fileDoesNotExist))
      return
    }
    do {
      let data = try Data(contentsOf: asset)
      task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count,
                                  textEncodingName: mime.hasPrefix("font/") ? nil : "utf-8"))
      task.didReceive(data)
      task.didFinish()
    } catch { task.didFailWithError(error) }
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
    switch type {
    case "ready":
      readyPending = true
      revealIfReady()
      replyHandler(NSNull(), nil)
      return
    case "memoPagePosition":
      do { replyHandler(try pagePosition(body), nil) } catch { replyHandler(nil, error.localizedDescription) }
      return
    default: break
    }
    do {
      if let now = try respondNow(type, body) {
        if type == "load" { opened() }
        replyHandler(now, nil)
        return
      }
    } catch {
      replyHandler(nil, error.localizedDescription)
      return
    }
    Task { @MainActor in
      do { replyHandler(try await respond(type, body), nil) }
      catch {
        let message = error.localizedDescription
        if error is ImageTooLarge, !isDismantled { explain(message) }
        replyHandler(nil, message)
      }
    }
  }

  /// The page has its content: tell it how to look.
  private func opened() {
    loaded = true
    presentAgain()
  }

  private func respond(_ type: String, _ body: [String: Any]) async throws -> Any {
    switch type {
    case "load":
      let reply = try await load()
      opened()
      return reply
    case "changed":
      guard let content = body["content"] as? String else { throw URLError(.cannotDecodeContentData) }
      let base = body["base"] as? String
      if let base {
        guard base.utf8.count == 64, base.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
          throw URLError(.cannotDecodeContentData)
        }
      }
      try await changed(content, base: base)
      return NSNull()
    case "rename":
      guard let title = (body["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
            !title.isEmpty, title.count <= 255 else { throw URLError(.badURL) }
      return ["title": try await rename(to: title)]
    case "settleName":
      try await settleName()
      return NSNull()
    case "turn":
      guard let direction = body["direction"] as? Int, direction == 1 || direction == -1 else { throw URLError(.badURL) }
      try await turn(direction)
      return NSNull()
    case "search":
      return Array(try await search((body["q"] as? String) ?? "").prefix(8))
    case "openLink":
      guard let id = body["id"] as? String else { throw URLError(.badURL) }
      try await openLink(id)
      return NSNull()
    case "image":
      guard let address = body["address"] as? String,
            let mime = UTType(filenameExtension: (address as NSString).pathExtension),
            mime.conforms(to: .image) || mime.conforms(to: .audio) else { throw URLError(.badURL) }
      guard let bytes = try await image(at: address) else { return NSNull() }
      return ["mime": mime.preferredMIMEType ?? "application/octet-stream", "bytes": bytes.base64EncodedString()]
    case "insertImage":
      let (bytes, mime, ext) = try pastedImage(body)
      return try await insertImage(bytes, mime: mime, extension: ext)
    case "recordStart", "recordStop", "recordState", "recordSettled", "recordTranscript":
      return try await record(type, body)
    case "openChat":
      try openChat()
      return NSNull()
    case "zoom":
      zoomed(percent: body["percent"] as? Int ?? 100, home: body["home"] as? Bool ?? true)
      return NSNull()
    default:
      throw URLError(.unsupportedURL)
    }
  }

  /// Which inner page of a memo was open. The web view keeps no website data, so the app
  /// stores only page identifiers: no file names or content.
  private func pagePosition(_ body: [String: Any]) throws -> Any {
    guard let book = body["book"] as? String, let id = UUID(uuidString: book) else {
      throw PageUnsupported("That notebook page")
    }
    let key = "jm.memo.page.\(pagePositionScope).\(id.uuidString)"
    if let value = body["page"] as? String {
      guard UUID(uuidString: value) != nil else { throw PageUnsupported("That memo page") }
      UserDefaults.standard.set(value, forKey: key)
    }
    return UserDefaults.standard.string(forKey: key) as Any? ?? NSNull()
  }

  /// A pasted image's bytes, its media type and its file extension, within the limit.
  public func pastedImage(_ body: [String: Any]) throws -> (Data, String, String) {
    // The editor names the extension even when a paste has no media type.
    let ext = (body["extension"] as? String)?.lowercased()
    let extensionType = ext.flatMap { UTType(filenameExtension: $0)?.preferredMIMEType }
    guard let encoded = body["bytes"] as? String,
          let mime = extensionType ?? (body["mime"] as? String) else { throw URLError(.cannotDecodeContentData) }
    let limit = imageByteLimit
    guard encoded.utf8.count <= ((limit + 2) / 3) * 4 else { throw ImageTooLarge() }
    guard let bytes = Data(base64Encoded: encoded) else { throw URLError(.cannotDecodeContentData) }
    guard bytes.count <= limit else { throw ImageTooLarge() }
    return (bytes, mime, ext ?? UTType(mimeType: mime)?.preferredFilenameExtension ?? "png")
  }
}

/// Thrown when a pasted image is over the limit; the reader is told.
public struct ImageTooLarge: LocalizedError {
  public init() {}
  public var errorDescription: String? { "This image is too large to paste. Choose an image under 20 MB." }
}

/// The page editor's web view. On iPad the Pencil always draws on a page (the ink layer
/// takes its strokes, in format mode as well as with a tool on), so the system's
/// handwriting-to-text (Scribble) is switched off for the page: WebKit's Scribble
/// interaction is removed from the web content, so Pencil strokes are never also read
/// as handwriting that types text or moves the caret. The keyboard, finger selection and
/// Scribble in native text fields are unaffected.
public final class PageWebView: WKWebView {
  #if os(iOS)
  public override func didMoveToWindow() {
    super.didMoveToWindow()
    removeScribble()
    removeFormBar()
  }

  public override func layoutSubviews() {
    super.layoutSubviews()
    removeScribble()
    removeFormBar()
  }

  // MARK: No form bar over the keyboard

  /// WebKit puts a bar over the keyboard (previous, next, Done) as for a web form. A page
  /// is one text, so the bar has nothing to move between (Zubair 2026-12-15). WebKit has
  /// no setting for it: the content view (the view that takes the keyboard) is given a
  /// subclass whose accessory is nothing.
  private func removeFormBar() {
    for view in scrollView.subviews where String(describing: type(of: view)).hasPrefix("WKContent") {
      guard let plain: AnyClass = object_getClass(view), !NSStringFromClass(plain).hasSuffix("_NoFormBar"),
            let bare = Self.noFormBar(plain) else { continue }
      object_setClass(view, bare)
      view.reloadInputViews()
    }
  }

  private static var noFormBarClasses: [String: AnyClass] = [:]

  private static func noFormBar(_ base: AnyClass) -> AnyClass? {
    let name = NSStringFromClass(base) + "_NoFormBar"
    if let made = noFormBarClasses[name] ?? NSClassFromString(name) { return made }
    guard let made = objc_allocateClassPair(base, name, 0) else { return nil }
    let nothing: @convention(block) (AnyObject) -> AnyObject? = { _ in nil }
    for selector in [#selector(getter: UIResponder.inputAccessoryView), #selector(getter: UIResponder.inputAccessoryViewController)] {
      guard let method = class_getInstanceMethod(base, selector) else { continue }
      class_addMethod(made, selector, imp_implementationWithBlock(nothing), method_getTypeEncoding(method))
    }
    objc_registerClassPair(made)
    noFormBarClasses[name] = made
    return made
  }

  /// WebKit's content view sits directly in the scroll view; it (re)installs its
  /// Scribble interaction when it joins a window or its web process restarts.
  private var contentViews: [UIView] { [self, scrollView] + scrollView.subviews }

  // UIIndirectScribbleInteraction is generic in Swift, so match it (and subclasses) by class.
  private static let scribbleClasses = ["UIIndirectScribbleInteraction", "UIScribbleInteraction"]
    .compactMap(NSClassFromString)

  private static func isScribble(_ interaction: UIInteraction) -> Bool {
    scribbleClasses.contains { (interaction as AnyObject).isKind(of: $0) }
  }

  public func removeScribble() {
    for view in contentViews {
      for interaction in view.interactions where Self.isScribble(interaction) { view.removeInteraction(interaction) }
    }
  }

  /// The Scribble interactions anywhere under `root` (tests).
  public static func scribbleInteractions(under root: UIView) -> Int {
    var stack = [root], count = 0
    while let view = stack.popLast() {
      count += view.interactions.filter(isScribble).count
      stack.append(contentsOf: view.subviews)
    }
    return count
  }
  #endif
}
