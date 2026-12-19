// Shared UI building blocks: haptics, press and hover feel, toasts, tiles, cards, rows, switches, sliders.
import AppKit
import CommonCrypto
import ServiceManagement
import CoreAudio
import CryptoKit
import SwiftUI
import WidgetKit

// MARK: feel: haptics, press/hover, toast
enum Haptics {
  /// Light tick for a selection (only felt on Force Touch trackpads).
  static func tick() { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
  /// Confirmation that the speaker did what was asked.
  static func done() { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
}

/// Buttons sink a little when pressed.
struct PressScale: ButtonStyle {
  var scale: CGFloat = 0.94
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .contentShape(Rectangle())   // the whole label is clickable, not just its drawn pixels
      .scaleEffect(configuration.isPressed ? scale : 1)
      .animation(.spring(response: 0.22, dampingFraction: 0.6), value: configuration.isPressed)
  }
}

/// Soft rounded highlight under the pointer.
struct HoverBackground: ViewModifier {
  var radius: CGFloat = 8
  var enabled = true
  @State private var hover = false
  func body(content: Content) -> some View {
    content
      .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
        .fill(Color.primary.opacity(hover && enabled ? 0.06 : 0)))
      .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
  }
}
extension View {
  func hoverBackground(radius: CGFloat = 8, enabled: Bool = true) -> some View { modifier(HoverBackground(radius: radius, enabled: enabled)) }
}

struct Toast: View {
  let text: String
  var body: some View {
    Label(text, systemImage: "checkmark.circle.fill")
      .font(.system(size: 11.5, weight: .medium))
      .symbolRenderingMode(.multicolor)
      .padding(.horizontal, 12).padding(.vertical, 7)
      .background(Capsule().fill(.regularMaterial))
      .overlay(Capsule().strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
      .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
  }
}

/// A pulsing status dot: steady when settled, breathing while something is in flight.
struct StatusDot: View {
  let color: Color
  var pulsing = false
  var body: some View {
    ZStack {
      if pulsing {
        Circle().fill(color.opacity(0.35)).frame(width: 7, height: 7)
          .phaseAnimator([false, true]) { v, big in v.scaleEffect(big ? 2.2 : 1).opacity(big ? 0 : 1) }
            animation: { _ in .easeOut(duration: 1.0) }
      }
      Circle().fill(color).frame(width: 7, height: 7)
    }
    .frame(width: 10, height: 10)
    .animation(.easeInOut(duration: 0.25), value: color)
  }
}

// MARK: building blocks
struct IconTile: View {
  let symbol: String, color: Color
  var size: CGFloat = 22
  var body: some View {
    RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
      .fill(color.gradient)
      .frame(width: size, height: size)
      .overlay(Image(systemName: symbol).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white)
        .contentTransition(.symbolEffect(.replace)))
      .animation(.snappy, value: symbol)
  }
}

struct Card<Content: View>: View {
  let title: String?
  @ViewBuilder var content: Content
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let title { Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary) }
      content
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(groupFill))
    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator.opacity(0.5), lineWidth: 0.5))
  }
}

struct SettingRow<Trailing: View>: View {
  let symbol: String, color: Color, title: String
  var detail: String? = nil
  @ViewBuilder var trailing: Trailing
  var body: some View {
    HStack(spacing: 10) {
      IconTile(symbol: symbol, color: color)
      VStack(alignment: .leading, spacing: 1) {
        Text(title).font(.system(size: 12.5))
        if let detail {
          Text(detail).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(2)
            .fixedSize(horizontal: false, vertical: true).contentTransition(.opacity)
        }
      }
      Spacer(minLength: 8)
      trailing
    }
  }
}

/// Icon + title with a full-width menu underneath and a live status line.
struct PickerRow<P: View>: View {
  let symbol: String, color: Color, title: String
  var status: (text: String, color: Color)? = nil
  @ViewBuilder var picker: P
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 10) {
        IconTile(symbol: symbol, color: color)
        Text(title).font(.system(size: 12.5))
        Spacer(minLength: 0)
      }
      VStack(alignment: .leading, spacing: 4) {
        picker.labelsHidden().pickerStyle(.menu).controlSize(.small)
        if let status {
          HStack(spacing: 5) {
            StatusDot(color: status.color)
            Text(status.text).font(.system(size: 10.5)).foregroundStyle(.secondary).contentTransition(.opacity)
          }
          .animation(.easeInOut(duration: 0.2), value: status.text)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.leading, 32)
    }
  }
}

struct MiniSwitch: View {
  @Binding var isOn: Bool
  var body: some View {
    Toggle("", isOn: Binding(get: { isOn }, set: { v in withAnimation(.snappy) { isOn = v }; Haptics.tick() }))
      .toggleStyle(.switch).labelsHidden().controlSize(.mini)
  }
}

struct FadeIn: ViewModifier {
  @State private var shown = false
  func body(content: Content) -> some View {
    content.opacity(shown ? 1 : 0)
      .onAppear { withAnimation(.easeOut(duration: 0.15).delay(0.03)) { shown = true } }
  }
}

// MARK: settings view
/// Volume slider (the menu's live volume, and Settings' volume at power-on): filled track, thumb that
/// grows under the finger, haptic ticks every 10. For the power-on volume, 0 = "Keep last".
struct LevelSlider: View {
  @Binding var value: Int
  let max: Int
  var tint: Color = .pink
  var help = ""
  /// A small tick on the track (the menu's volume slider marks where the speaker starts at power-on).
  var marker: Int? = nil
  /// What VoiceOver calls it.
  var label = "Volume"
  var onChange: (Int) -> Void
  @State private var hover = false
  @State private var dragging = false

