# Contributing to KEFControl

Thanks for helping! KEFControl is a small, focused app, so it's best to talk about an idea before building it.

## Ways to help

- **Tell us about your speaker.** If you have a KEF speaker other than the LSX II, a [speaker report](https://github.com/mrtnplm/KEFControl/issues/new?template=speaker_report.yml) is the most useful thing you can send. It says what works and what doesn't.
- **Report a bug** with the [bug form](https://github.com/mrtnplm/KEFControl/issues/new?template=bug_report.yml). Paste what **Settings → About → Copy diagnostics** gives you: it holds your settings and the recent log, with names, addresses and serial numbers removed.
- **Suggest a feature** with the [feature form](https://github.com/mrtnplm/KEFControl/issues/new?template=feature_request.yml).
- **Found a security problem?** Please report it privately, as [SECURITY.md](SECURITY.md) explains.

## Working on the code

You need macOS 15 or later, Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
./build.sh                    # universal build in build/ (ad hoc signed without a local.env)
./build.sh --install          # same, then installs it in /Applications and restarts it
scripts/test.sh               # unit tests for the app's decisions; no speaker needed
build/KEFControl.app/Contents/MacOS/KEFControl --render-preview /tmp/shots   # every screen as PNG (make the folder first)
```

The log is at `~/Library/Application Support/KEFControl/log.txt`. Watch it with `tail -f` while you test.

Where things are:

- `Sources/App`: the app. `main.swift` holds the power rules and CoreAudio, `KEFClient.swift` talks to the speaker, and the views are in `MainView.swift`, `SettingsView.swift` and `TuningViews.swift`.
- `Sources/Logic`: pure decision rules, also built into the tests (`Tests/RulesTests.swift`). If you change when the speaker turns on or off, add a test here.
- `Sources/Shared`, `Sources/Widgets`: Shortcuts actions, the widget and the Control Center toggle.

## Pull requests

- Keep each pull request to one change, and say how you tested it: which speaker and macOS version, and what the log showed.
- Match the style around you: SwiftUI, system controls, short comments that explain *why*.
- Never commit anything personal: speaker names or addresses, display serials, team IDs or signing identities. Those go in the git-ignored `local.env`.
- Run `scripts/test.sh` before you push.

Please follow the [code of conduct](CODE_OF_CONDUCT.md). By contributing you agree that your work is released under the [MIT License](LICENSE).
