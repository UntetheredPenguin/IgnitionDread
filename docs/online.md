# How online play works

This page provides technical background. For instructions, see [Ways to play](ways-to-play.md#3-online-both-have-the-game).

## The idea

On the console, Orbitals offers two ways to play with someone on another device:
- **Play Online** uses Nintendo's online service (NPLN) and requires a Nintendo account. It is not used here.
- **Local wireless** lets two consoles in the same room find each other directly. One creates a session, the other searches for it and joins, and Unreal Engine's normal networking carries the gameplay.

Our online mode builds on the **local wireless** code that is already in the game. The app replaces the console's local wireless service (`nn::ldn`) with its own version, which sends the packets to the other player's app over the internet instead of by radio. To the game, the other player appears to be in the same room.

Only the game's own small gameplay packets (positions, inputs and lobby state, replicated by Unreal Engine) and a few control messages of ours are sent over the internet. If the other device needs it and picture sharing is on (the default), a device also sends the picture of its own view, encrypted in the same way. Since version 0.0.26, it does so only while the other device shows it. Between two full games, no sound is transmitted: each game plays its own.

**ExoLink over the internet** works differently. Only one game runs, on the host. It sends the picture and sound to ExoLink and receives the other player's button presses, through the same encrypted connection. The host chooses *Play Online* as usual; the app then opens the game's page for two players on one device by itself. There is no second game that has to stay in step.

## What the app changes in the running game

On the Mac and iPhone, all of this is part of the nxnative host (`dm/host/hle_ldnnet.c`, `dm/host/netlan_mac.c`, `dm/host/hle_net.c`) and is active only when online play is switched on.

| Area | Change |
|---|---|
| Network services | The console's network test reports a connection. Name lookups are answered **only** for numeric addresses and for the "any address" used when listening. All other names, including Nintendo's, are refused, so nothing reaches Nintendo. |
| Account | The online account checks succeed with a random account ID that changes every time the game starts. No real account is involved. |
| Play Online | The game is instructed to create a **local wireless** session (`ShouldMakeLANSession`), and the online sign-in is reported as successful. The host then sees the game's normal online lobby: "PLAYER 1 Host, PLAYER 2 Invite player to continue". |
| Invitation | As soon as the joining app detects the host's network, it passes an invitation to its own game. In Orbitals, an invitation is a short piece of JSON, `{"SessionId": "<32 hex digits>"}`, and the session ID is taken from the data advertised by the host. The host therefore never has to press INVITE; if they do, the joining app ignores the second invitation. |
| Both open Play Online | Both games then host. The two apps agree on one host by the same rule, and the other app passes the invitation to its own game, which accepts it in its own lobby and joins. If the partner is an app of version 0.0.23 or older, which does not do this, the host itself gives way after 15 seconds. |
| Joining | When the invited game asks for its friend's session, the app answers with the game's own local wireless search, which finds the host through our link. The game then joins as it would in the same room. |
| Gameplay | The game's network driver, normally Nintendo's `NPLNNetDriver`, is replaced by Unreal's standard `IpNetDriver`, which runs over the virtual network (host 169.254.1.1, guest 169.254.1.2). |

## How players find each other

- **Friend codes.** Each app creates an X25519 key pair when it is first used and stores it in its private data. The friend code is the first 80 bits of SHA-256("orbitals-friend-1" | public key) in Crockford base32. Once both players have added each other's code, the two apps meet in the BitTorrent DHT under BLAKE2b("orbitals-friend-1" | both fingerprints, sorted | UTC day), using the current and the previous day. Only these two apps can derive that location, and it changes daily. The first message carries a fresh ephemeral key and the static key, and an app accepts it only if the fingerprint of the static key belongs to the chosen friend. The session keys are derived from four Diffie-Hellman results (ephemeral-ephemeral, static-static and both combinations), so they are new for every session and available only to the holder of the friend's secret key.
- **Room code.** The host's app displays four invented words, such as `kato-mire-subo-lane`, which the other player enters. The two apps look for each other in the BitTorrent DHT under a key derived from the code and then perform a password-authenticated key exchange (CPace). Without the code, nobody can complete it. The DHT sees only random-looking data and the two internet addresses.
- **Quick Match.** Apps looking for a game announce themselves in the same DHT under keys derived from the chapter and from the kinds of player they can play with (full games, full games that share their picture, ExoLink). Two apps meet if they have a key in common. When two of them meet, they agree on fresh keys. Neither player knows who the other is.
- **Connection.** The apps communicate directly over UDP, using IPv4 or IPv6, and open the connection from both sides at the same time ("hole punching"). There is no relay server, so if both routers block this, the players cannot connect.
- **Encryption.** Every packet is encrypted and authenticated with the session key (XChaCha20-Poly1305). Packets from anyone else are discarded before they reach the game.

## Security

1. Only the matched player's address and key are accepted.
2. Our message format is small and fixed (type, length, payload). It is checked strictly, limited in size and rate, and has been fuzz-tested.
3. The game receives only data packets of a plausible size, presented as UDP from the other player's virtual address.
4. When built with online play, the Mac app runs in the macOS App Sandbox, with access to the network, controllers, the microphone and the folder chosen by the player. iOS apps are always sandboxed.
5. Whoever joins over the internet can control only their own player. Requests to control the host's player, view or settings are ignored.
6. There is no server of ours, so there is nothing to attack and nothing that records who is playing.

## What has been tested

Almost all tests took place within one home network, using our own meeting point instead of the public one. The two exceptions are marked in the table.

| Test | Result |
|---|---|
| Mac and iPhone, by room code | Both players reached the level and could move; 30 fps on both sides |
| Mac and iPhone, by friend code and Quick Match | The same result |
| Both players open Play Online, Mac and Android | Joined within about 4 seconds, with the Mac as host and with the Android device as host; both reached the level |
| Both players open Play Online, two copies on one Mac | Joined after about 4 seconds, whether at the same time or one after the other; about 19 seconds with version 0.0.23 as the partner |
| Two copies on one Mac at 60 fps, a controller with two screens connected to one of them | Both games held 60 fps; each screen of the controller received 60 pictures a second. When the other player did not share their picture, both games changed to 30 fps together |
| Two copies on one Mac at 60 fps | The first puzzles worked and stayed in step during about 20 minutes of play |
| Mac and Android, by room code, friend code and Quick Match | The same result |
| iPhone and Android, by room code | The same result |
| ExoLink on a computer, joining a Mac by room code | 30 fps for each player, with sound |
| ExoLink on a computer, joining a Retroid Pocket 6 | Plays, at about 18 fps |
| ExoLink on an iPhone over a mobile connection, joining a Mac at home by Quick Match (version 0.0.24, public meeting point) | Joined and played, with occasional hitches on a poor connection. A picture that stood still in films has been fixed since |
| iPhone and Mac, both with the full game; the iPhone changes from Wi-Fi to a mobile network and back (version 0.0.26, public meeting point) | The same session continued after 15 seconds, and after 3 seconds on the way back. On the mobile connection, the iPhone's video was soft and paused at times; drawn by the Mac, the view stayed sharp |
| ExoLink online and a second device at the host's home (Mac) | Both work at the same time; neither can control the other's player |
| Sending each player's picture to the other, and the view buttons | Works |
| An incorrect room code, or an app with a different key | Never connects |
| One player's game closes or crashes | The other player was notified after about 20 seconds and returned to the menu (measured before version 0.0.26). Since then, the game first waits for up to a minute, in case the connection comes back |
| A player leaves and joins again | Works |
| 200,000 random and corrupted packets (with AddressSanitizer and UBSan) | No faults, and no connection was ever established |
| Corrupted session data and invitations | Discarded before the game reads them |

**Not tested yet:** two full games in two different homes, 60 fps between two separate Macs, and sessions of more than about 20 minutes.
