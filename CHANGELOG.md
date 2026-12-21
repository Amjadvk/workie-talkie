# Changelog

All notable changes to **Workie Talkie** are recorded here.

Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Builds are shared by hand, so entries are grouped by the date they were built —
the About window shows the build timestamp of whichever copy you're running.

---

## [0.2.1]

### Fixed
- **The talk button did nothing when held with the mouse; only the Space bar worked.**
  The button used a long-press gesture with a 10 ms minimum, and a long press is
  considered *complete* the moment that minimum elapses — so the "still pressing" flag
  went false almost immediately and the microphone closed again, however long the
  button was actually held. Holding it transmitted a tenth of a second of nothing. It
  is now a press-and-hold that begins on mouse-down and ends on mouse-up. The Space
  bar never went through this gesture, which is why the key worked and the button did
  not.
- **Connecting a headset could leave your voice reaching nobody.** A headset appearing
  or disappearing changes the audio hardware configuration, and AVAudioEngine responds
  by stopping itself. Playback had always watched for this; capture had not — so
  output followed the new device perfectly while input quietly stopped, and the app
  gave no sign of it: the beep still sounded and the button still lit up, because the
  engine object was still there. It was only ever checked for existing, never for
  running. Capture now watches for the change and rebuilds, mid-sentence if need be;
  it waits out the moment when a headset reports no usable microphone format at all
  rather than giving up on the first press; and if a microphone opens but delivers
  nothing within a fraction of a second, it is rebuilt once on its own.

---

## [0.2.0]

### Fixed
- **A group you left came back every time you opened the app.** Leaving only removed
  it from your own machine; the owner never found out, and their next re-announcement
  — one goes out about every minute — simply put it back. Leaving now tells the owner,
  who takes you out of the group and stops announcing it to you. In case that message
  is lost, as any UDP message can be, the group you left is also remembered locally
  and a republish of it is refused rather than obeyed, with the leave sent again. The
  owner adding you back deliberately still works, because that is a different
  membership from the one you walked away from. Only the person leaving needs this
  version for it to stick.
- **Microphone and calendar access were asked for again after every update.** macOS
  files a permission against the app's signing identity, and an ad-hoc signature has
  no certificate to name — so the identity was the hash of the binary itself, which
  changes with every single build. Every update therefore looked like a brand-new app
  that had never been granted anything. Builds are now signed with a real certificate,
  which does not change between builds, so permissions carry over. `build.sh` says
  which way it signed and falls back to ad-hoc with a warning if no certificate is
  available.
- **Voice and knocks played into an empty room while the Mac was locked or asleep.**
  A locked screen, a running screensaver and a sleeping display all leave the app
  running with its socket open, and nothing in the audio path knew the difference, so
  anybody talking to you — or to everyone — came out of your speakers with nobody
  there to hear it. Workie Talkie now watches for all of them. While you are away
  nothing is played, no prompt is queued up to ambush you on your return, and the
  heartbeat stops, so teammates see you fade to grey rather than talking into a room
  with nobody in it. Everything resumes the moment the screen comes back.

### Changed
- **The "is talking" popup is far harder to miss.** It was a line of plain
  system-coloured text at the top of the screen, which is easy to overlook at exactly
  the moment the app most needs to be noticed. It is now a card in your palette's own
  colours, with the speaker's avatar inside a ring that pulses and a five-bar
  equaliser driven by the voice actually coming out of your speakers — so it moves
  with what is being said rather than animating on a timer. The menu-bar icon lights
  up in the palette colour at the same time.

---

## [0.1.9]

### Added
- **Groups.** Make a group, pick who is in it, and reach all of them with one press.
  Groups are private: one exists only on your Mac and on the Macs of the people in
  it — there is no server and no directory, so the definition is pushed straight to
  each member and nobody outside it ever learns the group is there. Whoever made a
  group can rename it, change who is in it or delete it for everyone; anyone else can
  only leave. Definitions are re-announced quietly about once a minute, so somebody
  who was asleep or had reinstalled picks their groups back up on their own.
