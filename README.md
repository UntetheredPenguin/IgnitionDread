# IgnitionDread: A reimagined way to play Orbitals on a Mac, iPhone, Android, and more!

> [!IMPORTANT]
> **Please move to version 0.0.26 in line with** **[updating.md (How to update each app)](docs/updating.md)**. The Mac app then updates itself with a button, and *Play Online* works whether the other player has the full game or ExoLink.

**IgnitionDread, version 0.0.26.** Orbitals is a co-operative game for two players. IgnitionDread turns **your own copy** of it into apps that let you play on one screen, on two devices in your home, or online.

<h6>You need your own copy of the game. This project contains no game files, keys or console software. You supply a <code>.nup</code> file made from your own legally dumped copy of the game (Standard or Deluxe edition with update 1.0.5; the title screen shows 1.1.2). The project is not affiliated with or endorsed by the makers of the game or Nintendo.</h6>

<h6>Please support this developer. They are a relatively small studio and have created a beautiful game. The greater the support they receive, the more awesome games they can create in future. They deserve our gratitude and respect. Please note that in order to run on some systems the game does not look as the developer intended.</h6>

<h6>Please do not pirate this game. Please do not share what you build. Your locally built Mac and iPhone apps and the prepared Android files will contain parts of the game and are for your personal use only. Share the link to this page instead.</h6>

<h6>Consider supporting the project by contributing bug reports wherever you encounter issues. Additionally, if you work on the code yourself or with an AI agent, consider sharing your patch info. Details are provided in <a href="CONTRIBUTING.md">CONTRIBUTING.md</a>.</h6>

<h6>Please be patient and understanding with regard to updates and bugs. This project has been largely vibe-coded by myself using Claude AI over the course of several weeks in my spare time. I am a novice developer testing alone.</h6>

