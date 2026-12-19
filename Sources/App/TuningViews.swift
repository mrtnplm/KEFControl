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

/// Where the speaker stands: the presets above the tiles. They set the desk and wall compensation on or
/// off and keep the dB you fine-tuned (or start at −3 dB), so a preset never throws your tuning away.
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

/// Placement presets and Night, then four tiles (Desk · Wall · Bass · Treble). Clicking a tile opens its
/// editor underneath. A preset can be undone for a few seconds.
struct TuningPanel: View {
  let tune: SpeakerModel.Tune
  let onChange: (SpeakerModel.Tune) -> Void
  @State var selected: String? = nil
  @State private var undo: (tune: SpeakerModel.Tune, what: String, id: Int)?
  @State private var undoID = 0
  @Namespace private var ns

  /// Apply a preset and offer to take it back.
  func applyPreset(_ t: SpeakerModel.Tune, _ what: String) {
    guard t != tune else { return }
    Haptics.tick()
    undoID += 1
    let id = undoID
    undo = (tune, what, id)
    onChange(t)
    Task { try? await Task.sleep(nanoseconds: 6_000_000_000); if undo?.id == id { withAnimation(.snappy) { undo = nil } } }
  }

  var presets: some View {
    HStack(spacing: 8) {
      Picker("Placement", selection: Binding<Placement?>(get: { Placement.of(tune) }, set: { p in
        if let p { applyPreset(p.apply(to: tune), "\(p.title) placement") }
      })) {
        ForEach(Placement.allCases, id: \.self) { p in
          Text(p.title).tag(Optional(p)).help(p.help)
        }
      }
      .pickerStyle(.segmented).labelsHidden().controlSize(.small)
      .fixedSize()
      .help("Where the speaker stands. Desk and Wall keep the dB you set in their tiles.")
      Spacer(minLength: 4)
      // Night: less deep bass, for late hours or thin walls. Bass is the only thing it changes.
      Toggle(isOn: Binding(get: { tune.bass == "less" }, set: { on in
        var t = tune; t.bass = on ? "less" : "standard"; applyPreset(t, on ? "Night" : "Night off")
      })) {
        Label("Night", systemImage: tune.bass == "less" ? "moon.fill" : "moon")
          .contentTransition(.symbolEffect(.replace))
      }
      .toggleStyle(.button).controlSize(.small)
      .help("Night: less deep bass, for late hours or thin walls")
    }
  }

