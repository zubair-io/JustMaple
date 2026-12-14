// Intents.swift: Just Maple's actions for Siri, Shortcuts, Spotlight and the Action
// button. Each does what the same taps do (NotebookActions in NotebookUI).
//
// "Record a note in Just Maple"  opens a new page and records on it.
// "Stop recording in Just Maple" stops and saves the recording.
// "New note in Just Maple"       opens a notebook at its blank page.
// "Ask Just Maple"               answers from the notes, on this device.
// "Open <notebook> in Just Maple".

import AppIntents
import NotebookKit
import NotebookUI

// MARK: Notebooks, as Siri and Shortcuts name them

struct NotebookEntity: AppEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Notebook"
  static let defaultQuery = NotebookQuery()

  let id: String
  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(id)") }
}

struct NotebookQuery: EntityStringQuery {
  @MainActor func entities(for identifiers: [NotebookEntity.ID]) async throws -> [NotebookEntity] {
    let names = try await Self.names()
    return identifiers.filter(names.contains).map(NotebookEntity.init(id:))
  }

  @MainActor func entities(matching string: String) async throws -> [NotebookEntity] {
    try await Self.names().filter { $0.localizedCaseInsensitiveContains(string) }.map(NotebookEntity.init(id:))
  }

  @MainActor func suggestedEntities() async throws -> [NotebookEntity] {
    try await Self.names().map(NotebookEntity.init(id:))
  }

  @MainActor private static func names() async throws -> [String] {
    let store = try await NotebookStore.ready()
    if !store.loaded { await store.start() }
    return store.notebooks.map(\.name)
  }
}

// MARK: Actions

struct RecordNoteIntent: AppIntent {
  static let title: LocalizedStringResource = "Record a Note"
  static let description = IntentDescription("Opens a new page and records audio on it. The words are written under it on this device.")
  static let supportedModes: IntentModes = .foreground

  @Parameter(title: "Notebook") var notebook: NotebookEntity?

  static var parameterSummary: some ParameterSummary { Summary("Record a note in \(\.$notebook)") }

  @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
    try await NotebookStore.ready().recordNote(in: notebook?.id)
    return .result(dialog: "Recording.")
  }
}

struct StopRecordingIntent: AppIntent {
  static let title: LocalizedStringResource = "Stop Recording"
  static let description = IntentDescription("Stops the recording and saves it into its page.")
  static let supportedModes: IntentModes = .background

  @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
    guard PageRecorder.shared.live != nil else { return .result(dialog: "Nothing is recording.") }
    do {
      let (_, done) = try await PageRecorder.shared.stop()
      let minutes = Int(done.duration) / 60, seconds = Int(done.duration) % 60
      return .result(dialog: "Saved \(minutes > 0 ? "\(minutes) min \(seconds) s" : "\(seconds) s") of audio.")
    } catch PageRecorder.RecorderError.waiting {
      return .result(dialog: "Stopped. The recording is safe on this device and goes into its notebook shortly.")
    }
  }
}

struct NewNoteIntent: AppIntent {
  static let title: LocalizedStringResource = "New Note"
  static let description = IntentDescription("Opens a notebook at its blank page.")
  static let supportedModes: IntentModes = .foreground

  @Parameter(title: "Notebook") var notebook: NotebookEntity?

  static var parameterSummary: some ParameterSummary { Summary("New note in \(\.$notebook)") }

  @MainActor func perform() async throws -> some IntentResult {
    try await NotebookStore.ready().newNote(in: notebook?.id)
    return .result()
  }
}

struct OpenNotebookIntent: OpenIntent {
  static let title: LocalizedStringResource = "Open Notebook"
  static let supportedModes: IntentModes = .foreground

  @Parameter(title: "Notebook") var target: NotebookEntity

  @MainActor func perform() async throws -> some IntentResult {
    try await NotebookStore.ready().open(notebook: target.id)
    return .result()
  }
}

struct AskNotesIntent: AppIntent {
  static let title: LocalizedStringResource = "Ask My Notes"
  static let description = IntentDescription("Answers a question from your notebooks and recordings, on this device.")
  static let supportedModes: IntentModes = .background

  @Parameter(title: "Question", requestValueDialog: "What would you like to know?") var question: String

  @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
    let chat = try await NotebookStore.ready().chat
    await chat.ask(question)
    let answer = chat.messages.last?.text ?? "No answer."
    return .result(value: answer, dialog: "\(answer)")
  }
}

// MARK: Siri phrases (no setup needed)

struct JustMapleShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(intent: RecordNoteIntent(), phrases: [
      "Record a note in \(.applicationName)",
      "Record in \(.applicationName)",
      "Record a note in \(\.$notebook) in \(.applicationName)",
    ], shortTitle: "Record a Note", systemImageName: "mic")
    AppShortcut(intent: StopRecordingIntent(), phrases: [
      "Stop recording in \(.applicationName)",
    ], shortTitle: "Stop Recording", systemImageName: "stop.circle")
    AppShortcut(intent: NewNoteIntent(), phrases: [
      "New note in \(.applicationName)",
      "New note in \(\.$notebook) in \(.applicationName)",
    ], shortTitle: "New Note", systemImageName: "square.and.pencil")
    AppShortcut(intent: AskNotesIntent(), phrases: [
      "Ask \(.applicationName)",
      "Ask my notes in \(.applicationName)",
    ], shortTitle: "Ask My Notes", systemImageName: "bubble.left")
    AppShortcut(intent: OpenNotebookIntent(), phrases: [
      "Open \(\.$target) in \(.applicationName)",
    ], shortTitle: "Open Notebook", systemImageName: "book.closed")
  }
}
