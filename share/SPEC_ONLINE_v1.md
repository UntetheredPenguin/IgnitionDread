# Orbitals online multiplayer: wire protocol, version 1 (written 2026-11-30, brought up to date for our version 0.0.25, 2026-12-27)

For anyone building a compatible client (for example another port of the game). Two apps that follow this document can find each other, connect, play
online, and stream video and sound to each other. Reference code: `dm/host/ldn_link.c` (link), `dm/host/ldn_rendezvous.c` (meeting point),
`dm/host/hle_ldnnet.c` (the game's virtual local-wireless network), `dm/host/hle_sharelink.c` (video over the link) and `share/PROTOCOL.md` (the share stream).
Cryptography: Monocypher 4 (X25519, Elligator 2, BLAKE2b, XChaCha20-Poly1305) and SHA-256. All integers are little-endian unless stated otherwise.

Compatibility rule: a change that an older app cannot follow bumps the version strings in this document ("orbitals-link-1", "ORH1", "orbitals-quick-1", ...),
so old and new apps never meet instead of meeting and failing.

## 1. Sessions

| Session | Apps | What crosses the link |
|---|---|---|
| Online play | both run the game | the game's local-wireless traffic (section 4); optionally each player's own view as video (section 5, "Video in online play") |
| Online GameShare (players see it as ExoLink over the internet) | a host runs the game; the other runs a viewer, the ExoLink app (no game files) | the share stream (section 5): video of both players' views, sound, the viewer's pad |

## 2. Finding the other app (meeting point)

The BitTorrent mainline DHT (BEP 5), on the link's own UDP socket. Each app announces itself (`announce_peer` with `implied_port` = 1, so the DHT stores the
NAT's mapping of the link socket) and asks for the others (`get_peers`) under a 20-byte key; every address returned is sent HELLOs (section 3), which also
opens both NATs (hole punching). DHT packets are told apart from link packets by their first byte, `d` (a bencoded dictionary). Bootstrap: the public routers
(router.bittorrent.com:6881, dht.transmissionbt.com:6881, router.utorrent.com:6881, dht.libtorrent.org:25401). The DHT learns an app's address and port, a
random node ID (new each run) and the key; no name and no version string.

Searching: start a round 3 s after start-up, then 5 s after each IPv4 round finishes, or 30 s after it started. A round still running is not restarted before
120 s (restarting resets the DHT library's per-node retry counts, so with dead nodes a round would never finish and never announce).

Three things we learned the hard way (25 and 27 Dec 2026):
- An app is announced only when its round ends, so do not wait long for a node that does not answer. We ask again after 2 s, three times at most; with the library's 10 s, two apps needed 43 s
  to find each other instead of 13 s.
- Friend and Quick Match keys contain the time: make them again when the day or the quarter-hour changes, or a waiting player is no longer found. An app with many tags must search all of them,
  for example 16 keys a round in turn.
- The DHT keeps returning addresses of apps that are long gone, your own earlier runs among them. Keep a short list (ours has 16 places) and let a new address take the place of the oldest. Up to 0.0.24 a full list
  ignored every new address, so a search could stay deaf for ever.

| Mode | Key (BLAKE2b, 20-byte output, of the UTF-8 string) | Notes |
|---|---|---|
| Room code | `orbitals-room-1\|<locator>` | code = four words `w1-w2-w3-w4` (each consonant-vowel-consonant-vowel); locator = `w1-w2` lowercase; `w3-w4` never leaves the app |
| Friend | `orbitals-friend-1\|<fp1 hex>\|<fp2 hex>\|<UTC day>` | fp = friend fingerprint (section 3.2), 10 bytes as 20 hex digits, the two sorted bytewise; UTC day = floor(unix time / 86400); keys for today and yesterday |
| Quick Match | `orbitals-quick-1\|<tag>\|<quarter>` | quarter = floor(unix time / 900); keys for this quarter and the last; one pair per tag (below) |

Quick Match tags: an app announces and searches every tag it offers; two apps meet when they share one. A tag is `<kind>|<chapter id>` or `<kind>|any`. An app that runs the game offers these kinds:

| Its player's choice | Kinds, in this order |
|---|---|
| Shares its picture (the default since 0.0.23) | `play`, `eff`, `lite` |
| Does not share its picture | `play` |
| Each device draws one player | `eff`, `play`, `lite` |
| Each device draws one player, only with people who share | `eff` |

- For each kind: `<kind>|any` plus `<kind>|<chapter id>` for every chapter its save has reached, or only `<kind>|<chapter id>` when its player picked one. Default choice since 0.0.24: the latest chapter the save has reached (a new save: SettlementInterior).
- A viewer (ExoLink, no save): `lite|<chapter id>` and `gameshare|<chapter id>` for the chapter picked, or the same with `any`. `gameshare` is the older name; a host need not offer it. Its default since 0.0.24: SettlementInterior.
- Offer `play` whenever you can: an app that offers `eff` alone meets only people who share.
- Chapter ids (the game's internal names, in the order of the game's chapters 1 to 11): SettlementInterior, FirstArrival, MusicHulk, ColourHulk, GravityHulk, PumpHulk,
  CargoShip, ShipGraveyard, FactoryTrench, SecretGardens, TogenBossFight. How far a save has reached: its ProfileSave's `HighestCheckpointName`. Players see "Chapter 1: The Settlement" and so on; only the ids go over the wire.
- **HangOut** (since 0.0.24): the bonus episode after the credits, shown to players as "???". Offer `<kind>|HangOut` only when the player chose it, which is possible only with a save that has reached it. It never belongs to `any`. Such an app says `reached=12`. An ExoLink app may offer it once a
  host's INFO has carried `"done":1` (PROTOCOL.md). We have not been able to check the checkpoint name against a finished save.
- **The chapter counts in Quick Match only.** With a friend or a room code say `ch=any` in 0xC1; otherwise two saves at different points are refused.
- Who hosts in Quick Match online play: if exactly one of the two saves has reached the chosen chapter, that app; otherwise the app whose HELLO key (Y, section 3) is bytewise lower. With a room code or a friend, the role the player chose.
- **An ExoLink player with a host in Play Online** (since 0.0.25). The host's player presses Play Online as always. If the partner says `full=0`, the host's app leaves the game's online lobby and opens the game's page for two
  players on one device by itself; the ExoLink player is player 2 there. Until the game has started, the host sends INFO `{"note":1}` (PROTOCOL.md), so that the ExoLink player knows what they are waiting for. Nothing in this section's messages changed.
- **Both players may open Play Online** (since 0.0.24). Each game then hosts and announces its network (`A`). The app that is not the host by the rule above hands its own game the invitation to the other's session, although that game is already in a lobby: the game leaves its lobby and joins. Tried
  again after 20 s; then the player is told to go back to the main menu. The host never moves, with one exception: if nobody has joined it 15 s after it saw the other's announcement, the partner is an app that does not know this rule, and the host gives way in the same way.

## 3. The link

One UDP socket (IPv6, IPv4 mapped). Packets:

| First bytes | Packet |
|---|---|
| `ORH1` | room-code HELLO: `ORH1` \| Y (32) \| tag (8 random bytes, new each run) = 44 bytes |
| `ORF1` | friend HELLO: `ORF1` \| E (32) \| S (32) \| tag (8) = 76 bytes |
| `0xD1` | DATA: `D1` \| counter (u64) \| MAC (16) \| ciphertext |
| `d` | DHT (section 2) |

HELLOs repeat every 250 ms until the first authenticated DATA arrives. At most 30 distinct HELLOs are tried per run, and at most one new one a second.
Inbound packets beyond 20 000 a second are dropped before any work. The link is lost after 15 s without an authenticated packet. An authenticated packet
from a new address moves the link there (a NAT rebinding).

### 3.1 Room code (and Quick Match, whose "code" is the public string `quick`): CPace
- sid = BLAKE2b-256(`orbitals-link-1`)
- code' = the code lowercased with spaces and dashes removed
- G = Elligator2-map(BLAKE2b-256(`orbitals-cpace-1` \| sid \| code'))
- y = 32 random bytes; Y = X25519(y, G); send Y in the HELLO
- K = X25519(y, Y'), where Y' is the other app's Y; reject an all-zero K
- lo = (Y < Y' bytewise); transcript = sid \| min(Y, Y') \| max(Y, Y')
- okm = BLAKE2b-512 keyed with K over the transcript; the app with lo sends with okm[0..32] and receives with okm[32..64]; the other app the reverse

### 3.2 Friend
- Each app has a permanent X25519 key pair (s, S). Fingerprint fp = SHA-256(`orbitals-friend-1` \| S)[0..10].
- Friend code: fp's 80 bits in 16 Crockford base32 characters (`0123456789ABCDEFGHJKMNPQRSTVWXYZ`), most significant bit first, as `XXXX-XXXX-XXXX-XXXX`.
  When reading one, ignore dashes and spaces, read I and L as 1 and O as 0.
- HELLO carries an ephemeral E = X25519 public key of e, and S. Accept it only when fp(S) is the friend's.
- lo = (S < S' bytewise). dh = [X25519(e, E'), X25519(s, S'), X25519(e_lo, S_hi), X25519(s_lo, E_hi)]; reject if any is all zero.
- K = BLAKE2b-256(dh[0] \| dh[1] \| dh[2] \| dh[3])
- transcript = `orbitals-friend-kx-1` \| S_lo \| E_lo \| S_hi \| E_hi
- okm = BLAKE2b-512 keyed with K over the transcript; directions as in 3.1 (lo = the app with the lower S)

### 3.3 DATA
- XChaCha20-Poly1305: key = this direction's key; nonce = counter (u64) followed by 16 zero bytes; associated data = the single byte `D1`.
- The counter starts at 1 after keys are derived and increases by one per packet. The receiver keeps a 64-packet replay window.
- The plaintext is one message, at most 2048 bytes:
  - `K` (1 byte): keepalive, sent every second
  - first byte an ASCII capital letter: the game's virtual network (section 4)
  - first byte `0xD5`: video and sound (section 5)

## 4. The game's virtual local-wireless network (online play)

The game believes it is in local-wireless (ldn) play: an access point (the host) at 169.254.1.1 and a station at 169.254.1.2, mask 255.255.0.0.
Messages: one type letter, then the body. Layouts of NetworkInfo (0x480 bytes) and NodeInfo follow Switchbrew's "LDN services".

| Type | Body | Sent by / when |
|---|---|---|
| `A` | NetworkInfo (0x480) | access point, every 500 ms (advertisement) |
| `J` | 0x24 bytes: the station's user name (0x20, zero-padded) and 4 bytes | station, to join |
| `W` | u32 the station's address (169.254.1.2) \| NetworkInfo (0x480) | access point, welcome |
| `D` | u32 source address, u16 source port, u32 destination address, u16 destination port, payload (at most 1900 bytes) | either: one UDP datagram of the game |
| `I` | the game's invitation data (at most 1800 bytes) | either |
| `B` | (empty) | either: leaving |

Every message is checked for its exact size and for the state it may arrive in; `D` must come from the other node's address and go to ours or to broadcast.

## 5. Video and sound over the link (`0xD5` messages)

The stream is the share protocol of `share/PROTOCOL.md` (messages: u8 type, payload). Over the link it is cut into packets; byte 1 = kind, byte 2 = the role
the packet is for (0 = the receiver of the picture, 1 = its sender), byte 3 = flags.

| Kind | Layout | Use |
|---|---|---|
| `V` | `D5 'V' 0 flags` \| u32 seq \| u32 frame id \| u16 index \| u16 count \| u32 time \| u32 0 \| up to 1100 bytes of the VIDEO payload | one video frame in `count` pieces; flags bit 0 key frame, bit 1 stream 1. `time` (since 0.0.26): the sender's clock in ms when the piece was first sent, never 0; 0 in a re-sent piece and from older apps |
| `C` | `D5 'C' to 0` \| u8 type \| payload | one share message in one packet (control, sound) |
| `N` | `D5 'N' 1 0` \| u16 n \| u16 0 \| u32 seq[n] | receiver: missing pieces, asked for at once, then up to 3 times more, 1.25 round trips + 15 ms apart (at least 40 ms); not at all while more than 30 % of the pieces are missing |
| `K` | `D5 'K' 1 0` | receiver: a key frame please (after skipping a frame not complete 2.5 round trips + 40 ms, 150 to 700 ms, after a newer one began); while none completes, again after 300 ms, then twice as long each time up to 2.4 s |
| `R` | `D5 'R' 1 0` \| u32 pieces received \| u32 pieces re-asked \| u32 pieces lost \| u32 frames skipped \| u32 delay + 1 | receiver, every 250 ms (counts since the last report). `delay` (since 0.0.26): how many ms longer than at best the pieces travelled on average, from `time`; 0 = not known. A sender must accept the report without it |

Sender: starts at 3000 kbit/s and paces key frames at twice the current rate; the last 4096 pieces are kept. **Re-sent pieces may use at most a quarter of the video rate**;
requests beyond that are dropped (without this limit a phone on 4G sent more than 60 Mbit/s of repeats). Rate, decided every second: a delay above 90 ms → 20 % less; heavy loss
(more than 12 % gone or 30 % re-asked; without a delay report more than 5 % or 12 %) or more than 150 ms waiting to be sent → 30 % less, down to 400 kbit/s; three calm seconds
(delay below 45 ms) → 15 % more, up to 12000 kbit/s. The rate must reach the encoder of the stream that is really sent. The encoder follows through
SETTINGS `{"kbps":N}`.

Rumble: RUMBLE (type 0x08, u8 strength 0..255, the client player's motors) goes as a `C` packet like other control messages.

The first message after the link is up, once a second for 10 s: 0xC1 "v1 full=<0|1> share=<0|1> eff=<0|1> ch=<chapter|any> reached=<n> step=<n> max=<n> cp=<checkpoint>" (each app's
choices; the fields may come in any order, unknown ones are ignored). The game's virtual network starts only when both apps' choices allow the pair (or after 3 s without a choices message: an older app). Quick Match pairs
that are not allowed drop the link; room and friend codes keep it and show a note (the rules are in 5.0). `step` (since 24 Dec 2026) = game steps a second; one app above 45 and one at 45 or below never start the
game's network, however they met; a missing `step` (older app) is accepted. `max` (since 24 Dec 2026) = the highest step the app offers: 60 only if its player allowed 60 fps online, otherwise the same as `step`.
If both apps run the game and both say `max=60`, both change their game to 60 before the game's network starts; in every other case both stay at 30. A view is sent to an app in efficiency mode (eff=1), to a lite app (full=0), and, while both games run at 60, to the partner; since 0.0.24 only if this app's player shares (`share=1`).

### 5.0 Which pairs are allowed, and who controls what (since 0.0.23)
| Pair | Allowed |
|---|---|
| Two apps with the game | always, whether they share or not, unless their steps clash (`step` above) |
| An ExoLink app and an app with the game | when the app with the game says `share=1` |
| Two ExoLink apps | no: nobody runs the game |
| Chapters | Quick Match only: a chosen later chapter needs a partner who has reached it |

**`eff=1` is a wish, never a condition.** Send `eff=0` at first. Say `eff=1` only after the partner's own 0xC1 has said `full=1 share=1`; the message is repeated once a second, so the partner learns it with the next one. If the partner does not share, draw both
views yourself. Never refuse a partner because of `eff`, whichever side says it. The reason: 0.0.22 and older turn an app away that says `eff=1` to an ExoLink app or to a game that does not share, and Quick Match then found almost nobody.

**An ExoLink partner is always player 2, and the host decides everything else.** From a client that came over the link the host accepts:
- PAD, for player 2 only
- VIEW, for stream 0 (player 2's view) and stream 1 (player 1's view)
- KEYFRAME and PING
- from SETTINGS only `fov` (its own view), `pan`, `info` and `kbps`

It ignores `gamepad`, `padview` and every other wish that would change the host's player, menus, views or screen.

**Frame rate with an ExoLink partner.** Only one game runs, so nothing can go out of step. A host that draws the two players in turns runs its game at 60 while the ExoLink app is linked (30 for each player) and goes back to 30 without it. A host that draws one wide
picture for both stays at 30. A partner with the game always follows the `step` and `max` rules.

### 5.1 Staying together: loading, skipping, pausing
An app that does not know these messages ignores them; skips are then not in step and a pause ends the session.

| First byte | Text after it | Sent | Rule |
|---|---|---|---|
| `0xC2` | `v1 play=<0\|1> b=<0\|1>` | every 100 ms and on a change | `play` = this game has laid out the two players' views and shows no movie. In today's apps it turns 1 several seconds BEFORE a loading screen ends, so it does not mean that the player has control, `b` = its player holds B. Holding B to skip reaches the game only while the partner holds it too, or has been in play for more than 10 s. A message older than 5 s does not count. A press under 0.35 s is "back" in a menu and always passes |
| `0xC3` | `v1 id=<n> paused=<0\|1> hold=<s>` | when the app goes to the background and when it returns | the partner stops its own game's clock and offers "Stop waiting"; it waits `hold` seconds at most (120) |
| `0xC3` | `v1 id=<n> ended=1` | by the waiting side | it has stopped waiting: the session is over |
| `0xC6` | one byte: bit 0 "I hear you", bit 1 "I am asking" | while a silent link is searched for, twice a second with bit 1; answered at once without it | the search ends only when the partner has set bit 0: a changed network can carry packets one way only. Used only with a partner whose choices (0xC1) say `two=1` (since 0.0.26) |
| `0xC5` | `v1 rate=30` | ten times in ten seconds, by an app that agreed on 60 and cannot hold it | both games go down to 30 and stay there until the link ends |

**Frame rate.** Both games must advance at the same nominal rate. 30 against 60 steps a second puts puzzles out of step from the start of a level. Online play uses 30 on both sides, or 60 on both if both offered it (`max=60` above; so far used between two Macs only); a device that
only reaches 20-24 stayed in step with one at 30 in our tests.

**At 60, each app draws only its own player's view** (since 0.0.24) and shows the other player's as the partner's video, on its own screen and on a handheld connected at home. If a handheld is connected and the partner says `share=0`, the app sends 0xC5: both games go to 30, and it draws both views itself.

Control messages are not re-sent: a receiver repeats VIEW (and its other settings) every second.

Sound:
- Online play: none (each app plays its own game's sound).
- Online GameShare: AUDIO_OPUS (type 0x07): u64 pts in µs, then one Opus packet of 10 ms (480 frames), 48 kHz stereo, 256 kbit/s, pre-skip 312. Raw AUDIO
  (0x03, 1920 bytes of PCM) is local-network only: it does not fit one internet packet.

Video in online play (both run the game): each app sends its own player's view as stream 0 and shows the other's (DM_SHARE_LINK, on by default in online
play). The other player's view is captured without the game's interface and prompts, because it is normally the small picture.

**Shown large, it needs the interface** (since 0.0.24): the receiving app sends SETTINGS `{"large":1}` while it shows the partner's video whole or as half of a split screen, also when it passes it on to a handheld at home that does, and `{"large":0}` otherwise: on every change and once a second, because the link does not resend. The sender then includes the interface, or leaves it out. A sender that never got `large` leaves it out; an older one ignores the field.

**Sent only while it is shown** (since 0.0.26): the same message also says `"want":0` while the partner's video is shown nowhere (their view is drawn by the receiver, or only its own view has been on the screen for 10 s of play), else `"want":1`. With 0 the sender neither encodes nor sends that stream; with 1 it goes on with a key frame. A receiver that wants it again also asks for a key frame and keeps what it shows until that frame has come. An app that never says `want` gets the video all the time.

## 6. Version history
- v1 (2026-11-30): this document.
- 2026-12-27 (0.0.26): `V` carries the time it was sent, `R` the delay (both optional, older apps work as before); limit for re-sent pieces; new rate rule. A link that is silent for
  2.5 s searches at the meeting point again and sends its sealed keepalives to every address known; the session moves to the address that answers. Meanwhile both games wait (0xC3), 60 s at most.
- 2026-12-24: 0xC2, 0xC3 and the frame rate rule described (already sent by the reference apps; no change on the wire).
- 2026-12-25: advice on search rounds and keys (section 2; no change on the wire).
- 2026-12-25: `max` in 0xC1 and message 0xC5 described (sent by the reference apps since 0.0.21; older apps ignore both).
- 2026-12-25, reference apps 0.0.23: section 5.0 (allowed pairs, `eff` as a wish, player 2 only) and the Quick Match kinds. No message changed; the rules for answering them did.
- 2026-12-25, reference apps 0.0.24: both players may open Play Online; the chapter counts in Quick Match only, new default chapter, HangOut; views at 60; who hosts described completely; the optional SETTINGS field `large` (section 5). Nothing else in the messages changed.
- 2026-12-27, reference apps 0.0.25: Play Online with an ExoLink player; a full address list lets its oldest entry go (both section 2); from PROTOCOL.md the optional fields INFO `note`, HELLO `app` and the flags byte of VIEW, which also cross the link. 0.0.24 and 0.0.25 work together.
- 2026-12-27, reference apps 0.0.26: message 0xC6 and the field `two=1` in 0xC1; a new exchange key after every lost link; the SETTINGS field `want` (section 5); the video's rate follows the delay of the way (down above 60 ms over the best, up below 30 ms) and stays under 2 Mbit/s while the partner shows it small. Older apps ignore the new parts and work as before.
