# Updating

**The full game on a Mac now updates itself.** Install the newest version once as described below; every later version comes with a button.

| You have now | What to do |
|---|---|
| **0.0.24 or older on a Mac** | [Install the newest version once](#on-a-mac-from-0024-or-older) |
| **0.0.23 or later on another device** | Use [the update button](#updating-with-the-button) |
| **0.0.22 or older on another device** | [Install the newest version by hand once](#other-devices-from-0022-or-older) |

If you play online, please update soon. Versions work together best if both of you have the same one.

## On a Mac, from 0.0.24 or older
1. Download the new builder from the *Releases* page and unpack it. If you still have the old builder folder, unpack the new one next to it.
2. Open the folder and double-click **Install Orbitals.command**. If macOS does not allow it, see [Open Anyway](#if-macos-does-not-open-the-file).
3. The build page opens. Check that your game file is shown at the top, or choose it there. Leave the other settings as they are and press **Start**. Answer *Yes* when it offers to use the earlier version's files: the update then takes minutes instead of half an hour.
4. The new Orbitals replaces the old one in your Applications folder and opens by itself. Your old version stays in place until then, and your saves and settings are kept.

You can now delete the downloaded folder and the old builder folder. Everything Orbitals needs is in the folder **IgnitionDread** in your home folder:

| Folder | What is in it |
|---|---|
| **Saves** | Copies of your saves, made each time the launcher opens and after each game |
| **Build files** | About 20 GB that make updates fast. You can delete it if you need the space; the next update then takes as long as the first build |
| **Apps** | The apps for your iPhone and other devices, if you build any. You can choose another folder on the build page |
| **Builder**, **Update** | The builder and its last download |

**Backing up:** copy *Orbitals.app* and the *Saves* folder. The app contains the whole game and works on its own.

**Your saves** stay where the game has always kept them. If they are missing one day, for example on a new Mac, the launcher finds the copies and asks whether to restore them. It never replaces a save without asking.

### If macOS does not open the file
macOS blocks files from the internet that Apple has not checked. To allow this one:

1. Double-click the file. When the message appears, click **Done**, not *Move to Bin*.
2. Open **System Settings**, then **Privacy & Security**, and scroll down to *Security*.
3. Next to the name of the file, click **Open Anyway**, and confirm with your password or fingerprint.

![The three steps: Done in the message, Privacy & Security in System Settings, then Open Anyway](screens/open_anyway.svg)

## Updating with the button

Each app has a **Check for updates** button. It contacts GitHub only when you press it, and GitHub then sees your internet address, as with any website.

| App | Where the button is | What happens |
|---|---|---|
| **The full game on a Mac** | *Build and update* | Downloads the new version, checks it, builds it from your own game file and opens it. The old version stays in place until the new one has started |
| **The full game on Android** | *Settings*, *Update* | Downloads the new app. Android then asks whether you want to install it |
| **ExoLink on Android** | *Options*, *Update* | Downloads the new app. Android then asks whether you want to install it |
| **ExoLink on Windows, Linux and Steam Deck** | *Update* | Downloads the new version, replaces the old one and restarts. In the Steam Deck's Gaming Mode, you may have to start it again yourself |
| **The full game on an iPhone or iPad** | *Saves & Help* | Tells you whether there is a new version. iPhone apps can't update themselves: build it again on your Mac, then install it over the old one with the same Apple ID |
| **ExoLink on an iPhone or iPad** | *Options*, *Update* | Tells you whether there is a new version. Make ExoLink again on your computer with the ExoLink Builder, then install it over the old one with the same Apple ID |

The first time you update on Android, you are asked to allow the app to install updates. Android asks this for every app from outside the Play Store.

ExoLink also tells you when the device you last joined has a newer version. It learns this from that device, not from the internet.

**Is an update safe to install?** Every app checks that the update really comes from this project before it uses it. If the check fails, or the connection is lost, nothing is changed and your current version keeps working.

## Other devices, from 0.0.22 or older

| You have | What to do | What is kept |
|---|---|---|
| **The full game on an iPhone or iPad** | Build the app again on your Mac in the same way, then sign and install it with the same Apple ID as before | Your saves |
| **The full game on Android** | Download the new app from the *Releases* page and install it over the old one | Your prepared game, saves and settings |
| **ExoLink on Android** | **Uninstall the old ExoLink first.** Then make the new one with the ExoLink Builder and install it. This is necessary only once | Nothing: enter your friends' codes again. Your own friend code changes too |
| **ExoLink on an iPhone or iPad** | Make it again with the ExoLink Builder, then sign and install it with the same Apple ID | Your settings and friends |
| **ExoLink on Windows, Linux or Steam Deck** | Make it again with the ExoLink Builder and replace the old file | Your settings, friends and Steam entry |

*Why does ExoLink on Android have to be uninstalled once?* Before 0.0.23, each player's computer signed the app with a key of its own, and Android accepts an update only if the signature stays the same. Since 0.0.23, everyone's ExoLink has the same signature.
