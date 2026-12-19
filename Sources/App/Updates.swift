// Updates, with Sparkle 2 (https://sparkle-project.org) doing the parts that must be bulletproof:
// reading appcast.xml from this repo (SUFeedURL), downloading, and only installing an update that is
// signed with our EdDSA key (SUPublicEDKey) AND carries the same Developer ID as the running app.
//
// The interface is ours, not Sparkle's standard window: the whole update happens in the menu, as one card
// that moves through its states (ask once → available → downloading → verifying → ready → installing).
// A scheduled check that finds something never interrupts: the menu bar icon gets a dot, and the card is
// waiting when you open the menu. Downloads made by Sparkle carry no quarantine flag, so an update never
// brings up Gatekeeper's "Open Anyway".
import AppKit
import Sparkle
import SwiftUI

/// What the update card shows. Main thread only.
@MainActor
final class UpdateModel: ObservableObject {
  enum Phase: Equatable {
    case idle
    case askPermission                       // second launch: check automatically?
    case checking                            // you clicked Check Now
    case upToDate                            // answer to Check Now, shown for a moment
    case available                           // with `version`, `notes`, `size`
    case downloading                         // `received` of `size`
    case verifying                           // unpacking and checking the signature
    case ready                               // downloaded and verified: restart to finish
    case installing
    case failed(String)
  }
  @Published var phase: Phase = .idle
  @Published var version = ""
  @Published var notes: [ReleaseNote] = []
  @Published var size: UInt64 = 0
  @Published var received: UInt64 = 0
  @Published var lastChecked: Date?
  /// Something waits for you (shown as a dot on the menu bar icon).
  var needsAttention: Bool { [.askPermission, .available, .ready].contains(phase) }
  var progress: Double { size > 0 ? min(Double(received) / Double(size), 1) : 0 }
}

/// One line of release notes: a section title, or a bullet (inline **bold** kept).
struct ReleaseNote: Hashable, Identifiable {
  let id: Int
  let heading: Bool
  let text: AttributedString
  /// The appcast's description is the CHANGELOG section, in Markdown: "### New", "- **Bold.** text".
  static func parse(_ markdown: String?) -> [ReleaseNote] {
    guard let markdown else { return [] }
    var out: [ReleaseNote] = []
    for raw in markdown.split(separator: "\n") {
      guard !raw.hasPrefix(" "), !raw.hasPrefix("\t") else { continue }   // nested bullets: detail for the web page
      let line = raw.trimmingCharacters(in: .whitespaces)
      let heading = line.hasPrefix("#")
      guard heading || line.hasPrefix("- ") else { continue }   // the intro paragraph stays out
      var body = String(heading ? line.drop(while: { $0 == "#" || $0 == " " }) : line.dropFirst(2))
      // A menu shows headlines: "**The speaker stays on.** Long explanation…" → "The speaker stays on."
      if body.hasPrefix("**"), let end = body.range(of: "**", range: body.index(body.startIndex, offsetBy: 2)..<body.endIndex) {
        body = String(body[body.index(body.startIndex, offsetBy: 2)..<end.lowerBound])
      }
      let text = (try? AttributedString(markdown: body)) ?? AttributedString(body)
      out.append(ReleaseNote(id: out.count, heading: heading, text: text))
    }
    return out
  }
}

final class Updates: NSObject, SPUUserDriver, SPUUpdaterDelegate {
  static let shared = Updates()
  @MainActor let model = UpdateModel()
  private(set) var updater: SPUUpdater!

  // Sparkle's pending questions, answered by the card's buttons.
  private var permissionReply: ((SUUpdatePermissionResponse) -> Void)?
  private var choiceReply: ((SPUUserUpdateChoice) -> Void)?
  private var cancelDownload: (() -> Void)?
  private var cancelCheck: (() -> Void)?
  private var loggedFeed: String?
  /// scripts/test-update.sh: a local test feed AND updateTestAutoInstall. Then the app checks at launch and
  /// clicks Install and Restart Now itself. Signatures are checked exactly as always.
  private let autoInstallTest = !(prefs.string(forKey: "updateFeedURL") ?? "").isEmpty && prefs.bool(forKey: "updateTestAutoInstall")

  private override init() {
    super.init()
    updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
    guard !previewMode else { return }
    do { try updater.start() } catch { log("updates: Sparkle didn't start: \(error.localizedDescription)") }
    if autoInstallTest {
      log("updates: test mode: checking now and installing without asking")
      updater.checkForUpdatesInBackground()
    }
    ui { $0.lastChecked = self.updater.lastUpdateCheckDate }
  }

