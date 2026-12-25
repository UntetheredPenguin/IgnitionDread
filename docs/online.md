# How online play works

This page provides technical background. For instructions, see [Ways to play](ways-to-play.md#playing-online).

## The idea

On the console, Orbitals offers two ways to play with someone on another device:
- **Play Online** uses Nintendo's online service (NPLN) and requires a Nintendo account. It is not used here.
- **Local wireless** lets two consoles in the same room find each other directly. One creates a session, the other searches for it and joins, and Unreal Engine's normal networking carries the gameplay.

Our online mode builds on the **local wireless** code that is already in the game. The app replaces the console's local wireless service (`nn::ldn`) with its own version, which sends the packets to the other player's app over the internet instead of by radio. To the game, the other player appears to be in the same room.

Only the game's own small gameplay packets (positions, inputs and lobby state, replicated by Unreal Engine) and a few control messages of ours are sent over the internet. If the other device needs it and picture sharing is on (the default on a Mac), a device also sends the picture of its own view, encrypted in the same way. No game sound is transmitted.

## What the app changes in the running game

On the Mac and iPhone, all of this is part of the nxnative host (`dm/host/hle_ldnnet.c`, `dm/host/netlan_mac.c`, `dm/host/hle_net.c`) and is active only when online play is switched on.

| Area | Change |
|---|---|
| Network services | The console's network test reports a connection. Name lookups are answered **only** for numeric addresses and for the "any address" used when listening. All other names, including Nintendo's, are refused, so nothing reaches Nintendo. |
| Account | The online account checks succeed with a random account ID that changes every time the game starts. No real account is involved. |
| Play Online | The game is instructed to create a **local wireless** session (`ShouldMakeLANSession`), and the online sign-in is reported as successful. The host then sees the game's normal online lobby: "PLAYER 1 Host, PLAYER 2 Invite player to continue". |
| Invitation | As soon as the joining app detects the host's network, it passes an invitation to its own game. In Orbitals, an invitation is a short piece of JSON, `{"SessionId": "<32 hex digits>"}`, and the session ID is taken from the data advertised by the host. The host therefore never has to press INVITE; if they do, the joining app ignores the second invitation. |
| Joining | When the invited game asks for its friend's session, the app answers with the game's own local wireless search, which finds the host through our link. The game then joins as it would in the same room. |
| Gameplay | The game's network driver, normally Nintendo's `NPLNNetDriver`, is replaced by Unreal's standard `IpNetDriver`, which runs over the virtual network (host 169.254.1.1, guest 169.254.1.2). |

## How players find each other

- **Friend codes.** Each app creates an X25519 key pair when it is first used and stores it in its private data. The friend code is the first 80 bits of SHA-256("orbitals-friend-1" | public key) in Crockford base32. Once both players have added each other's code, the two apps meet in the BitTorrent DHT under BLAKE2b("orbitals-friend-1" | both fingerprints, sorted | UTC day), using the current and the previous day. Only these two apps can derive that location, and it changes daily. The first message carries a fresh ephemeral key and the static key, and an app accepts it only if the fingerprint of the static key belongs to the chosen friend. The session keys are derived from four Diffie-Hellman results (ephemeral-ephemeral, static-static and both combinations), so they are new for every session and available only to the holder of the friend's secret key.
- **Room code.** The host's app displays four invented words, such as `kato-mire-subo-lane`, which the other player enters. The two apps look for each other in the BitTorrent DHT under a key derived from the code and then perform a password-authenticated key exchange (CPace). Without the code, nobody can complete it. The DHT sees only random-looking data and the two internet addresses.
- **Quick Match.** Apps looking for a game announce themselves in the same DHT under a key derived from the game's version. When two of them meet, they agree on fresh keys. Neither player knows who the other is.
- **Connection.** The apps communicate directly over UDP, using IPv4 or IPv6, and open the connection from both sides at the same time ("hole punching"). There is no relay server, so if both routers block this, the players cannot connect.
- **Encryption.** Every packet is encrypted and authenticated with the session key (XChaCha20-Poly1305). Packets from anyone else are discarded before they reach the game.

## Security

1. Only the matched player's address and key are accepted.
2. Our message format is small and fixed (type, length, payload). It is checked strictly, limited in size and rate, and has been fuzz-tested.
3. The game receives only data packets of a plausible size, presented as UDP from the other player's virtual address.
4. When built with online play, the Mac app runs in the macOS App Sandbox, with access to the network, controllers, the microphone and the folder chosen by the player. iOS apps are always sandboxed.
5. There is no server of ours, so there is nothing to attack and nothing that records who is playing.

## What has been tested

All tests took place within one home network, using our own meeting point instead of the public one.

| Test | Result |
|---|---|
| Mac and iPhone, by room code | Both players reached the level and could move; 30 fps on both sides |
| Mac and iPhone, by friend code and Quick Match | The same result |
| Two copies on one Mac at 60 fps | The first puzzles worked and stayed in step during about 20 minutes of play |
| Mac and Android, by room code, friend code and Quick Match | The same result |
| Sending each player's picture to the other, and the view buttons | Works |
| An incorrect room code, or an app with a different key | Never connects |
| One player's game closes | The other player is notified after about 20 seconds and returned to the menu |
| A player leaves and joins again | Works |
| 200,000 random and corrupted packets (with AddressSanitizer and UBSan) | No faults, and no connection was ever established |
| Corrupted session data and invitations | Discarded before the game reads them |

**Not tested yet:** play between two homes, the public DHT, an iPhone with an Android device, 60 fps between two separate Macs, and sessions of more than about 20 minutes.
