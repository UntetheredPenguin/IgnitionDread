# Updating

**Which version do you have now?**

- **0.0.23 or later:** use the **Check for updates** button; see [Updating with the button](#updating-with-the-button).
- **0.0.22 or older:** these apps have no update button, so install the newest version by hand once, as described in the next section.

If you play online, please update soon. In older versions, two players who both open *Play Online* wait for each other forever, and up to version 0.0.22 some online settings stopped you from finding other players at all.

## Updating from 0.0.22 or older

| You have | What to do | What is kept |
|---|---|---|
| **The full game on a Mac** | Download the new builder and unpack it next to the old builder folder. Start it, choose the same settings as last time and answer *Yes* when it offers to use the earlier files. In our test, this took about three minutes | Your saves |
| **The full game on an iPhone or iPad** | Build the app again on your Mac in the same way, then sign and install it with the same Apple ID as before | Your saves |
| **The full game on Android** | Download the new app from the *Releases* page and install it over the old one | Your prepared game, saves and settings |
| **ExoLink on Android** | **Uninstall the old ExoLink first.** Then make the new one with the ExoLink Builder and install it. This is necessary only once | Nothing: enter your friends' codes again. Your own friend code changes too |
| **ExoLink on an iPhone or iPad** | Make it again with the ExoLink Builder, then sign and install it with the same Apple ID | Your settings and friends |
| **ExoLink on Windows, Linux or Steam Deck** | Make it again with the ExoLink Builder and replace the old file | Your settings, friends and Steam entry |

*Why does ExoLink on Android have to be uninstalled once?* Before 0.0.23, each player's computer signed the app with a key of its own, and Android accepts an update only if the signature stays the same. Since 0.0.23, everyone's ExoLink has the same signature.

## Updating with the button

Each app has a **Check for updates** button. It contacts GitHub only when you press it, and GitHub then sees your internet address, as with any website.

| App | Where the button is | What happens |
|---|---|---|
| **The full game on Android** | On the start page of the app | Downloads the new app. Android then asks whether you want to install it |
| **ExoLink on Android** | *Options*, *Help* | Downloads the new app. Android then asks whether you want to install it |
| **ExoLink on Windows, Linux and Steam Deck** | *Options* | Downloads the new version, replaces the old one and restarts. In the Steam Deck's Gaming Mode, you may have to start it again yourself |
| **The full game on a Mac** | *Tools*, *Folders & App* | Tells you whether there is a new version and opens the download page. Then update with the builder, as described above |
| **The full game on an iPhone or iPad** | *Saves and help* | Tells you whether there is a new version and opens the download page. Apple does not allow these apps to update themselves, so you build, sign and install the new one |
| **ExoLink on an iPhone or iPad** | On the start page, at the top | Tells you whether there is a new version and opens the download page. Then make, sign and install the new one |

The first time you update on Android, you are asked to allow the app to install updates. Android asks this for every app from outside the Play Store.

**Is an update safe to install?** Every app checks that the update really comes from this project before it uses it. If the check fails, nothing is installed and your current version keeps working.

**Do both players need the same version?** Versions 0.0.22 and 0.0.23 can still connect to 0.0.24. However, some improvements only work fully if both of you have updated.
