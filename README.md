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

There is no App Store version. The build is an unsigned `.ipa` that a sideloading tool signs with your own Apple ID.
A free Apple ID's apps stop working after **7 days**, so the install has to be refreshed each week from a computer.

1. On GitHub open the **Actions** tab, pick the latest green run of **ci**, and download the **Teamsheep-ipa** artifact
   (a zip with `Teamsheep.ipa` inside). You need to be signed in to GitHub to download it.
2. On a Windows PC or a Mac install [AltStore](https://altstore.io) (AltServer) or [Sideloadly](https://sideloadly.io),
   connect the iPhone and install `Teamsheep.ipa` with your Apple ID.
3. On the iPhone: Settings → General → VPN & Device Management → trust your Apple ID, and turn on Developer Mode if asked.
4. Open Teamsheep, enter the server address and a nickname, and connect. Allow the microphone.
5. To share the screen: tap **Share my screen**, choose **Teamsheep Screen**, tap **Start Broadcast**.

The app has two parts (the app and its screen-sharing extension), so it uses two of a free Apple ID's weekly app IDs.

## Building

`TSProto/` is a Swift package (protocol, no UI): `swift test`. `App/` is the iPhone app: `xcodegen generate` in `App/`,
then open `Teamsheep.xcodeproj`. GitHub Actions does both on every push.

## License

[GNU General Public License v3.0](LICENSE), the same as PocketTS. Any version of Teamsheep you share has to come with
its source code under the same license.

The PocketTS name and icon belong to its author, so Teamsheep uses its own. Teamsheep isn't affiliated with or
endorsed by PocketTS's author or by TeamSpeak Systems GmbH. TeamSpeak is their trademark.
