# Orbitals on Android

Play the complete game on an Android handheld, without a console and without streaming. You need your **own copy of the game**; the app does not contain any part of it.

<table>
<tr>
<td width="33%" valign="top" align="center"><img src="docs/screens/one_view.jpg" alt="Your own view" width="100%"><br>Your own view</td>
<td width="33%" valign="top" align="center"><img src="docs/screens/both_views.jpg" alt="Split screen" width="100%"><br>Split screen</td>
<td width="33%" valign="top" align="center"><img src="docs/screens/menu.jpg" alt="The menu during play" width="100%"><br>The menu during play</td>
</tr>
</table>

## Will it run on my device?

| | |
|---|---|
| Tested | One device only: Retroid Pocket 6 with 12 GB of memory and Android 13 |
| Storage | About 19 GB: 17 GB for your game file, 0.6 GB for the prepared files, and some temporary space |
| Not supported | Devices without a Qualcomm Adreno graphics chip |

Other powerful Adreno devices may work, but have not been tested.

## Getting started

1. Copy your game file to the device. It must be Orbitals with update 1.0.5 as a single `.nup` file.
2. Install the `.apk` from the *Releases* page. Android will ask whether you trust the source.
3. Open the app and tap **Choose game file**.
4. Tap **Prepare** and leave the device on its charger. This is necessary only once. On the Retroid Pocket 6 it took 46 minutes, 16 for the game's code and 30 for the graphics. Meanwhile, you can switch off the screen or use other apps.
5. Tap **Play**. You will first be asked to choose a graphics driver (see [below](#the-graphics-driver)). If you are unsure, take the first one.

**Preparing on a Mac:** the Mac builder can prepare the game and transfer it to your device over USB. In the app, tap **Allow access to files** and select the game file in the `Orbitals` folder.

**Preparing on Windows or Linux:** the script prepares only the game's code, so the device still has to prepare the graphics. Copy the folder `040032B023CA4000-work` into the `Orbitals` folder on the device, next to the game file, and tap **Allow access to files** in the app. Select the game file and press **Play**. When asked whether to build the shaders first, choose **Build them now**, then **Build shaders**. On the Retroid Pocket 6 this took 29 minutes. Keep the device on its charger; the screen may be off. If you play before the graphics are ready, the game will stutter while it prepares them.

## What to expect

Frame rates on the Retroid Pocket 6, measured in the settlement, one of the more demanding areas:

| Picture quality | One view | Both views |
|---|---|---|
| Better | 24 fps | 17 fps |
| Balanced (default) | 29 fps | 20 fps |
| Faster | 30 fps | 20 fps, with more headroom |

- In less demanding areas, the game runs at 30 fps with one view and 24 fps with both.
- The game may stutter the first time you visit a new area.

## Views, second devices and online play

- **Changing the view:** during play, press the right stick (R3) to switch between your own view, your own view with the other player's as an inset, and split screen. Press the left stick (L3) to swap the two players; in split screen, this has no effect. The D-pad does not change your view. The game starts in split screen, or in your own view when you play online. The on-screen buttons work in the same way.
- **Playing with someone on a phone or second handheld:** they use the small Orbitals ExoLink app. When the game asks player 2 to join, they press **L + R** and then **A**. Each of you changes only your own screen. When the other person joins, your screen switches to your own view unless you have already chosen one yourself. Because both views are then always drawn, expect 24 fps in less demanding areas and about 19 fps in the settlement.
- **Online play:** open **Online play** in the app to play with someone on a Mac, iPhone or Android device. Both of you press **Play Online** in the app and then choose *Play Online* in the game; the app brings you together. [Ways to play](../docs/ways-to-play.md#3-online-both-have-the-game) explains it step by step, including the [sharing options](../docs/ways-to-play.md#sharing-options) and [what others can see](../docs/ways-to-play.md#before-you-play-online). It has so far been tested only within one home network.
- **Drawn or video:** in online play, your device can either draw the other player's view itself or show it as a video from their device. Press **D-pad right** to change between the two; R3 and L3 work in both cases. The video is only sent while it is shown, which saves mobile data. With video, your device draws only your own view, so the game stays closer to 30 fps, but the other player must share their picture. With the option *Each device draws one player*, play starts with video, and the other player's picture is small in the corner. While the other player is watching your picture as video, your device always uses video as well. With video, L3 shows the other player's picture on the whole screen, without your own as an inset.
- **If the connection is interrupted,** the game waits and continues by itself when the other player is found again. This also works when a phone changes from Wi-Fi to mobile data. To stop waiting, hold **B** for one second or tap the screen; this ends the online session.
- **A friend who does not have the game** can join over the internet with ExoLink. Open **Online play** in the app, press **Play Online**, and choose *Play Online* in the game as usual; the page for two players then opens by itself. Your device draws both views; expect about 18 fps in the settlement.
- **Several devices at once:** up to four can be connected, for example your own handheld, a computer on the TV and the player online. In online play, the first device at your home can be used as your controller (its D-pad then changes the view on this device: up and down for the next or previous view, left to swap the players), a second controller also controls your own player, and every other device only shows the picture.
- **Updating:** press **Check for updates** on the start page of the app, or open **Update** in the game's settings. See [Updating](../docs/updating.md).
- **Controller layout:** PlayStation and Xbox controllers confirm with ✕ and A. Nintendo controllers and the Retroid Pocket's own buttons work as printed. If the buttons are the wrong way round, choose *Nintendo* or *Xbox* under **Settings > Controller layout** or in the menu during play. One of the two always swaps A with B and X with Y.
- **If something goes wrong,** choose **Settings > Advanced > Generate a bug report**. You can read the report first and decide what to do with it. Names, addresses and codes are removed.

## Playing on two screens

On an Android device with two screens, or with a display connected by cable, each player gets a whole screen of their own. The main screen shows your view, and the second screen shows the other player's.

Choose how the second screen is used in the game's settings, under **Advanced > Second screen**:

| Setting | What it does |
|---|---|
| Automatic (default) | Any second screen, built in or connected by cable, shows the other player's view. |
| Off | The second screen stays black. |

If you have connected a TV or monitor and want the same picture on both, switch on **Treat second screen as a TV**, just below. A second screen that is built into the device then stays black.

**While you play**

- Press the left stick (**L3**) to swap the players on the two screens. This has no effect while the main screen shows the split screen.
- Press the right stick (**R3**) to change the picture on the main screen: your view, your view with the other player's in a small picture, or the split screen.
- The side menu has a separate **field of view** for each screen. The setting stays with the screen when you swap the players.
- The second screen stays black in menus and films, and while the main screen shows an inset or split screen made from the other player's video.
- In online play, the second screen shows the other player's picture as video from their device if they share it. Otherwise your device draws it.
- You can disconnect the display while you play. The game continues in split screen, and the second view returns when you connect the display again.

**Performance**

Unless the other player's view comes as video, both views are drawn at the same time, so the game aims for 24 fps and drops to about 20 fps, or slightly less, in busy places. Each view is drawn at a lower resolution than in single view, which you will notice more on a large display.

This has been tested on a Retroid Pocket 6 with a connected 1080p display, but not yet on a handheld with a second screen built in.

## The in-game menu

A **thin bar** in blue, white and red appears on the left side of the picture. Tap it or drag it to the right to open the menu. You can also press **Back**, or, on a controller, press **Home** or hold **- and +** together. The game continues in the background. To close the menu, tap beside it or choose **Resume**.

With a controller, move up and down to select a row and left and right to change its value. By touch, tap the right half of a row for the next value and the left half for the previous one. All changes are remembered.

| Option | What it does |
|---|---|
| **Resume** | Closes the menu |
| **Field of view** | How much you see around your character when a view fills the screen. Higher values show more, but everything looks smaller and the game runs slightly slower. 0 is the game's own setting. With a second screen, there is one row for each screen, unless the second screen is switched off or treated as a TV |
| **Picture quality** | *Better* is sharper but slower, *Faster* is softer but smoother, and *Balanced* lies in between |
| **Smoothing** | Smooths edges and fine lines. When off, edges look jagged, but the game runs faster in demanding areas when both views are shown. If the game stays below 20 fps for about half a minute while both views are shown, smoothing turns itself off until the next menu or loading screen |
| **Sharper picture** | Sharpens the finished picture. Switch it off if edges look too harsh |
| **Smooth glow** | Smooths the glow around fires and lights, which can look blocky at low resolutions. The colours stay the same |
| **Volume** | The volume of the game itself. The device's own volume still applies |
| **Rumble** | Lets the game vibrate your controller or this device |
| **Controller layout** | *Automatic* follows the letters or symbols on your controller. Choose *Nintendo* or *Xbox* if the buttons are the wrong way round |
| **Touch controls** | *Auto* hides the on-screen buttons while a controller is connected. *On* and *Off* keep them visible or hidden |
| **Camera stick speed** | How fast the on-screen camera stick turns the view, from 30 to 100 %. The default is 72 %. Controllers are not affected |
| **Touch buttons** | Opens the options listed below |
| **Player 1**, **Player 2** | Assigns the connected controllers to the players. Shown only when a controller is connected |
| **Player 1 buttons**, **Player 2 buttons** | Changes the function of that controller's buttons |
| **Speed display** | Shows the frame rate, temperature, memory use and app version on the screen, which is useful for bug reports |
| **Pause the game** | Pauses everything until you tap the screen or press A or Start |
| **Stop the game** | Closes the game after asking for confirmation. Progress since the last save is lost |

**Touch buttons**

| Option | What it does |
|---|---|
| **Strength** | How visible the on-screen buttons are |
| **Size** | How large they are |
| **Vibrate on a press** | A light vibration whenever you press a button |
| **Show / hide button** | The small button at the top centre that hides or shows all the others |
| **Move the buttons** | Lets you place each button where you want it |
| **Reset** | Restores the original strength, size and vibration. Buttons you have moved stay where they are |

## The graphics driver

In our test, the game ran much more slowly with the driver built into the device. Before the first start, the app therefore offers three choices:

- **Play now with the included driver (recommended).** It needs no internet connection. In two tests of nine minutes each, with a second device connected, it ran without interruption, and in our comparison it was as fast as Swap2. The driver is Mesa Turnip 27.0.0-20261107-r3, free software (MIT), built by [The412Banner](https://github.com/The412Banner/Banners-Turnip).
- **Download Swap2 Turnip 0.1.2.** The driver is downloaded from its author's page, [mamcjr/Swap2-Turnip](https://github.com/mamcjr/Swap2-Turnip), and verified before use.
- **Use a driver I already have (.zip).** Select a driver file of your own.

You can change the driver later under **Settings > Graphics driver > Install**. It is used only by this app.

## For developers

`UPSTREAM` names the public source on which this version is based, `orbitals-android.patch` contains all our changes, and `build_app.sh` builds the app from both.

The app is based on [Banana Native](https://git.eden-emu.dev/moceure/BananaNative), which is itself based on nxnative, and was modified for Orbitals in 2026. This part of the project is licensed under the GNU General Public License, version 3 or later (`LICENSE`); the notices for all included components are in `NOTICE.md` and the full licence texts in `LICENCES-ORBITALS.txt`. This is a fan project and is neither made nor endorsed by the makers of Orbitals or by Nintendo.
