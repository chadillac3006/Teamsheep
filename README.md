# Teamsheep

An unofficial TeamSpeak 6 client for iPhone, with voice, chat and screen sharing (watching and sharing).

Teamsheep is an iOS port of [PocketTS](https://github.com/KorppuJauho/pocketts), an unofficial TeamSpeak client for
Android by KorppuJauho. The protocol layer and the app's behaviour follow PocketTS; the code is rewritten in Swift.

**Status:** test builds. Everything PocketTS 1.11 does that an iPhone allows is in the app (the full list, with what is
missing and why, is in [PARITY.md](PARITY.md)):

- voice with push to talk, voice activation or open mic, whispering, noise removal, reconnecting by itself
- channel and private chat with pictures and files, pokes, notifications, encrypted chat history
- watching streams (in the app, full screen or in a floating window) with their sound and volume
- sharing the screen with the phone's sound, and the camera (front, back or both)
- channels, groups, moving, kicking and banning for those the server lets
- favourites, several identities, invite links, themes, sound packs and 15 languages

**It has not been run on a real iPhone by its makers.** Some 310 automated tests run on every change, in an iPhone simulator
and, for the connection itself, against a real TeamSpeak 6 server. A simulator has no microphone, camera or phone calls,
so expect bugs there first. Settings, Advanced, Debug log makes a log you can send along with a bug report; server addresses,
names and messages are left out of it.

## Installing on an iPhone (free Apple ID)

There is no App Store version. The release is an unsigned `.ipa` that an installer signs with your own Apple ID. A free
Apple ID's apps stop working after **7 days** unless they are refreshed before then; nothing is lost when that happens.

| | Computer needed | Every 7 days |
|---|---|---|
| **SideStore** (best when you only have the iPhone) | once, for the first install | on the iPhone itself, or by itself in the background |
| **AltStore Classic** | for the first install and each refresh | by itself while the computer runs AltServer on the same Wi-Fi |
| **Sideloadly** | for the first install and each refresh | repeat the install |

### SideStore

1. **Once, on a borrowed Windows PC, Mac or Linux computer:** follow [SideStore's own guide](https://docs.sidestore.io/docs/installation/install)
   (iOS 18 or later; also 15 to 17). It installs SideStore on the iPhone with a small program called iloader.
2. **On the iPhone, in SideStore,** open *Sources*, tap **+** and add this address:
   `https://raw.githubusercontent.com/chadillac3006/Teamsheep/source/apps.json`
   Teamsheep is in the list then, and so is every new build. (Or download **Teamsheep.ipa** from the
   [releases](https://github.com/chadillac3006/Teamsheep/releases) in Safari and open it with **+** under *My Apps*.)
3. Tap to install, and choose **Keep App Extensions** when it asks.
4. **Before 7 days are over,** open SideStore, *My Apps*, and refresh. SideStore's guide says how to have it done by itself.

### AltStore Classic or Sideloadly

1. Install [AltServer](https://altstore.io) (AltStore *Classic*; *PAL* is another app) or [Sideloadly](https://sideloadly.io) on a
   Windows PC or a Mac. Connect the iPhone with a cable, unlock it and trust the computer.
2. **Sideloadly:** drag `Teamsheep.ipa` from the [releases](https://github.com/chadillac3006/Teamsheep/releases) in, enter your
   Apple ID and press Start. Under *Advanced options*, leave *Remove app extensions* off.
   **AltStore:** put AltStore on the iPhone from the AltServer icon, then add the address above under *Sources*, or open the
   `.ipa` under *My Apps*. Choose **Keep App Extensions** when it asks.

### The first start

1. **Trust it.** iPhone Settings → General → VPN & Device Management → your Apple ID → Trust. Then turn on Developer Mode:
   Settings → Privacy & Security → Developer Mode (at the bottom; it appears after the first install), and let the phone restart.
2. **Connect.** Open Teamsheep, enter the server address and a nickname, tap Connect.
3. **Say yes** to the microphone (or nobody hears you) and to the local network (or streams from people on the same Wi-Fi may
   not arrive). A no can be changed under iPhone Settings → Apps → Teamsheep.
4. **Share the screen.** Tap the screen button, *Go live*, then *Start Broadcast* in iOS's own window (**Teamsheep Screen** is
   chosen there). Now open what you want to show. The red mark at the top of the screen stops it. The camera has its own button.

**Updating:** with the source, SideStore and AltStore offer the new build. Otherwise install the newer `.ipa` over the old one the
same way. Don't delete the app first: your identity, servers and settings stay.

**Keep the app extensions.** The app has three parts (the app, screen sharing, the lock screen buttons). Without them everything
works except screen sharing and the lock screen. They use three of a free Apple ID's ten weekly app IDs.

| When | Do this |
|---|---|
| "Unable to verify" or the app won't open | The 7 days are over, or it isn't trusted yet: refresh it, or see *The first start* |
| Screen sharing says a part was left out | Install again and keep the app extensions |
| Others hear themselves | Settings → Playback → *Phone call*, or use headphones |
| Something else | Settings → Advanced → Debug log, and send it with what you did |

**Making a new release (maintainers):** run the *release* workflow in the Actions tab with a tag such as `v0.1.0-test2`,
or push a tag starting with `v`. It builds the app and publishes the `.ipa` as a pre-release.

## Building

`TSProto/` is a Swift package (protocol, no UI): `swift test`. `App/` is the iPhone app: run `scripts/fetch-rnnoise.sh`
once (it downloads RNNoise for the AI noise removal and checks its SHA-256), then `xcodegen generate` in `App/` and open
`Teamsheep.xcodeproj`. GitHub Actions does all of it on every push. Third-party licences: [THIRD-PARTY.md](THIRD-PARTY.md).

## License

[GNU General Public License v3.0](LICENSE), the same as PocketTS. Any version of Teamsheep you share has to come with
its source code under the same license.

The PocketTS name and icon belong to its author, so Teamsheep uses its own. Teamsheep isn't affiliated with or
endorsed by PocketTS's author or by TeamSpeak Systems GmbH. TeamSpeak is their trademark.
