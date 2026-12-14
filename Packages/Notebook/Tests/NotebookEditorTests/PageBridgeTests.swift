import CryptoKit
import Foundation
import Testing
import WebKit
@testable import NotebookEditor

/// A page kept in memory: what the editor loads, and what it sends back.
@MainActor
final class MemoryPage: PageBridge {
  var content = "---\nid: 7f0c1a52-1111-4222-8333-944445555666\ntype: memo\n---\n\nFirst page\n\nHello from the bridge.\n"
  var saved: [String] = []
  var renamedTo: [String] = []
  var failures: [String] = []

  override func load() async throws -> [String: Any] {
    return ["kind": "memo", "folder": "test:", "title": "First page", "content": content,
     "sha256": SHA256.hash(data: Data(content.utf8)).map { String(format: "%02x", $0) }.joined(), "nativePagePosition": true, "fullScreen": true, "chat": NSNull()]
  }

  override func changed(_ content: String, base: String?) async throws { saved.append(content) }
  override func rename(to title: String) async throws -> String { renamedTo.append(title); return title }
  override func failed(_ message: String) { failures.append(message) }
}

@MainActor
struct PageBridgeTests {
  private func until(_ seconds: Double = 15, _ check: () async throws -> Bool) async throws {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
      if try await check() { return }
      try await Task.sleep(for: .milliseconds(100))
    }
    Issue.record("Timed out")
    throw CancellationError()
  }

  @Test func thePageOpensWithItsContentAndSendsEditsBack() async throws {
    let page = MemoryPage()
    let web = page.makeView()
    defer { page.dismantle(web) }
    try await until { (try? await web.evaluateJavaScript("document.querySelector('.ProseMirror')?.textContent ?? ''") as? String)?.contains("Hello from the bridge") == true }
    #expect(page.loaded)
    _ = try await web.callAsyncJavaScript("""
      const p = [...document.querySelectorAll('.ProseMirror p')].find(p => p.textContent.includes('Hello'));
      const range = document.createRange(); range.selectNodeContents(p); range.collapse(false);
      const selection = getSelection(); selection.removeAllRanges(); selection.addRange(range);
      document.querySelector('.ProseMirror').focus();
      document.execCommand('insertText', false, ' Typed.');
      """, arguments: [:], in: nil, contentWorld: .page)
    try await until { page.saved.last?.contains("Hello from the bridge. Typed.") == true }
    #expect(page.saved.last?.contains("id: 7f0c1a52-1111-4222-8333-944445555666") == true, "the frontmatter is kept")
  }

  @Test func aVersionFromElsewhereReplacesWhatThePageShows() async throws {
    let page = MemoryPage()
    let web = page.makeView()
    defer { page.dismantle(web) }
    try await until { page.loaded }
    try await until { (try? await web.evaluateJavaScript("!!document.querySelector('.ProseMirror')") as? Bool) == true }
    page.reload(content: "---\nid: 7f0c1a52-1111-4222-8333-944445555666\ntype: memo\n---\n\nFirst page\n\nWritten in Obsidian.\n",
                sha256: String(repeating: "1", count: 64))
    try await until { (try? await web.evaluateJavaScript("document.querySelector('.ProseMirror').textContent") as? String)?.contains("Written in Obsidian") == true }
  }

  @Test func failuresAreReportedUntilThePageIsLetGo() throws {
    let page = MemoryPage()
    let web = page.makeView()
    page.webView(web, didFailProvisionalNavigation: nil, withError: URLError(.fileDoesNotExist))
    page.webView(web, didFail: nil, withError: URLError(.cancelled))
    page.dismantle(web)
    page.webViewWebContentProcessDidTerminate(web)
    #expect(page.failures == ["The editor couldn’t open."])
  }

  @Test func aPasteOverTheLimitIsRefusedInWords() throws {
    let page = MemoryPage()
    let big = Data(count: 20_000_001).base64EncodedString()
    #expect(throws: ImageTooLarge.self) { try page.pastedImage(["bytes": big, "extension": "png"]) }
    let (bytes, mime, ext) = try page.pastedImage(["bytes": Data([1, 2, 3]).base64EncodedString(), "mime": "image/jpeg"])
    #expect(bytes.count == 3 && mime == "image/jpeg" && ext == "jpeg")
  }
}
