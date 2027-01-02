# Teamsheep compared with PocketTS 1.11

Status: **done** (built, tested here), **partial**, **todo**, **n/a** (iOS can't or the feature is Android-only).
Nothing here has been run on a real iPhone yet; "done" means built and covered by the automated tests. Since test56 one of
them uses the finished app from front to back on a simulated iPhone, against a real TeamSpeak 6 server (`App/UITests`).

| PocketTS feature (since) | Status | Note |
|---|---|---|
| Voice, push-to-talk, voice activation, whisper (1.5) | done | |
| Private chat, pokes, channel chat, unsent text kept per chat (1.11) | done | test18 |
| Channel passwords, create/edit/delete channels (1.3) | done | test46: tried without the password first |
| Private messages and pokes as notifications (1.0) | done | test46; device-only |
| Admin: move, kick, ban (1.2) | done | |
| Avatars and server icons (SVG variants 1.5) | done | SVG: test39 |
| Profile picture upload | done | |
| Screen sharing and watching | done | test56: plain pictures no longer stay black; through a real TeamSpeak 6 server, both ways |
| Camera streaming (1.6) | done | |
| Camera flashlight, pinch zoom, tap to focus, lens switching (1.6) | done | test17, test45 (pinch, bigger preview), test53 (the other lenses are really offered); device-only |
| Stream quality, frame rate, bitrate, viewer limit | done | |
| Stream privacy, server connection mode | extra | not in PocketTS; how TeamSpeak asks for them isn't known |
| Screen share with phone audio (1.3) | done | test16: own audio device, simulator-tested loopback; test53: a still screen, an encoder that gives up; real ReplayKit sound device-only |
| Full screen turned the way the picture is; small picture inside the app (1.0, 1.3) | done | test45; device-only |
| A watched stream's sound and volume | done | test44: played by the app's own engine, volume slider |
| Resizable stream view / floating picture (1.3) | done | test31: in the app with a height handle, full screen with zoom; test26: floating picture |
| Channel file browser (1.4) | done | |
| Files through S3 storage (1.11) | done | |
| Pictures in chat | done | |
| Sound notifications (1.9) | done | test33: all 25 events that have a tone, each with its own switch |
| Sound packs, with 14 more events (1.9) | done | test36; some .ogg sounds can't be played by iPhones |
| Mute during calls, streams pause (1.4) | done | test22; test42: a share pauses too, as TeamSpeak pauses one |
| Camera shared while using other apps (1.3) | done | test43: in a floating window from iOS 18, else paused; device-only |
| Losing the camera (1.11) | done | test42: paused while iOS has it, ends with a message if it is lost; device-only |
| Playback mode: Media / Phone call / At your ear (1.8) | done | test15; test53: phone call from the start, with the echo removed; device-only audio routing |
| Voices beside a game's or a video's sound | done | test53; device-only |
| Loudspeaker or earpiece (1.7) | done | test15, with the playback mode; test31: the screen goes off at the ear |
| Settings in sections (1.11), settings search | done | test30: tabs and a search that jumps to the tab |
| Buttons at the bottom (1.3), header placement (1.11) | done | test35: all four places |
| Favourites in folders, favourite's channel and password (1.7) | done | test21 |
| Community tab with public servers (1.7) | done | test25 |
| Multiple identities, default identity (1.9) | done | test20 (test27: a favourite can pick its own identity) |
| Server and channel groups menu (1.9) | done | test19 |
| New channel below, permanent/temporary (1.9) | done | test19 |
| Channel info window (1.4) | done | test19 |
| Privilege key entry (1.5) | done | test22 |
| ts3server:// links, TeamSpeak invite links (1.4, 1.5) | done | test18, test39; a tapped tmspk.gg web link opens Safari first (iOS only gives web links to their owner's app): paste it instead |
| TSDNS with a typed port, web-link addresses (1.10) | done | |
| Server nicknames (1.4) | done | |
| Security level raising (1.2) | done | test20 |
| Hardware talk button (1.10) | partial | test49: the Action button starts and stops talking (iPhone 15 Pro, 16 and later); iOS gives apps no volume buttons, and no button held down |
| Light theme, size, background picture (1.11) | done | test32; test38: choosing which part shows |
| Search people and channels (1.11) | done | test18 |
| Debug log for bug reports (1.6) | done | test18, with the run before |
| Connection info others see: ping, loss, bandwidth (1.11) | done | test39 (test28 did not work); seen by a second client on a real TeamSpeak 6 server |
| RNNoise noise removal (1.6) | done | test24 (plus the phone's own removal from test15) |
| Fifteen languages (1.3 to 1.9) | done | test40, test48; 122 of Teamsheep's own texts are translated by an AI, not checked by native speakers |
| Camera stream with your voice in it (1.6) | done | test34; device-only |
| Locking which way up the camera picture is (1.6) | done | test35; device-only |
| Relay (TURN) server for streams | done | test34; not tried with a real relay |
| Whisper to a whole channel (1.5) | done | test34 |
| Server info window (1.5) | done | test34, banner test38 |
| Joining spacer channels (setting) | done | test34 |
| Layout for a phone held sideways (1.10) | done | test35 |
| Save and share a chat picture (1.1) | done | test35 |
| Moving channels (1.3) | done | test39: by choosing the place, not by dragging |
| Chat history, kept encrypted | done | test37 |
| Favourite's own name, nickname, connecting when the app opens | done | test37 |
| Telling when a newer version is out | done | test37 |
| A favourite's own file transfer port | done | test38 |
| The channel to join when connecting, chosen in the list (Teamsheep's own) | done | test60, and Teamsheep for Android 0.1.0-test3 |
| Several pictures at once, taking a photo in the chat (1.1) | done | test38; up to ten at once |
| Ring light (1.6) | done | test39 |
| Both cameras at once (1.6) | done | test41; device-only |
| Headset button as push-to-talk | done | test38; device-only |
| The server's banner picture | done | test38 |
| Notification buttons | done | test49: on the lock screen, in the Dynamic Island and in Control Center; device-only |
| Floating talk button over other apps | n/a | iOS lets no app draw over others; the Dynamic Island's microphone button is the nearest |
| Android 10/11 and headset crash fixes (1.9.1, 1.11.1) | n/a | Android-only; the iPhone audio code has its own recovery tests |
