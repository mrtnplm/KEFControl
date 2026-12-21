// The status item: icon (with the update dot), popover, right-click menu, scroll for volume, commands.
import AppKit
import CommonCrypto
import ServiceManagement
import CoreAudio
import CryptoKit
import SwiftUI
import WidgetKit

var menuBar: MenuBar?
/// Posted by a second launch: the running copy shows its icon and popover.
let showNotification = Notification.Name("com.mrtnplm.kefcontrol.show")

// MARK: status item
/// macOS 15 (and Reduce Transparency): painted under the popover's own frame (which clips it to the rounded
/// shape and arrow), so frame, arrow and content are one solid surface instead of see-through chrome around a
/// solid box. macOS 26: not used; the popover's own Liquid Glass is the surface.
final class PopoverBackgroundView: NSView {
  override func draw(_ dirtyRect: NSRect) {
    NSColor.windowBackgroundColor.setFill()
    bounds.fill()
  }
  override var allowsVibrancy: Bool { false }
}

@MainActor
final class MenuBar: NSObject, NSPopoverDelegate {
  let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  let popover = NSPopover()
  let model = SpeakerModel()
  var timer: Timer?

  private let finder = Discovery()

  /// First run: if exactly one KEF answers on the network, use it; otherwise the popover asks.
  func autoPickSpeaker() {
    finder.scan()
    Task { @MainActor in
      // Resolving and naming a speaker can take a few seconds: look again until it has settled.
      var found: [FoundSpeaker] = []
      for wait in [5, 4, 6] {
        try? await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000_000)
        guard host.isEmpty else { return }   // chosen by hand meanwhile
        found = finder.speakers
        if found.count == 1 && !finder.searching { break }
        if found.isEmpty || finder.searching { continue }
        break
      }
      guard found.count == 1, let s = found.first else {
        log("first run: \(found.count) speakers found, waiting for a choice in Settings"); return
      }
      prefs.set(s.host, forKey: "speakerHost"); prefs.set(s.label, forKey: "speakerLabel")
      let kefs = finder.outputs.filter { $0.maker.uppercased().contains("KEF") }
      if kefs.count == 1 { prefs.set(kefs[0].name, forKey: "audioDevice") }
      log("first run: picked \(s.label) (\(s.host))")
      adoptDeskDisplayIfObvious()
      identityChanged("speaker")
      model.reset(); await model.refresh(); refreshIcon()
    }
  }

  override init() {
    super.init()
    item.button?.target = self
    item.button?.action = #selector(clicked)
    item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    watchScroll()
    popover.behavior = .transient
    popover.animates = true
    popover.delegate = self
    let hc = NSHostingController(rootView: ControllerView(model: model))
    hc.sizingOptions = [.preferredContentSize]   // popover resizes with the content, staying anchored
    popover.contentViewController = hc
    refreshIcon()
    if host.isEmpty { autoPickSpeaker() }
    // Widgets, Control Center and Shortcuts: commands run here, in the app that owns the speaker.
    KEFCommand.handler = { [weak self] c in self?.perform(c) }
    for c in KEFCommand.allCases {
      DistributedNotificationCenter.default().addObserver(forName: c.notification, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.perform(c) }
      }
    }
    Hotkey.apply()
    VolumeKeys.apply()
    rescheduleTimer()
    _ = Updates.shared   // starts Sparkle's schedule (asks about automatic checks on the second launch)
    // A second launch (e.g. from Finder, when the icon was dragged out of the menu bar) asks us to show up.
    DistributedNotificationCenter.default().addObserver(forName: showNotification, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.item.isVisible = true
        if !self.popover.isShown { self.toggle() }
      }
    }
    // After sleep the event queue is gone: subscribe afresh instead of waiting out the backoff.
    NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { guard let m = self?.model, !m.away else { return }; m.stopEvents(); m.startEvents() }
    }
    let docked = isDocked()
    model.away = !docked; shownDocked = docked
    if docked { Task { await model.refresh() }; model.startEvents() }
    refreshIcon()
  }

  /// Refresh rhythm. The speaker's event feed brings volume, mute and source changes within a second, so
  /// with it live, polling is only a safety net: every 5 min with the menu closed, 5 s with it open.
  /// Without the feed: 20 s / 2 s as before. Nothing at all while the Mac isn't in use or away from the desk.
  func rescheduleTimer() {
    let open = popover.isShown, live = model.eventsLive
    let every: TimeInterval = open ? (live ? 5 : 2) : (live ? 300 : 20)
    guard timer == nil || timer!.timeInterval != every else { return }
    timer?.invalidate()
    let t = Timer(timeInterval: every, repeats: true) { [weak self] _ in
      Task { @MainActor in
        guard let s = self, s.inUse, !s.model.away else { return }
        await s.model.refresh(withTune: s.popover.isShown)
      }
    }
    t.tolerance = every * 0.2   // lets macOS bundle our wakeups with others
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }

  private var inUse = true
  /// Locked, asleep or another user in front: stop the feed and the refreshes; start again when back.
  func inUseChanged(_ yes: Bool) {
    guard yes != inUse else { return }
    inUse = yes
    if yes {
      log("Mac in use again: speaker status resumes")
      if !model.away { model.startEvents(); Task { await model.refresh() } }
    } else {
      log("Mac not in use (locked, asleep or another user): speaker status paused")
      model.stopEvents()
    }
  }

  private var shownDocked: Bool?
  /// Away, the icon stays (dimmed) so Settings are always reachable; the popover says the speaker is left alone.
  func dockedChanged(_ docked: Bool) {
    guard shownDocked != docked else { return }
    shownDocked = docked
    withAnimation(.snappy) { model.away = !docked }
    if docked { model.startEvents(); Task { await model.refresh() } }
    else { model.stopEvents() }
    refreshIcon()   // and widgets: "Away from your desk" / back
  }

  func refreshSoon() {
    Task { try? await Task.sleep(nanoseconds: 1_500_000_000); if isDocked() { await model.refresh() } }
  }

  func perform(_ c: KEFCommand) {
    log("command: \(c.rawValue)\(model.busy ? " (busy, ignored)" : "")")
    Task {
      // The model may be stale (refreshed only every 20 s, and not at all away from the desk).
      if [.on, .off, .toggle].contains(c), isDocked() { await model.refresh() }   // away: run() refuses, no network
      run(c)
    }
  }

  private func run(_ c: KEFCommand) {
    // Same guardrail as unlock: away from the desk display, nothing switches the speaker at home.
    guard isDocked() else { log("command \(c.rawValue) ignored: \(deskSwitchedAway() ? "desk is on another computer" : "away from the desk")"); NSSound.beep(); publishStatus(force: true); return }
    // Waking or going to standby: a source change now could be overwritten by that power change's retries.
    guard !model.busy else { publishStatus(force: true); return }
    switch c {
    case .on: if !model.isOn { model.setPower(true) }
    case .off: if model.isOn { model.setPower(false) }
    case .toggle: model.setPower(!model.isOn)
    case .usb where !model.isOn: model.setPower(true)   // waking on USB = the full power-on (output, volume)
    default: model.setSource(c.rawValue)
    }
    publishStatus(force: true)   // even when nothing changed: a tapped control must snap back to the truth
  }

  /// Snapshot for the widget and the Control Center control; reloads them only when something changed.
  func publishStatus(force: Bool = false) {
    let m = model
    let detail = [KEFShared.label(m.source), m.format.map { $0.components(separatedBy: " · ").first ?? $0 }]
      .compactMap { $0 }.joined(separator: " · ")
    let away = !isDocked(), noSpeaker = host.isEmpty
    let s = KEFShared.Status(name: m.name, reachable: m.reachable && !away && !noSpeaker, on: m.isOn && !away,
                             pending: away ? nil : m.pending.map { $0 == .waking ? "waking" : "sleeping" },
                             source: m.source, handedOff: m.handedOff,
                             detail: noSpeaker ? "Choose a speaker in KEFControl"
                               : away ? (deskSwitchedAway() ? "Monitor is on another computer" : "Away from your desk")
                               : !m.reachable ? (m.loaded ? "Not reachable" : "Connecting…")
                               : m.source == "usb" ? detail : KEFShared.label(m.source),
                             pendingSince: m.pendingSince)
    guard KEFShared.write(s) || force else { return }
    WidgetCenter.shared.reloadAllTimelines()
    if #available(macOS 26.0, *) { ControlCenter.shared.reloadAllControls() }
  }

  /// Quitting: the widget and Control Center must not keep showing "On" with buttons nobody answers.
  func publishNotRunning() {
    let s = KEFShared.Status(name: model.name, reachable: false, on: false, pending: nil, source: "standby", handedOff: false,
                             detail: "KEFControl isn't running", pendingSince: nil)
    guard KEFShared.write(s) else { return }
    WidgetCenter.shared.reloadAllTimelines()
    if #available(macOS 26.0, *) { ControlCenter.shared.reloadAllControls() }
  }

  func refreshIcon() {
    publishStatus()
    let symbol = model.away ? "hifispeaker" : !model.reachable && model.loaded ? "hifispeaker.badge.exclamationmark" : (model.isOn ? "hifispeaker.fill" : "hifispeaker")
    let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "KEF speaker")
      ?? NSImage(systemSymbolName: "hifispeaker", accessibilityDescription: "KEF speaker")
    img?.isTemplate = true
    // An update (or the one-time question) waits: a small accent dot on the icon, like a badge on a Dock icon.
    let attention = MainActor.assumeIsolated { Updates.shared.model.needsAttention }
    if attention, let base = img {
      item.button?.image = badgedStatusImage(base)
    } else {
      item.button?.image = img
    }
    item.button?.setAccessibilityLabel(attention ? "KEF speaker, update available" : "KEF speaker")
    // Standby already shows as the outline symbol; dimmed means "not for here" (away from the desk) only.
    item.button?.appearsDisabled = model.away
    item.button?.toolTip = model.away ? "KEFControl · away from the desk" : nil
  }

  // MARK: right-click menu, scroll for volume
  /// Left click: the popover. Right click (or Control-click): a quick menu.
  @objc func clicked() {
    let e = NSApp.currentEvent
    if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true { showQuickMenu() } else { toggle() }
  }

  private func showQuickMenu() {
    if popover.isShown { popover.performClose(nil) }
    let m = NSMenu()
    m.autoenablesItems = false
    func add(_ title: String, _ key: String = "", symbol: String? = nil, on: Bool = false, enabled: Bool = true, _ action: @escaping () -> Void) {
      let i = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: key)
      let a = MenuAction(action); i.target = a; i.representedObject = a
      i.state = on ? .on : .off; i.isEnabled = enabled
      if let symbol { i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
      m.addItem(i)
    }
    m.addItem(.sectionHeader(title: model.name))
    let canSwitch = !model.away && model.reachable && !model.busy
    if model.away {
      add("Away from the desk", symbol: "figure.walk", enabled: false) {}
    } else {
      add(model.isOn ? "Turn Off" : "Turn On", symbol: "power", enabled: canSwitch) { [weak self] in guard let self else { return }; self.perform(self.model.isOn ? .off : .on) }
      if model.isOn {
        m.addItem(.sectionHeader(title: "Source"))
        for s in sources {
          guard let cmd = KEFCommand(rawValue: s.id) else { continue }
          add(s.label, symbol: s.icon, on: model.source == s.id, enabled: canSwitch) { [weak self] in self?.perform(cmd) }
        }
        m.addItem(.separator())
        add("Mute", symbol: model.muted ? "speaker.slash" : "speaker.wave.2", on: model.muted, enabled: canSwitch) { [weak self] in self?.model.setMuted(!(self?.model.muted ?? false)) }
      }
    }
    m.addItem(.separator())
    add("Settings…", ",", symbol: "gearshape") { [weak self] in
      self?.showPopover()
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { NotificationCenter.default.post(name: .kefShowSettings, object: nil) }
    }
    add("Quit KEFControl", "q", symbol: "xmark.rectangle") { quitApp() }
    guard let b = item.button else { return }
    m.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.maxY + 4), in: b)
  }

  private var scrollMonitor: Any?
  private var scrollRest: CGFloat = 0
  /// Scroll (wheel or two fingers) over the menu bar icon: the speaker's volume, one step per notch.
  private func watchScroll() {
    scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
      guard let self, let b = self.item.button, e.window === b.window else { return e }
      self.scrolled(e)
      return nil
    }
  }
  private func scrolled(_ e: NSEvent) {
    guard inUse, !model.away, model.isOn, !model.busy else { return }
    let steps = scrollSteps(rest: &scrollRest, deltaY: e.scrollingDeltaY, inverted: e.isDirectionInvertedFromDevice,
                            precise: e.hasPreciseScrollingDeltas)
    guard steps != 0 else { return }
    let v = max(0, min(Int(model.maxVolume), model.volume + steps))
    guard v != model.volume else { return }
    model.setVolume(v)
    VolumeHUD.shared.show(v, max: Int(model.maxVolume), muted: model.muted, under: item.button)
  }

  // MARK: volume keys (VolumeKeys.swift)
  /// Whether the keys are ours right now: the speaker is on, here, on USB and not mid power change.
  func volumeKeysApply() -> Bool { inUse && !model.away && model.isOn && model.source == "usb" && !model.busy }
  func keyVolume(_ by: Int) {
    let v = max(0, min(Int(model.maxVolume), model.volume + by))
    if v != model.volume { model.setVolume(v) }
    VolumeHUD.shared.show(v, max: Int(model.maxVolume), muted: false, under: item.button)
  }
  func keyMute() {
    model.setMuted(!model.muted)
    VolumeHUD.shared.show(model.volume, max: Int(model.maxVolume), muted: model.muted, under: item.button)
  }

  /// Open the menu (an update asks for attention, or a second launch).
  func showPopover() { if !popover.isShown { item.isVisible = true; toggle() } }

  @objc func toggle() {
    if popover.isShown { popover.performClose(nil); return }
    guard let b = item.button else { return }
    popover.contentViewController?.view.layoutSubtreeIfNeeded()
    NSApp.activate()   // so the first click inside the popover acts instead of just focusing it
    popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
    if let frame = popover.contentViewController?.view.window?.contentView?.superview {
      let existing = frame.subviews.filter { $0 is PopoverBackgroundView }
      if glassUI {
        existing.forEach { $0.removeFromSuperview() }   // Reduce Transparency may have been turned off since
      } else if existing.isEmpty {
        let bg = PopoverBackgroundView(frame: frame.bounds)
        bg.autoresizingMask = [.width, .height]
        frame.addSubview(bg, positioned: .below, relativeTo: nil)
      }
    }
    if !model.away { Task { await model.refresh() } }
    popover.contentViewController?.view.window?.makeKey()
    rescheduleTimer()
  }

  nonisolated func popoverDidClose(_ notification: Notification) {
    Task { @MainActor in
      self.rescheduleTimer()
      // A click on the icon always lands on the controls, not on the Settings page left open last time.
      NotificationCenter.default.post(name: .kefShowMain, object: nil)
    }
  }
}

