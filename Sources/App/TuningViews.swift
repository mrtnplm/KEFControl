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

/// Four tiles (Desk · Wall · Bass · Treble). Clicking one opens its editor underneath.
struct TuningPanel: View {
  let tune: SpeakerModel.Tune
  let onChange: (SpeakerModel.Tune) -> Void
  @State var selected: String? = nil
  @Namespace private var ns

  var body: some View {
    VStack(spacing: 8) {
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
          .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: .top)), removal: .opacity))
          .id(selected)
      } else {
        Text("Click a tile to adjust · saved on the speaker").font(.system(size: 10)).foregroundStyle(.tertiary)
          .frame(maxWidth: .infinity, alignment: .center)
          .transition(.opacity)
      }
    }
    .animation(.snappy(duration: 0.25), value: selected)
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
        Segmented(options: [("less", "Less"), ("standard", "Standard"), ("extra", "Extra")], selection: tune.bass) {
          var t = tune; t.bass = $0; onChange(t)
        }
        Text("How deep the speaker plays. Less suits small rooms or late nights.").font(.system(size: 10.5)).foregroundStyle(.secondary)
      }
    default:
      VStack(alignment: .leading, spacing: 8) {
        editorTitle("Treble", value: dbText(tune.treble))
        TuneSlider(value: tune.treble, range: -3...3, step: 0.25, origin: 0, labels: ("−3", "+3"), label: "Treble") {
          var t = tune; t.treble = $0; onChange(t)
        }
        Text("Double-click the slider to reset to 0 dB.").font(.system(size: 10.5)).foregroundStyle(.secondary)
      }
    }
  }

  func editorTitle(_ title: String, value: String) -> some View {
    HStack {
      Text(title).font(.system(size: 12, weight: .medium))
      Spacer()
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
      Text(hint).font(.system(size: 10.5)).foregroundStyle(.secondary)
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
        Text(id).font(.system(size: 9.5)).foregroundStyle(.secondary)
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
    .buttonStyle(PressScale(scale: 0.95))
    .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    .help("Adjust \(id.lowercased())")
  }
}

/// Small custom segmented control with a sliding highlight.
struct Segmented: View {
  let options: [(value: String, label: String)]
  let selection: String
  let onSelect: (String) -> Void
  @Namespace private var ns
  var body: some View {
    HStack(spacing: 2) {
      ForEach(options, id: \.value) { o in
        let on = o.value == selection
        Button { if !on { Haptics.tick(); onSelect(o.value) } } label: {
          Text(o.label).font(.system(size: 11.5, weight: on ? .semibold : .regular))
            .foregroundStyle(on ? Color.white : .primary)
            .frame(maxWidth: .infinity, minHeight: 24)
            .background {
              if on { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.accentColor.gradient).matchedGeometryEffect(id: "seg", in: ns) }
            }
            .hoverBackground(radius: 6, enabled: !on)
        }
        .buttonStyle(PressScale(scale: 0.96))
      }
    }
    .padding(2)
    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
    .animation(.snappy(duration: 0.25), value: selection)
  }
}

/// Stepped slider for dB values: fill runs from the origin (0 dB) to the value, haptic at the
/// origin and the ends, double-click resets to the origin.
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

  var body: some View {
    track
      .accessibilityElement()
      .accessibilityLabel(label)
      .accessibilityValue(String(format: "%g", value))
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
            if !dragging { withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) { dragging = true } }
            let raw = range.lowerBound + Double(min(max((g.location.x - thumb / 2) / track, 0), 1)) * (range.upperBound - range.lowerBound)
            let v = (raw / step).rounded() * step + 0   // + 0 turns -0.0 into 0
            if v != value {
              if v == origin || v == range.lowerBound || v == range.upperBound || (value < origin) != (v < origin) { Haptics.tick() }
              onChange(v)
            }
          }
          .onEnded { _ in withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) { dragging = false } })
        .simultaneousGesture(TapGesture(count: 2).onEnded { if enabled { Haptics.done(); onChange(origin) } })
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
      }
      .frame(height: 20)
      if let labels {
        HStack {
          Text(labels.0); Spacer(); Text(labels.1)
        }
        .font(.system(size: 9.5).monospacedDigit()).foregroundStyle(.tertiary)
      }
    }
    .opacity(enabled ? 1 : 0.4)
    .animation(.easeInOut(duration: 0.2), value: enabled)
    .animation(.spring(response: 0.2, dampingFraction: 0.8), value: dragging)
  }
}
