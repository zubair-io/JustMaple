// NotebookHome.swift: the notebooks as stacks of paper; tapping one opens it straight
// onto its page (the one last open in it, or its first), full screen.
//
// Airport: one signpost ("Notebooks"), Lato, the quiet ink ladder, colour only for
// state, and the page itself full bleed with no chrome of ours around it.

import MapleUI
import NotebookKit
import SwiftUI

public struct NotebookHome: View {
  @Bindable var store: NotebookStore
  @State private var naming = false
  @State private var newName = ""
  @Namespace private var zoom

  public init(store: NotebookStore) { self.store = store }

  public var body: some View {
    NavigationStack(path: $store.path) {
      NotebookShelf(store: store, naming: $naming, zoom: zoom)
        .navigationDestination(for: String.self) { name in
          NotebookPageScreen(store: store, notebook: name)
            .zoomIn(from: name, in: zoom)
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

/// The notebooks, newest first, each a small stack of its pages.
struct NotebookShelf: View {
  let store: NotebookStore
  @Binding var naming: Bool
  let zoom: Namespace.ID
  private let columns = [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 24, alignment: .top)]

  var body: some View {
    ScrollView {
      LazyVGrid(columns: columns, alignment: .leading, spacing: 32) {
        ForEach(store.notebooks) { notebook in
          Button { Task { await store.open(notebook: notebook.name) } } label: {
            VStack(alignment: .leading, spacing: 12) {
              PaperStack(pages: store.previews[notebook.name] ?? [])
                .zoomSource(notebook.name, in: zoom)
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
              PaperStack(pages: [])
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
struct PaperStack: View {
  let pages: [PagePreview]
  /// The sheets behind the top one tilt a little each way, as in the mockup.
  private static let tilts: [Double] = [0, 1.6, -1.4, 2.4]
  private static let offsets: [CGSize] = [.zero, CGSize(width: 6, height: 4), CGSize(width: 10, height: 8), CGSize(width: 14, height: 12)]

  var body: some View {
    let sheets = Array(pages.prefix(4).enumerated())
    ZStack(alignment: .topLeading) {
      if sheets.isEmpty {
        Sheet(preview: nil)
      }
      ForEach(sheets.reversed(), id: \.element.id) { index, page in
        Sheet(preview: page, top: index == 0)
          .rotationEffect(.degrees(Self.tilts[index]))
          .offset(Self.offsets[index])
      }
    }
    .aspectRatio(270.0 / 356.0, contentMode: .fit)
    .padding(.trailing, 14)
    .padding(.bottom, 12)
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
        Rectangle().fill(Airport.base)
        Paper(kind: preview?.paper ?? "lined", spacing: 14 * scale)
          .padding(.top, 50 * scale)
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
      .clipShape(RoundedRectangle(cornerRadius: 4))
      .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Airport.ink.opacity(0.16), lineWidth: 1))
    }
    .aspectRatio(270.0 / 356.0, contentMode: .fit)
    .accessibilityHidden(!top)
  }
}

/// Lined, dotted, squared or plain paper.
struct Paper: View {
  let kind: String
  let spacing: CGFloat

  var body: some View {
    Canvas { context, size in
      let ink = Color.primary
      switch kind {
      case "plain": return
      case "dots":
        var y = spacing
        while y < size.height {
          var x = spacing
          while x < size.width {
            context.fill(Path(ellipseIn: CGRect(x: x - 0.6, y: y - 0.6, width: 1.2, height: 1.2)), with: .color(ink.opacity(0.2)))
            x += spacing
          }
          y += spacing
        }
      case "grid":
        var path = Path()
        var y: CGFloat = 0
        while y < size.height { path.addRect(CGRect(x: 0, y: y, width: size.width, height: 0.5)); y += spacing }
        var x: CGFloat = 0
        while x < size.width { path.addRect(CGRect(x: x, y: 0, width: 0.5, height: size.height)); x += spacing }
        context.fill(path, with: .color(ink.opacity(0.07)))
      default:
        var path = Path()
        var y = spacing
        while y < size.height { path.addRect(CGRect(x: 0, y: y, width: size.width, height: 0.5)); y += spacing }
        context.fill(path, with: .color(ink.opacity(0.08)))
      }
    }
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
          .ignoresSafeArea(.container, edges: .bottom)
      } else {
        Quiet(text: "Opening…")
      }
    }
    .background(Airport.base)
    .navigationTitle(notebook)
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .toolbar {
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
    }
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
    .padding(.horizontal, 20)
    .padding(.vertical, 12)
    .background(Airport.base)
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

/// The notebook grows out of its stack when it opens (iOS 18 and later).
extension View {
  @ViewBuilder func zoomIn(from id: String, in namespace: Namespace.ID) -> some View {
    #if os(iOS)
    if #available(iOS 18, *) { navigationTransition(.zoom(sourceID: id, in: namespace)) } else { self }
    #else
    self
    #endif
  }

  @ViewBuilder func zoomSource(_ id: String, in namespace: Namespace.ID) -> some View {
    #if os(iOS)
    if #available(iOS 18, *) { matchedTransitionSource(id: id, in: namespace) } else { self }
    #else
    self
    #endif
  }
}
