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

/// Buttons sink a touch when pressed: short and critically damped, no bounce (none with Reduce Motion).
struct PressScale: ButtonStyle {
  var scale: CGFloat = 0.97
  func makeBody(configuration: Configuration) -> some View { Pressed(configuration: configuration, scale: scale) }
  private struct Pressed: View {
    let configuration: Configuration, scale: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
      configuration.label
        .contentShape(Rectangle())   // the whole label is clickable, not just its drawn pixels
        .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
        .opacity(configuration.isPressed && reduceMotion ? 0.7 : 1)
        .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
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
      .floatingGlass(Capsule())
  }
}

/// A pulsing status dot: steady when settled, breathing while something is in flight.
struct StatusDot: View {
  let color: Color
  var pulsing = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    ZStack {
      if pulsing && !reduceMotion {
        Circle().fill(color.opacity(0.35)).frame(width: 7, height: 7)
          .phaseAnimator([false, true]) { v, big in v.scaleEffect(big ? 2.2 : 1).opacity(big ? 0 : 1) }
            animation: { _ in .easeOut(duration: 1.0) }
      }
      Circle().fill(color).frame(width: 7, height: 7)
    }
    .frame(width: 10, height: 10)
    .animation(.easeInOut(duration: 0.25), value: color)
    .accessibilityHidden(true)   // the text next to it says the same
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
        .contentTransition(.symbolEffect(.replace.magic(fallback: .downUp))))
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
    .cardBackground()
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
    Toggle("", isOn: Binding(get: { isOn }, set: { v in withAnimation(.snappy) { isOn = v } }))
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

// MARK: sliders
/// Volume slider (the menu's live volume, and Settings' volume at power-on). On macOS 26 the system slider
/// (glass thumb, arrow keys, focus ring, VoiceOver) with a tick at the power-on volume; before that, our
/// own track. Both: haptic ticks every 10 and at the power-on tick, which is a soft detent while dragging.
struct LevelSlider: View {
  @Binding var value: Int
  let max: Int
  var tint: Color = .pink
  var help = ""
  /// A small tick on the track (the menu's volume slider marks where the speaker starts at power-on).
  var marker: Int? = nil
  /// What VoiceOver calls it.
  var label = "Volume"
  /// What VoiceOver says at 0, when 0 means something else (Settings: "Keep last").
  var zeroText: String? = nil
  var onChange: (Int) -> Void
  @State private var hover = false
  @State private var dragging = false

  var body: some View {
    Group {
      if #available(macOS 26, *) { system } else { custom }
    }
    .help(help)
  }

  /// Every change goes through here: clamp, detent at the tick while dragging, haptics, report.
  private func set(_ raw: Int) {
    var v = Swift.max(0, Swift.min(max, raw))
    if dragging, let m = marker, m > 0, abs(v - m) == 1 { v = m }   // soft detent
    guard v != value else { return }
    if v / 10 != value / 10 || v == 0 || v == max || v == marker { Haptics.tick() }
    value = v
    onChange(v)
  }

  private var spoken: String { value == 0 && zeroText != nil ? zeroText! : "\(value)" }

  @available(macOS 26, *)
  private var system: some View {
    // No `step:` (that draws a dot for every one of the 70 steps); whole numbers come from set().
    Slider(value: Binding(get: { Double(value) }, set: { set(Int($0.rounded())) }),
           in: 0...Double(Swift.max(max, 1)),
           label: { Text(label) },
           ticks: { if let m = marker, m > 0 { SliderTick(Double(m)) } },
           onEditingChanged: { editing in dragging = editing; if !editing { onChange(value) } })
      .labelsHidden()
      .controlSize(.small)
      .tint(tint)
      .accessibilityValue(spoken)
  }

  /// macOS 15: our own track. The thumb stays under the pointer: its centre runs from thumb/2 to w - thumb/2.
  private var custom: some View {
    GeometryReader { geo in
      let w = geo.size.width, f = Swift.min(Swift.max(CGFloat(value) / CGFloat(Swift.max(max, 1)), 0), 1)
      let base: CGFloat = 14, thumb: CGFloat = dragging ? 18 : (hover ? 16 : base)
      ZStack(alignment: .leading) {
        Capsule().fill(Color.primary.opacity(0.08)).frame(height: dragging ? 8 : 6)
        Capsule().fill(tint)
          .frame(width: Swift.max(f * (w - thumb) + thumb / 2, dragging ? 8 : 6), height: dragging ? 8 : 6)
          .opacity(value == 0 ? 0 : 1)
        if let marker, marker > 0 {
          // Placed against the resting thumb size, so it doesn't shift when the thumb grows.
          let mf = Swift.min(CGFloat(marker) / CGFloat(Swift.max(max, 1)), 1)
          Capsule().fill(Color.primary.opacity(0.35)).frame(width: 2, height: 10)
            .offset(x: mf * (w - base) + base / 2 - 1)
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
          if !dragging { withAnimation(.snappy(duration: 0.2)) { dragging = true } }
          let x = (g.location.x - thumb / 2) / Swift.max(w - thumb, 1)
          set(Int((Swift.min(Swift.max(x, 0), 1) * CGFloat(max)).rounded()))
        }
        .onEnded { _ in withAnimation(.snappy(duration: 0.25)) { dragging = false }; onChange(value) })
      .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    }
    .frame(height: 20)
    .accessibilityElement()
    .accessibilityLabel(label)
    .accessibilityValue(spoken)
    .accessibilityAdjustableAction { dir in set(value + (dir == .increment ? 1 : dir == .decrement ? -1 : 0)) }
  }
}

// MARK: settings building blocks (System Settings style: grouped rows, value menus on the right)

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
            if i > 0 { Divider().padding(.leading, 40).padding(.trailing, 10) }
            row
          }
        }
      }
      .cardBackground()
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

/// The system segmented control, stretched to its width with equal segments (SwiftUI's sizes to its labels on
/// macOS). `selected` nil shows no segment selected (e.g. a custom tuning no preset matches).
struct FillSegments: NSViewRepresentable {
  let labels: [String]
  let selected: Int?
  var helps: [String] = []
  var label = ""
  let onSelect: (Int) -> Void

  func makeNSView(context: Context) -> NSSegmentedControl {
    let c = NSSegmentedControl(labels: labels, trackingMode: .selectOne, target: context.coordinator,
                               action: #selector(Coordinator.changed(_:)))
    c.segmentDistribution = .fillEqually
    c.controlSize = .small
    c.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
    c.setContentHuggingPriority(.defaultLow, for: .horizontal)
    c.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    c.setAccessibilityLabel(label)
    return c
  }
  func updateNSView(_ c: NSSegmentedControl, context: Context) {
    context.coordinator.onSelect = onSelect
    for (i, h) in helps.enumerated() where i < c.segmentCount { c.setToolTip(h, forSegment: i) }
    if let s = selected { if c.selectedSegment != s { c.selectedSegment = s } }
    else if c.selectedSegment >= 0 { c.setSelected(false, forSegment: c.selectedSegment) }
  }
  func makeCoordinator() -> Coordinator { Coordinator(onSelect: onSelect) }
  final class Coordinator: NSObject {
    var onSelect: (Int) -> Void
    init(onSelect: @escaping (Int) -> Void) { self.onSelect = onSelect }
    @objc func changed(_ c: NSSegmentedControl) { if c.selectedSegment >= 0 { onSelect(c.selectedSegment) } }
  }
}
