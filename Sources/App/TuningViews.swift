// Speaker tuning (desk, wall, bass, treble): tiles and their editors, written signed to the speaker.
import AppKit
import CommonCrypto
import ServiceManagement
import CoreAudio
import CryptoKit
import SwiftUI
import WidgetKit

// MARK: speaker tuning (interactive)
func dbText(_ v: Double) -> String {
  if v == 0 { return "0 dB" }
  return String(format: "%+g dB", v).replacingOccurrences(of: "-", with: "−")
}

/// Where the speaker stands. Sets the desk and wall compensation on or off and keeps the dB you fine-tuned
/// (or starts at −3 dB), so switching never throws your tuning away.
enum Placement: String, CaseIterable {
  case stand, desk, wall
  var title: String { switch self { case .stand: "Stand"; case .desk: "Desk"; case .wall: "Wall" } }
  var symbol: String { switch self { case .stand: "hifispeaker"; case .desk: "rectangle.split.3x1"; case .wall: "square.split.bottomrightquarter" } }
  var help: String {
    switch self {
    case .stand: return "On stands or a shelf with space around it: no compensation"
    case .desk: return "On a desk: trims the bass boost the desk adds"
    case .wall: return "Close to a wall: trims the bass boost the wall adds"
    }
  }
  /// nil when desk and wall are both on (that's custom).
  static func of(_ t: SpeakerModel.Tune) -> Placement? {
    switch (t.deskMode, t.wallMode) {
    case (false, false): return .stand
    case (true, false): return .desk
    case (false, true): return .wall
    default: return nil
    }
  }
  func apply(to t: SpeakerModel.Tune) -> SpeakerModel.Tune {
    var n = t
    n.deskMode = self == .desk; n.wallMode = self == .wall
    if n.deskMode && n.desk == 0 { n.desk = -3 }
    if n.wallMode && n.wall == 0 { n.wall = -3 }
    return n
  }
}

/// The speaker's tuning, folded into one line that says what it is ("Desk −6 dB · Extra bass"). Open, it's a
/// short form: placement, the trim that placement uses, bass, treble. Every change is written to the speaker
/// at once (signed), so there's nothing to save; Reset brings bass and treble back to how KEF tuned it.
struct SoundCard: View {
  let tune: SpeakerModel.Tune
  let onChange: (SpeakerModel.Tune) -> Void
  /// Preview renders open it without touching the saved choice.
  var previewExpanded: Bool? = nil
  @AppStorage("soundExpanded", store: prefs) private var savedExpanded = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var expanded: Bool { previewExpanded ?? savedExpanded }

  static func summary(_ t: SpeakerModel.Tune) -> String {
    var parts: [String] = []
    switch (t.deskMode, t.wallMode) {
    case (true, true): parts.append("Desk & wall")
    case (true, false): parts.append("Desk \(dbText(t.desk))")
    case (false, true): parts.append("Wall \(dbText(t.wall))")
    default: parts.append("Stand")
    }
    if t.bass != "standard" { parts.append("\(t.bass.capitalized) bass") }
    if t.treble != 0 { parts.append("Treble \(dbText(t.treble))") }
    if parts.count == 1 { parts.append("as KEF tuned it") }
    return parts.joined(separator: " · ")
  }
  let bassLevels = ["less", "standard", "extra"]
  var isKEFTuning: Bool { tune.bass == "standard" && tune.treble == 0 }