  /// VoiceOver reads the value and can adjust it (swipe up/down), like a system slider.
  var body: some View {
    track
      .accessibilityElement()
      .accessibilityLabel(label)
      .accessibilityValue(value == 0 && marker == nil && label != "Volume" ? "Keep last" : "\(value)")
      .accessibilityHint(help)
      .accessibilityAdjustableAction { dir in
        let v = Swift.max(0, Swift.min(max, value + (dir == .increment ? 1 : dir == .decrement ? -1 : 0)))
        guard v != value else { return }
        value = v; onChange(v)
      }
  }

  private var track: some View {
    GeometryReader { geo in
      let w = geo.size.width, f = Swift.min(Swift.max(CGFloat(value) / CGFloat(Swift.max(max, 1)), 0), 1)
      let thumb: CGFloat = dragging ? 18 : (hover ? 16 : 14)
      ZStack(alignment: .leading) {
        Capsule().fill(Color.primary.opacity(0.08)).frame(height: dragging ? 8 : 6)
        Capsule().fill(LinearGradient(colors: [tint.opacity(0.75), tint], startPoint: .leading, endPoint: .trailing))
          .frame(width: Swift.max(f * w, dragging ? 8 : 6), height: dragging ? 8 : 6)
          .opacity(value == 0 ? 0 : 1)
        if let marker, marker > 0 {
          let mf = Swift.min(CGFloat(marker) / CGFloat(Swift.max(max, 1)), 1)
          Capsule().fill(Color.primary.opacity(0.35)).frame(width: 2, height: 10)
            .offset(x: mf * (w - thumb) + thumb / 2 - 1)
        }
        Circle().fill(.white)
          .overlay(Circle().strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5))
          .shadow(color: .black.opacity(dragging ? 0.3 : 0.18), radius: dragging ? 4 : 2, y: 1)
          .frame(width: thumb, height: thumb)
          .offset(x: f * (w - thumb))
      }
      .frame(height: 20)
      .contentShape(Rectangle())
      .gesture(DragGesture(minimumDistance: 0)
        .onChanged { g in
          if !dragging { withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) { dragging = true } }
          let v = Int((Swift.min(Swift.max(g.location.x / w, 0), 1) * CGFloat(max)).rounded())
          if v != value {
            if v / 10 != value / 10 || v == 0 || v == max { Haptics.tick() }
            value = v
            onChange(v)
          }
        }
        .onEnded { _ in withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) { dragging = false }; onChange(value) })
      .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
      .animation(.spring(response: 0.2, dampingFraction: 0.8), value: dragging)
    }
    .frame(height: 20)
    .help(help)
  }
}

// MARK: settings building blocks (System Settings style: grouped rows, value menus on the right)
let groupFill = Color(nsColor: .controlBackgroundColor)

/// A titled group of rows with hairline dividers between them.
struct SettingsGroup<Content: View>: View {
  let title: String
  @ViewBuilder var content: Content
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 6)
      VStack(spacing: 0) {
        Group(subviews: content) { rows in
          ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
            if i > 0 { Divider().padding(.leading, 40) }
            row
          }
        }
      }
      .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(groupFill))
      .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
    }
  }
}

/// One line: icon, title + subtitle (optionally with a status dot), control on the right.
struct SRow<Trailing: View>: View {
  let symbol: String, color: Color, title: String
  var subtitle: String? = nil
  var dot: Color? = nil
  @ViewBuilder var trailing: Trailing
  var body: some View {
    HStack(spacing: 10) {
      IconTile(symbol: symbol, color: color, size: 20)
      VStack(alignment: .leading, spacing: 1) {
        Text(title).font(.system(size: 12.5)).lineLimit(1)
        if let subtitle {
          HStack(spacing: 3) {
            if let dot { StatusDot(color: dot).scaleEffect(0.8).frame(width: 8, height: 8) }
            Text(subtitle).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
              .contentTransition(.opacity)
          }
          .animation(.easeInOut(duration: 0.2), value: subtitle)
        }
      }
      .layoutPriority(1)
      Spacer(minLength: 6)
      trailing
    }
    .padding(.horizontal, 10).padding(.vertical, 7)
    .frame(minHeight: 40)
  }
}

/// Compact "Value ⌄" menu, like System Settings' pop-up buttons without the box.
struct ValueMenu<T: Hashable>: View {
  let options: [(value: T, label: String)]
  let selection: T
  var maxWidth: CGFloat = 140
  /// Shorter text for the closed menu (e.g. without the model name); defaults to the item label.
  var short: ((String) -> String)? = nil
  let onSelect: (T) -> Void
  @State private var hover = false
  var current: String {
    guard let l = options.first(where: { $0.value == selection })?.label else { return "Choose…" }
    return short?(l) ?? l
  }
  var body: some View {
    Menu {
      ForEach(Array(options.enumerated()), id: \.offset) { _, o in
        Button { if o.value != selection { onSelect(o.value) } } label: {
          if o.value == selection { Label(o.label, systemImage: "checkmark") } else { Text(o.label) }
        }
      }
    } label: {
      HStack(spacing: 4) {
        Text(current).font(.system(size: 12)).lineLimit(1).truncationMode(.tail).frame(maxWidth: maxWidth - 20, alignment: .trailing)
        Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold))
      }
      .foregroundStyle(hover ? Color.primary : .secondary)
      .padding(.horizontal, 7).padding(.vertical, 3)
      .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(hover ? 0.08 : 0)))
      .frame(maxWidth: maxWidth, alignment: .trailing)
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .fixedSize()
    .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
  }
}
