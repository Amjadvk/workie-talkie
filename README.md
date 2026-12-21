# Workie Talkie

A macOS menu-bar walkie-talkie for teammates on the same Wi-Fi. Push a hotkey,
talk, and your teammate hears you instantly — with a muffled two-way-radio effect.

No server, no accounts, no cloud. Everything is peer-to-peer over the local network.

## How it works

| Piece | Tech |
|-------|------|
| Menu-bar UI | AppKit `NSStatusItem` + SwiftUI popover |
| Find teammates | Bonjour / mDNS (`NWListener` + `NWBrowser`) — service `_workietalkie._udp` |
| Voice transport | UDP datagrams over the LAN (16 kHz mono, 16-bit) |
| Radio effect | `AVAudioEngine`: band-pass EQ (400 Hz–2.8 kHz) → `.speechRadioTower` distortion |
| Squelch "kssht" | Synthesized noise + beep burst on talk start/end |
| Push-to-talk | System-wide Carbon hotkey **⌃⌥`** (also a hold-to-talk button in the UI) |

## Build & run

```bash
./build.sh
open "Workie Talkie.app"
```

On first launch macOS will ask for **Microphone** and **Local Network** access — allow both.
A radio icon appears in the menu bar; click it to open the panel.

## Test it across two Macs

1. Copy `Workie Talkie.app` to a second Mac on the **same Wi-Fi** and launch it there too.
2. On each Mac, open the menu-bar panel — each should list the other under **TEAM**.
3. Select a teammate (or **Everyone**), then **hold ⌃⌥`** (or hold the button) and speak.
4. The other Mac plays your voice with the radio effect, bracketed by squelch bursts.

### If teammates don't appear
Your office Wi-Fi may have **client isolation** turned on (common on corporate/guest
networks), which blocks Mac-to-Mac traffic. Quick check from Terminal on one Mac:

```bash
ping <other-mac-ip>
```

Find each Mac's IP in **System Settings → Wi-Fi → Details**. If ping times out,
isolation is on and IT needs to allow local peer traffic (or we add a small relay server).

## Tuning the radio effect

In `Sources/WorkieTalkie/AudioReceiver.swift`:
- `highPass.frequency` / `lowPass.frequency` — narrow the band for a tinnier sound.
- `distortion.wetDryMix` — 0 = clean, 100 = heavily mangled (default 45).
- `distortion.loadFactoryPreset(...)` — try `.speechCosmicInterference`, `.speechWaves`, etc.

## Project layout

```
Sources/WorkieTalkie/
  main.swift          app entry point (accessory / menu-bar app)
  AppDelegate.swift   status item + popover
  AppModel.swift      coordinator: state + wiring
  Networker.swift     Bonjour discovery + UDP send/receive
  AudioSender.swift   mic capture → 16 kHz mono → datagrams
  AudioReceiver.swift playback + radio DSP + squelch
  PushToTalk.swift    global ⌃⌥` hotkey (Carbon)
  ContentView.swift   SwiftUI popover UI
Info.plist            permissions + menu-bar (LSUIElement) config
build.sh              compile + assemble + ad-hoc sign the .app
```

## Status

Working prototype (v0.1): discovery, push-to-talk, radio effect, squelch, 1:1 and
"Everyone" broadcast. Not yet: audio compression (Opus), encryption, persistent
teammate names, per-user volume, transmission indicator on the sender's side.
