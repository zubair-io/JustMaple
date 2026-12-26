// NotebookChat.swift: ask questions about your notes, answered by Apple's language model
// on this device. Nothing leaves the device. Private Cloud Compute, Apple's larger model
// on its servers, is built but not offered yet (`cloudAllowed`).
//
// 1. A question goes to the model with two tools: search the notebooks (titles, text
//    and recordings' transcripts) and read one page.
// 2. The model searches, reads what it needs, and answers, naming the pages it used.
// 3. The conversation continues until it is cleared. The on-device model holds about
//    4,000 tokens; when a conversation outgrows that, it starts again from the latest
//    question.

import Foundation
import FoundationModels
import NotebookKit
import Observation

@MainActor @Observable
public final class NotebookChat: Identifiable {
  public nonisolated let id = UUID()
  public struct Message: Identifiable, Equatable {
    public enum Role { case person, notes }
    public let id = UUID()
    public let role: Role
    public var text: String
  }

  public private(set) var messages: [Message] = []
  public private(set) var busy = false

  /// Apple gives Private Cloud Compute only to apps with its managed entitlement
  /// (com.apple.developer.private-cloud-compute, requested by the account holder). Turn
  /// this on in the same change that adds the entitlement.
  public static let cloudAllowed = false

  /// Use Apple's Private Cloud Compute model, not the one on this device. Off unless
  /// turned on in the chat's menu.
  public static var useCloud: Bool {
    get { cloudAllowed && UserDefaults.standard.bool(forKey: "jm.chat.cloud") }
    set { UserDefaults.standard.set(newValue, forKey: "jm.chat.cloud") }
  }

  private let library: NotebookLibrary
  /// The page open when the question was asked, so "this page" means something.
  private let openPage: @MainActor () -> NotebookPage?
  @ObservationIgnored private var session: LanguageModelSession?

  public init(library: NotebookLibrary, openPage: @escaping @MainActor () -> NotebookPage? = { nil }) {
    self.library = library
    self.openPage = openPage
  }

  /// Why chat can't answer on this device, in words; nil when it can.
  public static var unavailable: String? {
    switch SystemLanguageModel.default.availability {
    case .available: return nil
    case .unavailable(.appleIntelligenceNotEnabled):
      return "Turn on Apple Intelligence in Settings to ask about your notes."
    case .unavailable(.modelNotReady):
      return "Apple Intelligence is still getting ready on this device. Try again in a little while."
    case .unavailable(.deviceNotEligible):
      return "This device can’t run Apple Intelligence, which answers questions about your notes."
    case .unavailable:
      return "Asking about your notes isn’t available right now."
    }
  }

  public func clear() {
    messages = []
    session = nil
  }

  public func ask(_ raw: String) async {
    let question = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !question.isEmpty, !busy else { return }
    messages.append(Message(role: .person, text: question))
    if let unavailable = Self.unavailable {
      messages.append(Message(role: .notes, text: unavailable))
      return
    }
    busy = true
    defer { busy = false }
    var prompt = question
    if let page = openPage() {
      prompt = "(The open page is “\(page.title)” in the notebook “\(page.notebook)”.)\n\n" + question
    }
    do {
      messages.append(Message(role: .notes, text: try await answer(prompt)))
    } catch let error as LanguageModelError {
      if case .contextSizeExceeded = error {
        // Too long a conversation for the model: start again from this question.
        session = nil
        if let text = try? await answer(prompt) {
          messages.append(Message(role: .notes, text: text))
          return
        }
      }
      messages.append(Message(role: .notes, text: Self.words(for: error)))
    } catch {
      messages.append(Message(role: .notes, text: "That couldn’t be answered: \(error.localizedDescription)"))
    }
  }

  private func answer(_ prompt: String) async throws -> String {
    let session = self.session ?? makeSession()
    self.session = session
    return try await session.respond(to: prompt).content
  }

  private func makeSession() -> LanguageModelSession {
    let tools: [any Tool] = [SearchNotes(library: library), ReadPage(library: library)]
    let instructions = """
      You answer questions about the person's own notes in Just Maple. Use searchNotes \
      to find pages, and readPage to read one before answering from it. Answer briefly \
      and plainly from what the notes say, and name the pages you used. If the notes \
      don't say, say so; never make things up.
      """
    if Self.useCloud, PrivateCloudComputeLanguageModel().availability == .available {
      return LanguageModelSession(model: PrivateCloudComputeLanguageModel(), tools: tools, instructions: instructions)
    }
    return LanguageModelSession(model: SystemLanguageModel.default, tools: tools, instructions: instructions)
  }

  private static func words(for error: LanguageModelError) -> String {
    switch error {
    case .contextSizeExceeded: "That needs more of your notes than fit at once. Ask about one page or topic."
    case .unsupportedLanguageOrLocale: "Asking about notes doesn’t support this language yet."
    case .rateLimited: "Too many questions at once. Try again in a moment."
    case .guardrailViolation, .refusal: "Apple’s model won’t answer that one. Try asking another way."
    default: "That couldn’t be answered. Try asking another way."
    }
  }
}

// MARK: Tools

struct SearchNotes: Tool {
  let library: NotebookLibrary
  let name = "searchNotes"
  let description = "Finds pages in every notebook whose title, text or recording transcripts contain the words."

  @Generable struct Arguments {
    @Guide(description: "A few key words to look for, such as 'hotel Paris'")
    var words: String
  }

  func call(arguments: Arguments) async throws -> String {
    let found = try await library.search(arguments.words, limit: 5)
    guard !found.isEmpty else { return "No pages found." }
    return found.map { "• \($0.page.title) (notebook \($0.page.notebook)): \($0.excerpt.prefix(200))" }
      .joined(separator: "\n")
  }
}

struct ReadPage: Tool {
  let library: NotebookLibrary
  let name = "readPage"
  let description = "Reads one page's text (and its recordings' transcripts), by its notebook and title."

  @Generable struct Arguments {
    @Guide(description: "The page's notebook") var notebook: String
    @Guide(description: "The page's title") var title: String
  }

  func call(arguments: Arguments) async throws -> String {
    let pages = (try? await library.stack(of: arguments.notebook)) ?? []
    guard let page = pages.first(where: { $0.title.caseInsensitiveCompare(arguments.title) == .orderedSame })
      ?? pages.first(where: { $0.title.localizedCaseInsensitiveContains(arguments.title) }) else {
      return "There is no page “\(arguments.title)” in “\(arguments.notebook)”."
    }
    // The on-device model holds about 4,000 tokens in all: a page gets up to ~600 words.
    return String(try await library.text(of: page).prefix(3_500))
  }
}
