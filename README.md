<div align="center">
<img width="160" alt="PodLine icon" src="docs/icon.png">
</div>

# PodLine

English · [Español](README.es.md) · [Русский](README.ru.md)

Dead simple macOS menu bar app that plays all Mac sound on a HomePod with low latency. On my HomePod mini it is about 110 ms. The usual AirPlay takes [2 seconds on macOS 26](https://github.com/ksha23/preroll) and [about 350 ms on macOS 27](https://github.com/music-assistant/airplay-cli/issues/102#issuecomment-6669752095), if the HomePod runs software 27 too.

- Lossless 16-bit/44.1 kHz stereo over AirPlay 2
- No audio driver, no admin password (except for the optional Wi-Fi fix)
- The volume keys of the Mac control the HomePod
- The menu shows your speakers in their real colors
- One or several speakers at once: HomePod, HomePod mini, HomeView and other AirPlay 2 speakers that pair without a code
- English, Spanish and Russian

<img width="820" alt="PodLine menu with one, two and four speakers" src="docs/menu.png">

## Install

1. Download the latest version from the [Releases](https://github.com/Renset/PodLine/releases) page and move it to Applications.
2. Open PodLine and click the HomePod icon in the menu bar.
3. Turn on the switch. macOS will ask for access to your local network and to system audio.

The Mac speakers go silent while PodLine is on. When you turn it off, the sound and the old volume come back.

It needs macOS 14.4 or later. In the Home app, speaker access has to be set to "Anyone on the Same Network".

## Latency

The slider has six stops, from 100 to 270 ms. They set how much reserve the HomePod keeps. The numbers in the table are measured with a microphone, from an app on the Mac to the sound in the room (the speakers of the MacBook itself give 17 ms):

| Latency | Gaps |
|---|---|
| 100 ms (the fastest) | too fast for my HomePod mini, about a quarter of the sound is lost |
| 110 ms | rare 5 ms dips |
| 125 ms (default) | none with AirDrop off |
| 200 ms | none, even with AirDrop on |

On a busy Mac (a build and an antivirus scan at the same time) I also got short dips at 110 and 125 ms.

That's fine for music and videos. It should be enough for calls too, but I haven't tested them properly. It's still too slow for fast games or playing an instrument. I also tried to get below 100 ms without gaps, but nothing worked - details are in [docs/measurements.md](docs/measurements.md).

## Fix macOS Wi-Fi

AirDrop, Handoff and similar services make Wi-Fi leave its channel about once a second. The connection stops for 60-90 ms, and at low latency you hear it.

This switch keeps them off while PodLine is running. The idea is taken from my other app, [linkq](https://github.com/Renset/linkq). The first time, macOS asks for your password to install a small helper.

Note: AirDrop, Handoff, Apple Watch unlock and the search for AirPlay devices may not work while the switch is on.

## If PodLine loses the speaker

Sometimes macOS blocks PodLine in the local network although the settings show the access as allowed. I saw it right after switching between users on the Mac. PodLine tells you when this happens and offers a button that opens the settings: go to Privacy & Security > Local Network, then turn PodLine off and on again. If this doesn't help, restart the Mac.

## What I couldn't test

I have only one HomePod mini (1st generation). Several speakers work in tests with simulated ones, where both play the same sound at the same moment, but I haven't heard it with real ones. The same goes for the big HomePod, HomeView and speakers of other brands. The latency numbers are only for HomePod mini. In a stereo pair, PodLine doesn't split the left and right channels.

If you have such a setup, please open an issue and tell me how it works.

## Build

You need Xcode 27 or its command line tools:

```
./build.sh
Tests/run.sh
```

`build.sh` signs the app with your Developer ID, if there is one in the keychain. The tests make no sound and don't need a HomePod. The Wi-Fi fix and updates accept only my signature, so change the team in `Shared/HelperProtocol.swift` and in both `Info.plist` files for your own builds.

The speakers in the menu are rendered in Blender from a [script](tools/speakers.py), by public dimensions and photos.

## License

MIT. See [LICENSE](LICENSE), and [THIRD_PARTY.md](THIRD_PARTY.md) for the projects that helped me with the protocol.

PodLine is not affiliated with Apple. HomePod, HomeView, AirPlay and AirDrop are trademarks of Apple Inc.
