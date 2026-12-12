// NotebookHome.swift: notebooks, a notebook's pages, and the open page, in a native
// split view (three columns on iPad and Mac, one screen at a time on iPhone).
//
// Airport: Paper's quiet ink ladder, Lato, one signpost per screen, colour only for
// state, and the page itself full bleed with no chrome of ours around it.

import MapleUI
import NotebookKit
import SwiftUI

public struct NotebookHome: View {
  @Bindable var store: NotebookStore
  @State private var naming = false
  @State private var newName = ""
  @State private var columns = NavigationSplitViewVisibility.all

  public init(store: NotebookStore) { self.store = store }

  public var body: some View {
    NavigationSplitView(columnVisibility: $columns) {
      NotebookList(store: store, naming: $naming)
    } content: {
      PageList(store: store)
    } detail: {
      if let session = store.session {
        PageEditor(session: session)
          .id(session.id)
          .background(Airport.base)
          .ignoresSafeArea(.container, edges: .bottom)
          #if os(iOS)
          .navigationBarTitleDisplayMode(.inline)
          #endif
      } else {
        Quiet(text: store.selectedNotebook == nil ? "Choose a notebook." : "Choose a page, or start a new one.")
      }
    }
    .tint(Airport.ink)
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

/// The notebooks, newest first.
struct NotebookList: View {
  @Bindable var store: NotebookStore
  @Binding var naming: Bool

  var body: some View {
    List(selection: $store.selectedNotebook) {
      ForEach(store.notebooks) { notebook in
        VStack(alignment: .leading, spacing: 2) {
          Text(notebook.name).airport(Airport.T.heading).foregroundStyle(Airport.ink1)
          Text(notebook.pages == 1 ? "1 page" : "\(notebook.pages) pages")
            .airport(Airport.T.callout).foregroundStyle(Airport.ink3)
        }
        .padding(.vertical, 4)
        .listRowBackground(Color.clear)
        .tag(notebook.name)
      }
      if store.loaded && store.notebooks.isEmpty {
        Button { naming = true } label: {
          VerbHeading(verb: "Make", object: "your first notebook")
        }
        .buttonStyle(.plain)
        .frame(minHeight: Airport.target)
      }
    }
    .listStyle(.plain)
    .scrollContentBackground(.hidden)
    .background(Airport.side)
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

/// A notebook's pages, in stack order.
struct PageList: View {
  @Bindable var store: NotebookStore

  var body: some View {
    List(selection: $store.selectedPage) {
      ForEach(Array(store.pages.enumerated()), id: \.element.id) { index, page in
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          Text("\(index + 1)").airport(Airport.T.value).foregroundStyle(Airport.ink3)
            .frame(minWidth: 24, alignment: .trailing)
          VStack(alignment: .leading, spacing: 2) {
            Text(page.title).airport(Airport.T.body).foregroundStyle(Airport.ink1).lineLimit(2)
            if !page.folder.isEmpty {
              Text(page.folder).airport(Airport.T.callout).foregroundStyle(Airport.ink3)
            }
          }
        }
        .padding(.vertical, 2)
        .frame(minHeight: Airport.target)
        .listRowBackground(Color.clear)
        .tag(page.id)
        .swipeActions {
          Button(role: .destructive) { Task { await store.trash(page) } } label: { Label("Move to Trash", systemImage: "trash") }
        }
        .contextMenu {
          Button(role: .destructive) { Task { await store.trash(page) } } label: { Label("Move to Trash", systemImage: "trash") }
        }
      }
    }
    .listStyle(.plain)
    .scrollContentBackground(.hidden)
    .background(Airport.base)
    .navigationTitle(store.selectedNotebook ?? "")
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        Button { Task { await store.newPage() } } label: { Label("New page", systemImage: "square.and.pencil") }
          .disabled(store.selectedNotebook == nil)
      }
    }
    .overlay {
      if store.selectedNotebook == nil { Quiet(text: "Choose a notebook.") }
    }
    .refreshable { await store.reloadPages() }
  }
}

/// Where the notebooks are, and the last problem in words (never in red).
struct Footer: View {
  let store: NotebookStore

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      if let problem = store.problem {
        Label(problem, systemImage: "exclamationmark.circle")
          .airport(Airport.T.callout).foregroundStyle(Airport.ink1)
      }
      Label(store.placeName, systemImage: store.placeName == "iCloud Drive" ? "icloud" : "iphone")
        .airport(Airport.T.label).foregroundStyle(Airport.ink3)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .background(Airport.side)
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