- **Choose your start sound.** Nine of them, in Settings → Sound: Signature, Chirp,
  Ping, Rise, Trill, Squelch, Click, Beep and Double. Picking one plays it
  immediately, so you choose by ear rather than by reading its name. "Signature" is
  the radio sound the app shipped with and stays the default; the rest are
  synthesised, so the set can grow without the app getting any bigger. The sound that
  closes a transmission stays fixed: the same "over" on everybody's machine is what
  makes it read as the end of a turn rather than as decoration.

### Changed
- **Em dashes are gone from the interface**, in favour of plainer punctuation.
- **Teammates who are online are listed first**, then anyone in approval mode, then
  whoever is offline — alphabetical within each band. Somebody coming online moves up
  on their own.
- Groups and teammates now share one scrolling list, so a handful of groups makes the
  panel scroll rather than grow taller than the screen.

### Fixed
- **The About page was unreadable after changing palette.** It took its text colours
  from the window's light/dark appearance rather than from the palette, so a light
  palette in a popover still dressed for a dark one came out white-on-cream. About now
  reads every colour from the palette, and the popover's appearance is re-matched as
  soon as you pick — which also fixes sliders, switches and menus keeping the previous
  palette's look.
- A teammate who changes IP address is followed inside every group they belong to, so
  a group they are still in does not quietly stop reaching them.

---

## [0.1.8]

A redesign. The panel was doing its job but looking busy doing it: seven identical
grey glyphs in a column, a button stamped on every row, and a colour key at the
bottom explaining a code the design should not have needed. This release rebuilds the
panel around identity, moves Settings inside it, and replaces the old themes with a
proper palette system.

### Added
- **Six palettes**, in Settings → Appearance: System, Graphite (near-black with the
  brand lime — the new default), Midnight, Amber, Snow and Field. Each is previewed as
  a small picture of the panel drawn from the very colours it uses, and because
  Settings now lives in the panel, picking one re-skins what you are looking at.
- **Settings opens inside the panel.** The screen slides across to it and a Back
  button returns you, so it reads as a continuation rather than somewhere else. Five
  icons along the top put every pane one click away.
- **The release version lives in `./VERSION`.**

### Changed
- **The panel is identity-first.** Your own avatar and name sit at the top where the
  title used to be, so a glance tells you which machine you're on and how teammates
  see you. The separate "You: …" line is gone.
- **Teammates have faces.** Each person gets a disc with their initials, tinted from
  their name, so the same person always looks the same. Presence is a dot on that
  avatar plus a dimmed row — which made the free/busy/offline key at the foot of the
  panel unnecessary, and it has been removed.
- **Row buttons appear when you point at a row.** Knock and ••• used to sit on every
  row at once. They now show on hover, and stay put on the row you have selected so
  the thing you are about to talk to never shifts under the pointer.
- **The talk key says who it reaches** — "to everyone" or "to Tinu" underneath it, so
  the person you picked in the list and the key you press are visibly the same thing.
  While you hold it, it reads "Live".
- **The talk key was redrawn.** It glows in the palette colour, presses in when held
  and turns live red while transmitting. The microphone glyph filling with your voice
  remains the only level indicator — one signal, not two.
- **Everyone is its own card** above the list rather than the first row in it.
  Broadcasting is a different act from calling one person, and the card carries the
  "3 of 7 online" count.
- **The About page was rebuilt.** It was nine centred lines in a narrow column with
  nothing for the eye to anchor on. The icon now sits beside the name, version and
  build are a small label/value table rather than three centred sentences, and
  everything is left-aligned.
- **Find reads as a button**, and the panel is a little wider so long names stop
  running out of room.
- **The Quit button has left the panel.** Quit is in the menu-bar right-click menu,
  where it already was and where you would look for it.

### Removed
- **The drawn walkie-talkie chassis**, with its textures, knobs, screws, speaker
  grille and moulded key. It made a nice picture but a worse panel, and everything it
  drew was cost the app paid all day for. Appearance is now simply a palette.

### Fixed
- **Opening Settings could crash the app.** The window was built and then had its
  style mask changed, which makes AppKit rebuild the title bar mid-construction — and
  trap, on macOS 26. Settings no longer opens a window at all, and the About window
  now declares its style up front instead of changing it afterwards.
