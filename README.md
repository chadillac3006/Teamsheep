# Teamsheep

An unofficial TeamSpeak 6 client for iPhone, with voice, chat and screen sharing (watching and sharing).

Teamsheep is an iOS port of [PocketTS](https://github.com/KorppuJauho/pocketts), an unofficial TeamSpeak client for
Android by KorppuJauho. The protocol layer and the app's behaviour follow PocketTS; the code is rewritten in Swift.

On Android? Get [Teamsheep for Android](https://github.com/chadillac3006/pocketts): everything PocketTS has, plus what this
iPhone app added. It has its own name and icon and installs beside PocketTS.

**Status:** test builds. **Its makers haven't run it on a real iPhone yet.** Some 340 automated tests run on every change, in an iPhone
simulator and, for the connection itself, against a real TeamSpeak 6 server. A simulator has no real microphone, camera or
phone calls, so expect bugs there first.

[**Screenshots**](#screenshots) · [**Choose your channel**](#choose-your-channel) · [**Features**](#features) · [**Install it**](#install-it-on-an-iphone) · [**Releases**](https://github.com/chadillac3006/Teamsheep/releases)

## Screenshots

A gaming community's evening: Nova flies cover while the rest of the squad fights on the ground, four of them stream, and
you watch from your phone. Taken in the iPhone 16 simulator. The server, the people and the game are made up. Tap a picture to
see it larger.

**Nova's stream, from the cockpit**

<img src="docs/screenshots/fullscreen.png" width="820" alt="Nova's stream over the whole screen: a spaceship's cockpit, firing at a bunker to cover the squad below">

**Sam's stream of the same moment, from the ground**

<img src="docs/screenshots/fullscreen-ground.png" width="820" alt="Sam's stream over the whole screen: the squad in front of the bunker, and Nova's ship firing from above">

| The squad, four of them live | Watching the pilot | Watching the ground team | Chat |
|:---:|:---:|:---:|:---:|
| <img src="docs/screenshots/server.png" width="200" alt="A gaming community's channels: seven people in one of them, four with a Watch button, two talking, and a pin on the channel to join when connecting"> | <img src="docs/screenshots/stream.png" width="200" alt="The pilot's stream playing above the channels, with its volume"> | <img src="docs/screenshots/stream-ground.png" width="200" alt="The stream from the ground playing above the channels"> | <img src="docs/screenshots/chat.png" width="200" alt="The channel's chat with a picture in it"> |

| Going live | You are live | One person | Connecting |
|:---:|:---:|:---:|:---:|
| <img src="docs/screenshots/golive.png" width="200" alt="Choices before going live: resolution, frame rate, bitrate, viewer limit, phone sound"> | <img src="docs/screenshots/sharing.png" width="200" alt="The screen is being shared, four are watching"> | <img src="docs/screenshots/person.png" width="200" alt="A person's volume, poke, whisper, chat, watch and connection"> | <img src="docs/screenshots/connect.png" width="200" alt="Favourites in folders and the fields to connect"> |

| Your own background | Light theme | Settings | What's new, and looking for updates |
|:---:|:---:|:---:|:---:|
| <img src="docs/screenshots/picture.png" width="200" alt="The channels over a background picture"> | <img src="docs/screenshots/light.png" width="200" alt="The channels in the light theme"> | <img src="docs/screenshots/settings.png" width="200" alt="Microphone settings: noise removal, voice activation, push-to-talk"> | <img src="docs/screenshots/whats-new.png" width="200" alt="What's new in this version, with a button that checks for updates now"> |

On the lock screen:

<img src="docs/screenshots/lockscreen.png" width="320" alt="The lock screen card with microphone, sound and disconnect buttons">

## Choose your channel

A server puts everyone into its default channel first. Choose another one, and you come straight into that channel each time you
connect.

| 1. Hold the channel | 2. A pin marks it | Your favourite shows it | Or always the last one |
|:---:|:---:|:---:|:---:|
| <img src="docs/screenshots/start-channel.png" width="200" alt="Holding the channel Frozen Gate opens a menu, with Join here when connecting"> | <img src="docs/screenshots/server.png" width="200" alt="The channel list: a pin beside Frozen Gate, the channel chosen"> | <img src="docs/screenshots/start-favourite.png" width="200" alt="Edit favourite: Channel to join is Frozen Gate"> | <img src="docs/screenshots/last-channel.png" width="200" alt="Settings, General: Go back to your last channel is on"> |

1. Connect to the server, then press and hold the channel you want.
2. Tap **Join here when connecting**. A pin marks the channel in the list.
3. Next time you connect, you come straight into it. To take it back, hold it again and tap **Don't join here when connecting**.

- **Favourites:** the channel is saved with your favourite for that server, under *Channel to join*. You can type a name
  there as well.
- **A channel with a password:** tick **Remember the password** once when you join it. Otherwise the app asks each time.
- **Renamed or moved,** the channel is found again. If it was deleted, the app says so and you are in the server's default channel.
- **Always back to your last channel:** turn on *Settings* → *General* → *Go back to your last channel*. A channel you chose comes
  first.

## Features

**Voice**
- Voice activation, push-to-talk or an always open microphone
- Echo and noise removal by the phone, and AI noise removal (RNNoise) on top if you want it
- A volume for each person, one for everybody, and one for your microphone
- Whisper to people or to a whole channel
- Loudspeaker, earpiece, headphones or Bluetooth, beside the sound of games and videos
- Keeps running in the background, and reconnects by itself when the network drops or changes

**Streams**
- Watch screens and cameras: above the channels, in full screen with zoom, as a small picture, or in a floating window over other apps
- A stream's own sound and volume
- Share your screen with the phone's sound, from any app
- Share your camera: front, back or both at once, with zoom, focus, flashlight and ring light
- Choose resolution (480p to 1440p), frame rate (5 to 60), bitrate and how many may watch

**Chat**
- Channel chat and private chat, pokes, and notifications for them
- Send and save pictures, up to ten at once, or take a photo
- Chat history kept encrypted on the phone
- A browser for the channels' files

**Servers**
- Favourites in folders, each with its own channel, nickname and identity
- [Choose the channel you connect to](#choose-your-channel), or always go back to your last one
- TeamSpeak invite links, server nicknames and the community servers
- Several identities, with import, export and security level
- For those the server lets: create, edit and move channels, groups, move, kick and ban

**On the iPhone**
- A card on the lock screen and in the Dynamic Island: microphone, sound, disconnect (iOS 17 or later)
- Buttons for Control Center and the Action button (iOS 18 or later)
- Mutes itself and pauses streams during a phone call
- Dark and light theme, text size, background picture, four places for the buttons, sound packs
- 15 languages. No account, no ads, no tracking

Everything PocketTS 1.11 does that an iPhone allows is in. What is missing, and why, is in [PARITY.md](PARITY.md).

## Install it on an iPhone

For iOS 15 or later, with a free Apple ID. There is no App Store version: a small installer signs the app with your own Apple ID.
**Choose one of these three.** All of them need a computer at least once: a Windows PC or a Mac (for SideStore also Linux).

| | Computer needed | Every 7 days | Choose it when |
|---|---|---|---|
| **[1. SideStore](#1-sidestore)** | only for the first install (Linux works too) | refresh on the iPhone, or let it do it by itself | you only have the iPhone and can borrow a computer once |
| **[2. AltStore Classic](#2-altstore-classic)** | for the first install; from iOS 17.4 not after that | refreshes by itself | you have a computer at home, or iOS 17.4 or later |
| **[3. Sideloadly](#3-sideloadly)** | for the install and each refresh | by itself while the computer is on, or install again | you want the fewest steps today |

**Good to know first**
- **7 days:** an app signed with a free Apple ID stops opening after 7 days unless it is refreshed. Nothing is lost: refresh it and it opens again.
- **3 apps:** a free Apple ID can have three such apps on the iPhone at once. SideStore or AltStore is one, Teamsheep another.
- **Keep the app extensions** if the installer asks. They are the screen sharing and the lock screen card. Without them the rest works.
- The Apple ID is typed into the installer, not into Teamsheep. If you'd rather not use your own, make a second free one for this.

### 1. SideStore

*Once, at the computer:*
1. On the iPhone, set a passcode if there is none and join Wi-Fi.
2. On the computer, install what [SideStore's list](https://docs.sidestore.io/docs/installation/prerequisites) names: **iloader**, and on Windows also **iTunes**.
3. Connect the iPhone with a cable, unlock it and tap **Trust**.
4. Open iloader, sign in with your Apple ID, select the iPhone and choose **Install SideStore (Stable)**.

*On the iPhone:*

5. [Trust the app and turn on Developer Mode](#trust-and-developer-mode).
6. Set up the small VPN app that [SideStore's guide](https://docs.sidestore.io/docs/installation/install) names, turn it on and open SideStore. The VPN lets
   the iPhone install apps by itself. It has to be on whenever you install or refresh, on Wi-Fi.
7. Sign in to SideStore with the same Apple ID. Under **My Apps**, tap **7 DAYS** beside SideStore once to see that refreshing works.
8. Under **Sources**, tap **+** and add this address:
   ```
   https://raw.githubusercontent.com/chadillac3006/Teamsheep/source/apps.json
   ```
9. Open Teamsheep there and install it. Choose **Keep App Extensions** if it asks.

- **Each week:** turn the VPN on, open SideStore, **My Apps**, **Refresh All**.
- **Updates:** new builds show up in SideStore. Install them over the old one.

### 2. AltStore Classic

*Once, at the computer:*
1. Install **AltServer** from [altstore.io](https://altstore.io) (AltStore *Classic*; *AltStore PAL* is another app). On Windows, install iTunes from the Microsoft
   Store first. Their guides: [Windows](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows), [Mac](https://faq.altstore.io/altstore-classic/how-to-install-altstore-macos).
2. Start AltServer (on Windows with *Run as administrator*). Its icon appears beside the clock, on a Mac in the menu bar.
3. Connect the iPhone with a cable, unlock it and tap **Trust**. Turn on syncing over Wi-Fi for it, in iTunes or in Finder.
4. Click the AltServer icon, choose **Install AltStore** and the iPhone, and enter your Apple ID.

*On the iPhone:*

5. [Trust the app and turn on Developer Mode](#trust-and-developer-mode).
6. **iOS 17.4 or later:** open AltStore, *Settings*, **Set up Remote AltServer**. From then on AltStore works without the computer.
   **On an older iOS:** AltServer has to run on a computer in the same Wi-Fi whenever AltStore installs or refreshes something.
7. Under **Sources**, tap **+** and add this address:
   ```
   https://raw.githubusercontent.com/chadillac3006/Teamsheep/source/apps.json
   ```
8. Open Teamsheep there and install it. Choose **Keep App Extensions** if it asks.

- **Each week:** AltStore refreshes by itself (*Settings*, *Background Refresh*). To be sure, open **My Apps**, **Refresh All**.
- **Updates:** new builds show up in AltStore. Install them over the old one.

### 3. Sideloadly

1. On the computer, install **[Sideloadly](https://sideloadly.io)**. On Windows it needs iTunes and iCloud **from Apple's website**, not from the Microsoft Store;
   the links are on Sideloadly's page.
2. Download **Teamsheep.ipa** from the [newest release](https://github.com/chadillac3006/Teamsheep/releases).
3. Connect the iPhone with a cable, unlock it and tap **Trust**.
4. Drag `Teamsheep.ipa` into Sideloadly, enter your Apple ID and press **Start**. In the advanced options, leave everything that removes
   app extensions off.
5. On the iPhone, [trust the app and turn on Developer Mode](#trust-and-developer-mode).

- **Each week:** Sideloadly can refresh it by itself while the computer is on and sees the iPhone. Otherwise do steps 3 and 4 again.
- **Updates:** download the newer `Teamsheep.ipa` and do steps 3 and 4 again, over the old one.

### Trust and Developer Mode

Needed once, after the first install with any of the three:
1. **Trust:** iPhone *Settings* → *General* → *VPN & Device Management* → your Apple ID → **Trust**.
2. **Developer Mode** (iOS 16 or later): *Settings* → *Privacy & Security* → at the very bottom **Developer Mode** → on. The iPhone restarts and asks
   once more. The switch is only there after an app has been installed this way.

### The first start

1. Open Teamsheep, type a nickname and the server's address, and tap **Connect**. To come into another channel than the server's default one from
   then on, [choose it](#choose-your-channel).
2. **Allow the microphone**, or nobody hears you, and **the local network**, or streams from people on the same Wi-Fi may not arrive. A no can be
   changed in iPhone *Settings* → *Apps* → *Teamsheep*.
3. **To share the screen,** tap the button with the two rectangles, then **Go live**, then **Start Broadcast** in iOS's own window (*Teamsheep Screen* is
   chosen there). Now open what you want to show. The red mark at the top of the screen ends it. The camera has its own button.

### Updates

Teamsheep tells you when there is a newer version: each time you open it, it asks GitHub, and a window says which version is out. **Download** opens its
page; install the new `Teamsheep.ipa` the same way as the first one. To look yourself, press **Check for updates now** in
*Settings* → *General*, or in *What's new* there. To be left alone, turn off *Settings* → *General* → *Check for updates*.

**Don't delete the app to update it.** Installed over the old one, it keeps your identity, servers and settings.

### If something doesn't work

| When | Do this |
|---|---|
| "Unable to verify", or the app won't open | The 7 days are over (refresh it), or it isn't trusted yet (see *Trust and Developer Mode*) |
| There is no Developer Mode switch | It appears after the first app was installed this way; restart the iPhone if it doesn't |
| SideStore can't install or refresh | Turn its VPN on and use Wi-Fi |
| AltStore says it can't find AltServer | Same Wi-Fi as the computer and AltServer running, or set up Remote AltServer |
| The installer says there are too many apps | Three at once with a free Apple ID: remove or deactivate one |
| Screen sharing says a part was left out | Install again and keep the app extensions |
| Others hear themselves | *Settings* → *Playback* → *Phone call*, or use headphones |
| Something else | *Settings* → *Advanced* → *Debug log*, and send it with what you did. It leaves out server addresses, names and messages |

## For developers

**Making a new release (maintainers):** run the *release* workflow in the Actions tab with a tag such as `v0.1.0-test2`,
or push a tag starting with `v`. It builds the app and publishes the `.ipa` as a pre-release.

### Building

`TSProto/` is a Swift package (protocol, no UI): `swift test`. `App/` is the iPhone app: run `scripts/fetch-rnnoise.sh`
once (it downloads RNNoise for the AI noise removal and checks its SHA-256), then `xcodegen generate` in `App/` and open
`Teamsheep.xcodeproj`. GitHub Actions does all of it on every push. Third-party licences: [THIRD-PARTY.md](THIRD-PARTY.md).

## License

[GNU General Public License v3.0](LICENSE), the same as PocketTS. Any version of Teamsheep you share has to come with
its source code under the same license.

The PocketTS name and icon belong to its author, so Teamsheep uses its own. Teamsheep isn't affiliated with or
endorsed by PocketTS's author or by TeamSpeak Systems GmbH. TeamSpeak is their trademark.
