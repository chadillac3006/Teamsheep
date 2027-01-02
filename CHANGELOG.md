# Teamsheep changelog

Newest first. Each release on GitHub shows its own section here, with the commit it was built from, so a problem
found in one build can be matched to the change that came with it. "Device-only" means it can't be checked without
a real iPhone and has not been.

## v0.3.0-test60
- New: choose the channel you connect to. Press and hold a channel and tap "Join here when connecting". From then on you come straight into that channel, not into the server's default one. A pin in the list marks it, and the same menu takes it back. The favourite shows it under "Channel to join", where you can still type a name.
- New: it finds the channel again after it was renamed or moved. When it's gone, the app says so and you're in the server's default channel. Before, a favourite's channel that wasn't there was passed over without a word.
- New: Settings, General, "Go back to your last channel" takes you to where you were last on each server. It's off unless you turn it on. A channel you chose comes first.
- Changed: a favourite's channel, and a link's, is joined at once. Before, you were in the server's default channel for a moment, and the people there saw and heard you come and go.

## v0.3.0-test59
- New: "Check for updates now" asks GitHub at once whether a newer version is out. The button is in the What's new window (Settings, General, About) and under "Check for updates" in Settings, General. It says so when you have the newest version, or when GitHub doesn't answer. It works with the check at each opening turned off too, and tells you again about a version you said "Not now" to.
- New: the debug log says what GitHub answered when the app asks for a newer version.
- Changed: "Delete this channel?" is iOS's newer kind of question. On a busy test Mac the older one twice closed before it was answered; why isn't known, and the newer one hasn't done it.

## v0.3.0-test58
- New: the app tells you about an update when you open it. A window says which version is out and which one you have; "Download" opens its page on GitHub. It comes on whatever screen the app opens, also when a favourite connects by itself. "Not now" closes it until the next time you open the app; "Not now" on the connect screen's card means this version isn't mentioned again.
- Changed: the app asks GitHub each time it opens (not more than once in ten minutes), and when you come back to it after six hours or more. Before, once a day. Nothing about you is sent. It can be turned off as before: Settings, General, Check for updates.
- Fixed: going from one network to another (mobile data to Wi-Fi, or back) could cut you off for up to ten seconds, and leaving a server in that moment wasn't heard, so the others kept seeing you there. A TeamSpeak 6 server follows a phone to a new address only once in ten seconds. Now the old network is used until the server answers over the new one. Measured against a real server: two changes within three seconds, and no gap.

## v0.3.0-test57
- Checked: notifications of private messages come on iOS 27 as well, and a tap on one opens the chat. The notes of test56 left that open. It wasn't the app: the test's own server had stood still, so the message arrived too late.
- Changed: a notification also comes while the app switcher or Control Center covers the app. Before, only when the app was fully in the background.
- New: the debug log says when the app leaves the screen and comes back, and what iOS does with a notification. Nothing of what was written.
- New: Settings, General, About shows what is new in the version you have, the licence, and the way to the source code. PocketTS is getting the same.

## v0.3.0-test56
The finished app was used from front to back the way a person would use it: installed on a simulated iPhone, opened for the first time, and taken through its features against a real TeamSpeak 6 server with a second person on it. Then a long evening of streams, shares, chats and reconnects, with an eye on the memory. This is what it found.

Streams
- Fixed: a stream could stay black though it was connected, for you or for those who watch you. It happened with plain pictures (a dark screen, a page of one colour): Apple's encoder cuts them into many small parts, and WebRTC throws a packet with ten or more of them away. Teamsheep now spreads such a picture over more packets.
- New: while nothing is to be seen yet, a stream says "Connected, waiting for the picture…". If none comes, the app starts the stream over by itself, with another video format.
- Fixed: "Sharing stopped" and "The share couldn't start." stayed on the screen for good. They go after ten seconds.
- New: the debug log says what a stream's connection is doing. Figures only, no names.

Connection
- Changed: when the phone goes from Wi-Fi to mobile data or back, the connection goes on over the new network. Before, it was taken down and made anew.
- Changed: a server that says nothing for up to 24 seconds no longer costs you the connection. After a few seconds the app shows "Connection lost." and carries on when the server is heard again.
- Changed: after a lost connection the app asks at a pace a TeamSpeak 6 server accepts. Before, it could ask so often that the server's flood protection locked it out for a while.
- New: a reconnect takes you back into the channel you were in, and you get your name back when the server had called you "Robin1" because it still had the old you.
- New: when a server wants a higher identity level than yours, the connect screen offers to raise it.
- Fixed: closing the app by swiping it away didn't tell the server, so the others kept seeing you there. Now it says goodbye.
- Fixed: a little memory was lost with each connection.

Channels and chat
- Fixed: people in other channels could be missing from the list on servers that don't show them unasked.
- Fixed: a message sent while the connection was down was lost. It stays in the field now until it can be sent.
- Fixed: a whisper list could reach the wrong person after a reconnect.
- Fixed: on iOS 27 a private chat could look empty when it was opened after a long channel chat.
- Changed: the chat follows the newest line only while you are at the end, so reading back isn't disturbed. Pulling down closes the keyboard.
- Changed: notices go away by themselves, and good news isn't shown in red.

