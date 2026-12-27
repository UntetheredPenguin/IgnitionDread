**The Mac app now updates itself, and *Play Online* works for everybody,** whether the other player has the full game or ExoLink.

**[How to update each app](https://github.com/UntetheredPenguin/IgnitionDread/blob/main/docs/updating.md)**

**Please note, two buttons have changed:** the D-pad no longer changes the view of the screen in your hands. *D-pad right* used to do the same as R3; now only **R3** (next view) and **L3** (swap players) change your own screen.

**One app on the Mac**
- **Install once, then update with a button.** Double-click *Install Orbitals.command*; Orbitals is then in your Applications folder and builds the game itself. Later versions are downloaded, checked and built from *Build and update* in the launcher.
- An update no longer touches the app you have until the new one is finished, and it goes back to the old one if the new one does not start.
- Fixed: after building, the app in the Dock could open like a folder instead of starting.
- **Copies of your saves** are kept in *IgnitionDread/Saves* in your home folder. If your saves are ever missing, the launcher offers to restore them. It never replaces a save without asking.

**Online play**
- **Always choose *Play Online* in the game.** If the other player uses ExoLink, the game now opens the page for two players by itself; you no longer need *Play Local*.
- Someone who joins with ExoLink sees that they are waiting for you to start, and a handheld at your home tells you when they have joined.
- Fixed: Quick Match could stop finding anybody after a while, when the network had returned many old addresses.
- Fixed: a player who joined online with ExoLink had a black screen in menus and films while the host was playing with a handheld at home.

**Controllers and views**
- **The D-pad is for the TV.** If a handheld is your controller, *up* and *down* change the view on the Mac or TV, and *left* swaps the players there. Online between two full games, *right* switches the other player's view between drawn and video.
- **PlayStation and Xbox controllers now confirm with ✕ and A,** and the game's prompts show the symbols of player 1's controller. Nintendo controllers work as printed. You can change this under *Controller layout*, which replaces *Swap A/B and X/Y*. If you had switched that on, your choice is kept.
- Messages from the app now use the same buttons as the game.
- Fixed: ExoLink's split screen was missing the goal, icons and button prompts.
- Fixed: with *Screen shape* set to 21:9 or 32:9, the picture was squeezed.
- Fixed: in online split screen on the iPhone, your own half was missing the goal.
- Fixed: the Mac app could crash while closing if it was unable to write one of its files.

**iPhone and ExoLink**
- **ExoLink on the iPhone** looks and works like ExoLink on Android, and it is on the main page of the full game: *Play, Play Online, ExoLink, Settings, Saves & Help*.
- Updates have a page of their own under *Options* in ExoLink. ExoLink also tells you when the device you joined has a newer version.

**The full game on Android**
- **Split screen in online play,** and the other player's view on a second screen online.
- **An add-on second screen is recognised by itself.** If you connect a TV instead and want the same picture on both, switch on *Treat second screen as a TV*.
- If the other player's view comes as video, L3 shows it on the whole screen.
- The launcher's sounds follow the media volume.

**Please note:** online play has been tested mostly within a home network, and once with ExoLink over a mobile connection. The full game on a Mac requires macOS 26.6 or later.

**Files on this page**
- `...win64.zip`, `...linux-x86_64.zip`: the ExoLink Builder for Windows and Linux. It uses your game file to build ExoLink for Android, iPhone, Windows, Linux and Steam Deck.
- `IgnitionDread-Builder-...mac.zip`: the full game for the Mac and iPhone, and ExoLink. Open *Install Orbitals.command* in it. The update button uses the same file.
- `IgnitionDread-Android-...apk`: the full game's app for Android handhelds (GPL-3.0-or-later; its source is in the `android-native` folder and in the project named there).
- `ExoLink-Update-...bin`, `update.json`, `update.json.sig`: used by the update button. You don't need to download them.
- `SHA256SUMS.txt`: checksums, for anyone who wants to verify a download.

Version 0.0.24 can still connect to this one, but it is best if both players update.
