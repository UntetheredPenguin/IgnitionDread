# Orbitals Share protocol (v1)

The Mac (or any nxnative host started with `DM_SHARE=1`) runs the game and streams it to one light client on the local network; the client's controller is **player 2**.
Host side: `nxnative/dm/host/share_apple.m`. Clients: `share/android` (Java), `share/ios` (Swift), `share/pc` (Python), `tools/exolink_pc` (Go). Test client: `share/test_client.py`.

## Finding the host
- Bonjour / mDNS service type `_dmshare._tcp`, instance name `Orbitals on <Mac name>`, port in the record.
- Or ask by UDP, for networks that block Bonjour: broadcast the 8 bytes `D5 '?' 00 00` + 4 bytes of your choice to port 47800. A host answers `D5 '!'`, u8 online (1 = in online play), u8 name length, your 4 bytes, u16 TCP port (**big-endian**), the name (UTF-8).
- Or connect by address: default TCP port **47800**.

## Framing
One TCP connection, `TCP_NODELAY`. Every message, both ways:

| bytes | field |
|---|---|
| 4 | `len`: u32 little-endian, the length of `type` + `payload` |
| 1 | `type` |
| len − 1 | `payload` |

All integers are little-endian.

## Host → client
| type | name | payload |
|---|---|---|
| 0x01 | HELLO | UTF-8 JSON: `{"v":1,"game":"Orbitals","codec":"h264","width":1920,"height":1080,"fps":60,"audio_rate":48000,"audio_channels":2,"player":2}`. `fps` is the upper limit of the stream, not its real rate: the rate changes during play, so take it from the frames' time stamps. Optional `"app":"0.0.25"` (since 0.0.25) = the version of the host's app: a client that is older may tell its player |
| 0x02 | VIDEO | u8 flags (bit 0 = key frame, bit 1 = stream 1, the other player's view), u64 pts µs, then one H.264 access unit in **Annex B** (start codes `00 00 00 01`). Key frames carry SPS and PPS first. No B-frames. |
| 0x03 | AUDIO | u64 pts µs, then 480 frames (10 ms) of s16 stereo interleaved at 48 kHz |
| 0x04 | PONG | the 8 bytes of the PING it answers |
| 0x07 | AUDIO_OPUS | u64 pts µs, then one Opus packet: 10 ms (480 frames), 48 kHz stereo, pre-skip 312. Only over the online link (online GameShare, 256 kbit/s, DM_SHARE_OPUS_KBPS); the local stream keeps AUDIO. Clients that do not know it ignore it |
| 0x05 | INFO | UTF-8 JSON, sent on a change and after each SETTINGS: this player's settings as the host sees them, and what else the client should know. See *The fields of INFO* below |
| 0x06 | LAYOUT | u8: 1 = two views (split play), 0 = one picture for both players (menus, films, loading): stream 1 is black then and the client shows stream 0 full, on its main (top) screen only, with view switching off; the player's choice comes back with 1. A host sends it to each new client and on every change |
| 0x09 | NOTICE (since 0.0.26) | u8 kind, u8 seconds left, then UTF-8 text: the title, a line break and the note. A card the host shows over the game, for a device that is the host's own controller. Kind 0: the card is closed. 1: a notice, which B closes. 2: the game waits for the other player, and B held for 1 second stops the wait. The client shows the card on its main screen with the time left and sends its buttons as always: the host closes the card. Clients that do not know it ignore it |
| 0x08 | RUMBLE | u8 strength 0..255: the stronger of the client player's two motors, sent on each change (0 = stop). The client may scale it or ignore it |

**The fields of INFO.** Our ExoLink apps treat a missing field as the last column says.

| Field | Meaning | If it is missing |
|---|---|---|
| `fov`, `fov_min`, `fov_max` | this player's field of view and its limits | 1, -0.6 and 3 |
| `fov_default` | the host's own default (our Android host sends it) | the last value stays; a client without a saved value of its own takes `fov` |
| `fs`, `across`, `high`, `game_across`, `fov2`, `across2` | whether a view fills the picture, and angles in degrees for the client's menu; `fov2` and `across2` belong to the other player's view | may be left out |
| `side` | this player's half in the game's split screen: 0 left, 1 right. A client that puts a split screen together uses it | the last value stays |
| `pads` | how many handhelds are controllers. 2: the TV shows both players, so each handheld starts with its own view. 1: it is the only one and starts with the other player's view | 1 |
| `done` (since 0.0.24) | 1: the host's save has reached the credits, so this client may offer the bonus episode in Quick Match from now on, also after a restart | nothing changes |
| `note` (since 0.0.25) | what the client says over the picture until the next INFO. 0 or absent: nothing. 1: the host is still in its menus ("Waiting for the host to start the game", for a player who joined online). 2: this device is the host's own controller, and somebody with ExoLink has joined online ("Press Play Online to start") | nothing is shown |

An INFO that holds only `note` changes nothing but that message: leave all other values as they are.

The host drops video (never queues it) when the link falls behind, and resumes at the next key frame. The first frame after connecting is a key frame.

## Client → host
| type | name | payload |
|---|---|---|
| 0x10 | HELLO | UTF-8 text: the client's name (logged) |
| 0x11 | PAD | u64 buttons, then i32 lx, ly, rx, ry (−32767..32767, **up and right positive**). Send on every change, and at least every 100 ms while anything is held |
| 0x12 | KEYFRAME | empty: ask for a key frame (after a decoder error) |
| 0x13 | PING | 8 bytes, echoed back as PONG (round-trip time) |
| 0x14 | SETTINGS | UTF-8 JSON, any of: `{"fov":1.2}` (`null` = the host's default; a client with no saved value sends none), `{"pan":0/1}`, `{"info":1}` (asks for a fresh INFO), `{"gamepad":1}`, `{"want":0/1}` (online between two full games: SPEC_ONLINE_v1.md, section 5), `{"large":0/1}` (online between two full games only, SPEC_ONLINE section 5), `{"padview":0..2}` (old apps; new ones do not send it). Unknown keys are ignored |
| 0x15 | VIEW | u16 w, u16 h, u8 stream (optional, 0), u8 flags (optional, 0; since 0.0.25: bit 0 = the receiver shows both views side by side): the area the stream is shown in; the host encodes that shape, at most 1920x1080. Stream 1 asks for the other player's view (VIDEO flags bit 1), 0 x 0 stops it. **The larger of the two is the picture shown large** (since 0.0.24): it carries the game's interface and prompts, the other one none; with equal areas it is stream 0. **Side by side (flags bit 0, sent with both streams): both carry the interface.** A host must accept 4, 5 or 6 bytes. So send both sizes again whenever the player swaps the views. Send on a change only, never on a timer (except over the online link, which does not resend) |

Button bits (`nxnative/dm/host/dm_input.h`, Switch layout: A right, B bottom, X top, Y left):

| bit | button | bit | button |
|---|---|---|---|
| 0 | A | 8 | ZL |
| 1 | B | 9 | ZR |
| 2 | X | 10 | Plus |
| 3 | Y | 11 | Minus |
| 4 | Left stick click | 12 | D-pad left |
| 5 | Right stick click | 13 | D-pad up |
| 6 | L | 14 | D-pad right |
| 7 | R | 15 | D-pad down |

When the client disconnects, player 2's buttons are released and the controller slot is freed.

## Several clients at once (0.0.23, 25 Dec 2026)
The messages are the same; this is about what a host does with more than one client.
- **Encode each view once, not once per client.** There are never more than two views. Each client gets copies of the view it asked for. "Own view" and "stream 1" are relative to the client: the same encoded view is stream 0 for one client and stream 1 for another (VIDEO flags bit 1).
- **At home:** the first client is player 2, or player 1's controller if it sends `{"gamepad":1}`. Our Android host takes up to four clients; the Mac and iPhone take two at home and one over the online link.
- **In online play each person has one controller, for their own player.** At the host's end one client can be player 1's controller. Every other client at home is a screen: it gets pictures and sound, its views work, and its PAD messages are ignored. Player 2 belongs to the person online alone.
- Decide this by the mode in which the game was started, not by who is connected at the moment. Otherwise a short loss of the link hands the other person's player to a device at home.

## UDP media (29 Nov 2026)
Why: on the single TCP connection a lost Wi-Fi packet near the end of a burst waited for the 230 ms retransmission timeout, and every byte behind it (both screens and the
sound) waited too: 140-240 ms freezes on both screens at once, then a rush (measured: 408 KB retransmitted in 96 separate seconds at 15 Mbit/s). With UDP a loss costs one
small resend, or at worst one skipped frame until the next key frame.

- The host's HELLO gains `"udp":<port>` (the same number as TCP) and `"udp_token":<u32>`. An older client ignores them and keeps everything on TCP.
- The client sends `D5 'H' 00 00 <u32 token>` to that UDP port every 200 ms until answered (`D5 'h' 00 00 <token>`), then every second (keepalive). From the first valid
  hello the host sends VIDEO and AUDIO over UDP only; everything else stays on TCP. The host takes the client's address from its packets (NAT-friendly); local addresses
  only, as for TCP. DM_SHARE_UDP=0 (host) or the launcher's `--ez udp false` (Android) keeps everything on TCP.
- Video packet (host → client, at most 1200 bytes): `D5 'V'`, u8 flags (bit 0 key frame, bit 1 stream 1), u8 0, u32 seq (one counter for all packets), u32 frame id (per
  stream), u16 index, u16 count, u64 pts µs, then that piece of the Annex B access unit. The host paces packets (default 4x the streams' rate, at least 60 Mbit/s) and keeps
  the last 8192 for resends.
- Audio packet: `D5 'A' 00 00`, u64 pts µs, 240 frames (5 ms) of s16 stereo; no resends.
- Client → host: `D5 'N'` u16 n, u32 token, u32 seq[n] (resend these; sent at once on a sequence gap, repeated up to 3 times ~1.5 RTT apart); `D5 'K' 00 00` token (key
  frame); `D5 'R' 00 00` token, u32 packets, lost for good, frames skipped, re-requested, recovered (every 250 ms; the host logs it).
- The client hands a frame to the decoder only when complete and in order; when the next frame is still incomplete 120 ms after a newer frame began arriving, it skips
  to the next key frame and asks for one. Test aid: DM_SHARE_UDP_DROP=<percent> drops that share of first sends on the host.

## Over the online link (30 Nov 2026, DM_SHARE_LINK=1 / DM_SHARE_RECV=link)
For online play the share stream does not need its own connection: it rides the encrypted UDP link the two apps already have (ldn_link.c; room code or friend
key, hole-punched through the meeting point). Whatever matchmaking connects, the video reaches. The share code itself is unchanged: it gets one end of a local
socket pair (`share_link_open`) and speaks this framed protocol into it; `dm/host/hle_sharelink.c` (same file on the Mac and Banana Native) carries it:
- Link packets start with 0xD5 (the game's own link messages are ASCII letters), byte 2 = the role the packet is for (0 receiver, 1 sender).
- VIDEO: `D5 'V' to flags`, u32 seq, u32 frame id, u16 index, u16 count, u64 0, then <= 1100 bytes of the VIDEO payload (flags, pts, Annex B); paced
  (DM_SHARE_LINK_PACE_KBPS, default 20000), last 4096 packets kept; the receiver NACKs gaps at once (`D5 'N' 1 0` u16 n, u16 0, u32 seq[n]; up to 3 times,
  40 ms apart), skips a frame not complete 150 ms after a newer one began and asks for a key frame (`D5 'K' 1 0`).
- Every other message: `D5 'C' to 0` + type + payload, one packet (no resend: VIEW is repeated every second, PING every second). AUDIO is not carried
  in online play (each app plays its own game); in online GameShare the bridge turns each AUDIO into one AUDIO_OPUS (DM_SHARE_OPUS=0: raw AUDIO, which
  exceeds one 1500-byte packet).
- Sender: `DM_SHARE=1 DM_SHARE_VIEWER=1 DM_SHARE_LINK=1` attaches while the link is up. Receiver: `DM_SHARE_RECV=link`.

## A dropped connection (23 Dec 2026)
Local network only (not the online link). A client whose TCP connection closes, or that hears nothing for 3 s (it pings every second), connects again: every 0.5 s for up to
15 s, and sends its HELLO, SETTINGS and VIEW again. It gives up early when the host refuses for 3 s (the game has ended) and when a new connection is lost within 5 s of coming
back (another device took this place: two devices never fight over it). Test: `share/reconnect_host.py`, a fake host that drops its client.
