// PageTranscriber.swift: a recording's transcript, made on this device with Apple's
// speech model (SpeechAnalyzer and SpeechTranscriber). Nothing leaves the device.
//
// 1. When a recording is saved into its notebook, `transcribe` runs in the background,
//    one recording at a time.
// 2. The text is kept in `<notebook>/.maple/transcripts/<hash>.json`, the file Japanese
//    Maple's server writes for the same recording, so either app reads it.
// 3. The page holding the recording asks for it (`recordTranscript`) and puts it under
//    the block as a folded section, an ordinary edit of the page.
//
// A device or language with no speech model simply has no transcript.

import AVFoundation
import Foundation
import NotebookKit
import Speech

@MainActor
public final class PageTranscriber {
  public static let shared = PageTranscriber()

  public struct Transcript: Codable, Sendable, Equatable {
    /// One word and when it was said, for the page's Recording panel.
    public struct Word: Codable, Sendable, Equatable {
      public let text: String
      public let start: Double
      public let end: Double
    }
    public struct Segment: Codable, Sendable, Equatable {
      public let start: Double
      public let end: Double
      public let text: String
      /// Absent from transcripts made before words were timed, and from the server's.
      public var words: [Word]? = nil
    }
    public let text: String
    public let segments: [Segment]
  }

  public enum State: Equatable {
    case ready(Transcript), pending, none
  }

  /// Transcripts being made, by "<notebook>/<audio>".
  private var running: Set<String> = []
  private var queue: Task<Void, Never>?

  /// Transcribes `src` (from `folder` in `notebook`) in the background, after any queued.
  public func transcribe(notebook: String, folder: String, src: String, in library: NotebookLibrary) {
    let key = notebook + "/" + src
    guard !running.contains(key) else { return }
    running.insert(key)
    let before = queue
    queue = Task { [weak self] in
      await before?.value
      defer { self?.running.remove(key) }
      if (try? await library.transcript(notebook: notebook, audio: src)) != nil { return }
      let path = [notebook] + folder.split(separator: "/").map(String.init) + src.split(separator: "/").map(String.init)
      guard let url = await library.url(at: path),
            let transcript = try? await Self.transcribe(url),
            !transcript.text.isEmpty,
            let json = try? JSONEncoder().encode(transcript) else { return }
      try? await library.saveTranscript(json, notebook: notebook, audio: src)
    }
  }

  /// Where the transcript of `src` stands.
  public func state(notebook: String, src: String, in library: NotebookLibrary) async -> State {
    if let data = try? await library.transcript(notebook: notebook, audio: src),
       let found = try? JSONDecoder().decode(Transcript.self, from: data) {
      return .ready(found)
    }
    return running.contains(notebook + "/" + src) ? .pending : .none
  }

  /// The words in an audio file, by Apple's on-device speech model; nil when this device
  /// or language has none.
  nonisolated static func transcribe(_ file: URL) async throws -> Transcript? {
    guard #available(iOS 26, macOS 26, *) else { return nil }
    guard SpeechTranscriber.isAvailable,
          let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) else { return nil }
    let transcriber = SpeechTranscriber(locale: locale, preset: .timeIndexedTranscriptionWithAlternatives)
    // The system downloads the language's model the first time; it is kept after that.
    if let install = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
      try await install.downloadAndInstall()
    }
    // Read from a copy: iCloud may move or replace the file while it is read.
    let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
    defer { try? FileManager.default.removeItem(at: copy) }
    var failure: NSError?
    var copied: (any Error)?
    NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: file, options: [], error: &failure) { url in
      do { try FileManager.default.copyItem(at: url, to: copy) } catch { copied = error }
    }
    if let failure { throw failure }
    if let copied { throw copied }
    let audio = try AVAudioFile(forReading: copy)
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    let collect = Task {
      var segments: [Transcript.Segment] = []
      for try await result in transcriber.results {
        let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { continue }
        // Each word's time, so the panel lights the word being said.
        var words: [Transcript.Word] = []
        for run in result.text.runs {
          guard let range = run.audioTimeRange else { continue }
          let word = String(result.text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
          if !word.isEmpty { words.append(.init(text: word, start: range.start.seconds, end: range.end.seconds)) }
        }
        segments.append(.init(start: result.range.start.seconds, end: result.range.end.seconds, text: text,
                              words: words.isEmpty ? nil : words))
      }
      return segments
    }
    if try await analyzer.analyzeSequence(from: audio) != nil {
      try await analyzer.finalizeAndFinishThroughEndOfInput()
    } else {
      await analyzer.cancelAndFinishNow()
    }
    let segments = try await collect.value
    return Transcript(text: segments.map(\.text).joined(separator: " "), segments: segments)
  }
}
