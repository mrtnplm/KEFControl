# Security policy

## Reporting a problem

If you find a security issue in KEFControl, please **don't open a public issue**. Report it privately:
on the [Security tab](https://github.com/mrtnplm/KEFControl/security), click **Report a vulnerability**.

You'll get a reply within a week. Please give me a reasonable time to fix it before you share the details.

## Supported versions

Only the [latest release](https://github.com/mrtnplm/KEFControl/releases/latest) gets fixes.

## What KEFControl does on your network

So you can judge the risk yourself:

- It only talks to the KEF speaker you choose, on your local network. It uses the speaker's own HTTP API on port 80. KEF speakers don't offer HTTPS here.
- It finds speakers with Bonjour (`_kef-info._tcp`). macOS asks for Local Network permission the first time.
- If you allow update checks, it reads `appcast.xml` from this repository on GitHub (`raw.githubusercontent.com`) about once a day, and downloads an update from GitHub Releases when you click Install. GitHub sees your IP address, as with any download. Nothing else is sent: no system profile, no identifiers, nothing about your speaker. You can turn checks off in **Settings → About**.
- Updates are installed by [Sparkle](https://sparkle-project.org) only if they carry a valid EdDSA signature from the project's update key and the same Developer ID signature as the installed app. A changed or tampered download is refused.
- It doesn't contact any other server and doesn't collect any data.
- The widgets and Shortcuts actions reach the app through macOS distributed notifications (`com.mrtnplm.kefcontrol.command.*`). Any program running on your Mac can send these, so it could turn your speaker on or off or switch its source. Away from your desk display the app ignores them.
- Tuning changes are signed the way the speaker requires: an HMAC-SHA256 signature with an AES-256-encrypted value, keyed from the speaker's web password. That password is empty by default. If you've set one, KEFControl keeps it in its settings (`defaults read com.mrtnplm.kefcontrol webPassword`), which other apps running as your user can read.
- Releases are signed with a Developer ID. Before you open a download, you can check it against the SHA-256 checksum in the release notes.