Elsewhere
- Fixed: a settings tab opened as far down as the last one had been scrolled.
- Changed: a picture among the files opens as in the chat: it can be zoomed, and has a button to close it.
- Changed: the window about a person has a button to close it, and the words on its buttons shrink instead of breaking apart.
- Tested on a simulated iPhone 16 with iOS 26.5, 27.2 and 18.5: every step of the walk works on each, with one question open. On iOS 27.2 the test saw no notification of a private message while another app was in front (on 26.5 and 18.5 it did). It was the test's server, see test57. The debug log now says what iOS does with a notification.
- Device-only: the real microphone and camera, calls, headphones, and iOS's own screen recording window, which the simulator doesn't have (its part was played by the test).

## v0.3.0-test55
- The README has pictures of the app, a list of its features, and a guide of its own for each of the three ways to install it: SideStore, AltStore Classic and Sideloadly. AltStore Classic now needs a computer only for the first install on iOS 17.4 or later.
- The app's page in SideStore and AltStore shows pictures of it too.
- The card on the lock screen makes "Sharing your screen" a little smaller instead of cutting it off in languages where it is longer.
- The app itself is otherwise the same as v0.3.0-test54.

## v0.3.0-test54
- Fixed: the app could be ended by iOS while its audio was being set up again. That happens when iOS's audio service doesn't answer in time, and Teamsheep gave it more to do than needed. It was seen in a slow simulator, with a crash report, and would be rare on a phone. Now a connection you cancel at once starts no audio, and changing how voices play keeps the audio running unless the echo removal has to be switched on or off.
- Tested in CI: connecting and leaving ten times in a row, and changing the way voices play.

## v0.3.0-test53
The whole app read through once more for what only happens on a real iPhone. Nobody reported these faults: they were found by reading the code and acting them out in a simulator. "Fixed" means the cause is gone, not that anyone saw it on a phone.

Installing
- New: a source for SideStore and AltStore, so new builds can be installed and updated on the iPhone itself. The address is in the README, with a new install guide. SideStore needs a computer only once.
- Fixed: SideStore, AltStore and Sideloadly rename the app's parts when they install it, and the screen sharing window looked for the old name. It may not have offered "Teamsheep Screen" at all.
- New: when the installer left the screen sharing part out, the app says so.
- Fixed: the app never said why it wants the local network, so iOS could refuse streams from people on the same Wi-Fi. iOS's questions for permission are in all 15 languages now.
- Changed: the version ends in the build's number (0.3.54), so installers can tell builds apart.

Voice
- Fixed: a voice arriving during a phone call, or while headphones were connecting, could crash the app.
- Fixed: a game or video starting to play sound could take the audio from Teamsheep. The voices would stop, and iOS could then put the app to sleep, along with a screen being shared. Other apps' sound now plays beside the call. (Not with "Headset button is push-to-talk" on: iOS gives that button only to an app that has the audio to itself.)
- Fixed: after a lost connection the app turned its audio off, so with another app in front iOS could put it to sleep before it had connected again.
- Changed: voices play like a phone call from the start, as in PocketTS, so the others don't hear themselves out of your loudspeaker. "Phone call" now really removes the echo, which it only claimed before. Settings, Playback, Media is as before.
- Fixed: connecting and leaving could freeze the screen for a moment while iOS switched the audio on or off, and for good if headphones connected at that very moment.
- Fixed: when the microphone wasn't there for a moment (headphones coming or going), it stayed off for the rest of the connection. And connecting during a phone call left the app without sound for good. Both are tried again now until they work.
- Fixed: after the network stood still, everyone could be seconds behind until they stopped talking. Now the app catches up.
- Fixed: the start of a sentence could be choppy.
- Fixed: volumes above 100 % may have had no effect. A person who came back after a reconnect could get somebody else's volume.
- Fixed: a stream or your microphone could stay paused when the connection was lost during a phone call.

Screen, camera and streams
- Fixed: stopping a share in the app could kill the recording part instead of ending it with a message. Picture and sound could also get mixed up on their way to the app.
- Changed: the recording part keeps less in memory (iOS ends it at about 50 MB). It sends 30 pictures a second instead of 20 to 24, at 720 lines across instead of about 590.
- Fixed: someone who started watching while nothing moved on your screen saw nothing until something did.
- New: when the iPhone's video encoder stops giving pictures, the share goes on with one of the app's own.
- Fixed: iOS's recording window was opened while the app's own was still closing, which can make it not appear.
- Fixed: the 0.5x lens was never offered.
- Fixed: 60 pictures a second from the camera gave 30.
- Fixed: both cameras at once would have gone black in the floating window.
- Fixed: a stream in VP8, VP9 or AV1 was black in the floating window.

