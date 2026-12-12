// Airport.swift — Airport 2 colours and type for Just Maple's own views.
//
// The values come from MapleUI's generated `AirportTokens` (one source in
// Maple's raw-core). Colours follow the system appearance: dark is Maple's
// warm-stone palette, light is Studio. Moved here from Japanese Maple's
// JustMapleNotesUI so both apps draw the notebook the same way.

import MapleUI
import SwiftUI

#if os(macOS)
  import AppKit
#else
  import UIKit
#endif

public enum Airport {
  public static let base = adaptive(\.base)
  public static let side = adaptive(\.side)
  public static let raised = adaptive(\.raised)
  public static let float = adaptive(\.float)
  public static let photo = adaptive(\.photo)
  public static let selected = adaptive(\.selected)
  public static let line = adaptive(\.line)
  public static let ink = adaptive(\.ink)
  public static let active = adaptive(\.active)
  public static let changed = adaptive(\.changed)
  public static let done = adaptive(\.done)
  public static let marker = color(AirportTokens.marker)

  public static let ink1 = ink
  public static let ink2 = ink.opacity(AirportTokens.ink2)
  public static let ink3 = ink.opacity(AirportTokens.ink3)
  public static let ink4 = ink.opacity(AirportTokens.ink4)

  public static let space = AirportTokens.space
  public static let target = AirportTokens.target
  public static let gridColumn = AirportTokens.Panorama.gridColumn
  public static let gridGap = AirportTokens.Panorama.gridGap

  public static func font(_ role: AirportTokens.TypeRole) -> Font {
    let face: String
    switch (role.family, role.weight) {
    case ("JetBrains Mono", _): return .system(size: role.size, weight: .medium, design: .monospaced)
    case (_, 900): face = "Lato-Black"
    case (_, 700): face = "Lato-Bold"
    case (_, 300): face = "Lato-Light"
    default: face = "Lato-Regular"
    }
    return .custom(face, size: role.size)
  }

  public typealias T = AirportTokens.Typography

  private static func adaptive(_ key: KeyPath<AirportTokens.Theme, String>) -> Color {
    #if os(macOS)
      Color(nsColor: platform(key))
    #else
      Color(uiColor: platform(key))
    #endif
  }

  #if os(macOS)
    public static func platform(_ key: KeyPath<AirportTokens.Theme, String>, alpha: Double = 1) -> NSColor {
      let dark = AirportTokens.dark[keyPath: key]
      let light = AirportTokens.light[keyPath: key]
      return NSColor(name: nil) { appearance in
        (appearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua ? nsColor(light) : nsColor(dark))
          .withAlphaComponent(alpha)
      }
    }
  #else
    public static func platform(_ key: KeyPath<AirportTokens.Theme, String>, alpha: Double = 1) -> UIColor {
      let dark = AirportTokens.dark[keyPath: key]
      let light = AirportTokens.light[keyPath: key]
      return UIColor { traits in
        (traits.userInterfaceStyle == .light ? uiColor(light) : uiColor(dark)).withAlphaComponent(alpha)
      }
    }
  #endif

  public static func rgb(_ hex: String) -> (Double, Double, Double) {
    let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
    let value = UInt32(digits, radix: 16) ?? 0xFF00FF
    return (
      Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255,
      Double(value & 0xFF) / 255
    )
  }

  public static func color(_ hex: String) -> Color {
    let (r, g, b) = rgb(hex)
    return Color(red: r, green: g, blue: b)
  }

  #if os(macOS)
    private static func nsColor(_ hex: String) -> NSColor {
      let (r, g, b) = rgb(hex)
      return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
    }
  #else
    private static func uiColor(_ hex: String) -> UIColor {
      let (r, g, b) = rgb(hex)
      return UIColor(red: r, green: g, blue: b, alpha: 1)
    }
  #endif
}

extension View {
  /// Sets a type role: its face, size and line height.
  public func airport(_ role: AirportTokens.TypeRole) -> some View {
    font(Airport.font(role))
      .tracking(role.tracking * role.size)
      .lineSpacing(max(0, role.lineHeight - role.size * 1.2))
      .textCase(role.uppercase ? .uppercase : nil)
  }
}

/// A card or row heading: **Verb:** object.
public struct VerbHeading: View {
  let verb: String
  let object: String

  public init(verb: String, object: String) {
    self.verb = verb
    self.object = object
  }

  public var body: some View {
    (Text("\(verb): ").font(.custom("Lato-Bold", size: Airport.T.heading.size))
      + Text(object).font(Airport.font(Airport.T.heading)))
      .foregroundStyle(Airport.ink1)
      .lineLimit(1)
  }
}

/// A 44 pt quiet icon button in ink.
public struct QuietIconButton: View {
  let systemName: String
  let label: String
  let action: () -> Void

  public init(systemName: String, label: String, action: @escaping () -> Void) {
    self.systemName = systemName
    self.label = label
    self.action = action
  }

  public var body: some View {
    Button(action: action) {
      Image(systemName: systemName)
        .font(.system(size: 15, weight: .regular))
        .foregroundStyle(Airport.ink2)
        .frame(width: Airport.target, height: Airport.target)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
    .help(label)
  }
}