  var body: some View {
    VStack(spacing: 8) {
      presets
      HStack(spacing: 6) {
        tile("Desk", "rectangle.split.3x1", tune.deskMode ? dbText(tune.desk) : "Off", active: tune.deskMode)
        tile("Wall", "square.split.bottomrightquarter", tune.wallMode ? dbText(tune.wall) : "Off", active: tune.wallMode)
        tile("Bass", "waveform.path.ecg", tune.bass.capitalized, active: true)
        tile("Treble", "waveform", dbText(tune.treble), active: true)
      }
      if let selected {
        editor(selected)
          .padding(10)
          .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.045)))
          .transition(.opacity)
          .id(selected)
      } else if let u = undo {
        HStack(spacing: 6) {
          Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
          Text(u.what).font(.system(size: 11)).foregroundStyle(.secondary)
          Button("Undo") { Haptics.tick(); onChange(u.tune); withAnimation(.snappy) { undo = nil } }
            .buttonStyle(.borderless).controlSize(.small).font(.system(size: 11, weight: .medium))
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .transition(.opacity)
      } else {
        Text("Click a tile to fine-tune · saved on the speaker").font(.system(size: 10.5)).foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .center)
          .transition(.opacity)
      }
    }
    .animation(.snappy(duration: 0.25), value: selected)
    .animation(.snappy(duration: 0.25), value: undo?.id)
  }

  func tile(_ id: String, _ icon: String, _ value: String, active: Bool) -> some View {
    TuneTile(id: id, icon: icon, value: value, active: active, selected: selected == id, ns: ns) {
      Haptics.tick()
      selected = selected == id ? nil : id
    }
  }

  @ViewBuilder func editor(_ id: String) -> some View {
    switch id {
    case "Desk":
      compensation(title: "Desk mode", hint: "Trims the bass boost a desk adds",
                   on: tune.deskMode, value: tune.desk,
                   setOn: { var t = tune; t.deskMode = $0; onChange(t) },
                   setValue: { var t = tune; t.desk = $0; t.deskMode = true; onChange(t) })
    case "Wall":
      compensation(title: "Wall mode", hint: "Trims the bass boost a wall behind adds",
                   on: tune.wallMode, value: tune.wall,
                   setOn: { var t = tune; t.wallMode = $0; onChange(t) },
                   setValue: { var t = tune; t.wall = $0; t.wallMode = true; onChange(t) })
    case "Bass":
      VStack(alignment: .leading, spacing: 8) {
        editorTitle("Bass extension", value: tune.bass.capitalized)
        Picker("Bass extension", selection: Binding(get: { tune.bass }, set: { b in var t = tune; t.bass = b; onChange(t) })) {
          Text("Less").tag("less"); Text("Standard").tag("standard"); Text("Extra").tag("extra")
        }
        .pickerStyle(.segmented).labelsHidden().controlSize(.small)
        Text("How deep the speaker plays. Less suits small rooms or late nights.").font(.system(size: 11)).foregroundStyle(.secondary)
      }
    default:
      VStack(alignment: .leading, spacing: 8) {
        editorTitle("Treble", value: dbText(tune.treble), reset: tune.treble != 0 ? { var t = tune; t.treble = 0; onChange(t) } : nil)
        TuneSlider(value: tune.treble, range: -3...3, step: 0.25, origin: 0, labels: ("−3", "+3"), label: "Treble") {
          var t = tune; t.treble = $0; onChange(t)
        }
        Text("Brighter or softer highs. 0 dB is how KEF tuned it.").font(.system(size: 11)).foregroundStyle(.secondary)
      }
    }
  }

  /// Title, a Reset that shows only when there's something to reset, and the value.
  func editorTitle(_ title: String, value: String, reset: (() -> Void)? = nil) -> some View {
    HStack {
      Text(title).font(.system(size: 12, weight: .medium))
      Spacer()
      if let reset {
        Button("Reset") { Haptics.tick(); reset() }
          .buttonStyle(.borderless).controlSize(.small).font(.system(size: 11))
          .help("Back to 0 dB")
          .transition(.opacity)
      }
      Text(value).font(.system(size: 12, weight: .semibold).monospacedDigit())
        .contentTransition(.numericText()).animation(.snappy(duration: 0.15), value: value)
    }
  }

  func compensation(title: String, hint: String, on: Bool, value: Double,
                    setOn: @escaping (Bool) -> Void, setValue: @escaping (Double) -> Void) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text(title).font(.system(size: 12, weight: .medium))
        Spacer()
        Text(on ? dbText(value) : "Off").font(.system(size: 12, weight: .semibold).monospacedDigit())
          .foregroundStyle(on ? .primary : .secondary)
          .contentTransition(.numericText()).animation(.snappy(duration: 0.15), value: value)
        MiniSwitch(isOn: Binding(get: { on }, set: { setOn($0) }))
      }
      TuneSlider(value: value, range: -10...0, step: 0.5, origin: 0, labels: ("−10 dB", "0"), enabled: on, label: title, onChange: setValue)
      Text(hint).font(.system(size: 11)).foregroundStyle(.secondary)
    }
  }
}

struct TuneTile: View {
  let id: String, icon: String, value: String
  let active: Bool, selected: Bool
  let ns: Namespace.ID
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      VStack(spacing: 3) {
        Image(systemName: icon).font(.system(size: 11))
          .foregroundStyle(selected ? Color.accentColor : (hover ? .primary : .secondary))
        Text(value).font(.system(size: 11.5, weight: .semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
          .foregroundStyle(active ? .primary : .secondary)
          .contentTransition(.numericText()).animation(.snappy(duration: 0.15), value: value)
        Text(id).font(.system(size: 10)).foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity).padding(.vertical, 6)
      .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(hover ? 0.09 : 0.05)))
      .overlay {
        if selected {
          RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 1.5)
            .matchedGeometryEffect(id: "tuneSelection", in: ns)
        }
      }
    }
    .buttonStyle(PressScale())
    .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    .help("Adjust \(id.lowercased())")
    .accessibilityLabel(id)
    .accessibilityValue(value)
    .accessibilityHint(selected ? "Closes the editor" : "Opens the editor")
    .accessibilityAddTraits(selected ? .isSelected : [])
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