Other
- Fixed: a server whose name has an IPv6 address but only an open IPv4 port couldn't be reached from networks that prefer IPv6, as mobile data often does. The app tries the server's next address now.
- Fixed: sending several photos at once could take more memory than iOS allows, and end the app.
- Fixed: if the iPhone's Keychain couldn't be read for a moment, your identity was replaced by a new one and servers no longer knew you.
- Fixed: the lock screen card could show the state before last.
- Fixed: a few texts in the settings were English in every language.
- Tested in CI: acted out as far as a simulator can, and the whole test set as the optimised app that is installed, with Apple's memory and thread checkers, and on an iPhone 16 with iOS 18.5 besides iOS 26.5. A real phone call, real headphones and a real broadcast are device-only.

## v0.3.0-test52
- Fixed: working out a connection's encryption keys was far slower than it had to be. In the unoptimised builds the tests use it took 9 to 12 seconds, and past 10 the app took its own pause for a silent server and hung up. This, and nothing about the server or the network, is what made the tests against a real server fail now and then since test47; what test50 says about it below was a wrong guess. The builds you install are optimised, so there it was a delay at most.
- Changed: the keys are worked out in a quicker way. The same builds take under a second for it now.
- Changed: time in which the app itself was too busy to look no longer counts as silence from the server, on a slow or hot phone too.
- Fixed: a server or group icon in SVG form could stay missing when the phone was too busy to draw it at once. It is tried a second time now.
- New: the debug log says how far a connection try got. Only the kinds of packets and the time are noted, nothing the server said.
- Tested in CI: the new arithmetic against the old, a client that is busy for longer than a server may be silent, and the time the keys take.

## v0.3.0-test51
- Fixed: on a slow network, or while the phone was busy, connecting could fail with "Connection lost" although the server was there. When the server's puzzle came twice, the app answered with two different random numbers and made its keys from the wrong one, so the server could read nothing it sent. PocketTS works the same way here, so it may have this too.
- Fixed: a late packet from the start of the handshake could end a working connection half a minute later.
- Tested in CI: against a stand-in server that sends the puzzle twice and once more at the end. The same test fails without the fix.

## v0.3.0-test50
- Fixed: a network change in the middle of connecting (Wi-Fi waking up, or changing to mobile data) ended the first try with an error, and you had to tap Connect again. Only connections that had been up were tried again. Now the app tries twice more by itself, a second apart, before it says anything. The same goes for a server name that couldn't be looked up at once.
- A server that doesn't answer, or that refuses you, is still told right away.
- This may be what made one of the tests against a real server fail once with test47. It hasn't been seen again, so that isn't certain.
- Fixed: the "YOU" tag next to your name was English in every language.
- Tested in CI: cutting the first tries short, and cancelling in between.

## v0.3.0-test49
- New: while you're connected, a card on the lock screen and in the Dynamic Island shows the server and the channel, with buttons for the microphone, the sound and disconnecting (iOS 17 and later). Settings, General, "Show on the lock screen" turns it off.
- New: the same three actions are in the Shortcuts app. An iPhone with an Action button (iPhone 15 Pro, 16 and later) can use one: Settings, Action Button, Shortcut, Teamsheep, Microphone. In push-to-talk mode one press starts talking and the next one stops. This is as near as an iPhone gets to PocketTS's hardware talk button.
- New: buttons for the microphone and the sound for Control Center (iOS 18 and later).
- The app has a third part for this, so it uses three of a free Apple ID's ten weekly app IDs. If the installer asks about extensions, keep them.
- Tested in CI: what the card says, and that each button does its work. Device-only: the lock screen, the Dynamic Island and the Action button themselves.

## v0.3.0-test48
- New: everything Teamsheep shows is translated into the 14 languages, about 500 texts in each. Before, 190 texts were still English, among them who joined and left in the chat, why a connection ended, and what the sharing row says.
- Most of the translations are PocketTS's, made by people. 110 texts that only Teamsheep has were translated by an AI and not checked by native speakers; Settings, UI, Language says so.
- Changed: many texts read as they do in PocketTS now. In Identities, "Copy" is called "Export" and the identity in use has a star.
- Tested in CI: every text has a translation, messages with names or numbers in them, and the chat's lines in every language.

## v0.3.0-test47
- Tested in CI, really turning the simulator's screen: a wide stream on the full screen turns it sideways, a tall one upright, and leaving turns it back (new in test45). The app itself is as in test46.
- The README says what the app does now; it still described one of the first builds.

## v0.3.0-test46
- New: private messages and pokes come as notifications while the app isn't on screen. Tapping a message opens its chat. iOS asks once whether Teamsheep may show them. They are made on the phone; nothing goes through a push service.
- Fixed: a second poke replaced the first before you had read it. Up to five stay until you dismiss them.
- Fixed: pictures from an iPhone kept a colour profile that the TeamSpeak 6 app can't show for profile pictures. They are saved in plain colours now.
- Changed: tapping a channel with a password tries without one first, for people who may skip channel passwords (admins). It is asked for only when the server refuses, as in the TeamSpeak app.
- Tested in CI: when a notification is made and what opens, several pokes, colour profiles, and joining with and without a password. Device-only: the notifications themselves.

