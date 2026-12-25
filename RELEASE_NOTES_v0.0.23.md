**Everyone should install this version if a previous version is installed.** In earlier versions, some online settings stopped you from finding other players. The older apps cannot update themselves, so please do it by hand this once: **[how to update each app](https://github.com/UntetheredPenguin/IgnitionDread/blob/main/docs/updating.md)**. From now on, it is much easier.

**New**
- **Check for updates:** every app now has a button that looks for a new version. The full game on Android, and ExoLink on Android, Windows, Linux and Steam Deck, can then update themselves. On a Mac or iPhone, the button opens the download page. GitHub is contacted only when you press it.
- **Much faster updates on a Mac:** the builder can now use the files of an earlier version. In our test, going from 0.0.22 to 0.0.23 took about three minutes instead of more than twenty.
- **The same sharing options on Mac, iPhone and Android.** *Share my picture online* (formerly *The other player has no game*) lets you play with people who only have ExoLink. It is now on by default.
- **The game now tells you what to do when someone connects:** *Play Local* for a player who uses ExoLink, *Play Online* for a player who has the full game.

**Fixed**
- With *Each device draws one player* on, Quick Match did not find most players, and people who used ExoLink were turned away. The option now never limits whom you can play with, unless you choose so under *Also play with people who don't share their picture*.
- With an ExoLink player online, each of you could get only 15 fps.
- **Online, nobody can control the other person's player any more.** A second controller, the keyboard or another device at your end could take over player 2. Extra devices now only show the picture.
- A handheld at home and an online ExoLink player can now be connected at the same time.
- The Mac launcher showed far too few prepared shaders, for example "4 ready". Only the number was wrong.
- The Mac launcher still offered an old launcher that did not work. It has been removed.

**Important for ExoLink on Android:** uninstall the old ExoLink once before you install this one. Every later version installs over it.

**Please note:** online play has so far been tested only within a home network, not yet between two homes. The full game on a Mac requires macOS 26.6 or later.

**Files on this page**
- `...win64.zip`, `...linux-x86_64.zip`: the ExoLink Builder for Windows and Linux. It uses your game file to build ExoLink for Android, iPhone, Windows, Linux and Steam Deck.
- `IgnitionDread-Builder-...mac.zip`: the builder for the Mac and iPhone versions of the full game, and for ExoLink. It runs on a Mac.
- `IgnitionDread-Android-...apk`: the full game's app for Android handhelds (GPL-3.0-or-later; its source is in the `android-native` folder and in the project named there).
- `ExoLink-Update-...bin`, `update.json`, `update.json.sig`: used by the update button. You don't need to download them.
- `SHA256SUMS.txt`: checksums, for anyone who wants to verify a download.

Version 0.0.22 can still connect to this one, but it is best if both players update.
