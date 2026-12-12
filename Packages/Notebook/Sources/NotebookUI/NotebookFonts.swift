// NotebookFonts.swift: registers Lato from the package, so an app gets Airport's type
// without listing the fonts in its own Info.plist.

import CoreText
import Foundation

public enum NotebookFonts {
  private static var registered = false

  @MainActor public static func register() {
    guard !registered else { return }
    registered = true
    let urls = Bundle.module.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? []
    for url in urls {
      // Already registered (an app that also bundles Lato) is fine.
      CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
  }
}

#if os(iOS)
import UIKit

extension NotebookFonts {
  /// Navigation titles in Lato: Light 40 for the screen's signpost (display.s on a
  /// phone), Bold 17 inline (heading).
  @MainActor public static func styleNavigationBars() {
    register()
    let appearance = UINavigationBar.appearance()
    if let large = UIFont(name: "Lato-Light", size: 40) {
      appearance.largeTitleTextAttributes = [.font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: large)]
    }
    if let inline = UIFont(name: "Lato-Bold", size: 17) {
      appearance.titleTextAttributes = [.font: UIFontMetrics(forTextStyle: .headline).scaledFont(for: inline)]
    }
  }
}
#endif
