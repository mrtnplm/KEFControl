import XCTest

final class StayOnTests: XCTestCase {
  func testOffAgainRightAfterARewakeIsMeant() {
    XCTAssertEqual(judgeStandby(onFor: 3600, autoMinutes: 30, sinceRewake: 60, present: true), .again)
    XCTAssertEqual(judgeStandby(onFor: 3600, autoMinutes: 30, sinceRewake: 119, present: false), .again)
  }
  func testAnOldRewakeDoesNotCount() {
    XCTAssertEqual(judgeStandby(onFor: 3600, autoMinutes: 30, sinceRewake: 600, present: true), .rewake)
  }
  func testNoAutoStandbyMeansByHand() {
    XCTAssertEqual(judgeStandby(onFor: 7200, autoMinutes: nil, sinceRewake: nil, present: true), .byHand)
  }
  func testSoonerThanItsAutoStandbyAfterPowerOnMeansByHand() {
    XCTAssertEqual(judgeStandby(onFor: 10 * 60, autoMinutes: 30, sinceRewake: nil, present: true), .byHand)
    XCTAssertEqual(judgeStandby(onFor: 28 * 60, autoMinutes: 30, sinceRewake: nil, present: true), .byHand)
  }
  func testAppSoundDoesNotMakeItByHand() {
    // 2026-12-22: on for 112 min, an app's stream changed 22 min before the vanish. It was its auto-standby.
    XCTAssertEqual(judgeStandby(onFor: 112 * 60, autoMinutes: 30, sinceRewake: nil, present: true), .rewake)
  }
  func testAMinuteOfSlack() {
    XCTAssertEqual(judgeStandby(onFor: 29 * 60, autoMinutes: 30, sinceRewake: nil, present: true), .rewake)
  }
  func testAutoStandbyWithSomeoneHereRewakes() {
    XCTAssertEqual(judgeStandby(onFor: 31 * 60, autoMinutes: 30, sinceRewake: nil, present: true), .rewake)
  }
  func testAutoStandbyWithNobodyHereRests() {
    // The unattended, unlocked Mac: before, this re-woke the speaker all night.
    XCTAssertEqual(judgeStandby(onFor: 31 * 60, autoMinutes: 30, sinceRewake: nil, present: false), .rest)
  }
  func testAutoStandbyModes() {
    XCTAssertEqual(autoStandbyMinutes(fromMode: "standby_20mins"), 20)
    XCTAssertEqual(autoStandbyMinutes(fromMode: "standby_30mins"), 30)
    XCTAssertEqual(autoStandbyMinutes(fromMode: "standby_60mins"), 60)
    XCTAssertNil(autoStandbyMinutes(fromMode: "standby_none"))
    XCTAssertNil(autoStandbyMinutes(fromMode: nil))
  }
  func testPresence() {
    XCTAssertTrue(isPresent(displaysAsleep: false, secondsSinceInput: 5))
    XCTAssertTrue(isPresent(displaysAsleep: false, secondsSinceInput: 179))
    XCTAssertFalse(isPresent(displaysAsleep: false, secondsSinceInput: 180))
    XCTAssertFalse(isPresent(displaysAsleep: true, secondsSinceInput: 1), "displays asleep: away, whatever the input")
  }
}

final class DisplayGraceTests: XCTestCase {
  let t0 = Date(timeIntervalSinceReferenceDate: 1000)

  func testABlinkChangesNothing() {
    var g = DisplayGrace(grace: 3)
    XCTAssertTrue(g.check(displayHere: true, active: true, now: t0).here)
    let gone = g.check(displayHere: false, active: true, now: t0)
    XCTAssertTrue(gone.here); XCTAssertEqual(gone.event, .gone)
    XCTAssertTrue(g.check(displayHere: false, active: true, now: t0 + 1).here)
    let back = g.check(displayHere: true, active: true, now: t0 + 1.5)
    XCTAssertTrue(back.here); XCTAssertEqual(back.event, .back(after: 1.5))
    XCTAssertNil(g.missingSince)
  }

