// RecordingJournal.swift — a recording's audio on this device's storage, written
// before anything is sent (issue #97: a recording must never be lost).
//
// 1. `create` makes `<root>/<id>/` with `meta.json`: the page's folder, the title and
//    when it started. The recorder makes the id itself, so a recording starts with no
//    server.
// 2. `append` writes each chunk of audio as `<index>.part`, whole or not at all, and
//    flushed to storage before it returns. A stop of the app (a crash, an update put on
//    the phone, a dead battery) loses only the chunk being recorded.
// 3. `sent` counts the chunks the server has; it is kept in a file, so sending goes on
//    where it stopped after the app starts again.
// 4. `markStopped` records the length when the person stops. A journal with no such
//    mark was cut off: it is finished from its chunks when the app next starts.
// 5. `markCommitted` records the audio's place on the server. The chunks stay until
//    the page's block names that audio (`dropAudio`).
//
// Nothing here talks to a server. Japanese Maple sends the chunks to its server
// (`RecordingUploads`); Just Maple joins them into a file in the notebook's folder.
// Shared by both apps (github.com/zubair-io/JustMaple, Packages/Notebook).

import Foundation

public final class RecordingJournal: @unchecked Sendable {
  public struct Meta: Codable, Equatable, Sendable {
    public let id: String
    /// The account that recorded it. Only that account's server is sent the audio
    /// (empty in Just Maple, which has no accounts).
    public let owner: String
    /// Where the audio goes: the page's folder on the server (`slug:path`) in Japanese
    /// Maple, the page's folder inside the notebooks root in Just Maple.
    public let folder: String
    public let title: String
    public let startedAt: Date
    /// Seconds of audio in each chunk but the last.
    public let chunkSeconds: Double
    /// The audio's MIME type.
    public let type: String

    public init(id: String, owner: String, folder: String, title: String, startedAt: Date, chunkSeconds: Double, type: String = "audio/mp4") {
      self.id = id
      self.owner = owner
      self.folder = folder
      self.title = title
      self.startedAt = startedAt
      self.chunkSeconds = chunkSeconds
      self.type = type
    }
  }

  public struct Committed: Codable, Equatable, Sendable {
    public let src: String
    public let duration: Double
    public let at: Date
  }

  private struct Stopped: Codable { let duration: Double }

  public let directory: URL
  public let meta: Meta
  private let lock = NSLock()
  private var parts: Int
  private var sentCount: Int

  private init(directory: URL, meta: Meta) {
    self.directory = directory
    self.meta = meta
    var parts = 0
    while FileManager.default.fileExists(atPath: directory.appendingPathComponent("\(parts).part").path) { parts += 1 }
    self.parts = parts
    let sent = (try? String(contentsOf: directory.appendingPathComponent("sent"), encoding: .utf8))
      .flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
    sentCount = max(0, min(sent, parts))
  }

  public var id: String { meta.id }

  /// A new recording id, as the server makes them (24 hex digits).
  public static func newID() -> String {
    (0..<12).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
  }

  /// Starts a journal for a new recording under `root`.
  public static func create(_ meta: Meta, in root: URL) throws -> RecordingJournal {
    let directory = root.appendingPathComponent(meta.id, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try write(JSONEncoder().encode(meta), to: directory.appendingPathComponent("meta.json"))
    return RecordingJournal(directory: directory, meta: meta)
  }

  /// Every journal under `root`, oldest first.
  public static func all(in root: URL) -> [RecordingJournal] {
    let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
    return folders.compactMap { folder -> RecordingJournal? in
      guard let data = try? Data(contentsOf: folder.appendingPathComponent("meta.json")),
            let meta = try? JSONDecoder().decode(Meta.self, from: data) else { return nil }
      return RecordingJournal(directory: folder, meta: meta)
    }.sorted { $0.meta.startedAt < $1.meta.startedAt }
  }

  /// How many chunks are on this device (0…count−1).
  public var count: Int { lock.withLock { parts } }

  /// Writes the next chunk to storage; returns its index.
  @discardableResult
  public func append(_ data: Data) throws -> Int {
    try lock.withLock {
      try Self.write(data, to: directory.appendingPathComponent("\(parts).part"))
      parts += 1
      return parts - 1
    }
  }

  public func chunk(_ index: Int) throws -> Data {
    try Data(contentsOf: directory.appendingPathComponent("\(index).part"))
  }

  /// The whole audio so far: the chunks in order are one playable file.
  public func audio() throws -> Data {
    var joined = Data()
    for index in 0..<count { joined.append(try chunk(index)) }
    return joined
  }

  /// How many chunks the server has (0…sent−1).
  public var sent: Int { lock.withLock { sentCount } }

  public func markSent(_ count: Int) {
    lock.withLock {
      sentCount = max(0, min(count, parts))
      try? Self.write(Data(String(sentCount).utf8), to: directory.appendingPathComponent("sent"))
    }
  }

  /// The length the person stopped at, or nil for a recording still running or cut off.
  public var stoppedDuration: Double? {
    (try? Data(contentsOf: directory.appendingPathComponent("stopped.json")))
      .flatMap { try? JSONDecoder().decode(Stopped.self, from: $0) }?.duration
  }

  public func markStopped(duration: Double) {
    try? Self.write((try? JSONEncoder().encode(Stopped(duration: duration))) ?? Data(),
                    to: directory.appendingPathComponent("stopped.json"))
  }

  /// The recording's length: what the person stopped at, else what its chunks hold.
  public var duration: Double {
    let held = Double(count) * meta.chunkSeconds
    guard let stopped = stoppedDuration, stopped > 0 else { return held }
    return stopped
  }

  public var committed: Committed? {
    (try? Data(contentsOf: directory.appendingPathComponent("committed.json")))
      .flatMap { try? JSONDecoder().decode(Committed.self, from: $0) }
  }

  public func markCommitted(src: String, duration: Double, at: Date = Date()) throws {
    try Self.write(JSONEncoder().encode(Committed(src: src, duration: duration, at: at)),
                   to: directory.appendingPathComponent("committed.json"))
  }

  /// Removes the chunks once the server has the audio and a page names it. The journal
  /// itself stays, so a page that lost its edit can still be told where the audio is.
  public func dropAudio() {
    guard committed != nil else { return }
    lock.withLock {
      for index in 0..<parts {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(index).part"))
      }
      parts = 0
      sentCount = 0
    }
  }

  public var hasAudio: Bool { count > 0 }

  /// Removes the journal. Only for one with no audio, or whose audio is long on the server.
  public func remove() {
    try? FileManager.default.removeItem(at: directory)
  }

  /// Whole or not at all, and on storage before it returns.
  private static func write(_ data: Data, to url: URL) throws {
    let temp = url.appendingPathExtension("tmp")
    FileManager.default.createFile(atPath: temp.path, contents: nil)
    let handle = try FileHandle(forWritingTo: temp)
    do {
      try handle.write(contentsOf: data)
      try handle.synchronize()
      try handle.close()
    } catch {
      try? handle.close()
      throw error
    }
    #if os(iOS)
    // Readable with the phone locked: a recording goes on, and is sent, in a pocket.
    try? FileManager.default.setAttributes(
      [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: temp.path)
    #endif
    if FileManager.default.fileExists(atPath: url.path) {
      _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
    } else {
      try FileManager.default.moveItem(at: temp, to: url)
    }
  }
}