  private func ui(_ f: @escaping @MainActor (UpdateModel) -> Void) {
    let apply = { MainActor.assumeIsolated { f(self.model); menuBar?.refreshIcon() } }
    if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
  }
  private func set(_ p: UpdateModel.Phase) { ui { m in withAnimation(.snappy(duration: 0.35)) { m.phase = p } } }

  // MARK: actions (from the card and Settings)
  func checkNow() {
    guard updater.canCheckForUpdates else { return }
    updater.checkForUpdates()
  }
  func install() { reply(.install) }
  func later() { reply(.dismiss) }
  func skip() { reply(.skip) }
  func cancel() {
    if let c = cancelDownload { cancelDownload = nil; c() }
    else if let c = cancelCheck { cancelCheck = nil; c() }
    set(.idle)
  }
  func allowAutomaticChecks(_ yes: Bool) {
    guard let r = permissionReply else { return }
    permissionReply = nil
    log("updates: automatic checks \(yes ? "on" : "off") (first-run question)")
    r(SUUpdatePermissionResponse(automaticUpdateChecks: yes, sendSystemProfile: false))
    set(.idle)
  }
  func dismissError() { set(.idle) }
  private func reply(_ c: SPUUserUpdateChoice) {
    guard let r = choiceReply else { return }
    choiceReply = nil
    if c != .install { set(.idle) }
    r(c)
  }

  // MARK: SPUUserDriver (Sparkle calls these on the main thread)
  func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
    permissionReply = reply
    set(.askPermission)
  }

  func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
    cancelCheck = cancellation
    set(.checking)
  }

  func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
    cancelCheck = nil
    choiceReply = reply
    let item = appcastItem
    ui { m in
      m.version = item.displayVersionString
      m.notes = ReleaseNote.parse(item.itemDescription)
      m.size = item.contentLength
      m.received = 0
      m.lastChecked = Date()
    }
    // Already downloaded on an earlier run: straight to "ready".
    set(state.stage == .notDownloaded ? .available : .ready)
    log("update found: \(item.displayVersionString)")
    if autoInstallTest { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.install() } }
  }

  func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}            // notes are embedded in the appcast
  func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}

  func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
    cancelCheck = nil
    acknowledgement()
    ui { $0.lastChecked = Date() }
    set(.upToDate)
    // "Up to date" is an answer, not a state: it fades after a moment.
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
      MainActor.assumeIsolated { if self?.model.phase == .upToDate { self?.set(.idle) } }
    }
  }

  func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
    cancelCheck = nil; cancelDownload = nil; choiceReply = nil
    acknowledgement()
    log("update failed: \(error.localizedDescription)")
    set(.failed(error.localizedDescription))
  }

  func showDownloadInitiated(cancellation: @escaping () -> Void) {
    cancelDownload = cancellation
    ui { $0.received = 0 }
    set(.downloading)
  }
  func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
    if expectedContentLength > 0 { ui { $0.size = expectedContentLength } }
  }
  func showDownloadDidReceiveData(ofLength length: UInt64) {
    ui { m in withAnimation(.linear(duration: 0.15)) { m.received += length } }
  }
  func showDownloadDidStartExtractingUpdate() {
    cancelDownload = nil
    set(.verifying)
  }
  func showExtractionReceivedProgress(_ progress: Double) {}

  func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
    choiceReply = reply
    set(.ready)
    ui { _ in Haptics.done() }
    log("update downloaded and verified")
    if autoInstallTest { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.install() } }
  }

  func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
    set(.installing)
  }

  func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
    acknowledgement()
    set(.idle)
  }

  func showUpdateInFocus() { ui { _ in menuBar?.showPopover() } }

  func dismissUpdateInstallation() {
    cancelCheck = nil; cancelDownload = nil; choiceReply = nil
    ui { m in if m.phase != .upToDate, !{ if case .failed = m.phase { return true }; return false }() { withAnimation(.snappy) { m.phase = .idle } } }
  }

  // MARK: SPUUpdaterDelegate
  /// For testing the whole flow against a local feed: `defaults write com.mrtnplm.kefcontrol updateFeedURL http://localhost:…`.
  /// Safe to leave in: whatever the feed says, Sparkle installs only what our EdDSA key signed and our Developer ID signed.
  func feedURLString(for updater: SPUUpdater) -> String? {
    guard let s = prefs.string(forKey: "updateFeedURL"), !s.isEmpty else { return nil }
    if s != loggedFeed { loggedFeed = s; log("updates: using test feed \(s)") }   // Sparkle asks several times
    return s
  }
  func updaterWillRelaunchApplication(_ updater: SPUUpdater) { log("update installed: relaunching") }
  func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
    ui { $0.lastChecked = updater.lastUpdateCheckDate ?? $0.lastChecked }
  }
}
