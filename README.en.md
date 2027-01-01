<p align="center">
  <img src="Garman.gif" width="100%" alt="Garman for Garmin CIRQA on macOS. A dot-matrix heartbeat and a rotating scanline figure.">
</p>

<p align="center"><strong>Your pulse right now, last night’s sleep and eight weeks of trends in the Mac menu bar.</strong></p>

<p align="center">
  <a href="https://github.com/harrychen501-debug/Garman/releases/latest/download/Garmean-macOS-arm64.zip"><strong>↓ Download for Mac</strong></a>　·　
  <a href="https://github.com/harrychen501-debug/Garman/raw/refs/heads/main/Garman-Demo.zip">Offline demo</a>　·　
  <a href="https://github.com/harrychen501-debug/Garman/releases">Releases</a>　·　
  <a href="README.md">简体中文</a>
</p>

<p align="center"><sub>Apple silicon　·　macOS 14+　·　Apple-notarized release　·　MIT</sub></p>

Garman connects your Garmin CIRQA to your Mac over Bluetooth. Glance at your heart rate and Body Battery while you work. Open the panel to see how much you recovered overnight or whether late workdays tend to change your sleep. Live readings and local history work without a phone relay or a Garmin sign-in.

**Try it first.** Unzip the [offline demo](https://github.com/harrychen501-debug/Garman/raw/refs/heads/main/Garman-Demo.zip) and open `Garman.html` in a browser. Rotate the figure, switch panels and trace a chart. The demo and screenshots use simulated data. No band or account is required.

## From the last minute to the last eight weeks

<p align="center">
  <img width="49%" src="Garmean-demo.png" alt="Live panel with heart rate, respiration, HRV, oxygen saturation, Body Battery, stress and screen time">
  <img width="49%" src="Garman-history.png" alt="Overnight sleep stages and recovery above a timeline of yesterday’s readings and activity">
</p>

**Right now.** The scanline figure follows your pulse and breathing. Hover over a label for its meaning or a chart for the reading at that minute. Optional screen tracking shows today’s total and the current work session.

**[See the motion cues](Garman-Motion.gif)**. With screen time enabled, new steps light the hands while the Mac is awake, unlocked and has seen input in the last five minutes. When the display sleeps, the Mac locks, five idle minutes pass or tracking is off, new steps light the feet. The band’s step count stays intact.

**[Follow the breathing guide](Garman-Breath.gif)** from the shortcut below the figure. Pick one of four offline routines and follow the ring and countdown. Closing the panel pauses the timer. With a band connected, compare heart rate, stress and breathing rate before and after the session.

**Accidental recording?** Tell the chat `忽略今天14:20的运动` to exclude an activity that started at 14:20 today. The original file stays intact. Use `恢复上次忽略的运动` to undo the latest correction.

**Last night.** Swipe beside the figure or press `←`. One timeline follows sleep from bedtime to waking, even across midnight. Awake periods and gaps stay distinct. If the sleep score is missing, opening this view asks the connected band for it again.

**Eight weeks.** Scroll past yesterday’s activity to the [full trend view](Garman-trends.png). Each dot represents a day. Press `→` to go back. The top-right arrow dismisses the panel and keeps the band connected.

## What Garman remembers

Open the conversation with the small arrow at the bottom. Ask how you’re doing. When interpreting HRV, Garman looks for readings from a similar time of day at a similar heart rate. Drag the arrow up for more room. The same conversation follows you between panels.

<p align="center">
  <img width="43.626%" src="Garman-chat.png" alt="A simulated conversation asking whether a familiar rise in steps and heart rate was another dog walk">
  <img width="54.374%" src="Garman-profile.png" alt="A simulated profile with two confirmed dog walks and next-day comparisons after late workdays">
</p>

In the example, the wearer confirmed two dog walks. A similar change in steps and heart rate prompts a question in the conversation. You can confirm, correct or skip it. Only activities you confirm enter your profile.

Wondering how late workdays line up with your sleep? The current habit tracker recognizes short Chinese entries like “今天加班了” (worked late today) and “今天没加班” (didn’t work late today). With at least five days in each group, your profile shows consistent differences in sleep score, overnight HRV or resting heart rate the next morning.

## Connect your band

1. [Download the release](https://github.com/harrychen501-debug/Garman/releases/latest/download/Garmean-macOS-arm64.zip), unzip it and move `Garmean.app` to Applications. Open Garman and allow Bluetooth access.
2. Click the menu bar item, then the Bluetooth icon at the top right. Choose **Search**, select your CIRQA and connect. Check the device name if macOS asks you to pair.
3. Open the health profile below the figure and edit its settings to enable screen time, weather or background analysis. For activity questions, keep memory on and enable both sustained-change analysis and proactive questions.
4. Manage one-time, daily or weekday alarms in the Bluetooth panel. Right-click the menu bar item to check for updates or quit.

> **Upgrading from 2.2.6 or earlier?** The repository has moved. Download once, quit the old version and replace the app. The installer and app bundle keep the original `Garmean` filename to preserve the upgrade path. Your pairing, conversations and profile carry over. Future updates are available in the menu bar.

Tested with **Garmin CIRQA**. Other models may expose different readings or may not connect. To [report a problem](https://github.com/harrychen501-debug/Garman/issues), include the device model, macOS version and steps to reproduce. Please redact personal information and health readings from public screenshots.

## What leaves your Mac?

- **Live readings and history** stay on this Mac by default, organized by band. AI is optional.
- **Screen time** uses the display, lock state and time since the last input. Five idle minutes end a session. Garman never reads the camera or screen contents. For **weather**, choose a city or use location with [Open-Meteo](https://open-meteo.com/).
- **Questions** use your own [Codex CLI](https://developers.openai.com/codex/cli/) sign-in. OpenAI processes your question, a band summary and relevant excerpts when memory is enabled. Some answers get a second review that includes the draft. Calls count toward your usage.
- **Background analysis** is off by default. Enable morning and evening checks or analysis of sustained heart rate or stress increases. Change-triggered checks have no daily cap. Automatic requests can include band summaries, general activity tags and enabled screen-time or movement context. They exclude raw chats, medical history, calendar entries and coordinates.

## Build and explore

Use a fresh checkout on an Apple silicon Mac with Xcode installed. Xcode 16 or later is recommended.

```bash
git clone --depth 1 https://github.com/harrychen501-debug/Garman.git
cd Garman
bash build-release.sh
```

The local build produces an ad hoc signed `dist/Garmean.app`. [Official releases](https://github.com/harrychen501-debug/Garman/releases/latest) include a notarized build and SHA-256 checksum. The [full source archive](https://github.com/harrychen501-debug/Garman/raw/refs/heads/main/Garman-2.2.9-source.zip) includes the original directory structure, tests, demo and build instructions.

[Metric definitions and calculations (Chinese)](CAPABILITIES.md) · [Analysis instructions (Chinese)](Analysis.zh-Hans.md) · [MIT license](LICENSE)

Garman builds on [WristBeam](https://github.com/kongdayan/wristbeam), with protocol insights from the [PulseLibre](https://github.com/jochenkunkel/pulselibre) community. The source archive includes the licenses for [Fusion Pixel](https://github.com/TakWolf/fusion-pixel-font). The scanline figure uses Mint’s [Heroic Male Base Mesh](https://mint.gg/free-3d-models/heroic-male-base-mesh) (CC0). Garman is an independent project unaffiliated with Garmin.