## v0.3.0-test45
- New: a stream on the full screen turns the way its picture is (wide: sideways, tall: upright), also when the phone's orientation is locked, and turns back when you leave it.
- New: pull the handle under a stream up past the top and it becomes a small picture over the app. Drag it anywhere; a tap brings the box back.
- New: pinch the camera's preview to zoom and tap it twice for 1×. A tap to focus shows a ring. A button makes the preview bigger.
- Fixed: after a tap to focus, the camera stayed focused on that distance for the rest of the stream. It follows the scene again after 5 seconds, as in PocketTS.
- Changed: up to ten pictures at once in the chat (five before).
- Tested in CI: which way a picture turns the screen, and that the small picture stays on it. Device-only: the turning itself, and the camera.

## v0.3.0-test44
A stream's sound, done again from the ground up:
- Changed: the sound of a stream you watch is played by the same part of the app as the voices. Before, WebRTC opened a second audio unit of its own next to it. Two of those in one app fight over the microphone and the speaker on an iPhone, and echo cancellation didn't know about the stream's sound.
- New: a volume slider for the stream, in its box and on the full screen. It is separate from the voices' volume, and turning voices off leaves the stream on, as in PocketTS.
- Changed: a stream starts with its sound on. It started silent before, and you had to find the button.
- Tested in CI: a tone shared by one side is really heard at the other, through two real connections and the app's own sound engine; its volume; and voices off with the stream on. Device-only: the speaker, headphones and Bluetooth.

## v0.3.0-test43
- New: a camera you share goes on while you use other apps, in a small floating window that opens by itself when you leave Teamsheep, as a video call does. iOS allows this from iOS 18. On older ones, and when you close the window, the stream is paused until you come back (test42).
- The share sheet says which of the two your iPhone does.
- Device-only: the simulator has neither a camera nor floating windows. Tested in CI: that the pictures are drawn upright, and the app's permission to run as a calling app.

## v0.3.0-test42
Found by comparing sharing with PocketTS line by line:
- New: your share pauses the way TeamSpeak's own pause works, so viewers see "Paused" and not a frozen picture. It pauses during a phone call (Settings, "Pause streams during calls"), and while iOS has taken the camera away: when you leave the app, in a call, or when another app uses it. It goes on by itself afterwards. A camera that doesn't come back ends the share with a message.
- Fixed: after a streamer paused and went on, the picture you watched kept saying "Connecting…".
- Fixed: the row under the buttons said "You're sharing your screen" for a camera too, and never showed how many people were watching.
- Fixed: the chosen quality only applied to the first screen share after opening the app; later ones were sent at full size. A camera shared after a screen could be sent smaller than chosen.
- Tested in CI: pausing and going on between two real connections, and the size of a second share. Device-only: iOS taking the camera away, and phone calls.

## v0.3.0-test41
- New: share both cameras at once (Share camera, "Both"), on iPhones that can: the back camera fills the picture and the front one is small in the corner. The button that switches cameras swaps them. It runs at up to 30 pictures a second, held upright, without the flashlight, zoom and focus controls.
- Tested in CI: how the two pictures are put together. Device-only: the cameras themselves; the simulator has none.

## v0.3.0-test40
- New: fifteen languages: English, Finnish, German, Spanish, French, Italian, Portuguese (Brazil), Polish, Turkish, Simplified Chinese, Russian, Ukrainian, Czech, Arabic and Persian. Teamsheep follows the phone's language, or the one chosen in Settings, UI, Language. Arabic and Persian are mirrored, right to left.
- The translations are PocketTS's own, about 300 texts. What only Teamsheep has (explanations about the iPhone, mostly) is still in English in every language, and so are some messages about errors.
- Changed: many English texts now read as they do in PocketTS, so they could be translated.
- Tested in CI: every language loads, no translation lost the place for a name or a number, and pictures of the German and Arabic screens. The translations were made for PocketTS with AI help; most haven't been checked by a native speaker.

## v0.3.0-test39
- Fixed: other people can now see your ping, packet loss and traffic in their TeamSpeak app. test28 said they could, but it listened for the wrong message, so the server never got an answer and they saw zeros. It now answers as PocketTS does, with the same figures in the same order.
- Fixed: packet loss in another person's Connection card. It looked for a field servers don't send for people, so the line stayed empty.
- Fixed: a TeamSpeak link opened while the connect screen was showing did nothing.
- New: TeamSpeak invites. Paste a tmspk.gg link into the address field and the server is looked up from TeamSpeak's invite service, with the channel the invite is for. teamspeak:// links open the app too. A link can name a channel to join, and a privilege key, which is only used if you switch it on.
- New: move a channel (admin functions on, hold a channel, "Move the channel"): choose the place, below another channel or inside it.
- New: a ring light while you share the front camera: a bright white frame round the screen lights your face.
- New: SVG icons on servers are drawn.
- Tested in CI: the figures and their order, loss from missing packets, links and invites, where a channel can go, and drawing an SVG. Device-only: another person's TeamSpeak app showing your figures, a real invite, the ring light.

