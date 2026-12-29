# Measurements

HomePod mini (1st generation, software 27.2.1), MacBook Pro M3 Pro (macOS 27.3.1), 5 GHz Wi-Fi. The time is measured from an app on the Mac to a microphone in the room. The speakers of the Mac give 17 ms with the same method.

"Advance" is the internal value of the latency slider: how many milliseconds earlier than announced the speaker is asked to play. The latency is about 268 minus advance.

| Advance | Latency | Gaps |
|---|---|---|
| 70 | 194 ms | none, even with AirDrop on |
| 130 | 138 ms | none in 24 s |
| 145 (default) | 123-126 ms | none in 24 s, none in 45 s in the app itself |
| 155 | 114 ms | none in 24 s |
| 160 | 109-111 ms | rare 5 ms dips |
| 163 and more | about 104 ms | all the time |

All rows except the first are with AirDrop off.

Version 0.2 was measured again on a busy Mac, with a build and an antivirus scan running at the same time. Packets left on time, but short dips came in groups:

| Advance | Lost sound |
|---|---|
| 120 | 10 ms of 12 s |
| 145 | 125 ms of 12 s and 785 ms of 10 s |
| 160 | 200 ms of 10 s |
| 168 (the left end of the slider) | 3.1 s of 12 s and 2.3 s of 10 s |

I suspect the load, because the network itself was fine at that moment: 150 pings of 150 came back within 26 ms. The whole path in the app was 110.5 ms with advance 160.

## Colors

A HomePod announces the code of its color in the network (the `c` field of `_airplay._tcp`). The meaning of the codes comes from the list of devices inside macOS. I could check only one of them on a real speaker.

## Below 100 ms

None of these gave clean sound faster than the normal mode, so the app doesn't have them:

| Method | Latency | Sound |
|---|---|---|
| Fast stream (type 103, AAC-ELD, PTP clock), 100 ms of reserve | 126 ms | short sounds are heard, no test for gaps |
| The same, 85 ms | 111 ms | 50 gaps in 8 s |
| The same, 75 ms | 102 ms | almost one long gap |
| The same, 60 ms and less | - | silence or fragments |
| Uncompressed, PTP clock, packets of 176 frames | 109 ms | clean in 10 s |
| The same, 5 ms faster | 97 ms | 72 gaps in 8 s |
| Uncompressed, packets of 176 frames instead of 352 | 103-105 ms | same as with 352 |

For the fast stream the speaker reports 4 ms of reserve, but in reality it needs about 85-100 ms.

## Failed starts

At first about three connections of ten began 20-45 ms too early. Then the speaker played 1-1.6% slower for about 8 s to get back on time, which sounded like crackle and gaps.

The fix: the first packets contain silence and leave 300 ms ahead of time, and the lead shrinks to zero over 0.6 s. After that, 20 connections of 20 started on time (in one of them the sound appeared 1.2 s late), and so did 8 starts of 8 in the app.

## What disturbs the sound

- AirDrop and Handoff. The `awdl0` interface takes Wi-Fi to channels 149 and 6 once a second, and the connection stops for 60-90 ms. Channel 44 on the router removes only some of these jumps.
- The sound menu of macOS. While it is open, macOS looks for speakers with Wi-Fi Aware, and the `nan0` interface takes Wi-Fi to channel 6. Use the volume keys or the PodLine window instead.
- Changing the latency during playback gives about 10 s of crackle, so PodLine opens the stream again.

## Repeat it yourself

`starts` and `soak` play a soft rustle, `gaps` plays a low hum. All of them are quiet, and `starts --level 0` makes no sound at all.

```
LAB=1 ./build.sh
./run.sh starts --host <address> --setup 130:0.8:0,130:0.8:300 --count 6 --seconds 1.9 --level 0.005
./run.sh gaps --host <address> --advance 145,160
./run.sh soak --seconds 30
```

Note: don't start dozens of connections in a row. After 33 of them in a few minutes, my Mac refused new ones for a while. I suspect the antivirus, not the speaker.