- **A build could go out labelled with an old version.** `build.sh` took the version
  from the environment and fell back to whatever `Info.plist` said — 0.1.0 — so
  forgetting `APP_VERSION=` shipped a build showing a stale number. It now reads
  `./VERSION`, refuses to build without one, and says so if you build the same version
  twice. In-app updating itself was never affected: Sparkle compares `CFBundleVersion`,
  which has always been an increasing timestamp.

---

## [0.1.7]

### Added
- **Quiet speech carries properly now.** The app measures your voice and lifts it to a
  consistent level, holding back louder speech so it never distorts. It works on the
  raw microphone signal before it is packed for sending, so nothing is lost doing it —
  and it compensates automatically when a Mac's own microphone level has been left low,
  which is what was making soft speech break up for some people.
- **Your Mac's microphone level is put right automatically.** Opening the panel checks
  it, and anything under half is raised — no prompt, nothing to click. Meeting apps
  routinely turn this down and never restore it, which is what left some people
  sounding faint. Microphones with no adjustable level are left alone; the automatic
  gain above covers those.

---

## [0.1.6]

### Added
- **A popup showing who is talking**, in the menu bar next to the knock popup, so you
  know who's speaking without opening the panel. It appears when they start and goes
  when they stop.
- **Reset everything** in Settings → General. Deleting the app never removed your name,
  teammates or settings — macOS keeps preferences separately — so a reinstall came back
  with all the old, sometimes stale, addresses. This clears the lot.

### Fixed
- **Teammates who change IP address are found again far more reliably.** A saved
  teammate is matched to their new address from any message they send, not just their
  heartbeat, and the app now quietly re-scans the network when somebody has been
  unreachable for a while. This was the cause of one person being intermittently
  invisible, showing no status, and being unreachable for audio and knocks.

---

## [0.1.5]

Everything below is what changed after 0.1.4 went out. Bluetooth headsets switch
profile whenever the microphone opens or closes, and that switch tears the audio route
down and back up — swallowing any sound playing at the time and blocking whoever asked
for it. The capture side is now built around that instead of working around it
piecemeal.

### Fixed
- **The start beep is reliable again, and no longer arrives at random.** The microphone
  stays warm for a few seconds after you stop talking, so the next press finds the route
  already up and beeps immediately. Only the first press of a conversation waits for the
  profile switch. Nothing is transmitted during that window — the microphone is open, but
  captured audio is discarded until you press again.
- **The end tick is back.** It sounds while the microphone is still open and the route is
  settled, rather than during the switch that follows releasing it.
- **The talk button no longer stalls when pressed.** Starting capture blocks while a
  headset changes profile, and that was happening on the main thread.
- **No more spurious "no audio captured" warnings.** A genuine failure to open the
  microphone is reported instead of being guessed from how much was sent.
- Quitting hands the microphone back immediately rather than waiting out the warm window.

### Changed
- **The microphone icon on the talk button fills with your voice level** while you
  transmit, so you can see it is working without relying on hearing the beep. The panel
  gained nothing else — no meters or packet counts.
- **The microphone is handed back the moment a teammate starts talking**, so a Bluetooth
  headset returns to full quality for their voice instead of staying in call mode.
  Releasing it costs a route switch of its own, so their audio is held in the jitter
  buffer for a fraction of a second while it settles — buffered, not dropped, so their
  beep and first words survive. This only applies if your microphone was still warm; if
  it was already released, their audio plays with no added delay.

---

## [0.1.4]

### Fixed
- **Talking once left every other app's audio degraded on a Bluetooth headset until
  Workie Talkie was quit.** The capture engine was a single long-lived object, and the
  moment its input node is touched it takes hold of the microphone for as long as it
  exists — `stop()` and `reset()` only halt recording, they never hand the device back.
  macOS keeps a wireless headset in its narrowband call mode while any app holds the
  microphone, which is why a video sounded fine before pressing talk and poor
  afterwards. The engine is now built per transmission and released when you let go.

---

## [0.1.3]

