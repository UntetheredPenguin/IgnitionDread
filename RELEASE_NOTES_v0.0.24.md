**Recommended for everyone who plays online.** Until now, if both players opened *Play Online* in the game, both of them hosted and waited for each other forever. Now it does not matter who opens it.

**[How to update each app](https://github.com/UntetheredPenguin/IgnitionDread/blob/main/docs/updating.md)**

**Online play**
- **Both players can open *Play Online*.** The app decides who hosts and brings the other player into that game, usually within a few seconds. If the other player still has an older version, it can take about 20 seconds.
- When another player is found, each of you is told what to do, instead of both getting the same message.
- **Quick Match starts with the latest chapter your save has reached,** or with *Chapter 1* for a new save. ExoLink starts with *Chapter 1*. Your own choice is kept.
- The chapters now have numbers and clearer names. There is also a last entry, *???*, for players who have reached the credits.
- **60 fps between two Macs (experimental)** also works with a phone or handheld as your controller: each Mac draws its own player and shows the other as video. If the other player does not share their picture, both games run at 30 fps.
- Fixed: in rare cases, one of two Macs stayed at 60 fps when the other changed to 30, which put puzzles out of step.

**Frame rate on a Mac**
- **30 fps now really means 30 fps.** With a second monitor, or with a phone or handheld connected or merely allowed, the game used to run at 60 even if you had chosen 30. Each player still gets 30 fps, and the Mac has less to do.
- Fixed: at 30 fps, showing the other player as an inset gave each view only 15 fps.
- 120 fps has moved to the *Experimental* page, because very few Macs can keep it up.
- The launcher and the guide now explain [what each player gets](https://github.com/UntetheredPenguin/IgnitionDread/blob/main/docs/ways-to-play.md#frame-rate).

**Other changes**
- Fixed: when you switched to the other player's view with L3 on a phone or handheld, the game's interface and button prompts were missing. The same happened online when the other player's view came as video. The inset no longer shows a tiny copy of them.
- The Mac app shows its own version in Finder, next to the version of the game.
- Removed an unused web address that came from the project this one is built on. Nothing was ever sent to it.
- **The full game on Android:** if both players' views are shown and the game stays below 20 fps for about half a minute, smoothing is switched off until the next menu or loading screen.
- **The full game on Android:** the interface and button prompts now appear only on the large picture, not in the inset or on a second screen as well.

**Please note:** online play has so far been tested only within a home network, not yet between two homes. The full game on a Mac requires macOS 26.6 or later.

**Files on this page**
- `...win64.zip`, `...linux-x86_64.zip`: the ExoLink Builder for Windows and Linux. It uses your game file to build ExoLink for Android, iPhone, Windows, Linux and Steam Deck.
- `IgnitionDread-Builder-...mac.zip`: the builder for the Mac and iPhone versions of the full game, and for ExoLink. It runs on a Mac.
- `IgnitionDread-Android-...apk`: the full game's app for Android handhelds (GPL-3.0-or-later; its source is in the `android-native` folder and in the project named there).
- `ExoLink-Update-...bin`, `update.json`, `update.json.sig`: used by the update button. You don't need to download them.
- `SHA256SUMS.txt`: checksums, for anyone who wants to verify a download.

Version 0.0.23 can still connect to this one, but it is best if both players update.