/// The menu bar symbol with an accent dot at its top right, the way the system badges an icon: the dot sits in
/// a clear gap cut out of the symbol (no painted ring, so it works on any wallpaper and a translucent menu bar).
/// Drawn at draw time, so the symbol follows the menu bar's own light or dark appearance.
func badgedStatusImage(_ base: NSImage, dot showDot: Bool = true) -> NSImage {
  let size = NSSize(width: base.size.width + 2, height: base.size.height)
  let img = NSImage(size: size, flipped: false) { rect in
    guard let ctx = NSGraphicsContext.current else { return false }
    let d: CGFloat = 5.5
    let dot = NSRect(x: rect.maxX - d, y: rect.maxY - d - 0.5, width: d, height: d)
    ctx.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
    base.draw(in: NSRect(x: 0, y: 0, width: base.size.width, height: base.size.height))
    NSColor.labelColor.set(); rect.fill(using: .sourceAtop)
    if showDot {
      ctx.compositingOperation = .destinationOut
      NSBezierPath(ovalIn: dot.insetBy(dx: -1.4, dy: -1.4)).fill()
    }
    ctx.cgContext.endTransparencyLayer()
    ctx.compositingOperation = .sourceOver
    if showDot { NSColor.controlAccentColor.setFill(); NSBezierPath(ovalIn: dot).fill() }
    return true
  }
  img.isTemplate = false
  return img
}

