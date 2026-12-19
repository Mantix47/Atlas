![Atlas — Plan a route. Record a walk. Replay it.](docs/atlas.svg)

<div align="center">

[![Release](https://img.shields.io/github/v/release/Mantix47/Atlas?color=7456da&label=Download)](https://github.com/Mantix47/Atlas/releases/latest)
![Platform](https://img.shields.io/badge/iOS-18%2B-252449)
[![License](https://img.shields.io/badge/License-MIT-31796e)](LICENSE)

**[Download Atlas 0.5.1](https://github.com/Mantix47/Atlas/releases/download/v0.5.1/Atlas-0.5.1.ipa)** · [Setup](#getting-started) · [Build from source](#build-from-source) · [Release notes](https://github.com/Mantix47/Atlas/releases/tag/v0.5.1)

</div>

Atlas is an open-source route planner for iPhone. Save a favorite spot, record a walk, or bring a GPX track to life on the map. Start with a map preview using just your phone.

## Explore the map

| Feature | What you can do |
| --- | --- |
| **Places** | Search by name or coordinates, drop a pin, and save it for later. |
| **Journeys** | Connect waypoints, measure straight-line distances, and import or export GPX tracks. |
| **Playback** | Replay a walk at its recorded pace, adjust the speed, or steer with the joystick. |
| **Recording** | Capture GPS points, opt into background recording, and check progress with Live Activities. |

## Getting started

1. Download the [unsigned IPA](https://github.com/Mantix47/Atlas/releases/download/v0.5.1/Atlas-0.5.1.ipa) and sign it for your iPhone with a compatible signing tool. Atlas requires iOS 18 or later.
2. Tap the map to select a target. Open the **…** menu and choose **Preview on map only** to move the marker without changing the device location.
3. Choose **Add point** at two or more locations, then tap **Play**. Open **Settings** to change the speed or repeat the journey.

### Optional device simulation

For developer testing on your own iPhone, open **Settings → Device GPS**. This experimental mode in version 0.5.1 requires Developer Mode, a trusted pairing and a connected LocalDevVPN tunnel.

| Device | First-time setup |
| --- | --- |
| iOS 27 | Choose **Pair on this iPhone** and follow the prompts in iOS Settings. |
| iOS 18–26 | Create a Remote Pairing record with [idevice_pair](https://github.com/jkcoxson/idevice_pair/releases) on a computer, then select **Import RPPairing**. |

Connect LocalDevVPN, return to Atlas and tap **Teleport**. Use **Check iPhone location** to compare the marker with a fresh iOS reading. Apps can detect or ignore simulated positions. Tap **Stop** before disconnecting.

> [!IMPORTANT]
> Keep pairing records private. Never attach them to an issue, commit them to Git, or share a pairing code. Remove private coordinates from screenshots and GPX tracks before sharing.

## Build from source

On macOS with Xcode and the iOS 18 SDK or later, run the following commands.

~~~sh
git clone https://github.com/Mantix47/Atlas.git
cd Atlas
bash fetch-engine.sh
open Atlas.xcodeproj
~~~

The script downloads a pinned arm64 library and checks its SHA-256 digest. Choose a development team and unique bundle identifiers for Atlas and AtlasLive, then build for a physical iPhone. [GitHub Actions](https://github.com/Mantix47/Atlas/actions/workflows/build.yml) also builds an unsigned IPA.

## License

Atlas is available under the [MIT License](LICENSE). See [third-party notices](Atlas/ThirdParty.txt) for Locus and idevice credits.
