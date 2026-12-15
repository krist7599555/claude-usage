# <img src="docs/logo.png" width="48" align="top"> Claude Usage

Menu bar panel with Claude Code plan usage for each `~/.claude-*` profile.

<img src="docs/screenshot.png" width="340">

- Session (5h) and week bars; the white marker is where usage would be if spread evenly until the reset.
  Orange = ahead of it, green = quota to spare.
- **USE NOW** marks the profile to use now: most weekly quota left per hour before its reset.
- **Refresh** shows on an expired token: it runs `claude -p hi` in that profile, which refreshes the token.
- **Log in** shows when the login itself has ended and cannot be refreshed: it runs `claude auth login` in that profile, which opens the browser.
- **Profiles** menu: tick which `~/.claude-*` dirs to show.
- **Settings** menu: launch at login, automatic update check (daily, on GitHub), check now, version.
  A new version shows as a banner; **Update now** installs it and reopens the app.

When the usage API fails or rate limits, the card keeps the last numbers, says why and when it tries again.

## Install

Download the `.dmg` from Releases and drag the app to Applications.
The build is not notarized: right-click the app and choose Open, or run
`xattr -dr com.apple.quarantine /Applications/ClaudeUsage.app`.

## Build

```sh
./build.sh && open dist/ClaudeUsage.app   # also writes dist/ClaudeUsage-$VERSION.dmg
```

CI builds and self-checks every push to `main`. Releases are made locally: `./release.sh 1.1.4` builds the dmg, tags, pushes and publishes it.
The screenshot and icon are rendered from fake data: `ClaudeUsage --screenshot docs/screenshot.png`, `--icon <png>`.
