This update is mostly about playing over the internet.

**New**
- **ExoLink on Windows, Linux, Steam Deck, iPhone and iPad can now join over the internet**, as the Android app already could: with a room code, a friend or Quick Match. The other player hosts on a Mac and switches on *The other player has no game*. It has been tested within a home network on an iPhone Air, an Android handheld and with the computer version on a Mac, but not yet between two homes, on a Windows PC or on a Steam Deck.
- ExoLink on Windows and Linux now remembers your settings and friends.
- **Add to Steam:** ExoLink on Windows, Linux and Steam Deck can add itself to your Steam library, so that it also starts in the Steam Deck's Gaming Mode. This has not been tested on a Steam Deck yet.

- **The full game on Android: import a finished preparation.** You can now do this on a new installation too, so you don't have to prepare the game again. Update the old installation first, then export it there under *Storage*, *Export preparation* (about 550 MB). On the new one, choose your game file, then **Import…** instead of **Prepare**.

**Fixed**
- **Finding another player is faster:** in our tests it took about 13 seconds instead of 43. If the first contact with the network was slow, the search could also stand still for two minutes.
- **Quick Match** did not find a player who had reached many chapters, or who had already been waiting for more than about half an hour.
- **ExoLink:** the line with the frame rate no longer covers the subtitles.
- **iPhone:** the ExoLink page of the full game had no sound over the internet. With *Play with a phone or handheld* on, the game now runs at the higher rate only while a second device is connected, so the iPhone stays cooler.
- **The full game on Android:** changing the view or loading a level could freeze the picture for up to several seconds. Such stops are now rare and much shorter, about half a second at most in our tests.
- **The full game on Android:** a new graphics driver is included. The previous one could stop the game for a moment while a second device was connected; the new one did not do so in two tests of nine minutes each.
- **The full game on Android:** the speed of the on-screen camera stick now changes immediately, the stick reacts to smaller movements, and the inset shows a wider view.
- **The full game on Android:** when you type a room code, the page no longer shows a large blank space, and the field stays visible.

**Please note:** the full game on a Mac requires macOS 26.6 or later. The game uses Metal 4, and the Xcode version needed to build it requires macOS 26.6. The guide for 0.0.21 did not say so.

**How to update**
- **ExoLink:** download the new ExoLink Builder, make your app again and install it over the old one. On Android, this works if you use the same computer as last time; otherwise, uninstall the old app first.
- **Mac and iPhone:** download the new builder for the Mac and build the game again. Your saves are kept.
- **Android:** install the new app over the old one. Your prepared game and your saves are kept.

**Files on this page**
- `...win64.zip`, `...linux-x86_64.zip`: the ExoLink Builder for Windows and Linux. It uses your game file to build ExoLink for Android, iPhone, Windows, Linux and Steam Deck.
- `IgnitionDread-Builder-...mac.zip`: the builder for the Mac and iPhone versions of the full game, and for ExoLink. It runs on a Mac.
- `IgnitionDread-Android-...apk`: the full game's app for Android handhelds (GPL-3.0-or-later; its source is in the `android-native` folder and in the project named there).
- `SHA256SUMS.txt`: checksums, for anyone who wants to verify a download.

Version 0.0.21 still works together with this one. For faster connections and for Quick Match, both players should update.
