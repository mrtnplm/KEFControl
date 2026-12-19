#!/usr/bin/env python3
"""Add a release to appcast.xml, the feed KEFControl's updater (Sparkle) reads.

    scripts/appcast.py 1.4 dist/KEFControl-1.4.dmg build/KEFControl.app

- The release notes are CHANGELOG.md's "## 1.4 (date)" section, in Markdown (the app shows each item's
  bold headline; the link in the card opens the full notes on GitHub).
- The DMG is signed with the EdDSA key in the login Keychain (account "kefcontrol") by Sparkle's sign_update.
  Sign the FINAL file: after notarizing and stapling, which change its bytes.
- Running it again for the same version replaces that item, so a re-built DMG can be re-signed.

Order when publishing: upload the DMG to the GitHub release first, then push appcast.xml. The other way
round, apps would find an update they can't download yet.

Options for testing: --out FILE (write elsewhere), --url URL (enclosure URL instead of GitHub Releases).
"""
import argparse, email.utils, glob, os, plistlib, re, subprocess, sys
from xml.sax.saxutils import escape

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REPO = "mrtnplm/KEFControl"
ACCOUNT = "kefcontrol"
EMPTY = """<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>KEFControl</title>
    <link>https://github.com/mrtnplm/KEFControl</link>
    <description>Updates for KEFControl. Each release is added here when it's published.</description>
    <language>en</language>
  </channel>
</rss>
"""


def die(msg):
    sys.exit(f"appcast: {msg}")


def notes(version):
    text = open(os.path.join(ROOT, "CHANGELOG.md"), encoding="utf-8").read()
    m = re.search(rf"^## {re.escape(version)}(?: \(([^)]*)\))?\s*$(.*?)(?=^## |\Z)", text, re.M | re.S)
    if not m:
        die(f'CHANGELOG.md has no "## {version}" section')
    if (m.group(1) or "").strip().lower() in ("", "unreleased"):
        die(f'CHANGELOG.md still says "## {version} (unreleased)": put the release date in first, e.g. "## {version} (2026-12-24)"')
    body = m.group(2).strip()
    if "]]>" in body:
        die("the release notes contain ]]>, which would break the CDATA block")
    return body


def sign(path):
    tool = os.environ.get("SIGN_UPDATE") or next(iter(sorted(glob.glob(
        os.path.join(ROOT, "build/dd/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update")))), None)
    if not tool:
        die("sign_update not found: build once (./build.sh) so Sparkle's tools are downloaded, or set SIGN_UPDATE")
    out = subprocess.run([tool, "--account", ACCOUNT, path], capture_output=True, text=True)
    if out.returncode != 0:
        die(f"sign_update failed: {out.stderr.strip() or out.stdout.strip()}")
    sig = re.search(r'sparkle:edSignature="([^"]+)"', out.stdout)
    length = re.search(r'length="(\d+)"', out.stdout)
    if not sig or not length:
        die(f"unexpected sign_update output: {out.stdout.strip()}")
    return sig.group(1), length.group(1)


def main():
    ap = argparse.ArgumentParser(description="Add a release to appcast.xml")
    ap.add_argument("version")
    ap.add_argument("dmg", nargs="?")
    ap.add_argument("app", nargs="?", help="the built KEFControl.app, for its build number and minimum macOS")
    ap.add_argument("--check", action="store_true", help="only check that CHANGELOG.md has dated notes for VERSION")
    ap.add_argument("--out", default=os.path.join(ROOT, "appcast.xml"))
    ap.add_argument("--url", help="download URL (default: the GitHub release asset)")
    ap.add_argument("--test-notes", action="store_true", help="placeholder notes instead of CHANGELOG.md (local tests)")
    a = ap.parse_args()
    if a.check:
        notes(a.version)
        return
    if not a.dmg or not a.app:
        ap.error("DMG and APP are required")

    info = plistlib.load(open(os.path.join(a.app, "Contents/Info.plist"), "rb"))
    if info.get("CFBundleShortVersionString") != a.version:
        die(f'{a.app} is version {info.get("CFBundleShortVersionString")}, not {a.version}')
    build = info["CFBundleVersion"]
    min_os = info.get("LSMinimumSystemVersion", "15.0")
    md = "### New\n- **Test build.** Made by scripts/test-update.sh." if a.test_notes else notes(a.version)
    sig, length = sign(a.dmg)
    url = a.url or f"https://github.com/{REPO}/releases/download/v{a.version}/{os.path.basename(a.dmg)}"

    item = f"""    <item>
      <title>KEFControl {escape(a.version)}</title>
      <link>https://github.com/{REPO}/releases/tag/v{escape(a.version)}</link>
      <pubDate>{email.utils.formatdate(localtime=False, usegmt=True)}</pubDate>
      <sparkle:version>{escape(build)}</sparkle:version>
      <sparkle:shortVersionString>{escape(a.version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{escape(min_os)}</sparkle:minimumSystemVersion>
      <description sparkle:format="markdown"><![CDATA[
{md}
]]></description>
      <enclosure url="{escape(url)}" length="{length}" type="application/octet-stream" sparkle:edSignature="{sig}"/>
    </item>
"""
    feed = open(a.out, encoding="utf-8").read() if os.path.exists(a.out) else EMPTY
    # Same version again: replace it.
    feed = re.sub(rf"    <item>\n      <title>KEFControl {re.escape(a.version)}</title>.*?</item>\n", "", feed, flags=re.S)
    # Newest first, right after the channel's own fields.
    anchor = feed.find("    <item>")
    if anchor < 0:
        anchor = feed.find("  </channel>")
    if anchor < 0:
        die(f"{a.out} doesn't look like a feed (no </channel>)")
    feed = feed[:anchor] + item + feed[anchor:]
    open(a.out, "w", encoding="utf-8").write(feed)
    print(f"appcast: {a.version} (build {build}, {int(length) / 1e6:.1f} MB) -> {os.path.relpath(a.out)}")


if __name__ == "__main__":
    main()
