// PageRecorder.swift: records audio for a page, with no server. A recording must never
// be lost (Japanese Maple issue #97), so the audio is on this device's storage before
// anything else happens to it. The same design as Japanese Maple's recorder, with the
// notebook's iCloud folder where that one has its server.
//
// 1. `start` asks for the microphone and starts recording. The page puts a block at
//    the cursor naming the recording's id.
// 2. The audio is AAC in fragmented MP4, cut every 2 s (PageAudioWriter). Each piece is
//    written to the recording's journal in the app's own storage (RecordingJournal),
//    not iCloud, before anything else. A stop of the app (a crash, an update, a dead
//    battery) loses at most 2 s.
// 3. `stop` writes the rest and joins the pieces into `assets/<hash>.m4a` in the page's
//    folder in the notebook. If that cannot be written now, the recording waits on
//    this device and is tried again every minute and at every launch.
// 4. A recording that was cut off (no `stop`) is finished from its journal the next
//    time the app starts (`resume`).
// 5. The pieces on this device go only once a page's block names the audio
//    (`settled`). The transcript is made on the device after that (PageTranscriber).
//
// The recorder belongs to the app, not to a page: it keeps going when the page turns
// or closes and with the phone locked, and a page opened later sees it.

import AVFoundation
import Foundation
import NotebookKit
import NotebookRecording
import Observation

@MainActor @Observable
public final class PageRecorder {
  public static let shared = PageRecorder()

  public struct Live: Equatable, Sendable {
    public let id: String
    public let title: String
    public let startedAt: Date
    /// Where the audio goes: the notebook and the folder in it ("" at its top).
    public let notebook: String
    public let folder: String
  }

  public struct Finished: Codable, Equatable, Sendable {
    /// The audio's path from the page's folder: `assets/<hash>.m4a`.
    public let src: String
    public let duration: Double
  }

  /// Bars in the live waveform, as on the web.
  public static let bars = 24
  private static let finishedKey = "jm.recordings.finished"

  public private(set) var live: Live?
  public private(set) var elapsed: Double = 0
  public private(set) var levels: [Double] = Array(repeating: 0, count: bars)
  public private(set) var stopping = false
  public private(set) var finished: [String: Finished]
  /// Recordings whose audio is on this device and not in the notebook yet, by id: true
  /// once writing it there failed and it is being tried again.
  public private(set) var pending: [String: Bool] = [:]

  private var engine: AVAudioEngine?
  private var writer: PageAudioWriter?
  private var journal: RecordingJournal?
  private var timer: Timer?
  private var tapFailure: (any Error)?
  private var interruptions: [any NSObjectProtocol] = []
  private var format: AVAudioFormat?
  private var markedAt = Date()
  /// From the tap on Record until the recording runs: a second tap in that time (the
  /// permission question) must not start a second recording.
  private var starting = false
  /// The notebooks the recordings go into; set when the app has opened them.
  private var library: NotebookLibrary?
  /// Recordings on this device being written into their notebook.
  private var unsaved: [String: Task<Void, Never>] = [:]
  /// Where the journals are kept.
  let root: URL
  private let defaults: UserDefaults

  init(root: URL = PageRecorder.defaultRoot, defaults: UserDefaults = .standard) {
    self.root = root
    self.defaults = defaults
    let saved = defaults.data(forKey: Self.finishedKey)
    finished = saved.flatMap { try? JSONDecoder().decode([String: Finished].self, from: $0) } ?? [:]
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    // Nothing is recording when the app starts, whatever the last run left behind.
    try? FileManager.default.removeItem(at: Self.marker(in: root))
  }

  /// `Library/Application Support/JustMaple/Recordings`: the app's own storage, never iCloud.
  public nonisolated static var defaultRoot: URL {
    URL.applicationSupportDirectory.appendingPathComponent("JustMaple/Recordings", isDirectory: true)
  }

  /// A file that is there only while a recording runs (fresh every 30 s), as in Japanese
  /// Maple: anything that installs builds on the phone can look for it and wait.
  nonisolated static func marker(in root: URL) -> URL { root.appendingPathComponent("recording-now") }

  public var busy: Bool { live != nil || stopping || starting }

  /// Starts recording for a page in `folder` of `notebook`.
  public func start(notebook: String, folder: String) async throws -> Live {
    guard !busy else { throw RecorderError.busy }
    starting = true
    defer { starting = false }
    do { return try await begin(notebook: notebook, folder: folder) } catch {
      // A start that failed leaves the device's audio as it found it.
      release()
      throw error
    }
  }