## v0.3.0-test38
- New: choose which part of a photo becomes the background: pinch and drag it in a frame shaped like the screen.
- New: take a photo for the chat with the camera, besides choosing pictures (not while you share the camera).
- New: the button on your headphones as push-to-talk (Settings, General, push-to-talk mode only): press to talk, press again to stop, also with the screen off.
- New: the server's banner in its info window (tap the server's name). Only over https; tapping it opens its link.
- New: a favourite can have its own file transfer port, for servers whose pictures and avatars don't load.
- Tested in CI: cutting the picture, when the headset button is taken, banners, the port. Device-only: the camera and a real headset. Some Bluetooth headsets keep their button to themselves in "Phone call" mode.

## v0.3.0-test37
- New: chat history. Channel and private chats are kept on the phone and shown again the next time you connect to that server: the last 90 days, at most 300 lines a conversation. They are encrypted with a key in the phone's Keychain and left out of backups. Settings, General: clear it, or turn it off.
- New: favourites can have a name of their own and a nickname for that server, and one can connect by itself when the app opens (Connect screen, pencil, then the pencil on a favourite).
- New: Teamsheep tells you when a newer version is out, with a button to its download page. It asks GitHub at most once a day and sends nothing about you. Settings, General, "Check for updates" turns it off.
- Settings now also shows the release's name, such as v0.3.0-test37.
- Tested in CI: the history is encrypted, trimmed, read back and cleared; which version counts as newer; favourites. Device-only: the Keychain on a sideloaded install.

## v0.3.0-test36
- New: sound packs (Settings, Playback, Sound pack): import a TeamSpeak 3, 5 or 6 sound pack as a folder or a .zip, and its sounds play in place of the tones. At most 20 MB, and 5 MB a file. The files stay on the phone; Teamsheep comes with none and downloads none.
- New: 14 more events that only sound with a pack, as in PocketTS: someone whispers to you, away on and off, talk power and groups given or taken, something you aren't allowed to do, and channels created, changed, moved or deleted. Each has its own switch.
- iPhones can't play every kind of .ogg file. Sounds the phone can't play are left out when a pack is imported.
- Tested in CI: reading both kinds of pack, folders and zips, damaged and oversized files, and which sound each server message brings. Device-only: choosing a real pack in the Files window.

## v0.3.0-test35
- New: a layout for the phone held sideways: the microphone, sound and share buttons go into a column on the left, and a stream you watch sits beside the channels.
- New: places for the buttons (Settings, UI, Buttons): under the header, at the bottom, in the header in place of the app's name, or everything at the bottom. If you had "Buttons at the bottom" on, it stays.
- New: chat pictures opened on the whole screen can be zoomed, shared, and saved to Photos.
- New: lock which way up your camera picture is while you share it ("Turns" / "Turn locked").
- Fixed: the talk and whisper buttons let go by themselves if iOS takes your touch away or you turn the phone while holding them, so the microphone can't stay open by accident.
- Fixed: choosing Save Image for a picture from the file browser would have closed the app (iOS needs a text explaining why).
- Tested in CI: the old setting is kept, the camera lock, picture names, and pictures of the new layouts. Device-only: turning a real phone, saving to Photos.

## v0.3.0-test34
- New: a camera stream can carry your microphone ("Stream sound" when you share the camera, off at first). It goes quiet while you are muted and while you talk in the channel, so nobody hears you twice.
- New: your own relay (TURN server) for streams, in Settings, Advanced, Video connection, for networks where a stream won't connect directly. An address that can't be a relay is left out. The password is kept in the Keychain.
- New: whisper to a whole channel: hold a channel, "Whisper to channel".
- New: server info: tap the server's name for its users, channels, uptime, version, your ping and its welcome message.
- Changed: a stray tap on a spacer (a line or title in the channel list) no longer joins it. Settings, General, "Allow joining spacer channels" turns that back on for servers that use one as a channel.
- Tested in CI: when the microphone goes to the stream and when to the channel, that WebRTC takes the relay, the server info lines, channel whispering's list, and spacers. Device-only: the camera with sound, a stream through a real relay, and whispering to a channel on a real server.

## v0.3.0-test33
- New: PocketTS's own notification sounds in place of the beeps: low, soft tones. All 25 events PocketTS has a tone for are in, plus reconnected, private message and whisper on and off. The new ones: connection lost, kicked from the channel or the server, banned, someone moved you, message sent, and separate events for people who connect, disconnect, lose the connection, or are kicked or banned.
- New: each sound can be switched off by itself (Settings, Playback), with a button to hear it.
- Fixed: connecting to a busy channel can no longer play a "joined" sound for the people already there, and the "disconnected" sound isn't cut short when you leave.
- PocketTS's other 14 events only play with a sound pack; sound packs aren't in yet.
- Tested in CI: which sound each server message brings, that every tone is heard and doesn't clip, and the switches. Device-only: how they sound.

