// One place for the look: corner radii, card fills, floating glass, and the accessibility settings
// (Reduce Motion, Reduce Transparency, Increase Contrast). On macOS 26 the popover itself is the glass
// layer, so cards are light fills on it, never glass on glass. macOS 15 and Reduce Transparency keep the
// solid look of 1.5.
import AppKit
import SwiftUI

enum Radius {
  /// Cards, panels and groups.
  static let card: CGFloat = 12
  /// Padding inside a card around a nested pill: the pill's radius follows (concentric corners).
  static func inner(padding: CGFloat) -> CGFloat { max(card - padding, 4) }
}

/// macOS 26 (Liquid Glass) and the user hasn't asked for less transparency.
@MainActor var glassUI: Bool {
  // Preview renders can't capture glass (cacheDisplay skips it): they show the solid look instead.
  if previewMode { return false }
  if #available(macOS 26, *) { return !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
  return false
}

/// The fill of a card: on glass a light tint of the popover, otherwise the solid control background.
struct CardBackground: ViewModifier {
  var radius: CGFloat = Radius.card
  var tint: Color? = nil
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.colorScheme) private var scheme
  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    let glass = glassUI
    content
      .background {
        if glass {
          shape.fill(Color.primary.opacity(contrast == .increased ? 0.1 : (scheme == .dark ? 0.07 : 0.05)))
        } else {
          shape.fill(Color(nsColor: .controlBackgroundColor))
        }
      }
      .background { if let tint { shape.fill(tint.opacity(glass ? 0.1 : 0.08)) } }
      .overlay {
        if contrast == .increased {
          shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
        } else if !glass {
          shape.strokeBorder((tint ?? Color(nsColor: .separatorColor)).opacity(tint == nil ? 0.5 : 0.25), lineWidth: 0.5)
        }
      }
  }
}

extension View {
  func cardBackground(radius: CGFloat = Radius.card, tint: Color? = nil) -> some View {
    modifier(CardBackground(radius: radius, tint: tint))
  }

  /// Things that float over other windows (the volume HUD, toasts): real glass on macOS 26.
  @ViewBuilder func floatingGlass<S: Shape>(_ shape: S) -> some View {
    if #available(macOS 26, *), !previewMode, !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
      glassEffect(.regular, in: shape)
    } else {
      background(.regularMaterial, in: shape).overlay(shape.stroke(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.5))
    }
  }

  /// A symbol that appears in answer to something (done, ready, up to date) draws itself in on macOS 26.
  @ViewBuilder func symbolAppear() -> some View {
    if #available(macOS 26, *) { transition(.symbolEffect(.drawOn)) } else { transition(.symbolEffect(.appear)) }
  }

  /// One bounce right after the view appears (if `when`): for a symbol that arrives inside a bigger view,
  /// where its own transition wouldn't run and a value-based effect would already be settled.
  func bounceOnAppear(when: Bool = true) -> some View { modifier(BounceOnAppear(when: when)) }

  /// A panel that comes and goes: a soft blur cross-fade (plain fade with Reduce Motion).
  func panelTransition() -> some View { modifier(PanelTransition()) }
}

struct PanelTransition: ViewModifier {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  func body(content: Content) -> some View {
    content.transition(reduceMotion ? AnyTransition.opacity : AnyTransition(.blurReplace))
  }
}

/// The app's glass-or-not power button: glass on macOS 26 (prominent when on), a plain circle before.
struct PowerButtonStyleModifier: ViewModifier {
  let isOn: Bool
  func body(content: Content) -> some View {
    if #available(macOS 26, *), !previewMode {
      if isOn { content.buttonStyle(.glassProminent).buttonBorderShape(.circle).tint(.accentColor) }
      else { content.buttonStyle(.glass).buttonBorderShape(.circle) }
    } else {
      content.buttonStyle(PressScale())
    }
  }
}

struct BounceOnAppear: ViewModifier {
  let when: Bool
  @State private var tick = 0
  func body(content: Content) -> some View {
    content
      .symbolEffect(.bounce, value: tick)
      .onAppear { if when { DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { tick += 1 } } }
  }
}
