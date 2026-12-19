// The update card: one card in the menu (and in Settings) that moves through the update in place.
// System controls and materials, the app's own card shape, and motion that explains what happened:
// the arrow nudges when something is found, the progress bar fills smoothly, the seal pops when it's ready.
import AppKit
import SwiftUI

struct UpdateCard: View {
  @ObservedObject var m: UpdateModel
  @State private var notesOpen: Bool
  @State private var appeared = false
  @State private var notesAtEnd = false
  init(m: UpdateModel, notesOpen: Bool = false) { self.m = m; _notesOpen = State(initialValue: notesOpen) }

  static func shows(_ p: UpdateModel.Phase) -> Bool {
    switch p {
    case .idle, .checking, .upToDate: return false
    default: return true
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      header
      content
    }
    .padding(12)
    .cardBackground(tint: tint)
    .animation(.snappy(duration: 0.35), value: m.phase)
    .animation(.snappy(duration: 0.3), value: notesOpen)
  }

  private var tint: Color {
    switch m.phase {
    case .failed: return .orange
    case .ready: return .green
    default: return .accentColor
    }
  }

  // MARK: header: the app's icon (or a symbol), title and a live subtitle
  private var header: some View {
    HStack(spacing: 11) {
      icon
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
          .contentTransition(.opacity)
        Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)
          .contentTransition(m.phase == .downloading ? .numericText() : .opacity)   // rolling digits for the byte count only
      }
      Spacer(minLength: 0)
      if m.phase == .downloading {
        Button { Updates.shared.cancel() } label: {
          Image(systemName: "xmark.circle.fill").font(.system(size: 15)).foregroundStyle(.secondary)
            .symbolRenderingMode(.hierarchical)
        }
        .buttonStyle(PressScale()).help("Stop the download").accessibilityLabel("Stop the download")
        .transition(.scale.combined(with: .opacity))
      }
    }
  }

  @ViewBuilder private var icon: some View {
    switch m.phase {
    case .askPermission:
      IconTile(symbol: "arrow.triangle.2.circlepath", color: .accentColor, size: 34)
    case .failed:
      IconTile(symbol: "exclamationmark.triangle.fill", color: .orange, size: 34)
        .symbolEffect(.wiggle, value: appeared)
        .onAppear { appeared.toggle() }
    default:
      ZStack(alignment: .bottomTrailing) {
        Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high)
          .frame(width: 36, height: 36)
          .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
        badge.offset(x: 4, y: 4)
      }
    }
  }

  @ViewBuilder private var badge: some View {
    switch m.phase {
    case .available:
      badgeSymbol("arrow.down.circle.fill", .accentColor).symbolEffect(.bounce.down, value: appeared)
    case .ready:
      // Draws itself in as the download turns out good (macOS 26), instead of an effect that never fired.
      badgeSymbol("checkmark.seal.fill", .green).symbolAppear()
    case .downloading:
      // A ring that fills with the download, around a small arrow.
      ZStack {
        Circle().fill(.background)
        Circle().stroke(Color.secondary.opacity(0.22), lineWidth: 2).padding(1.5)
        Circle().trim(from: 0, to: max(0.04, m.progress))
          .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
          .rotationEffect(.degrees(-90)).padding(1.5)
          .animation(.linear(duration: 0.2), value: m.progress)
        Image(systemName: "arrow.down").font(.system(size: 7, weight: .heavy)).foregroundStyle(Color.accentColor)
      }
      .frame(width: 17, height: 17)
      .shadow(color: .black.opacity(0.12), radius: 1, y: 0.5)
    case .verifying:
      badgeSymbol("checkmark.shield.fill", .accentColor).symbolEffect(.pulse, options: .repeating)
    case .installing:
      ProgressView().controlSize(.mini).frame(width: 17, height: 17)
        .background(Circle().fill(.background).shadow(color: .black.opacity(0.12), radius: 1, y: 0.5))
    default: EmptyView()
    }
  }
  private func badgeSymbol(_ name: String, _ color: Color) -> some View {
    Image(systemName: name).font(.system(size: 15)).foregroundStyle(.white, color)
      .background(Circle().fill(.background).padding(1))
      .onAppear { appeared.toggle() }
  }

  private var title: String {
    switch m.phase {
    case .askPermission: return "Keep KEFControl up to date?"
    case .available: return "KEFControl \(m.version) is available"
    case .downloading: return "Downloading \(m.version)"
    case .verifying: return "Checking the download"
    case .ready: return m.restartsByItself ? "Restarting…" : "Ready to update"
    case .installing: return "Updating…"
    case .failed: return "Couldn't update"
    default: return ""
    }
  }
  private var subtitle: String {
    switch m.phase {
    case .askPermission: return "Checks GitHub about once a day. Nothing about you or your speaker is sent."
    case .available: return m.size > 0 ? "You have \(currentVersion) · \(mb(m.size))" : "You have \(currentVersion)"
    case .downloading: return m.size > 0 ? "\(mb(m.received)) of \(mb(m.size))" : mb(m.received)
    case .verifying: return "Making sure it's signed by the developer"
    case .ready: return m.restartsByItself ? "Back in a second. The speaker stays as it is." : "KEFControl restarts in a second. The speaker stays as it is."
    case .installing: return "KEFControl will open again by itself"
    case .failed(let msg): return msg
    default: return ""
    }
  }

  // MARK: content per state
  @ViewBuilder private var content: some View {
    switch m.phase {
    case .askPermission:
      buttons(secondary: ("Not Now", { Updates.shared.allowAutomaticChecks(false) }),
              primary: ("Check Automatically", { Updates.shared.allowAutomaticChecks(true) }))
    case .available:
      if !m.notes.isEmpty { notes }
      HStack(spacing: 8) {
        Button("Skip This Version") { Updates.shared.skip() }
          .buttonStyle(.borderless).controlSize(.small)
          .help("Don't remind me about \(m.version). Newer versions still show up.")
        Spacer()
        Button("Later") { Updates.shared.later() }.controlSize(.small)
        Button("Install") { Haptics.tick(); Updates.shared.install() }
          .controlSize(.small).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
      }
    case .downloading:
      ProgressView(value: m.progress).progressViewStyle(.linear).tint(.accentColor)
        .animation(.linear(duration: 0.2), value: m.progress)
    case .verifying, .installing:
      ProgressView().progressViewStyle(.linear).tint(.accentColor)
    case .ready:
      if m.restartsByItself {
        ProgressView().progressViewStyle(.linear).tint(.green)
      } else {
        buttons(secondary: ("Later", { Updates.shared.later() }),
                primary: ("Restart Now", { Haptics.tick(); Updates.shared.install() }))
      }
    case .failed:
      buttons(secondary: ("Dismiss", { Updates.shared.dismissError() }),
              primary: ("Try Again", { Updates.shared.dismissError(); Updates.shared.checkNow() }))
    default: EmptyView()
    }
  }

  private func buttons(secondary: (String, () -> Void), primary: (String, () -> Void)) -> some View {
    HStack(spacing: 8) {
      Spacer()
      Button(secondary.0, action: secondary.1).controlSize(.small)
      Button(primary.0, action: primary.1).controlSize(.small).buttonStyle(.borderedProminent)
        .keyboardShortcut(.defaultAction)
    }
  }

  /// "What's new": collapsed to a single line; opens with a turning chevron.
  private var notes: some View {
    VStack(alignment: .leading, spacing: 6) {
      Button { notesOpen.toggle() } label: {
        HStack(spacing: 4) {
          Text("What's new").font(.system(size: 11.5, weight: .medium))
          Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
            .rotationEffect(.degrees(notesOpen ? 90 : 0))
          Spacer()
        }
        .foregroundStyle(Color.accentColor)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      if notesOpen {
        ScrollView {
          VStack(alignment: .leading, spacing: 5) {
            ForEach(m.notes) { n in
              if n.heading {
                Text(n.text).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                  .textCase(.uppercase).padding(.top, n.id == 0 ? 0 : 4)
              } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                  Circle().fill(Color.secondary.opacity(0.6)).frame(width: 3.5, height: 3.5).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
                  Text(n.text).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                }
              }
            }
          }
          .padding(.vertical, 2)
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 170)
        // Fade the bottom edge only while there's more below: the last line reads clearly at the end.
        .onScrollGeometryChange(for: Bool.self) { g in g.contentOffset.y + g.containerSize.height >= g.contentSize.height - 2 } action: { _, end in
          withAnimation(.easeOut(duration: 0.15)) { notesAtEnd = end }
        }
        .mask(LinearGradient(stops: [.init(color: .black, location: notesAtEnd ? 1 : 0.85), .init(color: notesAtEnd ? .black : .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .transition(.opacity.combined(with: .move(edge: .top)))
        Link(destination: URL(string: "https://github.com/mrtnplm/KEFControl/releases/tag/v\(m.version)")!) {
          HStack(spacing: 3) { Text("Full release notes"); Image(systemName: "arrow.up.right").font(.system(size: 8.5, weight: .bold)) }
            .font(.system(size: 11))
        }
        .transition(.opacity)
      }
    }
  }

  private var currentVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev" }
}

func mb(_ bytes: UInt64) -> String {
  ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
}

/// Settings: the switch, the version, and Check Now that answers in place (spinner → "Up to date" ✓).
struct UpdatesSettings: View {
  @ObservedObject var m: UpdateModel
  /// Settings lays out the About pane even when hidden (fixed height); the card only while it shows.
  var showsCard = true
  @State private var automatic = Updates.shared.updater.automaticallyChecksForUpdates

  var body: some View {
    VStack(spacing: 12) {
      hero
      if showsCard && UpdateCard.shows(m.phase) {
        UpdateCard(m: m).panelTransition()
      }
      SettingsGroup(title: "Updates") {
        SRow(symbol: "arrow.triangle.2.circlepath", color: .blue, title: "Check automatically",
             subtitle: "About once a day, from GitHub") {
          MiniSwitch(isOn: $automatic).onChange(of: automatic) {
            guard Updates.shared.updater.automaticallyChecksForUpdates != automatic else { return }
            Updates.shared.updater.automaticallyChecksForUpdates = automatic
            log("settings: automatic update checks \(automatic ? "on" : "off")")
          }
          // The first-run question (or Sparkle) may change it meanwhile.
          .onChange(of: m.phase) { automatic = Updates.shared.updater.automaticallyChecksForUpdates }
          .onAppear { automatic = Updates.shared.updater.automaticallyChecksForUpdates }
        }
      }
    }
    .animation(.snappy(duration: 0.35), value: m.phase)
  }

  /// Like an About window: icon, name, version, and the one action that belongs here.
  private var hero: some View {
    HStack(spacing: 12) {
      Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high)
        .frame(width: 46, height: 46).shadow(color: .black.opacity(0.15), radius: 3, y: 1.5)
      VStack(alignment: .leading, spacing: 2) {
        Text("KEFControl").font(.system(size: 15, weight: .semibold))
        Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev")")
          .font(.system(size: 11.5)).foregroundStyle(.secondary)
        Text(checkedText)
          .font(.system(size: 11)).foregroundStyle(.secondary).contentTransition(.opacity)
      }
      Spacer(minLength: 0)
      checkButton
    }
    .padding(12)
    .cardBackground()
  }

  private var checkedText: String {
    guard let d = m.lastChecked else { return "Not checked yet" }
    if Date().timeIntervalSince(d) < 60 { return "Checked just now" }
    return "Checked \(d.formatted(.relative(presentation: .named)))"
  }

  @ViewBuilder private var checkButton: some View {
    switch m.phase {
    case .checking:
      HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Checking…").font(.system(size: 11.5)).foregroundStyle(.secondary) }
        .transition(.opacity)
    case .upToDate:
      HStack(spacing: 5) {
        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).bounceOnAppear()
        Text("Up to date").font(.system(size: 11.5, weight: .medium))
      }
      .transition(.scale(scale: 0.8).combined(with: .opacity))
    default:
      Button("Check Now") { Updates.shared.checkNow() }.controlSize(.small)
        .disabled(UpdateCard.shows(m.phase))
        .transition(.opacity)
    }
  }
}
