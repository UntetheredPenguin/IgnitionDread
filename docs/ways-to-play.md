# Ways to play

Orbitals is a co-operative game for two players. There are four ways to play it together:

![Four ways to play: together on one screen; at home on two devices; online when both of you have the game; online when only one of you has it](screens/ways.svg)

| | How you want to play | Who needs the game? | What to press |
|---|---|---|---|
| **1** | [Together on one screen](#1-together-on-one-screen) | One of you | **Play** |
| **2** | [At home, on two devices](#2-at-home-on-two-devices) | One of you | **Play** |
| **3** | [Online, and both of you have the game](#3-online-both-have-the-game) | Both | **Play Online** |
| **4** | [Online, and only one of you has the game](#4-online-only-one-has-the-game) | One of you | **Play Online** |

Whoever does not have the game uses **ExoLink**, a small app that shows the picture and works as a controller. It contains no part of the game, but making it requires a game file, so the player who has the game [makes it](../README.md#exolink-phones-handhelds-and-computers).

**Also on this page:** [changing the view](#changing-the-view), [frame rate](#frame-rate) and [reporting a problem](#reporting-a-problem).

## 1. Together on one screen
Connect two controllers and press **Play**. In the game, choose *Play Local*. You see a split screen, as on the console.

**With a second screen,** each player gets a screen of their own:

- **Mac with a second monitor or TV:** switch on *Second monitor* under *Settings, Two players*.
- **Android handheld with two screens,** or with a display connected by cable: this works by itself. See [Playing on two screens](../android-native/README.md#playing-on-two-screens).

## 2. At home, on two devices
The game runs on your device. The other player joins from a phone, handheld or computer with ExoLink, and each of you has a full screen.

1. Connect both devices to the same Wi-Fi network. If possible, connect a Mac to the router with a cable.
2. Press **Play** on the device that has the game.
3. On the other device, open ExoLink, tap the name of the first device and choose **Play as player 2**.
4. In the game, choose *Play Local*. If the game asks player 2 to join, press the buttons it shows: **A**, or **L + R** and then **A**.

This works by itself on a Mac and an Android handheld. On an iPhone, it is [an experimental feature](experimental.md#the-iphone-as-host-for-a-second-device).

### Your handheld as your own controller
You can also use a phone or handheld as **your own** controller, for example while the game is on your TV. You are then still player 1.

1. On a Mac or iPhone, first switch on *Phone or handheld as your controller* under *Settings, Two players*.
2. In ExoLink, choose **Use as my own controller** instead of *Play as player 2*.

A handheld with one screen starts with the other player's view, because yours is on the TV. A handheld with two screens shows your view at the top and the other player's at the bottom.

### More than one device
- **Mac:** two handhelds, one for each player. Connect player 1's handheld first. Another device takes the place of an earlier one.
- **Android handheld with the game:** up to four devices. Those without a player of their own only show the picture.

### If it does not work
| Problem | What helps |
|---|---|
| The other device is not listed in ExoLink | Use the same network on both devices, not a guest network, and allow access to the local network when asked. You can also choose *Type a Local Address* |
| The picture stutters | Set *Picture size on the other device* to 720p, or move closer to the router |
| The Wi-Fi connection drops | Wait: ExoLink tries to reconnect for 15 seconds |

## 3. Online: both have the game
Each of you runs the game on your own device. The full game on any device can play with the full game on any other. Please use the latest version on both.

### Step by step
1. **Find each other.** Open *Play Online* in the launcher (*Online play* on Android) and choose one of these:

   | Method | How it works |
   |---|---|
   | **Room code** | One of you hosts and gives the other the four words shown there. The other chooses to join and types them |
   | **Friends** | Add each other's friend code once. After that, just choose your friend |
   | **Quick Match** | Finds someone who is looking for a game at the same chapter. You will not know who it is |

2. **Press Play Online** in the launcher.
3. **Choose *Play Online* in the game.** You can do this at once, or when a message tells you that you are connected. One of you can do it, or both: the app decides who hosts and brings the other player into that game by itself. Finding each other usually takes a few seconds, but can take several minutes.

If the other player still has version 0.0.23 or older, the last step can take about 20 seconds.

### Choosing a chapter in Quick Match
| Choice | Whom you meet |
|---|---|
| **A chapter** | Players who want the same chapter |
| **Any chapter** | In the full game: players at every chapter your save has reached. In ExoLink: only hosts who chose *Any chapter* as well |
| **???** | Only players who chose it too. It appears once your save has reached the credits, or, in ExoLink, once you have reached them together with someone |

The full game starts with the latest chapter your save has reached, ExoLink with *Chapter 1*. With a room code or a friend, the chapter does not matter.

### Good to know
- **Each person controls only their own player.** If you connect a handheld, it can be your controller. Any further device only shows the picture.
- **To skip a film,** both of you hold **B**.
- **Either of you can pause** the game for both.
- **If one of you leaves the app for a moment,** the other game waits for up to two minutes.
- **If the connection is interrupted,** for example when a phone changes from Wi-Fi to a mobile network, both games wait for up to a minute and continue by themselves when the devices have found each other again. This needs version 0.0.26 or later on both. To stop waiting, hold **B**; the session is then over.
- **An orange gauge at the top left** is the game's own warning of a slow connection. Move closer to the router or use a cable.

## 4. Online: only one has the game
Your device runs the game and sends the picture to the other player's ExoLink app. ExoLink works on Android, iPhone, iPad, Windows, Linux and Steam Deck.

1. **You, with the game:** open *Play Online* and check that **Share my picture online** is on (it is at first). Choose a room code, a friend or Quick Match, press **Play Online**, and then choose *Play Online* in the game as well. When the other player has joined, the game opens the page for two players by itself.
2. **The other player:** in ExoLink, open **Over the Internet**, then enter the room code, choose the friend or press **Quick Match**. Until your game has started, their screen says that it is waiting for you.
3. If the game asks player 2 to join, they press the buttons it shows: **A**, or **L + R** and then **A**.

You are player 1, and the person with ExoLink is always player 2.

**This is more work for your device,** because it draws both views. A Mac reached 30 fps for each of you in our test, the Retroid Pocket 6 about 18. An iPhone gets hot quickly and slows down, so use a cooler. You also need a good upload speed, about 3 to 12 Mbit/s.

## Before you play online
- **Tested mostly at home.** Online play has been tested mostly within one home network, and twice over a mobile connection: with ExoLink and with two full games. Between two homes, the connection may fail.
- **What others can see.** To find each other, both apps use a public network, the BitTorrent DHT. It learns your internet address and a random-looking key, but neither your name nor which game you are playing. The other player's device also learns your address, so only play with people you trust. Everything the two devices send each other is encrypted.

### Sharing options
You find these on the online page of the launcher. **You can leave them as they are.**

| Option | At first | What it does |
|---|---|---|
| **Share my picture online** | On | Sends your picture to the other player if their device needs it. Without it, nobody can join you with ExoLink, and Quick Match may find fewer players |
| **Each device draws one player** (iPhone, Android) | Off | Your device draws only your view and shows the other player's as video, which is less work. The other player must share their picture; otherwise your device draws both views as usual. Switching this on also switches sharing on |
| **Always draw both player viewports** (Mac) | Off | Normally, the Mac shows the other player's view as their video. Switch this on and it draws both views itself, which is sharper but makes the Mac warmer. *D-pad right* changes it during play |
| **Allow matching with players who don't share their picture** | On | Switch it off if Quick Match should find only people who share. Friends and room codes always work |

On an iPhone, leave *Video in online play* in the advanced settings on.

## Changing the view
Every screen offers the same three views. **You change only the screen you are playing on,** never the other player's.

![R3 switches between your view, your view with the other player's as an inset, and split screen. L3 swaps the two players](screens/view_buttons.svg)

| Button | What it does |
|---|---|
| **R3** (press the right stick) | Next view, on the screen in your hands |
| **L3** (press the left stick) | Swaps the two players' views there |
| **D-pad up / down** (handheld as your controller) | Next or previous view on the Mac or TV |
| **D-pad left** (handheld as your controller) | Swaps the two players' views on the Mac or TV |
| **D-pad right** (online, when both have the full game) | Shows the other player's view either drawn by your device or as their video, if they share it. The video is sent only while it is shown. An Android device keeps the video while the other player is watching its picture, and always draws the view itself if a handheld is its controller |

In short: **the sticks change the screen in your hands, the D-pad changes the TV.** If you play directly on the Mac, R3 and L3 change its picture.

**Since 0.0.25** the D-pad no longer changes the view of the screen in your hands. Until 0.0.24, *D-pad right* did the same as R3, and *D-pad left* switched between drawn and video.

**When the other player's video pauses,** for example on a weak mobile connection, their last picture stays until the next one arrives. Your own view keeps running and nothing switches by itself. *D-pad right* changes between video and drawn whenever you like. **On a mobile connection, drawn usually looks better,** and the other device then stops sending its video.

The buttons do this only during play. In menus, during films and while loading, they work as the game intends. On a device with one screen, you can also tap the inset to swap the views.

**What you see at first:** split screen if you share one display, and your own view if you play on two devices or online. If two handhelds are the controllers, the TV shows a split screen.

On a handheld with two screens, the lower one goes dark while the upper one shows both views. Going back from split screen to your own view can take about three seconds.

## Frame rate
The game was made for 30 fps. **Online, it always runs at 30 fps, with one exception:** [two Macs can play at 60](#60-fps-online).

**On a Mac,** you can choose the *Frame rate* on the first page of *Settings*. This is what each player gets:

| How you play | 30 fps chosen | 60 fps chosen |
|---|---|---|
| Split screen on one display | 30 each | 60 each |
| One display, your view with the inset | 30 each | 30 each |
| With a phone, handheld or second monitor | 30 each | 30 each |
| Online | 30 each | 30 each, or 60 each between two Macs |

- **Why not 60 each with a second device or the inset?** The Mac then draws two full pictures instead of one, so its 60 pictures a second are shared between the two views. Choosing 30 gives you the same result with less heat.
- **These are the highest values.** In demanding scenes, or on a slower Mac, it can be less.
- **Changing the view does not change the speed** on a Mac.
- There is also an [experimental 120 fps switch](experimental.md#120-fps) for very fast Macs.

**On an iPhone,** 30 fps is the right choice. **On Android,** a single view runs at 30 fps and both views at about 18 to 24; see the [Android guide](../android-native/README.md).

### 60 fps online
This is experimental and works only between two Macs. **Both of you** need to:

1. set *Frame rate* to **60 fps** in the settings, and
2. switch on **60 fps (experimental)** on the *Play Online* page.

Otherwise, both games run at 30 fps, because the puzzles fall out of step if one game runs faster than the other.

At 60 fps, each Mac draws only its own player and shows the other player's view as their video. Leave *Share my picture online* on for this. Both games change to 30 fps for the rest of the session if one Mac cannot keep up. They also change to 30 fps if a phone or handheld is connected to your Mac and the other player does not share their picture.

## Reporting a problem
- **Mac:** *Tools, Bug Report* in the launcher
- **iPhone / iPad:** *Saves & Help, Generate a bug report* in the launcher
- **ExoLink:** *Options, Help, Generate a bug report*; on a computer, *Help* on the first page
- **Android, the full game:** *Settings, Advanced, Generate a bug report*
- **ExoLink Builder:** *Generate a bug report* on its page

The report contains the most recent log and your settings. Names, folders, addresses and codes are masked, you can read everything first, and nothing is sent automatically. Attach the report to a new issue on the project's page. Never attach game files.
