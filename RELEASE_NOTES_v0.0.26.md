**This version makes online play steadier, above all on mobile connections.** Please update all your devices, and ask the other player to update too.

**[How to update each app](https://github.com/UntetheredPenguin/IgnitionDread/blob/main/docs/updating.md)**

**Online play**
- **Changing from Wi-Fi to a mobile network, or back, no longer ends the game.** Both games wait while the devices find each other again, and then continue in the same session. Both players need this version for it.
- **Video is sent only while somebody sees it.** If your device draws both views, the other one stops sending, which frees the connection and saves its battery.
- **The video adapts to a weak connection.** If it pauses, the last picture stays until the next one arrives, and your own view keeps running.
- Fixed: the view could switch back and forth by itself when the other player's video paused.
- Fixed: on the Mac, a wide *Screen shape* squeezed the picture during online play.
- The Mac no longer draws both views while it shows the other player's video. This keeps it cooler.
- *D-pad right* now switches between video and drawn on the Mac without a handheld as well. *Always draw both player viewports* in the launcher sets how each game starts.

**Picture and controls**
- **Controller layout** has three choices: *Automatic*, *Nintendo* and *Xbox*. They replace the separate switch for swapping the buttons.
- Fixed: on the Mac, the inset was blurred while the camera turned, and it covered the game's markers.
- Fixed: an empty black box covered part of the menu when the inset was on.
- Messages from the app can be closed with B on any controller, and they also appear on a handheld that you use as your controller.

**ExoLink**
- A **Quit** button on every page, and *Quit ExoLink* in the menu during play.

**Please note:** the full game on a Mac requires macOS 26.6 or later.

**Files on this page**
- `...win64.zip`, `...linux-x86_64.zip`: the ExoLink Builder for Windows and Linux. It uses your game file to build ExoLink for Android, iPhone, Windows, Linux and Steam Deck.
- `IgnitionDread-Builder-...mac.zip`: the full game for the Mac and iPhone, and ExoLink. Open *Install Orbitals.command* in it. The update button uses the same file.
- `IgnitionDread-Android-...apk`: the full game's app for Android handhelds (GPL-3.0-or-later; its source is in the `android-native` folder and in the project named there).
- `ExoLink-Update-...bin`, `update.json`, `update.json.sig`: used by the update button. You don't need to download them.
- `SHA256SUMS.txt`: checksums, for anyone who wants to verify a download.

Version 0.0.25 can still connect to this one, but it is best if both players update.