**A handheld with two screens.** Here an AYN Thor runs [Orbitals ExoLink](#exolink-phones-handhelds-and-computers) as the second device while the game itself runs on a Mac: your view is on the upper screen and the other player's on the lower one. Both pictures were taken during play; the device around them is an illustration.

<p align="center"><img alt="Orbitals ExoLink on a handheld with two screens" src="docs/screens/exolink_dual.jpg" width="640"></p>

*The pictures from the Mac show the game at its highest settings; faster settings, and the iPhone, look softer. All artwork belongs to its respective owners.*

<table>
<tr>
<td width="50%" valign="top" align="center"><img src="docs/screens/split_screen.jpg" alt="Split screen on a Mac" width="100%"><br><b>One Mac, two controllers:</b> split screen</td>
<td width="50%" valign="top" align="center"><img src="docs/screens/overlay.jpg" alt="Your own view with the other player in the corner" width="100%"><br><b>Your own view,</b> with the other player in the corner</td>
</tr>
<tr>
<td width="50%" valign="top" align="center"><img src="docs/screens/second_screen.jpg" alt="A second device's picture" width="100%"><br><b>A second device:</b> each player gets a whole picture</td>
<td width="50%" valign="top" align="center"><img src="docs/screens/iphone.jpg" alt="The game on an iPhone, with the other player in the corner" width="100%"><br><b>On an iPhone,</b> with the other player in the corner</td>
</tr>
<tr>
<td width="50%" valign="top" align="center"><img src="docs/screens/own_view_online.jpg" alt="Online, one whole view each" width="100%"><br><b>Online:</b> one whole view each</td>
<td width="50%" valign="top" align="center"><img src="docs/screens/launcher.jpg" alt="The launcher on the Mac" width="100%"><br><b>The launcher:</b> every option explained</td>
</tr>
<tr>
<td width="50%" valign="top" align="center"><img src="docs/screens/iphone_launcher.jpg" alt="The launcher on the iPhone" width="100%"><br><b>The same launcher on the iPhone</b></td>
<td width="50%" valign="top" align="center"><img src="docs/screens/exolink.jpg" alt="Orbitals ExoLink finds the games in your home" width="100%"><br><b>Orbitals ExoLink</b> finds the games in your home</td>
</tr>
</table>

## Which version do I need?

| What you want | What you need | Start here |
|---|---|---|
| To play on a **Mac** | A Mac with an Apple chip (M1 or later) and macOS 26.6 or later | [On a Mac](#on-a-mac) |
| To play on an **iPhone or iPad** | A Mac (as above) to build the app, iOS 26 or later, and probably an iPhone 17 Pro or better (tested on an iPhone Air) | [iPhone and iPad](#iphone-and-ipad) |
| To play on an **Android Phone/Handheld** (e.g. AYN Thor Pro, Retroid Pocket 6) | A Snapdragon handheld with 12 GB of memory; no computer is needed | [Android: the full game](#android-the-full-game) |
| To play on a low-spec device via online multiplayer & p2p video as a passive screen and controller **(i.e. iOS, Android, PC/Steam Deck)** | A Windows PC, Linux PC, Steam Deck or Mac to build a small app | [ExoLink](#exolink-phones-handhelds-and-computers) |
| To use a **Phone, Handheld, PC/Steam Deck** as a gamepad/second screen and controller | A Windows PC, Linux PC, Steam Deck or Mac to build a small app | [ExoLink](#exolink-phones-handhelds-and-computers) |

The full game does **not** run on Windows or Linux. On less powerful Android devices, use the **ExoLink app**, which displays a game running on another device in your home and acts as its controller.

## On a Mac

The game uses Metal 4, and the Xcode version needed to build it requires **macOS 26.6 or later**.

1. Install **Xcode** from the App Store and open it once. Then install **Homebrew** by copying the single line from [brew.sh](https://brew.sh) into the Terminal app. You also need about **45 GB** of free disk space.
2. Download this project (green **Code** button, *Download ZIP*) and unpack it.
3. Double-click **Install Orbitals.command**. If macOS blocks it, see [Open Anyway](docs/updating.md#if-macos-does-not-open-the-file).
4. Orbitals is now in your Applications folder and opens on its build page. Choose **Build** and select your game file. *Mac app* is already switched on. Press **Start**; the eclipse shows the progress. If a tool is missing, you will be asked before it is installed. Choose *Yes*.
5. The build takes about half an hour. The finished game then takes the place of the build page and opens by itself. From now on, you start it like any other app.

You can delete the downloaded folder. Orbitals keeps its files in the folder **IgnitionDread** in your home folder, with copies of your saves; [Updating](docs/updating.md#on-a-mac-from-0024-or-older) explains what is in it.

**Later versions** come with a button: choose *Build and update* in the launcher. There you can also build the apps for your iPhone and other devices.

**Updating from 0.0.24 or older:** follow the same steps. The builder finds your old builder folder and asks whether it may use its files, which makes the update much faster. Your saves are kept. See [Updating](docs/updating.md).

<details><summary>Building from the Terminal</summary>

```bash
./pipeline/build.sh --nup "/path/to/Orbitals.nup" --mac              # the Mac app
./pipeline/build.sh --nup "/path/to/Orbitals.nup" --ios              # iPhone / iPad
./pipeline/build.sh --nup "/path/to/Orbitals.nup" --android-lite      # ExoLink for Android (requires the Android SDK and NDK)
```
Online play is included; `--no-online` leaves it out. `./pipeline/build.sh --help` lists all options.
</details>

## iPhone and iPad

**Which iPhone do I need?** The game has been tested on only one device, an **iPhone Air**, mostly with a cooler attached. In a short test without one, it held 30 fps with the default *Performance* preset for about seven minutes of play, although the phone became hot. For longer sessions, use a cooler or, probably, an **iPhone 17 Pro or better**. If your iPhone has power to spare, raise *3D resolution* for a sharper picture. Other iPhones and iPads have not been tested. For an older device, choose *iPhone / iPad: ExoLink only* instead, which displays a game running on another device in your home.

Switch on *iPhone / iPad: the game* in the builder. The result is `Orbitals.ipa`, a file of about 12 GB. **It is not signed**, so you need to sign and install it with your own Apple ID, for example with [Sideloadly](#installing-on-an-iphone-with-sideloadly).

## Android: the full game

The full game is intended for handhelds with a **Snapdragon chip (Adreno 740 or newer) and 12 GB of memory**. It has been tested on only one device, the Retroid Pocket 6.

1. Copy your game file to the device. You need about 20 GB of free storage.
2. On the device, download **IgnitionDread-Android** from the *Releases* page and open it.
3. Tap **Choose game file**, then **Prepare**. Keep the device on its charger until the preparation is complete.
4. Tap **Play** and choose a graphics driver. We recommend the **included driver**. You can also download **Swap2**, or use a driver ZIP you already have.

A computer can do some of this work and transfer the result over USB:

- **Mac:** switch on both *Mac app* and *Android: the game* in the builder. The Mac then prepares everything.
- **Windows:** double-click *Prepare Orbitals for Android.bat*. This prepares the game's code, while the device prepares the shaders. It has not yet been tested on a real Windows PC.
- **Linux:** run `pipeline/android_native.sh --nup <your game file> --send`, which prepares the same part as on Windows.

If you use Windows or Linux, the device still has to prepare the shaders. In the app, choose *Allow access to files*, select the game file and press **Play**, followed by **Build them now** and **Build shaders**. This takes about 30 minutes; keep the device on its charger, with the screen off if you like. If you play before the shaders are ready, the game will stutter while it prepares them.

**Preparing the game only once:** you can take a finished preparation to a new installation or to another device. Where the game is ready, open *Storage* and choose **Export preparation**. The app saves `Orbitals-Android-preparation-1.0.5.zip` (about 550 MB) in the *Orbitals* folder. In the new installation, choose your game file, then **Import…** instead of **Prepare**, and select the ZIP. The file is made from your own game, so please do not share it.

**Two screens:** on a device with a second screen, or with a display connected by cable, each player gets a whole screen of their own. See [Playing on two screens](android-native/README.md#playing-on-two-screens).

Performance, limitations and known problems are described in the [Android guide](android-native/README.md).

## ExoLink: phones, handhelds and computers

**Orbitals ExoLink** is a lightweight satellite app for Orbitals. Dock a phone, handheld or second screen onto a game running in your home, and play from there. You can also join a friend's game [over the internet](docs/ways-to-play.md#4-online-only-one-has-the-game). The app does not contain the game.

1. Download the **ExoLink Builder** for Windows or Linux from the *Releases* page and unpack the complete ZIP file. On a Mac, use the builder described [above](#on-a-mac).
2. Start the builder. Its page opens in your browser. If Windows warns you about an unknown program, choose *More info*, then *Run anyway*.
3. Select your game file and the device you want to use: **Android**, **iPhone / iPad**, **Windows PC** or **Linux / Steam Deck**. Then press **Make the app**.

This takes only a few seconds, and nothing else has to be installed. Your game file is required to build the app.

| Device | Result | Next step |
|---|---|---|
| **Android** | `OrbitalsExoLink.apk` | Copy it to the device and open it there |
| **iPhone / iPad** (iOS 17 or later) | `OrbitalsExoLink.ipa` | Sign and install it with [Sideloadly](#installing-on-an-iphone-with-sideloadly) |
| **Windows PC** | `OrbitalsExoLink.exe` | Start it. It uses Microsoft Edge or Google Chrome to display the game |
| **Linux / Steam Deck** | `OrbitalsExoLink` | Make it executable and start it. It requires Chrome, Edge, Brave or Chromium |

**Steam and Steam Deck:** start ExoLink once in Desktop Mode, open *Options* and choose **Add to Steam**. ExoLink then appears in your library under *Non-Steam* and also starts in Gaming Mode. On a Windows PC or another Linux computer, close Steam completely first.

The Windows and Linux versions are new. They have been tested on a Mac with a real game, but not yet on a Windows PC or Steam Deck.

### Installing on an iPhone with Sideloadly

Apple requires every app to be signed. For apps from outside the App Store, you do this yourself with your own Apple ID. **Sideloadly** is a free program for Windows and Mac; it does not run on Linux or a Steam Deck. The following steps apply to ExoLink as well as to the full game (`Orbitals.ipa`).

1. Download Sideloadly from [sideloadly.io](https://sideloadly.io). On Windows, it also requires **iTunes and iCloud from Apple's website** rather than the Microsoft Store.
2. Connect the iPhone with a cable, unlock it and tap **Trust**.
3. Drag the `.ipa` file into Sideloadly, enter your Apple ID and press **Start**. We never see your Apple ID. If you would rather not use your main account, you can create a separate one.
4. On the iPhone, switch on *Settings, Privacy & Security, Developer Mode*. The iPhone restarts once.
5. Open *Settings, General, VPN & Device Management*, tap your Apple ID and choose **Trust**.
6. Open the app and allow access to your **Local Network** when asked.

With a free Apple ID, an app works for **7 days**. After that, repeat step 3; your saves are kept. With a paid Apple developer account, it works for a year.

## Playing

- **[Ways to play](docs/ways-to-play.md):** one Mac, two devices, a handheld with a TV, or online, and [the buttons that change your view](docs/ways-to-play.md#changing-the-view).
- **[Updating](docs/updating.md):** how to move to a new version on each device.
- **[The in-game menu](docs/menu-during-play.md):** how to open it and what each option does.
- **[Experimental features](docs/experimental.md):** frame generation, single tick on the iPhone and more. All of them are off by default.
- **[Launcher options](docs/options.md):** every option explained. You do not need to change any of them to play.
- **[How online play works](docs/online.md):** technical background for those who are interested.

## Known issues

- **A Mac that is hot or charging may slow down.** Let the battery charge first, use the full-size charger and choose the *Performance* preset.
- **The Mac game may pause for up to a second** when another window covers it completely.
- **Online play** runs at 30 fps, or at 60 fps between two Macs if both players set *Frame rate* to 60 fps and switch on *60 fps (experimental)*. It has been tested mostly within one home network, and twice over a mobile connection. Two full games have not been tested between two homes. On a weak mobile connection, the other player's movements may stutter, and their video looks soft.
- **iPhone:** the sound may crackle occasionally.
- **Frame generation** is off by default and may feel uneven.

## If something goes wrong

Create a bug report and attach it to an *Issue* on this page:

- **Mac:** *Tools, Bug Report* in the launcher.
- **iPhone / iPad:** *Saves & Help, Generate a bug report* in the launcher.
- **Mac builder:** if a build fails, *Generate a bug report* appears on the same page.
- **ExoLink on a phone or handheld:** *Options, Help, Generate a bug report*. **On a computer:** *Generate a bug report* on the first page, under *Help*.
- **ExoLink Builder for Windows / Linux:** *Generate a bug report* on its page.

The report contains the most recent log and your settings. Names, folders, addresses and codes are masked, you can read everything first, and nothing is sent automatically. **Never attach game files or original log files.**

## Fix it yourself and share the result

This project is maintained by one person. If something does not work or could be better, feel free to change your own copy, with the help of an AI coding agent if you like. [AGENTS.md](AGENTS.md) tells the agent how everything is built and tested. If your change is useful to others, [CONTRIBUTING.md](CONTRIBUTING.md) explains how to share it.

## Thanks

IgnitionDread builds on the work of many others. Our thanks go to

- **[Dimi-Sama](https://github.com/Dimi-Sama/OrbitalsPCRecomp)**, the developer of the PC version of Orbitals. Several of our features were inspired by it: the tools and saves pages, bug reports, gyro aiming, and keyboard and mouse controls.
- **[nxnative](https://github.com/seedds/nxnative)** by seedds and its contributors: the base of the Mac and iPhone versions, and through Banana Native of the Android one.
- **[Banana Native](https://git.eden-emu.dev/moceure/BananaNative)** by moceure and its contributors: the base of the Android version.
- **[Swap2-Turnip](https://github.com/mamcjr/Swap2-Turnip)** by mamcjr, **[Banners-Turnip](https://github.com/The412Banner/Banners-Turnip)** by The412Banner, and the **[Mesa](https://www.mesa3d.org) Turnip** developers: the graphics drivers that make the Android version playable.
- **[SPIRV-Cross](https://github.com/KhronosGroup/SPIRV-Cross)** and **[d2r-mobile](https://github.com/jhaizhou-ops/d2r-mobile)**: shader translation, and the approach to running games natively on which nxnative is based.
- **[Monocypher](https://monocypher.org)** by Loup Vaillant and **[dht](https://github.com/jech/dht)** by Juliusz Chroboczek: encryption for online play, and the network through which two players find each other without a central server.
- The **[Barlow](https://github.com/jpt/barlow)** and **[Unbounded](https://github.com/googlefonts/unbounded)** font projects.
- The makers of Orbitals, for a wonderful co-operative game. Please buy it.

None of them is responsible for this project or has endorsed it, so please report any problems here rather than to them. The complete list for Android is in [NOTICE.md](android-native/NOTICE.md).

## Licences

This project: MIT. It builds on [nxnative](https://github.com/seedds/nxnative) (MIT), Monocypher (CC0 / BSD-2-Clause), jech/dht (MIT), and the Barlow and Unbounded fonts (SIL OFL 1.1).
