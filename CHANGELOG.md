# Teamsheep changelog

Newest first. Each release on GitHub shows its own section here, with the commit it was built from, so a problem
found in one build can be matched to the change that came with it. "Device-only" means it can't be checked without
a real iPhone and has not been.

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
