// NotebookHome.swift: the notebooks as stacks of paper; tapping one opens it straight
// onto its page (the one last open in it, or its first), full screen.
//
// Airport: one signpost ("Notebooks"), Lato, the quiet ink ladder, colour only for
// state, and the page itself full bleed with no chrome of ours around it.

import MapleUI
import NotebookKit
import NotebookPaper
import SwiftUI

public struct NotebookHome: View {
  @Bindable var store: NotebookStore
  @State private var naming = false
  @State private var newName = ""

  public init(store: NotebookStore) { self.store = store }

  public var body: some View {
    NavigationStack(path: $store.path) {
      NotebookShelf(store: store, naming: $naming)
        .navigationDestination(for: String.self) { name in
          NotebookPageScreen(store: store, notebook: name)
        }
    }
    // Ask is a panel beside the page where there is room (an open Duo, an iPad, a Mac),
    // and over it on a phone (Zubair 2026-12-15).
    .inspector(isPresented: $store.chatShown) {
      NotebookChatView(chat: store.chat) { store.chatShown = false }
        // A secondary panel, never half the screen: about a third of an open Duo.
        .inspectorColumnWidth(min: 280, ideal: 296, max: 320)
    }
    .tint(Airport.ink)
    .environment(\.paperStyle, PaperStyle(paper: Airport.base, ink: Airport.ink, edge: Airport.ink.opacity(0.16), dashedEdge: Airport.ink3))
    .alert("New notebook", isPresented: $naming) {
      TextField("Name", text: $newName)
      Button("Cancel", role: .cancel) { newName = "" }
      Button("Make") {
        let name = newName
        newName = ""
        Task { await store.createNotebook(named: name) }
      }
    } message: {
      Text("A notebook is a folder in \(store.placeName). You can open it in Files or Obsidian too.")
    }
    .task { await store.start() }
  }
}