### Fixed
- **Launching the app degraded audio too.** Building the playback graph at startup —
  attaching nodes, reading the output node's format, preparing the beep players —
  claims the shared output device. Workie Talkie now touches no audio hardware until
  there is something to play, and releases it a few seconds later.

### Changed
- **Incoming voice is passed through untouched** — no EQ, no distortion and no added
  hiss. The walkie-talkie character comes from the start and end sounds instead of
  colouring the speech.

### Fixed (network)
- **Switching Wi-Fi left the app deaf and blind.** Launching on one network and
  later joining another (home → office) meant the app kept using the old network's
  state: our own address was read once at launch and cached, and the UDP
  connections to teammates had been created on an interface that no longer existed,
  so everything sent afterwards disappeared silently. Workie Talkie now watches for
  address changes and rebuilds its listener, browser and connections, clears the
  presence it measured on the old network, and sweeps the new one automatically.
- **Teammates whose IP changed are followed automatically.** If someone answers
  from a new address under a name already on your list, and the old address has
  gone quiet, they are moved across instead of sitting there greyed out.
- The chirp/roger/knock players were `prepareToPlay()`-ed at launch, which claims the
  audio hardware for the lifetime of the player. They are now prepared on demand.
- The receive socket re-arms itself if it cannot rebind after a network change,
  instead of leaving the app unable to hear anyone until it was restarted.

### Added
- **Test connection** in a teammate's ••• menu, which also shows the exact address
  being used. A reply means the link works both ways; silence points at their
  firewall or a stale address.

---

## [0.1.2]

### Changed
- **Settings redesigned** in the style of macOS System Settings: a category list
  down the left (General, Appearance, Sound, Interruptions, About) with the
  selected pane on the right, instead of one long vertical scroll.

### Fixed
- Settings, About and the welcome window opened on the main display even when you
  were working on an external monitor. They now open on the screen holding the
  menu-bar item you clicked — and a window you have deliberately moved stays put.
- **Talking reached nobody, and saved teammates were invisible.** On launch the
  saved team was loaded but never published to the UI, so the list looked empty
  until you added someone — and because the "who am I talking to" lookup reads
  that same list, pressing talk sent voice to no one. Adding a teammate rebuilt
  the list, which is why everything sprang back to life afterwards. This is the
  cause of the missing teammates *and* the "sometimes they can't hear me" reports.
- **Other apps' audio was mangled while Workie Talkie ran** (worst over Bluetooth
  headphones). The playback engine was held open from launch with our 16 kHz voice
  format wired through to the output, so macOS could reconfigure the shared output
  device to 16 kHz — degrading every other app until Workie Talkie quit. The engine
  now hands the mixer to the hardware in the hardware's own format, starts only
  when there is something to play, and releases the device after a few seconds of
  quiet. The microphone is also fully released when you stop talking.
- **Glitchy, stuttering voice.** Every incoming audio packet was being routed
  through the main thread, where it competed with UI drawing. Playback now runs on
  its own queue and never waits on the interface.

### Changed
- Approval and mute decisions are read from a lock-guarded snapshot, so the audio
  path no longer touches main-thread state.

---

## [0.1.1]

### Added
- Automatic in-app updates. Workie Talkie now checks QStore for new versions on
  its own, and there is a **Check for Updates…** item in the menu-bar
  right-click menu.

### Changed
- Version and build numbers now come from the build environment, so a release
  no longer means hand-editing `Info.plist`.

---

## [0.1.0] — in progress

First working version. Menu-bar walkie-talkie for teammates on the same Wi-Fi:
peer-to-peer, no server, no accounts, nothing leaves the local network.

### 2026-07-31 — Branding, mute, About

**Added**
- App and menu-bar icons now generated from the brand logo (`Logo/WT logo.svg`),
  rendered from vector so they stay crisp at every size.
- Right-click on the menu-bar icon: quick-actions menu with a checkable
  **Ask before any talks**, plus Settings, About and Quit.
- **Mute for 1 hour** per teammate (••• menu). Re-opening the menu offers
  **Unmute** with the time remaining. Muted teammates still show presence, but
  their voice, talk prompts and knocks are suppressed.
- **About window** — icon, version, build number, build timestamp, and credits.
  Reachable from the right-click menu or Settings.