  private func begin(notebook: String, folder: String) async throws -> Live {
    guard await Self.microphoneAllowed() else { throw RecorderError.microphoneDenied }
    #if os(iOS)
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
    try session.setActive(true)
    #endif
    let engine = AVAudioEngine()
    let format = engine.inputNode.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else { throw RecorderError.noMicrophone }
    let started = Date()
    let journal = try RecordingJournal.create(
      .init(id: RecordingJournal.newID(), owner: "", folder: Self.place(notebook: notebook, folder: folder),
            title: Self.title(at: started), startedAt: started, chunkSeconds: PageAudioWriter.segmentSeconds),
      in: root)
    let writer = try PageAudioWriter(format: format) { [weak self] chunk in
      // To this device's storage first, and nowhere else until it is there. A piece that
      // cannot be written ends the recording with what is already safe, and says so.
      do { try journal.append(chunk) } catch {
        Task { @MainActor in self?.tapFailure = error }
      }
    }
    Self.tap(engine, into: writer, format: format, for: self)
    do { try engine.start() } catch {
      engine.inputNode.removeTap(onBus: 0)
      journal.remove()
      throw error
    }
    self.format = format
    self.engine = engine
    self.writer = writer
    self.journal = journal
    let live = Live(id: journal.id, title: journal.meta.title, startedAt: started, notebook: notebook, folder: folder)
    self.live = live
    elapsed = 0
    try? Data(live.id.utf8).write(to: Self.marker(in: root))
    markedAt = Date()
    watchInterruptions(of: engine)
    timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
      Task { @MainActor in
        guard let self, let live = self.live else { return }
        self.elapsed = Date().timeIntervalSince(live.startedAt)
        // Kept fresh: a marker left by a crash goes stale and stops holding installs back.
        if Date().timeIntervalSince(self.markedAt) > 30 {
          self.markedAt = Date()
          try? Data(live.id.utf8).write(to: Self.marker(in: self.root))
        }
        // The microphone or the storage failed: stop with what is safe, do not go on deaf.
        if self.tapFailure != nil, !self.stopping { _ = try? await self.stop() }
      }
    }
    return live
  }

  private nonisolated static func tap(_ engine: AVAudioEngine, into writer: PageAudioWriter, format: AVAudioFormat,
                                      for recorder: PageRecorder) {
    engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak recorder] buffer, _ in
      do { try writer.append(buffer) } catch {
        Task { @MainActor in recorder?.tapFailure = error }
      }
      let level = Self.level(of: buffer)
      Task { @MainActor in
        guard let recorder else { return }
        recorder.levels = Array(recorder.levels.dropFirst()) + [level]
      }
    }
  }

  /// A phone call, Siri, or the microphone changing under the recording stops the
  /// engine. Headphones that connect leave the same kind of sound: the recording goes
  /// on. Anything else ends it there, saved, instead of running on with no sound.
  private func watchInterruptions(of engine: AVAudioEngine) {
    let center = NotificationCenter.default
    let end: @Sendable (Notification) -> Void = { [weak self] _ in
      Task { @MainActor in
        guard let self, self.live != nil, !self.stopping else { return }
        _ = try? await self.stop()
      }
    }
    interruptions.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] note in
      Task { @MainActor in
        guard let self, let engine = self.engine, let writer = self.writer, let old = self.format,
              self.live != nil, !self.stopping else { return }
        guard !engine.isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        let now = engine.inputNode.outputFormat(forBus: 0)
        if now.sampleRate == old.sampleRate, now.channelCount == old.channelCount {
          Self.tap(engine, into: writer, format: now, for: self)
          if (try? engine.start()) != nil { return }
        }
        end(note)
      }
    })
    #if os(iOS)
    interruptions.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { note in
      let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
      if began { end(note) }
    })
    interruptions.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil, using: end))
    #endif
  }

  /// Stops and writes the audio into the notebook. Returns the saved recording. When it
  /// cannot be written now it throws `RecorderError.waiting`: the audio is whole on this
  /// device and is tried again; the page finds it among the finished ones later.
  public func stop() async throws -> (id: String, finished: Finished) {
    guard let live, let engine, let writer, let journal, !stopping else { throw RecorderError.notRecording }
    stopping = true
    pending[live.id] = false
    defer {
      stopping = false
      release()
    }
    engine.inputNode.removeTap(onBus: 0)
    engine.stop()
    self.live = nil
    let duration = (writer.seconds * 10).rounded() / 10
    // A writer that failed still leaves every earlier piece in the journal: go on and
    // save those. Nothing below throws the recording away.
    try? await writer.finish()
    journal.markStopped(duration: min(duration, Double(journal.count) * journal.meta.chunkSeconds))
    try? FileManager.default.removeItem(at: Self.marker(in: root))
    guard journal.hasAudio else {
      journal.remove()
      pending[live.id] = nil
      throw tapFailure ?? RecorderError.nothingRecorded
    }
    do {
      return (live.id, try await save(journal))
    } catch {
      pending[live.id] = true
      keepSaving(journal)
      throw RecorderError.waiting
    }
  }

  /// Writes a stopped (or cut-off) recording's audio into its notebook folder.
  private func save(_ journal: RecordingJournal) async throws -> Finished {
    guard let library else { throw RecorderError.noNotebooks }
    if let done = journal.committed { return finish(journal, src: done.src) }
    let (notebook, folder) = Self.split(journal.meta.folder)
    let src = try await library.insertAsset(try journal.audio(), extension: "m4a", notebook: notebook, folder: folder)
    try journal.markCommitted(src: src, duration: journal.duration)
    let done = finish(journal, src: src)
    PageTranscriber.shared.transcribe(notebook: notebook, folder: folder, src: src, in: library)
    return done
  }

  private func finish(_ journal: RecordingJournal, src: String) -> Finished {
    let done = Finished(src: src, duration: journal.duration)
    finished[journal.id] = done
    pending[journal.id] = nil
    save()
    return done
  }

  /// Saves every recording this device still holds: those that could not be written,
  /// and those cut off when the app stopped. Call it once the notebooks are open; calling
  /// it again is free.
  public func resume(library: NotebookLibrary) {
    self.library = library
    for journal in RecordingJournal.all(in: root) where journal.id != live?.id && unsaved[journal.id] == nil {
      if let done = journal.committed {
        // In the notebook. A page that never got the news is told again for a month;
        // then the journal goes.
        if Date().timeIntervalSince(done.at) > 30 * 86400 { journal.remove() }
        else if journal.hasAudio { finished[journal.id] = Finished(src: done.src, duration: done.duration) }
        continue
      }
      guard journal.hasAudio else {
        // Cut off before its first piece: there is nothing to save.
        if Date().timeIntervalSince(journal.meta.startedAt) > 60 { journal.remove() }
        continue
      }
      pending[journal.id] = false
      keepSaving(journal, now: true)
    }
    save()
  }

  private func keepSaving(_ journal: RecordingJournal, now: Bool = false) {
    let id = journal.id
    unsaved[id] = Task { [weak self] in
      // At once for a recording found at launch; then after 5, 15 and 30 seconds, then
      // every minute for as long as the app runs. The next launch starts over.
      var attempt = now ? 0 : 1
      while !Task.isCancelled {
        let waits: [Double] = [0, 5, 15, 30]
        try? await Task.sleep(for: .seconds(attempt < waits.count ? waits[attempt] : 60))
        attempt += 1
        guard !Task.isCancelled, let self else { return }
        if (try? await self.save(journal)) != nil {
          self.unsaved[id] = nil
          return
        }
        self.pending[id] = true
      }
    }
  }

  /// Where a recording this device made stands, for a page whose block still waits.
  public func known(_ id: String) -> Finished? {
    if let done = finished[id] { return done }
    guard let done = RecordingJournal.all(in: root).first(where: { $0.id == id })?.committed else { return nil }
    let found = Finished(src: done.src, duration: done.duration)
    finished[id] = found
    save()
    return found
  }

  /// Forgets a finished recording once its block has its audio; the pieces here can go.
  public func settled(_ id: String) {
    guard finished.removeValue(forKey: id) != nil else { return }
    save()
    RecordingJournal.all(in: root).first { $0.id == id }?.dropAudio()
  }

  private func release() {
    timer?.invalidate()
    timer = nil
    engine = nil
    writer = nil
    journal = nil
    tapFailure = nil
    format = nil
    interruptions.forEach(NotificationCenter.default.removeObserver)
    interruptions = []
    try? FileManager.default.removeItem(at: Self.marker(in: root))
    live = nil
    levels = Array(repeating: 0, count: Self.bars)
    #if os(iOS)
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    #endif
  }

  private func save() {
    if let data = try? JSONEncoder().encode(finished) { defaults.set(data, forKey: Self.finishedKey) }
  }

  /// The journal's `folder`: `<notebook>` or `<notebook>/<folder>`.
  nonisolated static func place(notebook: String, folder: String) -> String {
    folder.isEmpty ? notebook : notebook + "/" + folder
  }

  nonisolated static func split(_ place: String) -> (notebook: String, folder: String) {
    guard let slash = place.firstIndex(of: "/") else { return (place, "") }
    return (String(place[..<slash]), String(place[place.index(after: slash)...]))
  }

  private static func microphoneAllowed() async -> Bool {
    #if os(iOS)
    await AVAudioApplication.requestRecordPermission()
    #else
    await AVCaptureDevice.requestAccess(for: .audio)
    #endif
  }

  /// Loudness 0…1 of one buffer, as the web's waveform measures it.
  nonisolated static func level(of buffer: AVAudioPCMBuffer) -> Double {
    guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
    var sum: Float = 0
    for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
    return min(1, Double((sum / Float(buffer.frameLength)).squareRoot()) * 4)
  }

  /// "Recording 11 Dec 09:12", as Japanese Maple names it.
  nonisolated static func title(at date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_GB")
    formatter.dateFormat = "d MMM HH:mm"
    return "Recording " + formatter.string(from: date)
  }

  public enum RecorderError: LocalizedError {
    case busy, microphoneDenied, noMicrophone, notRecording, nothingRecorded, waiting, noNotebooks
    public var errorDescription: String? {
      switch self {
      case .busy: "A recording is already under way."
      case .microphoneDenied: "Recording needs the microphone. Allow it in Settings to record."
      case .noMicrophone: "There is no microphone to record with."
      case .notRecording: "Nothing is recording."
      case .nothingRecorded: "The recording was too short to keep."
      case .waiting: "The recording is saved on this device. It goes into the notebook as soon as it can."
      case .noNotebooks: "The notebooks aren’t open yet."
      }
    }
  }
}
