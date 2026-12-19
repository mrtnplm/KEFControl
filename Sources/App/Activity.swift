// What KEFControl did by itself, and why: the menu's footer line and Settings → Recent activity.
// Only things that changed the speaker (or deliberately didn't) are recorded; the log has the rest.
import Foundation
import SwiftUI

struct ActivityItem: Identifiable, Equatable {
  let id = UUID()
  let text: String, symbol: String, date: Date
}

/// Main thread only (every caller is: update(), StayOn and USBRecovery run there).
func noteActivity(_ text: String, symbol: String) {
  MainActor.assumeIsolated {
    guard let m = menuBar?.model else { return }
    // The same thing twice in a row (a retry, a second poll) is one event.
    if let last = m.activity.first, last.text == text, Date().timeIntervalSince(last.date) < 60 { return }
    withAnimation(.snappy) {
      m.activity.insert(ActivityItem(text: text, symbol: symbol, date: Date()), at: 0)
      if m.activity.count > 8 { m.activity.removeLast(m.activity.count - 8) }
    }
  }
}
func noteActivity(on: Bool, why: String) {
  let a = activityText(on: on, why: why)
  noteActivity(a.text, symbol: a.symbol)
}

/// "2 min ago", "just now".
func agoText(_ d: Date, now: Date = Date()) -> String {
  let s = now.timeIntervalSince(d)
  if s < 45 { return "just now" }
  return d.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))
}
