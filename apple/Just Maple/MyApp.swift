import NotebookUI
import SwiftUI

@main struct JustMapleApp: App {
  @State private var store: NotebookStore?

  init() {
    NotebookFonts.register()
    #if os(iOS)
    NotebookFonts.styleNavigationBars()
    #endif
  }

  var body: some Scene {
    WindowGroup {
      Group {
        if let store {
          NotebookHome(store: store)
        } else {
          Color.clear
        }
      }
      .task {
        guard store == nil else { return }
        let made = await NotebookStore.iCloud(container: "iCloud.app.justmaple.justmaple")
        store = made
        made.becomeCurrent()
        // A recording the last run did not finish (the app was stopped mid-recording, or
        // the notebook could not be written) goes into its notebook now.
        PageRecorder.shared.resume(library: made.library)
        #if DEBUG
        // Screenshots and checks: SIMCTL_CHILD_JM_OPEN="Notebook/Page.md" opens a page.
        if let open = ProcessInfo.processInfo.environment["JM_OPEN"], let slash = open.firstIndex(of: "/") {
          await made.start()
          made.selectedNotebook = String(open[..<slash])
          await made.reloadPages()
          made.selectedPage = String(open)
          made.path = [String(open[..<slash])]
        }
        // SIMCTL_CHILD_JM_RECORD="Notebook" runs Siri's "Record a note" there, and
        // SIMCTL_CHILD_JM_STOP_AFTER=<seconds> its "Stop recording" after that long.
        if let name = ProcessInfo.processInfo.environment["JM_RECORD"] {
          try? await made.recordNote(in: name)
          if let wait = ProcessInfo.processInfo.environment["JM_STOP_AFTER"].flatMap(Double.init) {
            try? await Task.sleep(for: .seconds(wait))
            _ = try? await PageRecorder.shared.stop()
          }
        }
        // SIMCTL_CHILD_JM_TAP="Notebook" does what tapping that notebook's stack does.
        if let name = ProcessInfo.processInfo.environment["JM_TAP"] {
          await made.start()
          await made.open(notebook: name)
        }
        #endif
      }
    }
  }
}
