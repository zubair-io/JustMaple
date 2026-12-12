// NotebookWatcher.swift: notices pages changed outside the app (another device through
// iCloud, Files, Finder, Obsidian) and asks iCloud to download pages it has not yet.
//
// In iCloud it uses a metadata query over the container's Documents. For a plain
// folder (no iCloud account) it compares the folder's files every few seconds.

import Foundation

@MainActor
public final class NotebookWatcher {
  private let root: URL
  private let ubiquitous: Bool
  private let onChange: @MainActor () -> Void
  private var query: NSMetadataQuery?
  private var observers: [NSObjectProtocol] = []
  private var poll: Task<Void, Never>?
  private var pending: Task<Void, Never>?

  /// `ubiquitous`: the root is in an iCloud container.
  public init(root: URL, ubiquitous: Bool, onChange: @escaping @MainActor () -> Void) {
    self.root = root
    self.ubiquitous = ubiquitous
    self.onChange = onChange
  }

  public func start() {
    stop()
    if ubiquitous { startQuery() } else { startPolling() }
  }

  public func stop() {
    query?.stop()
    query = nil
    observers.forEach(NotificationCenter.default.removeObserver)
    observers = []
    poll?.cancel()
    poll = nil
  }

  /// Several changes in a moment become one.
  private func changed() {
    pending?.cancel()
    pending = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(300))
      guard !Task.isCancelled else { return }
      self?.onChange()
    }
  }

  private func startQuery() {
    let query = NSMetadataQuery()
    query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
    query.predicate = NSPredicate(format: "%K LIKE '*'", NSMetadataItemFSNameKey)
    for name in [Notification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
      observers.append(NotificationCenter.default.addObserver(forName: name, object: query, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.gathered() }
      })
    }
    self.query = query
    query.start()
  }

  private func gathered() {
    guard let query else { return }
    query.disableUpdates()
    defer { query.enableUpdates() }
    for case let item as NSMetadataItem in query.results {
      guard let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL else { continue }
      let status = item.value(forAttribute: NSMetadataUbiquitousItemDownloadingStatusKey) as? String
      if status != NSMetadataUbiquitousItemDownloadingStatusCurrent {
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
      }
    }
    changed()
  }

  private func startPolling() {
    poll = Task { @MainActor [weak self, root] in
      var last = Self.fingerprint(root)
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(3))
        let now = await Task.detached { Self.fingerprint(root) }.value
        if now != last {
          last = now
          self?.changed()
        }
      }
    }
  }

  /// Every file's path, size and time, as one value.
  nonisolated private static func fingerprint(_ root: URL) -> Int {
    var hasher = Hasher()
    let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
    guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else { return 0 }
    for case let url as URL in walker {
      let values = try? url.resourceValues(forKeys: Set(keys))
      hasher.combine(url.path)
      hasher.combine(values?.fileSize)
      hasher.combine(values?.contentModificationDate)
    }
    return hasher.finalize()
  }
}