/// A closure as an NSMenuItem target (kept alive by the item's representedObject).
final class MenuAction: NSObject {
  let action: () -> Void
  init(_ action: @escaping () -> Void) { self.action = action }
  @objc func run() { action() }
}

/// Quit for real. With the LaunchAgent (KeepAlive SuccessfulExit=false) a clean quit stays quit.
@MainActor func quitApp() {
  log("quit from the menu")
  NSApp.terminate(nil)
}

/// The small volume readout under the menu bar icon while you scroll on it.
@MainActor
final class VolumeHUD {
  static let shared = VolumeHUD()
  private var panel: NSPanel?
  private var host: NSHostingView<VolumeHUDView>?
  private var hide: DispatchWorkItem?

  func show(_ v: Int, max: Int, muted: Bool, under button: NSStatusBarButton?) {
    guard let button, let bw = button.window else { return }
    let view = VolumeHUDView(value: v, max: max, muted: muted)
    if panel == nil {
      let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 132, height: 34), styleMask: [.borderless, .nonactivatingPanel],
                      backing: .buffered, defer: false)
      p.isOpaque = false; p.backgroundColor = .clear
      p.hasShadow = !glassUI   // glass draws its own edge and shadow
      p.level = .popUpMenu; p.ignoresMouseEvents = true
      p.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
      let h = NSHostingView(rootView: view); h.frame = p.contentView!.bounds; h.autoresizingMask = [.width, .height]
      p.contentView = h
      panel = p; host = h
    } else {
      host?.rootView = view
    }
    guard let panel else { return }
    let r = bw.convertToScreen(button.convert(button.bounds, to: nil))
    panel.setFrameOrigin(NSPoint(x: r.midX - panel.frame.width / 2, y: r.minY - panel.frame.height - 6))
    if !panel.isVisible { panel.alphaValue = 0; panel.orderFrontRegardless() }
    NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 }
    hide?.cancel()
    let w = DispatchWorkItem { [weak self] in
      guard let p = self?.panel else { return }
      NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; p.animator().alphaValue = 0 }) { p.orderOut(nil) }
    }
    hide = w
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: w)
  }
}

struct VolumeHUDView: View {
  let value: Int, max: Int, muted: Bool
  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: muted || value == 0 ? "speaker.slash.fill" : "speaker.wave.3.fill",
            variableValue: Double(value) / Double(Swift.max(max, 1)))
        .font(.system(size: 11, weight: .medium)).frame(width: 18)
      Capsule().fill(.quaternary).frame(height: 4)
        .overlay(alignment: .leading) {
          GeometryReader { g in
            Capsule().fill(Color.accentColor).frame(width: g.size.width * CGFloat(value) / CGFloat(Swift.max(max, 1)))
          }
        }
        .frame(height: 4)
      Text("\(value)").font(.system(size: 11, weight: .semibold).monospacedDigit()).frame(width: 20, alignment: .trailing)
        .contentTransition(.numericText(value: Double(value)))
    }
    .padding(.horizontal, 10)
    .frame(width: 132, height: 34)
    .floatingGlass(Capsule())
    .animation(.snappy(duration: 0.15), value: value)
  }
}
