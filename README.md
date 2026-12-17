![MenuRemote showing Apple TV playback and volume controls above an expanded clickpad with Back, TV, and Play/Pause buttons on the left.](docs/images/menuremote.png)

<p align="center">
  <img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14%2B-222222?logo=apple&amp;logoColor=white">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple_silicon-arm64-7256a8">
  <a href="https://github.com/nickkjolsing/menuremote/actions/workflows/build.yml"><img alt="Build" src="https://github.com/nickkjolsing/menuremote/actions/workflows/build.yml/badge.svg"></a>
</p>

# MenuRemote

A native macOS menu bar remote for Apple TV.

- See what's playing with artwork and elapsed and remaining time. Seek or skip 10 seconds when supported.
- Navigate with the clickpad or your Mac keyboard, adjust volume, and put Apple TV to sleep or wake it.
- Type or paste into a compatible Apple TV text field from your Mac.
- Reconnect automatically to a saved TV, switch TVs from the menu, and optionally launch at login.

## Install

**Requirements** · Apple silicon, macOS 14 or later, and an Apple TV on the same local network. The download includes Python and the Apple TV helper.

Download the ZIP from [Releases](https://github.com/nickkjolsing/menuremote/releases/latest), unzip it, and move **MenuRemote.app** to `/Applications`.

The downloads are ad-hoc signed. Gatekeeper may block them because they lack Apple notarization.

<details>
<summary>Build from source</summary>

Building requires [Xcode Command Line Tools](https://developer.apple.com/xcode/resources/) and [uv](https://docs.astral.sh/uv/getting-started/installation/). The build downloads a pinned Python and hash-locked dependencies, then packages the helper with PyInstaller. These tools are only needed on the build machine.

```sh
xcode-select --install # Run first if the Command Line Tools are missing.
git clone https://github.com/nickkjolsing/menuremote.git
cd menuremote
./build.sh --install
```

`--install` copies the app to `/Applications` and opens it. Without that flag, the app lands in `build/MenuRemote.app`.

</details>

## Pair your Apple TV

1. Open MenuRemote and allow local network access if macOS asks. The panel opens automatically when you have no saved TV.
2. Select your Apple TV and enter the four-digit code shown on the TV. Pairing may ask for a second code.
3. Click the remote-shaped button in the playback row to expand the clickpad. **Back** is at the upper left and **TV** is at the upper right.

Click and hold **Select** to open a context menu where available, or **TV** to open Control Center. You can hold any of the four directions. The effect depends on the app you're using on Apple TV.

The menu bar icon opens and closes the panel. You can also reopen MenuRemote from Finder. Use **⋯ → Switch Apple TV…** to choose another device. Turn on **Open at Login** in **⋯ → Settings…** to start MenuRemote when you log in.

## Playback and volume

Artwork and seeking depend on the Apple TV app. The main Play/Pause button responds immediately and syncs its icon with the TV's reported state.

When your audio output reports a level and supports setting it, MenuRemote shows a volume slider. Click the speaker buttons to adjust the volume one step at a time when supported. If the slider is unavailable, MenuRemote shows **−** and **+** buttons when volume steps are supported or displays **Volume unavailable**. Controls refresh when the output changes. HDMI receivers that use CEC need HDMI volume control enabled on both Apple TV and the receiver.

Keyboard controls work while the panel has focus and you're outside the text composer.

| Key | Action |
| --- | --- |
| Arrow keys / Return | Navigate / select |
| Space | Play / pause |
| Delete / `h` | Back / TV home |
| `[` / `]` | Skip back / forward 10 seconds |
| Escape | Close panel |

### Media keys

Turn on **Media Keys** in **⋯ → Settings…** to control the connected Apple TV with your keyboard's play/pause and previous/next keys. Previous and next skip 10 seconds. Turn on **Include Volume Keys** to send volume up and down to the TV too. Mute stays with your Mac. MenuRemote only takes the keys while a TV is connected. Otherwise they control your Mac as usual. This option is off by default and needs permission under **System Settings → Privacy & Security → Accessibility**. Because the downloads are ad-hoc signed, you may need to remove MenuRemote from that list and allow it again after an update.

## Type on Apple TV

When a compatible text field is active on Apple TV, MenuRemote shows a text composer. If the panel is closed and notifications are allowed, click the quiet **Apple TV Keyboard** notification to open it. Text entry uses Apple TV's Companion connection.

Type or paste on your Mac, then press **Return** or click the send arrow. MenuRemote appends your text to the active field and shows **Sent to Apple TV** when it succeeds. Submit the form separately on the TV. Use the eye button to hide what you're typing. The composer shows your Mac draft, which stays in memory and clears when you switch TVs.

## Updates

Open **⋯ → Settings…** and click **Check for Updates** to look for a newer release and approve installation. Checks and installs are manual, and updates preserve your pairing credentials. During startup, discovery, pairing, and connection errors, **Settings…** and **Quit** are at the bottom of the panel, so you can check for updates without a TV connection.

Settings also shows the installed version, a link to its release notes, and the Bitcoin receiving address, which you can click to copy. See the [changelog](CHANGELOG.md) for release history.

## Troubleshooting

- **No TV found?** The first scan tries up to three times. Check the local network connection and allow MenuRemote under **System Settings → Privacy & Security → Local Network**, if listed. Wake the TV and use the scan button to try again.
- **Several TVs in the list?** The picker shows Apple TV hardware with its generation, reported software version, and IP address when available. Hover over a TV for details and the software build.
- **Helper missing or damaged?** Download and unzip a fresh copy of MenuRemote, then replace the app in `/Applications`. Pairing credentials are stored separately.
- **Connection lost?** MenuRemote retries and uses a second Bonjour discovery method if the usual scan misses your saved TV. To retry immediately, click **Retry** in the connection banner or choose **⋯ → Reconnect**. Remote command entries in `~/Library/Logs/MenuRemote.log` include the key, tap or hold action, protocol, and whether sending completed.

Pairing credentials stay in `~/Library/Application Support/MenuRemote/`. Keep `pyatv.conf` private.

## Contributing

Small PRs welcome. Run `./build.sh` before submitting. Include your macOS and tvOS versions, steps to reproduce, and relevant redacted logs when you [report a bug](https://github.com/nickkjolsing/menuremote/issues).

When changing user-facing behavior, update the corresponding README section in the same PR. On macOS, run `bash scripts/render_readme.sh` to regenerate the banner from the current SwiftUI views and sample data. It works without a paired TV. Commit the resulting `docs/images/menuremote.png`.

CI renders a fresh banner and offers it in the **readme-preview** artifact. The check uses a fingerprint of the relevant sources embedded in the checked-in PNG so it works across macOS versions. If the check flags a stale banner, regenerate it locally or commit the image from the artifact.

Use Conventional Commit PR titles such as `fix:` for patches, `feat:` for features, and `feat!:` for breaking changes. The release process is documented in [Releasing](docs/RELEASING.md).

[MIT licensed](LICENSE). Built with SwiftUI and [pyatv](https://github.com/postlund/pyatv). Not affiliated with Apple.
