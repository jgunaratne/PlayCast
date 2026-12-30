# Playcast for iOS

Native iPhone and iPad client for [Playcast](https://playcast.gunaratne.com/) and [RomM](https://romm.gunaratne.com/), built for playing with a **Backbone One** (Standard and PlayStation Edition) or any MFi / Xbox / DualSense controller.

## Features

- **Native WebRTC streaming (Playcast):** Hardware-decoded H.264 video via Metal (`RTCMTLVideoView`), full-fidelity stereo Opus audio (`AVAudioSession` `.playback` — no microphone / voice-chat downgrade), and unordered zero-retransmit 28-byte controller packets over `RTCDataChannel`.
- **Backbone One support:**
  - Auto-detects Backbone One Standard (`A B X Y`) vs PlayStation Edition (`✕ ○ □ △`) glyphs.
  - Edge-triggered + 60 Hz polling with configurable radial deadzone, trigger threshold, Wii IR pointer speed, and per-mode button remapping.
  - Full controller navigation in the library (D-pad / left stick to move, `A`/`✕` to open, `B`/`○` to go back, `LB`/`RB` to switch consoles, `LT`/`RT` to switch between Playcast and RomM).
  - In-game overlay shortcut: hold `⋯ + ≡` (configurable to `L3 + R3` or hold `⋯`), press the Backbone/Home button (when delivered by iOS), or tap the top corner pill.
  - Wii games support right-stick IR pointer (`R3` recenters), direct touch-to-aim (letterbox-aware), and optional CoreMotion gyro aiming.
  - On-screen touch controls hide automatically when a controller is connected.
- **RomM integration:**
  - In-app sign-in sheet that works with **Cloudflare Access** and RomM's own login (plus optional Cloudflare Access Service Token headers in Settings).
  - Browse all RomM platforms, search, and view metadata (summaries, genres, release year, ratings, box art).
  - Matching Wii, PS1, PS2, and PSP ROMs launch directly in **Playcast** over WebRTC (and enrich Playcast game sheets with RomM metadata).
  - Other retro consoles supported by RomM's **EmulatorJS** launch in a full-screen landscape player with shared session cookies (for save sync) and a Backbone One Gamepad API bridge.

## Build & Install on iPhone

1. Open `Playcast.xcodeproj` in Xcode 27+.
2. `Config/Local.xcconfig` (gitignored) sets `DEVELOPMENT_TEAM` and `PLAYCAST_BUNDLE_ID` (see `Config/Local.xcconfig.example`).
3. Select your iPhone and press **Run** (`⌘R`).

## Tests

```bash
swift test --package-path Packages/PlaycastCore
```