  func testARealUndockEndsAfterTheGrace() {
    var g = DisplayGrace(grace: 3)
    _ = g.check(displayHere: false, active: true, now: t0)
    XCTAssertFalse(g.check(displayHere: false, active: true, now: t0 + 3.1).here)
    // The app asks twice per decision: the second read must not start a new grace (found 2026-12-18).
    let again = g.check(displayHere: false, active: true, now: t0 + 3.2)
    XCTAssertFalse(again.here); XCTAssertNil(again.event)
  }

  func testNoGraceWhileOff() {
    var g = DisplayGrace(grace: 3)
    let r = g.check(displayHere: false, active: false, now: t0)
    XCTAssertFalse(r.here, "never docks early"); XCTAssertNil(r.event); XCTAssertNil(g.missingSince)
  }

  func testComingBackWhileOffIsNotLogged() {
    var g = DisplayGrace(grace: 3)
    _ = g.check(displayHere: false, active: true, now: t0)
    XCTAssertNil(g.check(displayHere: true, active: false, now: t0 + 1).event)
  }
}

final class USBTests: XCTestCase {
  func testStuckLoader() {
    XCTAssertTrue(isStuckLoader(product: "Bravo HD FW Update", vendorID: 0))
    XCTAssertTrue(isStuckLoader(product: "BRAVO HD fw update", vendorID: 0), "case doesn't matter")
    XCTAssertTrue(isStuckLoader(product: "Audio FW Update", vendorID: 0x262A), "any Savitech loader")
    XCTAssertFalse(isStuckLoader(product: "Other FW Update", vendorID: 0x1234), "someone else's updater")
    XCTAssertFalse(isStuckLoader(product: "LSX II", vendorID: 0x262A), "the healthy speaker")
  }
}

final class VolumeTests: XCTestCase {
  func testWithoutKVMItsTheVolumeAtPowerOn() {
    XCTAssertEqual(powerOnVolume(kvmMode: false, hubLearned: false, handedOver: true, kvmVolume: 40, startVolume: 50), 50)
    XCTAssertEqual(powerOnVolume(kvmMode: false, hubLearned: true, handedOver: false, kvmVolume: 0, startVolume: 0), 0, "0 = keep last")
  }
  func testKVMWithoutALearnedHubLeavesItAlone() {
    XCTAssertEqual(powerOnVolume(kvmMode: true, hubLearned: false, handedOver: true, kvmVolume: 40, startVolume: 50), 0)
  }
  func testKVMHandoverGivesThisMacsVolumeBack() {
    XCTAssertEqual(powerOnVolume(kvmMode: true, hubLearned: true, handedOver: true, kvmVolume: 40, startVolume: 50), 40)
    XCTAssertEqual(powerOnVolume(kvmMode: true, hubLearned: true, handedOver: false, kvmVolume: 40, startVolume: 50), 50)
    XCTAssertEqual(powerOnVolume(kvmMode: true, hubLearned: true, handedOver: true, kvmVolume: 0, startVolume: 50), 50, "nothing saved")
  }
}

final class RedactTests: XCTestCase {
  func testSecretsGoLongestFirst() {
    let out = redact("Desk Speaker and Desk at lsxii-0000.local (192.168.1.20)", secrets: ["Desk", "Desk Speaker"])
    XCTAssertEqual(out, "‹redacted› and ‹redacted› at ‹host›.local (‹ip›)")
  }
  func testShortAndEmptySecretsAreLeftAlone() {
    XCTAssertEqual(redact("on usb", secrets: ["", "on", "us"]), "on usb")
  }
  func testHomeFolder() {
    XCTAssertEqual(redact("log at /Users/someone/Library", secrets: ["/Users/someone", "someone"]), "log at ‹redacted›/Library")
  }
}