  func change(_ edit: (inout SpeakerModel.Tune) -> Void) { var t = tune; edit(&t); if t != tune { onChange(t) } }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button {
        Haptics.tick()
        withAnimation(.snappy(duration: 0.3)) { savedExpanded.toggle() }
      } label: {
        HStack(spacing: 10) {
          IconTile(symbol: "slider.horizontal.3", color: .indigo)
          VStack(alignment: .leading, spacing: 1) {
            Text("Sound").font(.system(size: 12.5))
            Text(Self.summary(tune)).font(.system(size: 10.5)).foregroundStyle(.secondary)
              .lineLimit(1).truncationMode(.tail)
              .contentTransition(.opacity).animation(.snappy, value: Self.summary(tune))
          }
          Spacer(minLength: 6)
          Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
            .rotationEffect(.degrees(expanded ? 90 : 0))
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .hoverBackground(radius: Radius.inner(padding: 2))
        .contentShape(Rectangle())
      }
      .buttonStyle(PressScale())
      .accessibilityLabel("Sound")
      .accessibilityValue(Self.summary(tune))
      .accessibilityHint(expanded ? "Hides the tuning" : "Shows the tuning")
      .help(expanded ? "Hide the tuning" : "Tune the speaker for where it stands")

      if expanded {
        form
          .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 10)
          .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -6)))
      }
    }
    .padding(2)
    .frame(maxWidth: .infinity, alignment: .leading)
    .cardBackground()
  }

  var form: some View {
    VStack(alignment: .leading, spacing: 10) {
      row("Placement") {
        FillSegments(labels: Placement.allCases.map(\.title), selected: Placement.of(tune).flatMap { Placement.allCases.firstIndex(of: $0) },
                     helps: Placement.allCases.map(\.help), label: "Placement") { i in
          let p = Placement.allCases[i]
          if p != Placement.of(tune) { Haptics.tick(); onChange(p.apply(to: tune)) }
        }
      }
      // Only the trim the placement uses: a stand needs none.
      if tune.deskMode {
        trim("Desk", value: tune.desk, help: "How much of the bass boost a desk adds to take away") { v in change { $0.desk = v } }
      }
      if tune.wallMode {
        trim("Wall", value: tune.wall, help: "How much of the bass boost a wall behind adds to take away") { v in change { $0.wall = v } }
      }
      row("Bass") {
        FillSegments(labels: ["Less", "Standard", "Extra"], selected: bassLevels.firstIndex(of: tune.bass), label: "Bass") { i in
          if bassLevels[i] != tune.bass { Haptics.tick(); change { $0.bass = bassLevels[i] } }
        }
        .help("How deep the speaker plays. Less suits small rooms and late nights.")
      }
      row("Treble") {
        HStack(spacing: 8) {
          TuneSlider(value: tune.treble, range: -3...3, step: 0.25, origin: 0, label: "Treble") { v in change { $0.treble = v } }
          valueText(dbText(tune.treble))
        }
        .help("Brighter or softer highs. 0 dB is how KEF tuned it.")
      }
      HStack(spacing: 6) {
        Text("Saved on the speaker").font(.system(size: 10.5)).foregroundStyle(.tertiary)
        Spacer()
        if !isKEFTuning {
          Button("Reset") { Haptics.tick(); change { $0.bass = "standard"; $0.treble = 0 } }
            .buttonStyle(.borderless).controlSize(.small).font(.system(size: 11))
            .help("Bass and treble back to how KEF tuned it. Placement stays.")
            .transition(.opacity)
        }
      }
      .animation(.snappy, value: isKEFTuning)
    }
    .animation(.snappy(duration: 0.25), value: tune.deskMode)
    .animation(.snappy(duration: 0.25), value: tune.wallMode)
  }

  func row<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
    HStack(spacing: 10) {
      Text(title).font(.system(size: 11.5)).foregroundStyle(.secondary).frame(width: 62, alignment: .leading)
      content().frame(maxWidth: .infinity)
    }
  }
  func trim(_ title: String, value: Double, help: String, set: @escaping (Double) -> Void) -> some View {
    row(title) {
      HStack(spacing: 8) {
        TuneSlider(value: value, range: -10...0, step: 0.5, origin: 0, label: "\(title) trim", onChange: set)
        valueText(dbText(value))
      }
      .help(help)
    }
    .transition(.opacity)
  }
  func valueText(_ s: String) -> some View {
    Text(s).font(.system(size: 11.5, weight: .medium).monospacedDigit()).foregroundStyle(.secondary)
      .frame(width: 54, alignment: .trailing)
      .contentTransition(.numericText()).animation(.snappy(duration: 0.15), value: s)
      .accessibilityHidden(true)
  }
}

