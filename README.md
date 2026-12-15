# <img src="docs/logo.png" width="48" align="top"> Claude Usage

Menu bar panel with Claude Code plan usage for each `~/.claude-*` profile.

<img src="docs/screenshot.png" width="340">

- Session (5h) and week bars; the white marker is where usage would be if spread evenly until the reset.
  Orange = ahead of it, green = quota to spare.
- **USE NOW** marks the profile to use now: most weekly quota left per hour before its reset.
- **Refresh** shows on an expired token: it runs `claude -p hi` in that profile, which refreshes the token.
- **Profiles** menu: tick which `~/.claude-*` dirs to show.

## Install

Download the `.dmg` from Releases and drag the app to Applications.
The build is not notarized: right-click the app and choose Open, or run
`xattr -dr com.apple.quarantine /Applications/ClaudeUsage.app`.

## Build

```sh
./build.sh && open dist/ClaudeUsage.app   # also writes dist/ClaudeUsage-$VERSION.dmg
```

A `v*` tag pushed to GitHub builds the dmg in CI and publishes it as a release.
The screenshot and icon are rendered from fake data: `ClaudeUsage --screenshot docs/screenshot.png`, `--icon <png>`.
