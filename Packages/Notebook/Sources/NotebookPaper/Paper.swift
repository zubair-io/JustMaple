// Paper.swift: a notebook's pages drawn as paper, shared by Just Maple (its notebook
// list) and Japanese Maple (a notebook's dashboard stack). SwiftUI only: each app
// gives the colours from its own copy of Airport through `\.paperStyle`.
//
// - Paper: the paper's pattern (plain, dots, lined, grid).
// - PaperSheet: one sheet, its corners, its pattern and its edge (solid, or dashed for
//   the blank page).
// - PaperStack: sheets laid on one another, the top one first, either fanned (tilted a
//   little each way) or squared (each one lower right and fainter).

import SwiftUI

/// The colours of the paper: each app sets them from its Airport theme.
public struct PaperStyle: Sendable {
  public var paper: Color
  public var ink: Color
  public var edge: Color
  public var dashedEdge: Color

  public init(paper: Color, ink: Color, edge: Color, dashedEdge: Color) {
    self.paper = paper
    self.ink = ink
    self.edge = edge
    self.dashedEdge = dashedEdge
  }

  public static let standard = PaperStyle(
    paper: .white, ink: .primary, edge: .primary.opacity(0.16), dashedEdge: .primary.opacity(0.64))
}

extension EnvironmentValues {
  @Entry public var paperStyle: PaperStyle = .standard
}

/// Lined, dotted, squared or plain paper, in the style's ink.
public struct Paper: View {
  let kind: String
  let spacing: CGFloat
  let first: CGFloat
  let rule: CGFloat
  let opacity: Double?
  @Environment(\.paperStyle) private var style

  /// - Parameters:
  ///   - kind: `plain`, `dots`, `grid` or `lined` (anything else is lined), as the editor
  ///     saves a memo's paper.
  ///   - spacing: the distance between rules or dots.
  ///   - first: where the first rule (or row of dots) falls; the spacing when nil.
  ///   - rule: a rule's weight.
  ///   - opacity: the ink's opacity; each kind has its own when nil.
  public init(kind: String, spacing: CGFloat, first: CGFloat? = nil, rule: CGFloat = 0.5, opacity: Double? = nil) {
    self.kind = kind
    self.spacing = spacing
    self.first = first ?? spacing
    self.rule = rule
    self.opacity = opacity
  }

  public var body: some View {
    Canvas { context, size in
      guard spacing > 0 else { return }
      switch kind {
      case "plain": return
      case "dots":
        let ink = style.ink.opacity(opacity ?? 0.2)
        var y = first
        while y < size.height {
          var x = spacing
          while x < size.width {
            context.fill(Path(ellipseIn: CGRect(x: x - 0.6, y: y - 0.6, width: 1.2, height: 1.2)), with: .color(ink))
            x += spacing
          }
          y += spacing
        }
      case "grid":
        var path = Path()
        var y = first - spacing
        while y < size.height { path.addRect(CGRect(x: 0, y: y, width: size.width, height: rule)); y += spacing }
        var x: CGFloat = 0
        while x < size.width { path.addRect(CGRect(x: x, y: 0, width: rule, height: size.height)); x += spacing }
        context.fill(path, with: .color(style.ink.opacity(opacity ?? 0.07)))
      default:
        var path = Path()
        var y = first
        while y < size.height { path.addRect(CGRect(x: 0, y: y, width: size.width, height: rule)); y += spacing }
        context.fill(path, with: .color(style.ink.opacity(opacity ?? 0.08)))
      }
    }
  }
}

/// One sheet of paper: 4 pt corners, its pattern below `inset`, and its edge.
public struct PaperSheet: View {
  let paper: Paper
  let inset: CGFloat
  let dashed: Bool
  @Environment(\.paperStyle) private var style

  public init(_ paper: Paper, inset: CGFloat = 0, dashed: Bool = false) {
    self.paper = paper
    self.inset = inset
    self.dashed = dashed
  }

  public static let corner: CGFloat = 4

  public var body: some View {
    let shape = RoundedRectangle(cornerRadius: Self.corner)
    shape.fill(style.paper)
      .overlay { paper.padding(.top, inset).clipShape(shape) }
      .overlay {
        if dashed {
          shape.strokeBorder(style.dashedEdge, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        } else {
          shape.strokeBorder(style.edge, lineWidth: 1)
        }
      }
  }
}

/// Sheets laid on one another. `sheet(0)` is the top one; the rest lie behind it, lower
/// right. The stack leaves room for them after the top sheet, so it is always as big as
/// a full stack and does not move as sheets come and go.
public struct PaperStack<Sheet: View>: View {
  public enum Lay: Sendable {
    /// Each sheet behind tilts a little each way (Just Maple's notebook list).
    case fanned
    /// Each sheet behind lies 7 by 5 pt lower right and 18 % fainter (a notebook's
    /// dashboard, as on the web).
    case squared
  }

  /// The most sheets a stack shows.
  public static var limit: Int { 4 }

  let count: Int
  let lay: Lay
  let sheet: (Int) -> Sheet

  public init(count: Int, lay: Lay, @ViewBuilder sheet: @escaping (Int) -> Sheet) {
    self.count = count
    self.lay = lay
    self.sheet = sheet
  }

  private static var tilts: [Double] { [0, 1.6, -1.4, 2.4] }
  private static var fanned: [CGSize] { [.zero, CGSize(width: 6, height: 4), CGSize(width: 10, height: 8), CGSize(width: 14, height: 12)] }

  /// The room the sheets behind take, after the top sheet.
  public static func room(_ lay: Lay) -> CGSize {
    switch lay {
    case .fanned: CGSize(width: 14, height: 12)
    case .squared: CGSize(width: 24, height: 18)
    }
  }

  public var body: some View {
    let shown = min(max(1, count), Self.limit)
    let room = Self.room(lay)
    ZStack(alignment: .topLeading) {
      ForEach(Array((0..<shown).reversed()), id: \.self) { index in
        switch lay {
        case .fanned:
          sheet(index)
            .rotationEffect(.degrees(Self.tilts[index]))
            .offset(Self.fanned[index])
            .accessibilityHidden(index > 0)
        case .squared:
          sheet(index)
            .opacity(1 - Double(index) * 0.18)
            .offset(x: CGFloat(index) * 7, y: CGFloat(index) * 5)
            .accessibilityHidden(index > 0)
        }
      }
    }
    .padding(.trailing, room.width)
    .padding(.bottom, room.height)
  }
}
