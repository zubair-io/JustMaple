// AboutView.swift: the version, the privacy policy, help and the licences. App Review
// asks for the privacy policy to be easy to find inside the app (guideline 5.1.1).

import NotebookEditor
import SwiftUI

struct AboutView: View {
  static let privacy = URL(string: "https://github.com/zubair-io/JustMaple/blob/main/PRIVACY.md")!
  static let help = URL(string: "mailto:help@justmaple.app")!

  @Environment(\.dismiss) private var dismiss

  private var version: String {
    let info = Bundle.main.infoDictionary ?? [:]
    let number = info["CFBundleShortVersionString"] as? String ?? ""
    let build = info["CFBundleVersion"] as? String ?? ""
    return "Version \(number) (\(build))"
  }

  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: Airport.space[1]) {
        Text(version).airport(Airport.T.callout).foregroundStyle(Airport.ink3)
          .textSelection(.enabled)
          .padding(.bottom, Airport.space[3])
        Link(destination: Self.privacy) { row("Privacy policy") }
        Link(destination: Self.help) { row("Email for help") }
        NavigationLink { LicensesView() } label: { row("Licences") }
        Spacer(minLength: 0)
      }
      .buttonStyle(.plain)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(20)
      .background(Airport.base)
      .navigationTitle("Just Maple")
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
      }
    }
    #if os(macOS)
    .frame(width: 420, height: 320)
    #else
    .presentationDetents([.medium, .large])
    #endif
  }

  private func row(_ title: String) -> some View {
    Text(title).airport(Airport.T.heading).foregroundStyle(Airport.ink1)
      .frame(maxWidth: .infinity, minHeight: Airport.target, alignment: .leading)
      .contentShape(Rectangle())
  }
}

struct LicensesView: View {
  private let notices = EditorLicenses.all()

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: Airport.space[4]) {
        ForEach(Array(notices.enumerated()), id: \.offset) { _, notice in
          Text(notice).font(.caption.monospaced()).foregroundStyle(Airport.ink2)
            .textSelection(.enabled)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(20)
    }
    .background(Airport.base)
    .navigationTitle("Licences")
  }
}
