# Tunage

Tunage shows the current Spotify song and artist in the macOS menu bar. The popover shows album art and has controls for playback, seeking, and volume. The **Open Spotify** button launches Spotify or switches to it if it is already open.

![Tunage menu bar item and popover showing Gild the Lily by Billy Strings](assets/tunage.png)

## Install with Homebrew

Tunage requires macOS 14 or later and the Spotify desktop app.

After the first tap PR merges, install Tunage with:

```sh
brew install --cask blackmichael/tap/tunage
```

The release is not notarized. If macOS blocks the first launch, open **System Settings → Privacy & Security**. Click **Open Anyway** for Tunage.

## Build from source

You need Xcode or Command Line Tools with Swift 6.

1. Open Spotify.
2. Run `make install` from this directory.
3. Search for **Tunage** in Spotlight and press Return.
4. If macOS asks whether Tunage can control Spotify, click **Allow**.

`make install` copies Tunage to `~/Applications`. `make run` installs and opens Tunage in one step.

Run `make uninstall` to move the source-built copy to Trash. The Homebrew copy stays installed.

## Publish a release

1. Add the Actions secret `HOMEBREW_TAP_GITHUB_TOKEN` to the Tunage repository. The token needs **Contents** and **Pull requests** read and write access to `blackmichael/homebrew-tap`.
2. Push a version tag such as `v1.2.3`. The workflow publishes a ZIP for Apple Silicon and Intel Macs, then opens a cask PR in the tap.
3. Review and merge the tap PR.
