// Release notes from the appcast (CHANGELOG.md's Markdown), as the update card shows them.
import Foundation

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
