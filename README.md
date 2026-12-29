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

**It has not been run on a real iPhone by its makers.** Some 280 automated tests run on every change, in an iPhone simulator
and, for the connection itself, against a real TeamSpeak 6 server. A simulator has no microphone, camera or phone calls,
so expect bugs there first. Settings, Advanced, Debug log makes a log you can send along with a bug report; server addresses,
names and messages are left out of it.

## Installing on an iPhone (free Apple ID)

There is no App Store version. The release is an unsigned `.ipa` that a sideloading tool signs with your own Apple ID.
A free Apple ID's apps stop working after **7 days**, so the install has to be refreshed from a computer each week.

1. **Download.** Open the [releases list](https://github.com/chadillac3006/Teamsheep/releases), take the newest one (test
   builds are marked pre-release) and download **Teamsheep.ipa** from *Assets*, on the computer you will install from.
2. **Install a sideloading tool** on a Windows PC or a Mac: [AltStore](https://altstore.io) (AltServer) or
   [Sideloadly](https://sideloadly.io). Connect the iPhone with a cable and unlock it.
3. **Install the app.** In Sideloadly, drag `Teamsheep.ipa` in, enter your Apple ID and press Start. In AltStore, hold
   Option (Mac) or Shift (Windows) while clicking the AltServer icon and choose *Sideload .ipa*.
4. **Trust it.** On the iPhone open Settings → General → VPN & Device Management, tap your Apple ID and trust it.
   If asked, turn on Developer Mode (Settings → Privacy & Security → Developer Mode) and restart the phone.
5. **Connect.** Open Teamsheep, enter the server address and a nickname, tap Connect and allow the microphone.
6. **Share the screen.** Tap the screen button, *Go live*, choose **Teamsheep Screen**, then tap *Start Broadcast*. The
   camera has its own button next to it.

**Every 7 days:** repeat step 3 on the computer (AltStore can refresh by itself when the phone and computer are on the
same Wi-Fi), or the app will stop opening. Your identity and saved server stay on the phone.

The app has three parts (the app, screen sharing, and the lock screen buttons), so it uses three of a free Apple ID's ten
weekly app IDs. If the installer asks about extensions, keep them.

**Updating:** install the newer `Teamsheep.ipa` over the old one the same way; nothing needs deleting first.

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
