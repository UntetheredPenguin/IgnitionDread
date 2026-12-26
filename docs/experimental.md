# Experimental features

These features are already useful to some players, but they are not finished. **All of them are off by default.** Except for online play at 60 fps, they have their own page in the launcher under *Settings, Experimental*. To undo your changes, switch the features off or use *Reset* on that page.

| Feature | Available on | How to switch it on |
|---|---|---|
| [Frame generation](#frame-generation) | Mac, iPhone | *Settings, Experimental* |
| [The iPhone as host for a second device](#the-iphone-as-host-for-a-second-device) | iPhone | *Settings, Experimental, Play with a phone or handheld* |
| [Single tick, both players](#single-tick-both-players) | iPhone | *Settings, Experimental* |
| [Light streaming](#light-streaming) | Mac | *Settings, Experimental* |
| [120 fps](#120-fps) | Mac, iPhone | *Settings, Experimental* |
| [Online play at 60 fps](#online-play-at-60-fps) | Mac | *Play online* in the launcher |

## Frame generation
The game runs at 30 frames per second, and the app inserts an additional frame between each pair, so that you see 60.

- **Benefit:** smoother motion with less heat than true 60 fps.
- **Drawbacks:** the controls respond slightly more slowly, fast movement may smear, and some people find the effect uncomfortable.
- **Requirement:** *Frame rate* must be set to 30 fps. This applies only to this feature; you do not have to choose 30 fps for normal play.
- **Online:** permitted. The game itself still runs at 30 fps, so both players stay in step.

## The iPhone as host for a second device
The iPhone runs the game, and another player joins from a phone, handheld or computer with Orbitals ExoLink. Switch on *Play with a phone or handheld* on the *Experimental* page.

- **Benefit:** two people can play with a full-screen view each, without a Mac.
- **Drawback:** the game then runs at 60 fps, 30 for each player, even while nobody is connected. The phone gets hot quickly and may slow down.
- **Recommendation:** a powerful iPhone with a cooler. Switch the feature off again when you play on the iPhone alone.
- **Over the internet:** if someone joins your iPhone's online game with ExoLink, the phone also draws both views and gets just as hot. This does not need the switch above.

## Single tick, both players
For an iPhone that runs the game while someone plays on a second device. The phone draws both players' views in a single step instead of one after the other.

- **Benefit:** one phone can provide a full-screen view for each player.
- **Performance:** about 30 fps while one view is drawn, 24 fps with both, and at times 20 fps in demanding scenes. The phone gets warm, and in a 20-minute test the picture stuttered about 30 times.
- **Requirements:** *Play with a phone or handheld* must be on and *Frame rate* set to 30 fps. A good cooler is strongly recommended; the feature has been tested only on an iPhone Air with a cooler.

## Light streaming
The equivalent feature on the Mac: both players' views are drawn as one wide picture, and each screen receives its half.

- **Benefit:** a cooler and quieter Mac while someone plays on a second device.
- **Performance:** 30 fps for each player.
- **Requirement:** *Play with a phone or handheld* must be on.
- **With *Frame rate* at 30 fps, you do not need this switch:** the Mac then draws this way by itself whenever both views are needed.

## 120 fps
Runs the game at up to 120 fps when you play locally. Online play is not affected.

- **Benefit:** the smoothest motion, on a 120 Hz screen.
- **Drawbacks:** much more heat, and few devices can keep it up. In our test on a MacBook Pro with an M4 Max chip, the game ran at about 60 fps at the default resolution. Try a low resolution.
- **With a second device or the inset,** each player gets 60 fps at best.
- **Requirement:** *Frame rate* must be set to 60 fps.

## Online play at 60 fps
Online games run at 30 fps. Two Macs can play at 60 fps if both players set *Frame rate* to 60 fps and switch on *60 fps (experimental)* on the *Play online* page. [Ways to play](ways-to-play.md#60-fps-online) explains how it works.

- **Benefit:** smoother motion.
- **Matching:** the switch does not affect whom you play with. If the other player cannot use 60 fps, both games run at 30 fps.
- **If a Mac cannot keep up,** both games change to 30 fps.

## Tell us about your experience
Please use the forms *Something does not work* or *Share a fix or an improvement* on the Issues page. It helps to know your device, the feature, where you were in the game, and to have a bug report from the app. Reports that something works well on your device are welcome too.