/// The notebooks, newest first, each a small stack of its pages.
struct NotebookShelf: View {
  let store: NotebookStore
  @Binding var naming: Bool
  private let columns = [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 24, alignment: .top)]

  var body: some View {
    ScrollView {
      LazyVGrid(columns: columns, alignment: .leading, spacing: 32) {
        ForEach(store.notebooks) { notebook in
          Button { Task { await store.open(notebook: notebook.name) } } label: {
            VStack(alignment: .leading, spacing: 12) {
              NotebookCover(pages: store.previews[notebook.name] ?? [])
              VStack(alignment: .leading, spacing: 2) {
                Text(notebook.name).airport(Airport.T.heading).foregroundStyle(Airport.ink1)
                  .lineLimit(2).multilineTextAlignment(.leading)
                Text(notebook.pages == 1 ? "1 page" : "\(notebook.pages) pages")
                  .airport(Airport.T.callout).foregroundStyle(Airport.ink3)
              }
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityElement(children: .combine)
          .accessibilityHint("Opens the notebook")
        }
        if store.loaded && store.notebooks.isEmpty {
          Button { naming = true } label: {
            VStack(alignment: .leading, spacing: 12) {
              NotebookCover(pages: [])
              VerbHeading(verb: "Make", object: "a notebook")
            }
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 16)
    }
    .background(Airport.base)
    .navigationTitle("Notebooks")
    .safeAreaInset(edge: .bottom) { Footer(store: store) }
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        Button { naming = true } label: { Label("New notebook", systemImage: "plus") }
      }
    }
    .refreshable { await store.reloadNotebooks() }
  }
}

/// A notebook from across the room: its first pages, fanned a little, the page it
/// opens on at the top (the memo-pages "notebook as a stack of pages" design).
struct NotebookCover: View {
  let pages: [PagePreview]

  var body: some View {
    PaperStack(count: pages.count, lay: .fanned) { index in
      Sheet(preview: pages.isEmpty ? nil : pages[index], top: index == 0)
    }
  }
}

/// One sheet of paper: its paper pattern, its title, and its lines of text as bars.
struct Sheet: View {
  let preview: PagePreview?
  var top = false

  var body: some View {
    GeometryReader { size in
      let scale = size.size.width / 270
      ZStack(alignment: .topLeading) {
        PaperSheet(Paper(kind: preview?.paper ?? "lined", spacing: 14 * scale), inset: 50 * scale)
        HStack {
          Rectangle().fill(Airport.ink.opacity(0.06)).frame(width: 1)
          Spacer()
          Rectangle().fill(Airport.ink.opacity(0.06)).frame(width: 1)
        }
        .padding(.horizontal, 22 * scale)
        .padding(.top, 50 * scale)
        VStack(alignment: .leading, spacing: 9 * scale) {
          Text(preview?.page.title ?? "Title")
            .font(.custom("Lato-Light", size: max(9, 15 * scale)))
            .foregroundStyle(preview == nil || preview?.page.title == "Untitled" ? Airport.ink4 : Airport.ink2)
            .lineLimit(1)
            .padding(.bottom, 3 * scale)
          ForEach(Array((preview?.lines ?? []).enumerated()), id: \.offset) { _, width in
            Capsule().fill(Airport.ink4)
              .frame(width: (size.size.width - 68 * scale) * width, height: max(2, 5 * scale))
          }
        }
        .padding(.horizontal, 34 * scale)
        .padding(.top, 28 * scale)
      }
      .clipShape(RoundedRectangle(cornerRadius: PaperSheet.corner))
    }
    .aspectRatio(270.0 / 356.0, contentMode: .fit)
    .accessibilityHidden(!top)
  }
}

/// A notebook open on one of its pages, full screen. Its footer turns the pages; the
/// toolbar starts a new page or goes to any page by name.
struct NotebookPageScreen: View {
  @Bindable var store: NotebookStore
  let notebook: String

  var body: some View {
    Group {
      if let session = store.session {
        PageEditor(session: session)
          .id(session.id)
          // The paper runs under the bar too: the page keeps its own text clear of it.
          .ignoresSafeArea(.container, edges: [.top, .bottom])
      } else {
        Quiet(text: "Opening…")
      }
    }
    .background(Airport.base)
    // Named for the back stack and VoiceOver, but not shown over the page: the page's
    // own title is the screen's one title (Airport).
    .navigationTitle(notebook)
    .toolbar(removing: .title)
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .toolbar {
      // Home and the zoom, in the side bar instead of over the page (Zubair 2026-12-15).
      ToolbarItem(placement: .primaryAction) {
        let session = store.session
        Button { session?.goHome() } label: {
          Label(session.map { $0.atHome ? "Home" : "Home, \($0.zoomPercent) %" } ?? "Home", systemImage: "house")
        }
        .disabled(session?.atHome ?? true)
        .accessibilityValue(session.map { "\($0.zoomPercent) %" } ?? "")
      }
      ToolbarItem(placement: .primaryAction) {
        Menu {
          ForEach(Array(store.pages.enumerated()), id: \.element.id) { index, page in
            Button { store.selectedPage = page.id } label: {
              if page.id == store.selectedPage {
                Label("\(index + 1). \(page.title)", systemImage: "checkmark")
              } else {
                Text("\(index + 1). \(page.title)")
              }
            }
          }
          Divider()
          if let page = store.session?.page {
            Button(role: .destructive) { Task { await store.trash(page) } } label: {
              Label("Move “\(page.title)” to Trash", systemImage: "trash")
            }
          }
        } label: { Label("Pages", systemImage: "list.number") }
      }
      ToolbarItem(placement: .primaryAction) {
        Button { Task { await store.newPage() } } label: { Label("New page", systemImage: "square.and.pencil") }
      }
      ToolbarItem(placement: .primaryAction) {
        Button { store.chatShown.toggle() } label: { Label("Ask your notes", systemImage: "bubble.left") }
      }
    }
    #if DEBUG
    // Screenshots: SIMCTL_CHILD_JM_ASK="question" opens Ask and asks it.
    .task {
      guard let question = ProcessInfo.processInfo.environment["JM_ASK"], !store.chatShown else { return }
      store.chatShown = true
      await store.chat.ask(question)
    }
    #endif
  }
}

/// Where the notebooks are, the last problem in words (never in red), and About.
struct Footer: View {
  let store: NotebookStore
  @State private var aboutShown = false

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      ForEach([store.problem, store.leftBehind].compactMap { $0 }, id: \.self) { problem in
        Label(problem, systemImage: "exclamationmark.circle")
          .airport(Airport.T.callout).foregroundStyle(Airport.ink1)
      }
      HStack {
        Label(store.placeName, systemImage: store.placeName == "iCloud Drive" ? "icloud" : "iphone")
          .airport(Airport.T.label).foregroundStyle(Airport.ink3)
        Spacer()
        Button { aboutShown = true } label: {
          Text("About").airport(Airport.T.label).foregroundStyle(Airport.ink2)
            .frame(minWidth: Airport.target, minHeight: Airport.target, alignment: .trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("About Just Maple")
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 20)
    .padding(.vertical, 2)
    .background(Airport.base)
    .sheet(isPresented: $aboutShown) { AboutView() }
  }
}

struct Quiet: View {
  let text: String

  var body: some View {
    Text(text)
      .airport(Airport.T.body)
      .foregroundStyle(Airport.ink3)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Airport.base)
  }
}