## v0.3.0-test32
- New: light theme (Settings, UI, Theme): Dark, Light, or Automatic, which follows the phone's dark mode. The app stays dark until you choose another. The colours are PocketTS's.
- New: size (Settings, UI, Size): text and rows at 85, 100, 115 or 125 per cent on every screen.
- New: background picture (Settings, UI): a picture from your phone behind the connect and server screens, kept on the phone. "Picture shows through" sets how much of it is seen through the boxes, 0 to 30 per cent. It fills the screen from its middle; choosing which part to show isn't in yet.
- Tested in CI: the colours in both themes read on their boxes (contrast of 4.5 to 1 or better), the settings are kept, old settings still load, and pictures of the screens in each look. Device-only: Automatic following a real phone's dark mode, and choosing a real photo.

## v0.3.0-test31
- Fixed: the app now knows its own version. Every build up to test30 said "Teamsheep 1.0 (build 1)" in Settings and in the debug log, whichever one was installed. From here on the build number there matches the one in the release's description.
- Fixed: opening and closing a stream. The stream screen didn't follow the stream itself, so it could open late, or stay after Close, until something else on the screen changed.
- New: streams play inside the app, above the channels, as in PocketTS, so you can read the chat and see who is talking while you watch. Drag the handle under the picture for its height (remembered). Buttons: stream sound, floating picture, full screen, stop.
- New: in full screen, pinch or double-tap to zoom in (up to 5 times), drag to move about, tap to hide the buttons. The microphone and talk buttons are there too; before, you couldn't use push-to-talk while watching.
- New: in "At your ear" mode the screen goes off while the phone is held to your ear, so a cheek can't press anything.
- Tested in CI: the version, the box's height, zooming in and out and turning the phone, when the screen may go off. Device-only: the gestures on a real stream and the ear sensor.

## v0.3.0-test30
- New: search in Settings: type a word (noise, bluetooth, identity, push to talk...) and the settings that match are listed with their tab; tap one to jump to that tab.
- Tested in CI: the search finds each setting by its title, by related words and by its tab's name. Device-only: how it feels on the phone.

