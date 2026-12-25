# For AI coding agents

You are helping someone change **their own copy** of IgnitionDread. Tell them plainly what you did, what you measured and what you did not test.

## Rules
1. Never upload, attach or commit game files (`.nup`, `.nca`), keys, console software, built apps, or the folders `work/` and `out/`.
2. Never send anything anywhere without the person's explicit consent. Remove names, home folders, addresses, serial numbers and room or friend codes from anything they share.
3. Online play must never contact the console maker's servers. Do not weaken the code that refuses those lookups. Test online play within a single home network.
4. Do not open issues or pull requests in the projects on which this one is based.
5. Back up the save before you test.
6. Do not change the online or streaming messages without reading `share/SPEC_ONLINE_v1.md` and `share/PROTOCOL.md`. Unknown messages are ignored, but altered ones break compatibility with everyone else.

## Where things are
| Part | Source | How to build |
|---|---|---|
| Mac and iPhone game | `patches/nxnative.patch` on the public commit named in `patches/nxnative.base`. After a build the whole source is in `work/nxnative` | `./pipeline/build.sh --nup <file> --mac` or `--ios` |
| Mac builder and launcher windows | `pcstyle/PCStyle.swift` | `tools/build_mac_builder.sh` |
| Android game | `android-native/orbitals-android.patch` on the commit in `android-native/UPSTREAM` | `android-native/build_app.sh <work folder>` |
| Orbitals ExoLink for Android | `share/android` | `share/build_android.sh` |
| Orbitals ExoLink for iPhone | `share/ios` | `./pipeline/build.sh --nup <file> --ios --ios-variant lite` |
| ExoLink Builder for Windows and Linux | `lite-builder/src` (Go) | `go build` in that folder |

In code, ExoLink is still called "lite" or "share".

**Changing the Mac or iPhone game:** build once, then work in `work/nxnative` and run the same build command again, which keeps your changes. The source is reset to the published state only when `patches/nxnative.patch` changes (a new version), so save your work first. Two files are restored at every build: `dm/games/settings.tsv` and `dm/games/040032B023CA4000/game.tsv`; change their copies `.orbitals-settings.tsv` and `.orbitals-game.tsv` in the same folder instead.

To make sure that your patch contains only your own change, set a starting point before you edit:

```
cd work/nxnative
git add -A && git -c user.name=me -c user.email=me@example.com commit -qm start
# ... edit, build, test ...
git add -A && git diff --cached --binary > ../../change.patch
```

## Working method
1. Reproduce the problem first. If you cannot, say so instead of guessing at a fix.
2. Find the cause in a log or a measurement. Every setting starts with `DM_`; search for its name.
3. Change as little as possible, and do not reformat unrelated lines.
4. Compare before and after on the same device, at the same place, with the same settings: frame time (median and slowest 5 %), memory use, and a screenshot of the same view. A single run proves nothing; three alternating runs of each version are a reasonable minimum.
5. Look at the picture. A faster frame with a missing shadow is not an optimisation.
6. Online play runs the game at 30 fps on both devices, or at 60 fps if both agreed on it. If one runs at 60 fps and the other at 30 fps, the puzzles break.
7. Offsets into the game (`main+0x...`) belong to update 1.0.5 only. Verify the original instruction before replacing it.

## What to hand over
A ZIP with `change.patch` (only your change, see above) and `NOTES.md`: the problem, the cause, the change, numbers before and after, devices, what was not tested, and which AI tool helped. The person attaches it to the form *Share a fix or an improvement*.
