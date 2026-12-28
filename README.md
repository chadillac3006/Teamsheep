# Teamsheep

An unofficial TeamSpeak 6 client for iPhone, with voice, chat and screen sharing (watching and sharing).

Teamsheep is an iOS port of [PocketTS](https://github.com/KorppuJauho/pocketts), an unofficial TeamSpeak client for
Android by KorppuJauho. The protocol layer and the app's behaviour follow PocketTS; the code is rewritten in Swift.

**Status:** early and untested on a real phone. The protocol library has 88 automated tests (including checks against
WebTS's own output and a handshake with a real TeamSpeak 6 server). The app connects, shows channels and people, has
channel chat, voice (push to talk or open mic), watching streams and sharing the screen. None of the audio, video or
screen-sharing parts has been run on a device yet, so expect bugs. Not yet in the app: private chat, files, avatars,
camera sharing, noise suppression, a talk button outside the app.

## Installing on an iPhone (free Apple ID)

There is no App Store version. The release is an unsigned `.ipa` that a sideloading tool signs with your own Apple ID.
A free Apple ID's apps stop working after **7 days**, so the install has to be refreshed from a computer each week.

1. **Download.** Open the [latest release](https://github.com/chadillac3006/Teamsheep/releases/latest) (if it shows
   nothing, open the [releases list](https://github.com/chadillac3006/Teamsheep/releases); test builds are marked
   pre-release) and download **Teamsheep.ipa** from *Assets*. You can download it straight on the computer you will
   install from.
2. **Install a sideloading tool** on a Windows PC or a Mac: [AltStore](https://altstore.io) (AltServer) or
   [Sideloadly](https://sideloadly.io). Connect the iPhone with a cable and unlock it.
3. **Install the app.** In Sideloadly, drag `Teamsheep.ipa` in, enter your Apple ID and press Start. In AltStore, hold
   Option (Mac) or Shift (Windows) while clicking the AltServer icon and choose *Sideload .ipa*.
4. **Trust it.** On the iPhone open Settings → General → VPN & Device Management, tap your Apple ID and trust it.
   If asked, turn on Developer Mode (Settings → Privacy & Security → Developer Mode) and restart the phone.
5. **Connect.** Open Teamsheep, enter the server address and a nickname, tap Connect and allow the microphone.
6. **Share the screen.** Tap *Share my screen*, choose **Teamsheep Screen**, then tap *Start Broadcast*.

**Every 7 days:** repeat step 3 on the computer (AltStore can refresh by itself when the phone and computer are on the
same Wi-Fi), or the app will stop opening. Your identity and saved server stay on the phone.

The app has two parts (the app and its screen-sharing extension), so it uses two of a free Apple ID's weekly app IDs.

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