/// Stepped slider for dB values: fill runs from the origin (0 dB) to the value, haptic at the origin and
/// the ends. macOS 26: the system slider with neutralValue; before: our own track.
struct TuneSlider: View {
  let value: Double
  let range: ClosedRange<Double>
  let step: Double
  let origin: Double
  var labels: (String, String)? = nil
  var enabled = true
  /// What VoiceOver calls it.
  var label = "Adjustment"
  let onChange: (Double) -> Void
  @State private var dragging = false
  @State private var hover = false

  func frac(_ v: Double) -> CGFloat { CGFloat((v - range.lowerBound) / (range.upperBound - range.lowerBound)) }

  private func set(_ v: Double) {
    let v = Swift.max(range.lowerBound, Swift.min(range.upperBound, (v / step).rounded() * step + 0))   // + 0 turns -0.0 into 0
    guard enabled, v != value else { return }
    if v == origin || v == range.lowerBound || v == range.upperBound || (value < origin) != (v < origin) { Haptics.tick() }
    onChange(v)
  }

  var body: some View {
    if #available(macOS 26, *) { system } else { custom }
  }

  @available(macOS 26, *)
  private var system: some View {
    VStack(spacing: 1) {
      // Steps come from set(); `step:` would draw a dot per step. One tick marks 0 dB.
      Slider(value: Binding(get: { value }, set: { set($0) }), in: range, neutralValue: origin,
             label: { Text(label) },
             ticks: { SliderTick(origin) })
        .labelsHidden().controlSize(.small)
        .disabled(!enabled)
      if let labels {
        HStack { Text(labels.0); Spacer(); Text(labels.1) }
          .font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
          .accessibilityHidden(true)
      }
    }
    .accessibilityValue(dbText(value))
  }

  private var custom: some View {
    track
      .accessibilityElement()
      .accessibilityLabel(label)
      .accessibilityValue(dbText(value))
      .accessibilityAdjustableAction { dir in
        guard enabled else { return }
        let v = Swift.max(range.lowerBound, Swift.min(range.upperBound, value + (dir == .increment ? step : dir == .decrement ? -step : 0)))
        if v != value { onChange(v) }
      }
  }

  private var track: some View {
    VStack(spacing: 3) {
      GeometryReader { geo in
        let thumb: CGFloat = dragging ? 18 : (hover ? 16 : 14)
        let w = geo.size.width, track = Swift.max(w - thumb, 1)     // thumb centre runs from thumb/2 to w - thumb/2
        let xv = frac(value) * track + thumb / 2, xo = frac(origin) * track + thumb / 2
        ZStack(alignment: .leading) {
          Capsule().fill(Color.primary.opacity(0.08)).frame(height: dragging ? 8 : 6)
          Capsule().fill(Color.accentColor.gradient)
            .frame(width: max(abs(xv - xo), 0), height: dragging ? 8 : 6)
            .offset(x: min(xv, xo))
          Rectangle().fill(Color.primary.opacity(0.25)).frame(width: 1, height: 10).offset(x: xo - 0.5)   // origin mark
          Circle().fill(.white)
            .overlay(Circle().strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5))
            .shadow(color: .black.opacity(dragging ? 0.3 : 0.18), radius: dragging ? 4 : 2, y: 1)
            .frame(width: thumb, height: thumb)
            .offset(x: frac(value) * track)
        }
        .frame(height: 20)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
          .onChanged { g in
            guard enabled else { return }
            if !dragging { withAnimation(.snappy(duration: 0.2)) { dragging = true } }
            set(range.lowerBound + Double(min(max((g.location.x - thumb / 2) / track, 0), 1)) * (range.upperBound - range.lowerBound))
          }
          .onEnded { _ in withAnimation(.snappy(duration: 0.25)) { dragging = false } })
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
      }
      .frame(height: 20)
      if let labels {
        HStack {
          Text(labels.0); Spacer(); Text(labels.1)
        }
        .font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
      }
    }
    .opacity(enabled ? 1 : 0.4)
    .animation(.easeInOut(duration: 0.2), value: enabled)
    .animation(.spring(response: 0.2, dampingFraction: 0.8), value: dragging)
  }
}