## v0.3.0-test29
- New: four more sound notifications (17 of PocketTS's 39 now, switched on and off by category under Settings, Playback): reconnected after a dropped connection, you changed channel, whisper turned on, whisper turned off.
- Tested in CI: each makes a valid sound, and has its own title, tune and category. Device-only: how they sound through the phone's speaker.

## v0.3.0-test28
- New: connection details of other people: a person's sheet has a "Connection" card with what their phone reports (ping, packet loss, time connected, speeds and totals when the server gives them), asked for when the sheet opens, with a refresh button.
- New: when the server asks for your details, Teamsheep answers with your ping and packet loss, so others see yours.
- Correction (test39): the second point above never worked, and the tests of the commands were in a folder that isn't run. Both are put right in test39.
- Tested in CI: the card's lines. Device-only/unverified: what a TeamSpeak 6 server really sends back (the fields follow the TeamSpeak 3 protocol), so some lines may stay empty.

## v0.3.0-test27
- New: an identity for each server (Connect screen, pencil, then the pencil on a favourite, "Identity"): pick which of your identities connects to that server; "Active identity" keeps using whichever one is active. If the chosen identity is deleted the server falls back to the active one. Switching changes who the server thinks you are, so the note says so.
- Tested in CI: a server uses its own identity or falls back; the choice survives connecting again. Device-only: seeing it on a real server.

## v0.3.0-test26
- New: floating picture (Picture in Picture) for watching streams: the button at the top of the stream screen lifts the picture into a small window above other apps, and leaving Teamsheep while you watch does it by itself. The stream's sound carries on in the background. Streams that a phone decodes in software (some VP8 ones) don't show in the floating window; the usual H.264 ones do.
- Tested in CI: pictures become display samples and reach the layer. Device-only: the floating window itself, which iOS only gives to a real phone.

## v0.3.0-test25
- New: Community tab on the connect screen: TeamSpeak's own public servers (Worldwide, Europe East, EMEA, Asia-Pacific, Latin America, North America), listed as PocketTS lists them. Type a nickname on the Connect tab, then tap one to join. They are joined by TeamSpeak's server nicknames, so they need the nickname lookup to work on your network.
- Tested in CI: the list's entries parse as server addresses. Device-only: joining one (it needs the internet and the nickname service).

## v0.3.0-test24
- New: AI noise removal (Settings, Capture): RNNoise, the same trained noise remover PocketTS uses, cleans the microphone 10 ms at a time before it is sent, on top of the phone's own removal. Works at once. It is downloaded and checked against its SHA-256 when the app is built (not stored in this repository); its licence is in THIRD-PARTY.md and shown under About.
- Tested in CI: it removes steady hiss, leaves silence silent and part-pieces for the next call. Device-only: how it sounds on a real voice, and battery use.
- Building the app yourself now needs `scripts/fetch-rnnoise.sh` run once first (CI and the release build do it).

## v0.3.0-test23
- New: the line to the server in the channel list header: the round trip of the keep-alive ping in milliseconds and the share of recent pings (last 30 seconds) that went unanswered, green, amber or red. This is what your phone measures to the server; what other people see of your connection (the server's own report) is not in yet.
- Tested in CI: the text and colours of the display. Device-only: real values on a real network.

## v0.3.0-test22
- New: streams pause during calls (Settings, General, "Pause streams during calls", on by default): a stream you are watching stops showing and playing while a phone call has the audio, and carries on when it ends.
- New: privilege key (Settings, Advanced, while connected): paste a key from the server to become an administrator; the server says whether it worked.
- Tested in CI: the pause flag, the setting, the key command. Device-only: a real call interrupting a stream.

## v0.3.0-test21
- New: favourites in folders (Connect screen, pencil, then the pencil on a favourite): give it a folder name (favourites are listed under their folders) and a channel to join after connecting (its name, or "Parent/Child"), with that channel's password if it has one (kept in the Keychain). Up to 30 favourites are kept now (it was 6). Favourites you already had keep working as before.
- Tested in CI: old favourites load, folder and channel survive reconnecting, grouping, channel name and path matching. Device-only: joining the channel on a real server after connecting.

## v0.3.0-test20
- New: multiple identities (Settings, Advanced, Identities): make more than one, name them, choose which one connects (takes effect on the next connect), copy one out (it is your key: keep it private), import one exported by a TeamSpeak app, delete the ones you don't use. The identity you had before is the first one, kept as it was.
- New: raise the security level (same screen): some servers ask for a higher level. It is CPU work that doubles with each level, so "Raise level" aims two above the current one, shows progress and can be stopped; keep the app open meanwhile.
- Tested in CI: the identity list (old identity kept, add, switch, delete rules, import and export, rename). Device-only: how long raising takes on a phone, and the screen itself.

## v0.3.0-test19
- New: channel info (press and hold a channel, then "Channel info"): kind, sound quality, how many people of the limit, password, default channel, talk power, and the topic and description.
- New: server and channel groups (a person's sheet, with admin functions on, then "Groups…"): tick server groups to put them in or take them out, and pick their channel group in the channel they are in. Groups your powers don't reach are greyed out; the server has the last word.
- New: "New channel below" and "New sub-channel" in the press-and-hold menu of a channel (admin functions on). Press and hold no longer opens the edit window directly: it's "Edit the channel" in the same menu.
- Tested in CI: the group commands, the channel info lines. Device-only: the menu and sheets on a phone, and real servers' answers to group commands.

## v0.3.0-test18
- New: debug log (Settings, Advanced, Debug log): what the app did (connection steps, audio route changes, interruptions, shares, notices), with the build, iOS version and phone model on top. Servers, people, channels and messages are numbered or left out, addresses and links removed. It is also kept as the "Run before", so after a crash open the log again and share it with the Share button. Send this with any bug report.
- New: what you typed in a chat stays there while you look at another chat (the channel's and each private chat keep their own unsent text).
- New: ts3server:// links open Teamsheep and fill in the connect screen (address, port, nickname, password); you tap Connect.
- New: search (magnifier in the channel list header): channels by name, people by nickname.
- Tested in CI: draft switching, debug log privacy and run-before, link parsing, search. Device-only: opening a link from another app or Safari.

## v0.3.0-test17
- New: camera controls while you share the camera (under the share bar): a small live picture where a tap focuses there, a Light (flashlight) button, Auto focus / Focus locked, zoom up to 10×, and a lens choice (0.5×, 1×, Tele) on phones with more than one back lens. The light goes off when the camera is flipped or the share ends.
- Tested in CI: lens choice and zoom limits, and that the controls do nothing without a camera. Device-only: the flashlight, zoom, focus and lens switching themselves.

## v0.3.0-test16
- New: screen shares carry the phone's sound (Share your screen, "Share the phone's sound", on by default). The broadcast extension sends what apps play to Teamsheep, which sends it with the picture over its own WebRTC audio device (WebRTC's echo, noise and gain processing are switched off for it: it is music and games, not a voice). Your microphone and the channel's voices are not included. Camera shares and watching use the same audio path as before.
- Tested in the simulator: a full share-and-watch loopback with a tone fed through the extension's road; the sound leaves in the stream (WebRTC's own byte count) and reaches the viewer as a sound track. Resampling, mix-down and packet format have unit tests.
- Device-only: whether ReplayKit actually delivers app sound to the extension on a real iPhone, how it sounds, and whether the TeamSpeak apps play it. If the share breaks, turn "Share the phone's sound" off.

## v0.3.0-test15
- New: playback mode (Settings, Playback): Media (loudspeaker, follows the volume buttons), Phone call (loudspeaker with echo cancellation) or At your ear (earpiece), plus "Use connected headphones" (off: always the phone's own speaker). Changes apply at once during a call. This is the iPhone version of PocketTS's playback mode choice.
- New: Remove background noise (Settings, Capture): turns on the phone's own noise removal, echo cancellation and gain control for the microphone (takes effect on the next connect). PocketTS's separate AI noise removal (RNNoise) is not in this build.
- Not in this build: phone sound in screen shares. It needs a custom audio device inside WebRTC and cannot be tested without an iPhone, so it is left out rather than risk the working stream sound.
- Device-only: all audio routing (speaker/earpiece/Bluetooth switching) and the noise removal quality.

## v0.3.0-test14
- New: servers that keep their files in S3 storage (a TeamSpeak 6 option): the file browser, avatars, icons and chat pictures now work on them too (ported from PocketTS 1.11, with its test cases). Servers that don't use S3 are unchanged.
- Process: the release build refuses to run unless the tests passed on that exact commit. A daily check opens an issue here when PocketTS publishes a new release (UPSTREAM.md, PARITY.md say how far Teamsheep has caught up). Release notes now say which PocketTS version the build follows (v1.11.1).
- Device-only: S3 downloads and uploads against a real storage (tested only with a made-up one).

## v0.3.0-test13
- New: sound notifications (Settings, Playback): short tones for connect/disconnect, people joining or leaving your channel, channel and private messages, pokes, your own mute buttons and streams starting or stopping. Volume, and each group can be switched off.
- New: mute during phone calls (Settings, General): your microphone is muted while a call has the audio and back on afterwards.
- New: buttons at the bottom (Settings, UI): moves the controls and the Channels/Chat switch under the list, within thumb reach.
- New: file browser (folder button in the header): your channel's files or the server's own; open folders, download (pictures preview, other files go to the share sheet), upload photos or any file, new folder, rename, delete (press and hold a row).
- New: pictures in chat. The photo button next to the message box uploads up to five photos to the channel's /Teamsheep folder and posts them; pictures others post (from this app or the PocketTS app) are shown in the chat, tap to open full screen.
- Needs on the server: permission to upload to the channel's files for sending pictures; a server may refuse, and the app says so.
- Device-only: sounds over a real audio session and the call muting; the photo and file pickers; real servers' answers to file commands (tested only against fake ones).
- Still missing from PocketTS: SVG icons, dual camera, sending files in private chats, a talk button over other apps (iOS can't).

## v0.2.0-test12
- New: profile picture. Settings, General, Change: pick a photo, it is cropped square (320 px JPEG; smaller versions are tried if the server says too big), uploaded as the server's /avatar and announced with its MD5. Remove clears it.
- New: file upload in the protocol library (ftinitupload), tested against a fake server.
- Note: TeamSpeak server beta15 asks for the delete permission to replace a file, so a server may refuse a second picture. The app then says so.
- Device-only: the photo picker, whether your server accepts the upload and others see it.

## v0.2.0-test11
- New: "Go live" dialog for screen and camera sharing: resolution (480p to 1440p or Source), frame rate (5/15/30/60), bitrate, viewer limit, front/back camera. Choices are remembered.
- New: the screen is scaled to the chosen resolution; the camera picks the closest picture size.
- New: Settings in five tabs (General, Playback, Capture, UI, Advanced) and a connect screen like the Android app's, with Favourites.
- Not available: Privacy Contacts/Private and Connection mode Server are shown greyed out: the app doesn't know their values and TeamSpeak servers only offer public peer to peer today.
- Device-only: whether the quality settings change the real picture and bandwidth.

## v0.2.0-test9
- New: camera streaming (front or back, flip while live), with the camera permission.
- Device-only: camera capture; whether viewers see the picture upright (the app sends it upright because the TeamSpeak app doesn't rotate).

## v0.2.0-test8
- Fix: channel passwords are hashed before they are sent (tests 6 and 7 sent them plain, so protected channels refused them).
- New: create, edit and delete channels (admin), long-press a channel with admin functions on.

## v0.2.0-test7
- New: people's avatars and the server's icons are downloaded and shown (not SVG icons).

## v0.2.0-test6
- New: channel passwords (asked on joining, can be remembered), whisper lists, Away, admin tools (move, kick, ban).
- Known bug (fixed in test8): the channel password was sent in plain text instead of hashed.

## v0.2.0-test5
- New: the Android app's look, voice activation with a level meter, settings, the person sheet with per-person volume (0 to 200%), recent servers with saved passwords.

## v0.1.0-test4
- Fix: the microphone is rebuilt after route changes; app icon; build 4.

## v0.1.0-test3
- New: private chats with unread counts, pokes, audio recovery after calls and route changes.

## v0.1.0-test2
- First fuller build: listening and talking, reconnect after dropped connections, screen sharing and watching.

## v0.1.0-test1
- The first test build.