- **Knock everyone** button on the Everyone row.
- Live **"N online"** count on the Everyone row.

**Fixed**
- Settings and About opened behind other apps (accessory apps don't get normal
  activation) — windows are now brought reliably to the front.

### 2026-07-30 — Clarity, discovery and presence

**Added**
- **Find teammates** — unicast subnet sweep that discovers peers on networks
  where both mDNS multicast and broadcast are blocked. Results appear in a
  separate *Found on your network* section with Add buttons, never merged
  silently into your team list.
- **Presence dots** — green (free), yellow (in approval mode or a meeting),
  grey (offline), driven by a 5-second heartbeat. Status changes propagate
  immediately; peers fade to grey after ~16 s of silence.
- Held audio: when approval is on, the message that triggers the prompt is
  buffered and **played back when you allow it**, so nothing is lost.
- Approval now **lapses after 10 minutes of quiet**, refreshed whenever the
  person talks — an active conversation is never interrupted.
- Interactive **"X wants to talk"** popup anchored to the menu-bar icon, with
  Allow / Decline. Replaces the system notification.
- Delete confirmation before removing a teammate.

**Changed**
- **Voice is much clearer.** Removed the `speechRadioTower` distortion that made
  speech robotic; widened the band to 180 Hz–6 kHz and replaced the effect with a
  whisper-quiet hiss for radio character.
- Teammate rows decluttered: presence dot, name, knock, and a ••• menu holding
  Rename / Mute / Remove. Dropped the redundant selection checkmark.
- Team list grows with its contents instead of cramming into a small scroller.
- All prompts now come from the app itself; system notifications removed entirely.
- Plainer wording throughout Settings; long labels wrap instead of truncating.

**Fixed**
- App discovered *itself* and listed the user as their own teammate; local
  addresses are now excluded and stale self-entries pruned on launch.
- Popover drifted off the menu-bar icon whenever its content height changed.
- Settings window clipped its content instead of growing to fit.
- Status messages ("Knocked X") lingered forever — they now clear after a few seconds.

### 2026-07-24 — Audio, onboarding and first polish

**Added**
- **Knock** — nudge a teammate without talking.
- **Jitter buffer** (~60 ms) so brief network hiccups don't break up audio.
- **Launch at login**, on by default, toggleable in Settings.
- **First-run onboarding** asking only for a display name.
- **Settings window**, with the start-beep volume slider.
- **Approval mode** — hold incoming voice until you allow it.
- **Calendar integration** — automatically require approval during meetings.
- Custom start/end sounds (`Sounds/chirp.mp3`, `Sounds/roger.mp3`), with
  adjustable start-beep volume.
- Rename yourself and your teammates; names persist and propagate.
- Quit button in the panel.
- Add teammates by IP as a fallback where auto-discovery is blocked.

**Changed**
- Push-to-talk is **hold Space** while the panel is open; removed the global
  ⌃⌥\` hotkey as unnecessary.
- Add-teammate form hidden behind a **+** button so the panel opens clean.

**Fixed**
- Audio went silent when switching output device (e.g. plugging in earphones);
  the engine now follows hardware changes.

### 2026-07-23 — Initial prototype

**Added**
- Menu-bar app (`NSStatusItem` + SwiftUI popover), no Dock icon.
- Bonjour discovery of teammates on the local network.
- Push-to-talk voice over UDP, 16 kHz mono.
- Walkie-talkie radio effect with squelch bursts.
- One-to-one and "Everyone" broadcast.
- `build.sh` — compiles, bundles and ad-hoc signs `Workie Talkie.app`.

---

## Not shipped / parked

- Opus codec — assessed and skipped: the radio band-pass discards what Opus
  preserves, so there's no audible gain on a LAN.
- Signed + notarized builds (`sign-notarize.sh`, `entitlements.plist` are ready)
  — needs a paid Apple Developer account.
- Auto-update (Sparkle) — little value while builds are unsigned.
- Team key / passphrase and voice encryption — deferred while the app stays
  within a small trusted group.
- Presence extras: channels/groups, voice messages, missed-talk log.
