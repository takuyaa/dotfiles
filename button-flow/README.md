# button-flow

A macOS agent that turns the buttons of a Bluetooth headset into a start/stop
control for [Wispr Flow](https://wisprflow.ai) hands-free dictation. No USB
dongle and no privacy permission is needed.

| Button | State | What happens |
|---|---|---|
| Play/Pause | Standby | Dictation starts |
| Volume + / − | Dictating | The volume is put back, dictation stops |

Tested with a Shokz OpenComm (first generation) only.

## Why the stop is on the volume buttons

When Wispr Flow opens the headset microphone, the headset switches from the
music profile (A2DP) to the call profile (HFP). From then on its Play/Pause
button no longer reaches macOS, but volume changes still do. So the agent reads
a volume change while dictating as "stop" and sets the volume back.

## How it works

- Play/Pause arrives through `MPRemoteCommandCenter`, which delivers only to the
  "Now Playing" app. The agent claims that role.
- Dictation is started and stopped with Wispr Flow's URL scheme
  (`wispr-flow://start-hands-free`, `wispr-flow://stop-hands-free`). The scheme
  is not in Wispr Flow's documentation.
- The volume and the microphone state are read from CoreAudio five times a
  second, and only while dictating.

## Setup

`home-darwin.nix` builds the agent with the system `swiftc` (Xcode Command Line
Tools) on `rebuild` and runs it as a launchd agent. In Wispr Flow, set the
microphone to the headset (not "Built-in mic").

Log: `/tmp/button-flow.log` (`[START]` / `[MIC]` / `[ARMED]` / `[STOP]` /
`[RESTORE]` / `[STANDBY]` / `[CANCEL]` / `[SKIP]`).

To watch the button logic without calling Wispr Flow, stop the agent and run the
binary by hand with `DRY=1`.

## Limits

- Powering the headset off sends a last Play/Pause, so dictation starts for a
  moment and is cancelled once the headset is gone (`[CANCEL]`).
- The volume buttons stop dictation only after `[ARMED]`, about two seconds
  after the start.
- At the maximum volume, volume + changes nothing and so cannot stop dictation;
  use volume −. The same holds for volume − at the minimum.
- While a music app is "Now Playing", the Play/Pause button controls that app
  instead.
- While any app holds the headset microphone open, the Play/Pause button does
  not arrive, so dictation cannot be started with it.
- With Wispr Flow set to another microphone, the headset stays on the music
  profile and Play/Pause stops dictation too — but only within the first ten
  seconds, before the agent decides that dictation did not start.