final class ScrollTests: XCTestCase {
  func testAWheelNotchIsOneStep() {
    var rest: CGFloat = 0
    XCTAssertEqual(scrollSteps(rest: &rest, deltaY: 1, inverted: false, precise: false), 1)
    XCTAssertEqual(scrollSteps(rest: &rest, deltaY: -1, inverted: false, precise: false), -1)
  }
  func testNaturalScrollingStillMeansUpIsLouder() {
    var rest: CGFloat = 0
    XCTAssertEqual(scrollSteps(rest: &rest, deltaY: -1, inverted: true, precise: false), 1)
  }
  func testSlowTrackpadScrollingAddsUp() {
    var rest: CGFloat = 0, total = 0
    for _ in 0..<16 { total += scrollSteps(rest: &rest, deltaY: 0.5, inverted: false, precise: true) }
    XCTAssertEqual(total, 1)
  }
}

final class ReleaseNotesTests: XCTestCase {
  func testHeadlinesOnly() {
    let md = """
      This release is about trust.

      ### New
      - **Updates in one click.** Click Install and that's it.
        - a nested detail for the web page
      - Plain item without bold

      ### Fixed
      - **Settings no longer jumps around.** Long explanation.
      """
    let notes = ReleaseNote.parse(md)
    XCTAssertEqual(notes.map { String($0.text.characters) },
                   ["New", "Updates in one click.", "Plain item without bold", "Fixed", "Settings no longer jumps around."])
    XCTAssertEqual(notes.map(\.heading), [true, false, false, true, false])
  }
  func testNothing() {
    XCTAssertEqual(ReleaseNote.parse(nil).count, 0)
    XCTAssertEqual(ReleaseNote.parse("").count, 0)
  }
}

final class ActivityTests: XCTestCase {
  func testCommonReasonsReadAsSentences() {
    XCTAssertEqual(activityText(on: true, why: "unlocked").text, "Turned on when you unlocked")
    XCTAssertEqual(activityText(on: false, why: "locked").text, "Standby when you locked")
    XCTAssertEqual(activityText(on: false, why: "sleep").text, "Standby when the Mac slept")
  }
  func testHeadsetNamesTheDevice() {
    XCTAssertEqual(activityText(on: false, why: "output -> AirPods Pro").text, "Standby while AirPods Pro plays")
    XCTAssertEqual(activityText(on: true, why: "headset gone").symbol, "headphones")
  }
  func testUnknownReasonsStillSaySomething() {
    XCTAssertEqual(activityText(on: true, why: "KVM setting").text, "Turned on at your desk")
    XCTAssertEqual(activityText(on: false, why: "reset behaviour").text, "Standby")
  }
}

final class HeadsetLeaveTests: XCTestCase {
  func testAirPodsConnectBlipWaits() {
    // Seen: output -> AirPods, 2 s later the Mac's own speakers for a moment, then AirPods again.
    XCTAssertEqual(judgeHeadsetLeave(sinceOnHeadset: 2, headsetPresent: true, onOtherFor: 0, headsetGoneFor: 0), .wait)
    XCTAssertEqual(judgeHeadsetLeave(sinceOnHeadset: 10, headsetPresent: true, onOtherFor: 8, headsetGoneFor: 0), .wait)
  }
  func testTheBlipProtectionRunsOut() {
    // Output stayed on the Mac's speakers with the AirPods still connected: the speaker must come back.
    XCTAssertEqual(judgeHeadsetLeave(sinceOnHeadset: 15, headsetPresent: true, onOtherFor: 13, headsetGoneFor: 0), .movedAway)
  }
  func testLeavingALongUsedHeadsetSettlesFirst() {
    XCTAssertEqual(judgeHeadsetLeave(sinceOnHeadset: 600, headsetPresent: true, onOtherFor: 2, headsetGoneFor: 0), .wait)
    XCTAssertEqual(judgeHeadsetLeave(sinceOnHeadset: 605, headsetPresent: true, onOtherFor: 5, headsetGoneFor: 0), .movedAway)
  }
  func testHeadsetGoneForThreeSecondsEnds() {
    XCTAssertEqual(judgeHeadsetLeave(sinceOnHeadset: 1, headsetPresent: false, onOtherFor: 1, headsetGoneFor: 2), .wait)
    XCTAssertEqual(judgeHeadsetLeave(sinceOnHeadset: 1, headsetPresent: false, onOtherFor: 3, headsetGoneFor: 3), .headsetGone)
  }
}
