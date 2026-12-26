// NotebookChatView.swift: the Ask panel (beside the page when there is room, Zubair
// 2026-12-15; over it on a phone). Questions in ink on the right, answers from
// the notes on the left; no bubbles, as the rest of Just Maple (Airport: the content is
// the interface).

import SwiftUI

public struct NotebookChatView: View {
  @Bindable var chat: NotebookChat
  @State private var question = ""
  @State private var cloud = NotebookChat.useCloud
  @FocusState private var typing: Bool
  @Environment(\.dismiss) private var dismiss
  /// Closes the panel; without it, Close dismisses the view's presentation.
  private let close: (() -> Void)?

  public init(chat: NotebookChat, close: (() -> Void)? = nil) {
    self.chat = chat
    self.close = close
  }

  public var body: some View {
    NavigationStack {
      ScrollViewReader { scroller in
        ScrollView {
          VStack(alignment: .leading, spacing: Airport.space[4]) {
            if chat.messages.isEmpty {
              Text(NotebookChat.unavailable ?? "Ask about anything in your notebooks, recordings included. Answers come from your notes, made on this device.")
                .airport(Airport.T.callout).foregroundStyle(Airport.ink3)
            }
            ForEach(chat.messages) { message in
              Text(message.text)
                .airport(message.role == .person ? Airport.T.heading : Airport.T.body)
                .foregroundStyle(Airport.ink1)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: message.role == .person ? .trailing : .leading)
                .multilineTextAlignment(message.role == .person ? .trailing : .leading)
                .id(message.id)
            }
            if chat.busy {
              Text("Reading your notes…").airport(Airport.T.callout).foregroundStyle(Airport.ink3).id("busy")
            }
          }
          .padding(Airport.space[4])
        }
        .onChange(of: chat.messages.count) {
          withAnimation(.easeOut(duration: 0.22)) { scroller.scrollTo(chat.messages.last?.id, anchor: .bottom) }
        }
      }
      .background(Airport.base)
      .safeAreaInset(edge: .bottom) {
        HStack(spacing: Airport.space[2]) {
          TextField("Ask your notes", text: $question, axis: .vertical)
            .airport(Airport.T.body)
            .lineLimit(1...4)
            .focused($typing)
            .submitLabel(.send)
            .onSubmit(send)
          Button(action: send) {
            Image(systemName: "arrow.up").font(.system(size: 15, weight: .semibold))
              .frame(width: Airport.target, height: Airport.target)
          }
          .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty || chat.busy)
          .accessibilityLabel("Ask")
        }
        .padding(.horizontal, Airport.space[4])
        .padding(.vertical, Airport.space[1])
        .background(Airport.raised)
      }
      .navigationTitle("Chat: Your notes")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button { if let close { close() } else { dismiss() } } label: { Label("Close", systemImage: "xmark") }
        }
        ToolbarItem(placement: .primaryAction) {
          Menu {
            Button("Start Over", systemImage: "arrow.counterclockwise") { chat.clear() }
            if NotebookChat.cloudAllowed { Toggle("Use Private Cloud Compute", isOn: $cloud) }
          } label: { Label("More", systemImage: "ellipsis") }
        }
      }
      .onChange(of: cloud) { NotebookChat.useCloud = cloud; chat.clear() }
      .onAppear { typing = true }
    }
  }

  private func send() {
    let text = question
    question = ""
    Task { await chat.ask(text) }
  }
}
