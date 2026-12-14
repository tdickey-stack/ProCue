# ProCue

Native macOS cue recording and playback against external SMPTE LTC or an internal testing clock for ProPresenter. SwiftUI, CoreAudio HAL input via an Audio Unit, and bundled libltc 1.3.2. Show operation is local and needs no internet, login, or cloud service. ProCue can check GitHub for updates while idle. Downloads and installation require your approval.

## Run

Open **`build/ProCue.app`**. macOS 13 or later is required. Version 0.8.4 is a universal app containing both Apple Silicon and Intel binaries. The Intel build has been cross-compiled and inspected, but not run on a physical Intel Mac.

Download **[the latest release](https://github.com/tdickey-stack/ProCue/releases/latest)**, open its DMG, and drag ProCue onto Applications. Eject the image and open ProCue from Applications. No developer tools or separate libltc installation are needed. See [Test on Another Mac](Docs/Test%20on%20Another%20Mac.html) for first-launch instructions, Dante setup, and moving show files. ProCue and ProPresenter must still run on the same Mac.

For a first look, choose **Help → Open Rehearsal Demo**, **Start Clock**, then **Follow Timecode**. The demo uses simulated timecode and forcibly disables live commands. It does not test audio decoding or Dante routing.

Read [the operator guide](Docs/Operator%20Guide.html) for both recording workflows, setup, transport behavior, and the production rehearsal checklist.

## Editing cues

**Edit** puts the cue list on the left and slide controls on the right. Drag the divider to resize the panes, or click **Hide Slides** to give the list the full width. **Show Slides** brings the controls back. The same toggle hides slide controls in expanded Show mode. ProCue remembers this preference; hiding controls never stops recording or following.

**Timeline** (Command-3) shows each song's cues as draggable blocks. **Slip** moves freely by frames and is the default; **Grid** snaps to a per-song BPM, Beat 1 timecode, and note subdivision, including triplets. Use zoom, Fit Song, Find Cue, arrow-key nudging, and Undo/Redo. Grid changes don't retime existing cues. See [Timeline mode](Docs/TIMELINE.md) for the full workflow.

## Updates

ProCue checks the signed GitHub feed at launch and every six hours while idle. A mint **Update** button with the new version appears in Edit and the Setup checklist in every layout. Click it to review release notes. You can also use **ProCue → Check for Updates…** any time the transport is stopped. The menu item shows the version when an update is available.

Stop cues and LTC input or pause the internal clock before updating. Choose **Install Update** to download, then **Install and Relaunch**. Sparkle verifies the update with ProCue’s Ed25519 key before extraction. The show is saved before updating and reopens disarmed with Dry Run enabled.

To disable background checks on this Mac, uncheck **ProCue → Automatically Check for Updates**. ProCue defers checks while armed or running timecode. Offline background checks retry silently after 15 minutes when idle. Checking never sends show data or usage analytics. The app never installs updates automatically.

This test release is **not Apple-notarized**. A DMG and signed update archive do not replace Developer ID signing. On first installation, macOS may require **System Settings → Privacy & Security → Open Anyway**. Future signed updates use the built-in updater. Version 0.3.0 and earlier require this one-time DMG install to gain the updater.

## Production connection

1. In ProPresenter 7.9 or later, enable **Settings → Network** and note the main **Port** used by the HTTP API. The separately enabled **TCP/IP** interface uses a different port/protocol and is not used by ProCue.
2. In ProCue, enter that port and connect. Requests are restricted to `127.0.0.1`; ProPresenter and ProCue must run on the same Mac.
3. Route MultiTracks Playback's LTC through Dante Via / the available CoreAudio input. Select that device and its LTC channel in ProCue. ProCue does not configure Dante or change the system's default audio device.
4. Leave **LTC rate → Auto Detect** selected, or choose **Match Show Rate** and select the intended rate. Play steady LTC for about two seconds to measure its cadence. Auto sets the rate of an empty show; a show with cues keeps its saved rate and refuses a mismatched source.
5. Start LTC Input, grant microphone access, and run Playback with pre-roll until **LOCKED** appears.
6. Leave **Record using → Both** selected to record ProPresenter clicks and ProCue buttons together. Press **Arm Record** before Playback starts, or while it is running. Stop and save the `.procue` show.
7. Locate Playback at least three seconds before the first cue, press **Arm Follow**, and start Playback. Rehearse with **Dry run** on; turn it off while stopped for live slide output.

Supported show rates: **23.976, 24, 25, 29.97 NDF/DF, 30, 47.952, 48, 50, 59.94 NDF/DF, and 60 fps**. Fractional rates use the exact 1000/1001 ratio. Drop-frame skips two labels per minute at 29.97, or four at 59.94, except every tenth minute; no actual frames are dropped.

### Test without LTC

Exit the demo and select **Timecode source → Internal Clock**. Choose the rate before adding cues. Enter a timecode and press **Set**, or choose **5 Seconds Before First Cue**. Press **Start Clock**, then Record or Follow Timecode. Both ProCue-button and ProPresenter-click recording use this clock, and disabling Dry run allows real slide output. Pause keeps cues armed and waits for the clock to resume. Set/Reset, source changes, and sleep disarm cues. Stop/Escape stops cues while the clock continues.

The internal clock uses monotonic elapsed time, runs at every listed rate, and requires no audio device or microphone permission. It drives ProCue only: it does **not** transmit LTC audio to Dante, Vista, or other applications. The separate rehearsal demo still blocks live commands.

### External rate detection

Auto measures decoded audio sample positions over two seconds, checks the DF bit, and distinguishes 23.976 from 24 and 29.97 NDF from 30. Silence, reverse LTC, a discontinuity, or an ambiguous/off-speed signal prevents lock. Record/Follow remain armed through timecode gaps. A previously verified, unchanged rate can be reacquired after about a quarter second of steady input, followed by lock; a changed or uncertain rate requires the full measurement window. Detection relies on the audio device’s sample clock; confirm the displayed result against the generator during rehearsal.

Standard LTC represents rates above 30 using a half-rate word stream: 47.952→23.976, 48→24, 50→25, 59.94→29.97, 60→30. Select **Match Show Rate** for a new high-rate show. Auto cannot infer a picture rate that is absent from the signal. High-rate external input has **two-frame resolution**; an odd-frame cue may dispatch on the next received pair (one show frame late). The internal clock has individual-frame resolution at these rates. See [Tentacle’s standard LTC mapping](https://support.tentaclesync.com/hc/en-us/articles/360002606217-Shooting-and-synchronization-with-47-96-fps-48-fps-50-fps-59-94-fps-and-60-fps).

## Build and test

Requires Swift 6.2 toolchain (the package uses Swift 5 language mode) and Apple Command Line Tools or Xcode. Runtime dependencies (libltc and Sparkle 2.10.1) are vendored; app builds work offline after toolchain installation.

```sh
Scripts/test.sh
Scripts/build-app.sh
open build/ProCue.app
```

Quit ProCue before rebuilding its app bundle. Run `Scripts/package-app.sh` to build both CPU architectures and create the drag-to-Applications DMG, updater ZIP, and SHA-256 checksums. DMG packaging bootstraps a local Python environment using `Scripts/dmg-requirements.txt` on its first run; subsequent packaging works offline.

The test script starts a temporary HTTP fixture bound to localhost, runs Swift Testing, and stops the fixture. It does **not** send commands to real ProPresenter. Tests cover the entire 24-hour frame-count round trip at 30 fps and both drop-frame rates, drop-frame boundaries, chase ordering, arming before input, resuming through gaps, combined recording with echoed events, overlap approval, manual cues, song grouping, countdowns, automatic sections, show lock, manual takeover, explicit stopping, file validation, generated LTC decoded at 44.1/48/96 kHz, and HTTP/stream parsing against the fixture.

The build script produces an ad-hoc signed app with a replaceable `Contents/Frameworks/libLTC.dylib`. It is not Developer ID signed or notarized for public distribution. Use the `.app`, rather than the bare Swift executable, for stable microphone permission identity.

The generated app-icon artwork, its exact prompt, and source paths are documented in [ProCue Icon.md](Docs/ProCue%20Icon.md).

## Architecture

- `ProCueCore`: timecode arithmetic, validated show files, deterministic chase state machine, and local ProPresenter API client.
- `AudioBridge`: input-only HAL Audio Unit, preallocated planar Float32 buffers, libltc decoder, and a bounded C11 atomic frame queue. The audio callback does no Swift work, networking, file I/O, UI updates, or heap allocation.
- `ProCue`: SwiftUI operator UI, audio device enumeration, main-loop queue drain, recording, ordered outbound commands, and persistence.
- `Vendor/libltc`: pinned upstream source and local SwiftPM manifest.
- `Vendor/Sparkle`: checksum-verified official 2.10.1 framework and signing tools. Private update keys are stored in macOS Keychain and never committed.
- See [Release maintenance](Docs/RELEASING.md) for publishing the next version.

The queue drains every 8 ms on the main run loop; the display refreshes at up to 30 Hz. This is an MVP, **not a hard-real-time scheduler**. Follow discards LTC samples delayed by 150 ms, stays armed, and reacquires fresh timecode before restoring the current cue. A slow ProPresenter lookup no longer disarms Follow: the current cue and timecode lock are checked again immediately before sending. Pending Follow commands collapse to the newest cue, so recovery cannot replay a backlog. Hardware and ProPresenter rendering latency must be measured on the production Mac. Playback offset can compensate for measured consistent delay; positive values send later and negative values earlier. Effective trigger times below zero are limited to 00:00:00:00, so an opening cue no longer blocks a negative offset for the rest of the show. The first cue still waits for LTC lock; true advance before the music starts requires actual timecode pre-roll. Offsets that would run beyond the end of the day are still rejected.

## Defined transport behavior

- External input requires about two seconds to verify its rate, followed by three advancing frames to establish lock. Allow at least three seconds of external pre-roll. Internal timecode needs three advancing frames. Arm before or after lock; recording/following begins only once advancing timecode is verified.
- On arming or reacquisition, Follow sends only the latest enabled cue at or before the locked timecode. It then executes future crossings normally in cue-list order.
- **LTC freewheel** is available in Setup and the Edit settings under Timecode source. Choose Off or 1–10 seconds while disarmed. The default is 3 seconds, saved per Mac. During external Follow, a silent input lets the clock and cues continue at the show rate for that long from the last verified advancing frame. The yellow countdown shows the time remaining. A pause in Playback that silences LTC has the same effect, so use Stop or Take Over for an immediate halt.
- When matching LTC locks again, Follow hands back to the source without repeating a cue already triggered during freewheel. If the limit expires, cue output and the clock pause. Follow stays armed and chases the current cue on reacquisition. Freewheel never supplies timestamps to Record. With freewheel off, a single gap of one or two missing LTC words can still retain lock if the next decoded label agrees with elapsed audio samples. Output always waits for actual LTC in that mode.
- Stop/Escape cancels unsent commands and disarms. **Take Over** (⌘⇧Esc) also latches automation off, disables Always on Top, and brings the running ProPresenter app forward. Click **Enable ProCue** to automatically arm Follow and chase the current timecode, or wait armed until LTC returns. Missing input, connection, or enabled cues produces an explanation and keeps manual control active. A command already delivered to ProPresenter cannot be recalled.
- The decoder drops lock after 250 ms without advancing LTC. The freewheel deadline runs from the last good frame and includes this interval. Repeated stationary labels, reverse motion, a seek, midnight or an incompatible rate cancel freewheel. Delayed processing and audio queue overflows also cancel freewheel and leave Follow armed. Recording stops for processing faults. An actual input-device failure stops the transport.
- Reacquisition never sends a backlog of missed cues. A backward seek restores the latest cue at the new position and allows subsequent cues to play again. For example, returning at 01:18:15:05 restores the cue at 01:17:55:00, then plays the next cue at 01:18:16:00. A restored cue can retrigger its media or transitions in ProPresenter; ProCue restores a slide, not elapsed media playback.
- Follow allows up to two seconds for a slide-command response. A genuinely failed or timed-out command stops the queue; triggers are never retried automatically. Stop and Manual Takeover cancel pending preparation.
- **Help → Copy Playback Diagnostics** copies current transport, input and connection details, recent activity and the last 128 external LTC events. The events survive relaunch in `~/Library/Application Support/ProCue/LTC-events.log`. They include signal timing, gaps, processing delays and lock transitions. No audio or slide content is stored in this file. Nothing is uploaded automatically.
- Before live Follow, ProCue fetches referenced presentations and verifies that each enabled cue's slide index exists and is enabled. This does not detect content changes or slide reordering; rehearse after editing presentations.
- **Record starting slide** is on by default for Add Cues; Replace Slides and Overwrite Section record operator actions without inserting the opening slide. At the beginning of incoming timecode, ProCue reads the focused presentation/arrangement and records its first enabled slide at the earliest verified incoming timestamp. It sends no slide command. One opening cue is added per presentation/arrangement/playlist item per Record take; short dropouts do not add another. Turn the option off in Recording settings to record only operator actions. Stop and arm a new take to record the same song again.
- ProPresenter event recording stamps the latest decoded frame when a slide-change notification arrives. During LTC acquisition, decoded labels and verified slide targets are buffered, then committed with their original timestamps once the frame rate and forward signal are verified. First-slide notifications during acquisition are deduplicated against the automatic opening cue. Clicks without recent timecode cannot be timestamped. Stop, Take Over, invalid-rate signals, and discontinuities discard unverified pending events. Overlap approval retains the original starting timestamp. API/event and frame-decoding latency remain; repeated presses of the already-active slide may not be emitted by ProPresenter. Use ProCue buttons to record repeated triggers reliably.
- Targets use presentation UUID + zero-based slide index. The UI displays one-based slide numbers. Do not reorder/delete slides after recording without updating and rehearsing the cues.
- ProCue records presentation-layer slide changes. It does not capture announcements, clears, macros, media-only actions, or native ProPresenter timeline data.
- Cue editing is disabled while armed or when **Show Lock** is enabled. Locking stops recording but permits Follow and manual slide navigation. Changing timecode source disarms cues. Rate changes require an empty show to avoid silent retiming.
- The Record dropdown is available in Edit, Timeline, Show, and Compact Show. **Add Cues** keeps existing cues and remains the startup default. **Replace Slides** replaces previous cues for the slide you trigger, regardless of its old timecode; untouched slides stay unchanged. Matching includes the presentation, arrangement, playlist occurrence, and slide position. Duplicate old cues (including disabled cues) become one cue at the latest input time. Use Add Cues for intentional repeated triggers. **Overwrite Section** erases old cues in the selected occurrence between Record and Stop, including blank sections, while preserving new inputs and cues outside that interval. Arming without valid timecode never erases. Gaps, forward jumps, and overlap pauses are preserved; a backward seek stops Overwrite Section. Each pass, including a blank overwrite, is one Undo action. Neither replacement mode inserts the opening slide automatically. Click the selected mode to record and Stop Recording / End Record to finish while timecode continues. Command-Shift-R performs the same toggle.
- Recording protects other existing cue ranges and pauses up to three seconds before entering one, including ranges at the first verified frame. **Replace Slides in Selected Song** switches to slide-based replacement at the current timecode. **Add Alongside** preserves the protected cues. Stop Recording remains available during a warning. ProPresenter clicks during the warning are not recorded retroactively.
- **Cue list order** defaults to **ProPresenter Playlist Order**. Use the **Playlist / Timecode** sort menu above the list in Edit, Show, or the compact cue drawer, or **Display → Cue List Order**. Songs follow the selected ProPresenter playlist, while cues within each song keep their timecode order. Unmatched songs appear last in timecode order; ambiguous repeated presentations are not guessed. The playlist refreshes on connection and every five seconds while stopped; use **Refresh Playlist Order** for an immediate refresh, including during Follow. The last successful order and sort choice are remembered locally for offline use. If no playlist has been loaded, the list falls back to timecode order. Sorting never changes cue times, playback, recording, or undo history.
- **Auto Follow** expands upcoming/active song sections, collapses each after its last enabled cue, and scrolls to the current cue or its collapsed heading. The current slide remains in the clock summary. Turn Auto Follow off to browse sections manually. **Next In** shows actual elapsed time until the next enabled cue, including the playback offset; it shows a dash while timecode is not locked.
- Recovery saves atomically to `~/Library/Application Support/ProCue/Recovery.procue` after edits. On restart it opens as an unsaved working copy. Named show files change only on Save. No live output or armed state is restored.

## Validation status

Run `Scripts/test.sh` for the automated checks; keep the actual Dante/Playback rehearsal on the target Mac as a separate validation step. Software test success does not establish measured Dante-to-screen timing or compatibility with every ProPresenter 7 release.

## Sources and licenses

- [Official ProPresenter API](https://openapi.propresenter.com/) — the schema used here is saved in `Docs/ProPresenter.openapi.json`.
- [ProPresenter 7.9 API introduction](https://www.youtube.com/watch?v=CuopmLttlBU).
- [libltc](https://github.com/x42/libltc/tree/v1.3.2), LGPL-3.0-or-later — see [third-party notices](Docs/THIRD_PARTY_NOTICES.md).


## Cue programming and show controls

ProCue follows the presentation and arrangement selected in ProPresenter, including repeated groups in playlist-specific arrangements. New cues retain the playlist item and arrangement IDs. Large Back/Next buttons (⌘← / ⌘→) navigate enabled slides without wrapping. The header offers Edit and Show mode buttons. Show opens the expanded layout, with Compact/Expand and an Always on Top pin. The gear toggles the settings panel in Edit mode. Compact Show opens at 400 × 250 points and can shrink to 360 × 230, keeping timecode, capture feedback or countdown, output mode, Record, and Take Over together. The Cues disclosure opens a small read-only cue list below the transport, grouped by song and scrolled to each captured cue. A green CAPTURED confirmation shows the last recorded timecode, slide, and count for this take; pending LTC events are not shown as captured.

ProCue remembers the last layout, each layout’s window size and position, whether the compact cue drawer is open, its separate height, the settings sidebar, and Always on Top. Reopening—including after an update—restores Compact Show where you left it. If a monitor is disconnected, the window moves onto an available screen.

The startup checklist opens each launch with direct **Connect** and **Start LTC Input** actions. The **Setup** button stays available in every layout and shows how many connections are ready. An enabled input is ready to arm while waiting for LTC; live timecode does not have to be playing yet. Internal Clock needs no audio input. Check the output banner, close the checklist, then arm Record or Follow.

Dry Run gives the Edit transport panel and both Show layouts an orange background with a prominent **DRY RUN · NO OUTPUT** banner. **Go Live** is beside the timecode display in every layout; **Enable Dry Run** switches back. Stop Record/Follow before changing output mode. The demo always stays in Dry Run, and each launch starts in Dry Run.

Version 2 show files retain arrangement context. Version 1 files remain readable, but their existing cues cannot infer which arrangement was intended; re-record old non-Master cues. The installed ProPresenter 22 API's playlist slide endpoint is required for playlist-aware triggering; older ProPresenter versions must be checked against their local API documentation.

Manual cues use **Add Cue**: connect ProPresenter and select a presentation playlist there. ProCue automatically lists every linked presentation in that playlist, including songs with no recorded cues. Choose a song, one of its enabled slides, and a timecode, with an optional label. The playlist item’s selected arrangement (including CPXmas and repeated sections) is retained. **Refresh Playlist** reloads changes; headers, media, and unlinked placeholders are excluded. Loaded presentations and existing show destinations remain available, including offline slide-number entry for existing destinations. No slide is triggered by adding a cue. Cue lists have collapsible presentation/song sections; recurring playlist occurrences remain distinct in playlist order. Both recording is the default and filters matching ProCue command echoes. Selection changes can move recording to the next song without re-arming.

Select a cue and click **Edit Cue** (or **Command-E**) to open its modal editor. Change timecode, slide number, label, or enabled state, then **Save Changes**. **Cancel** discards the draft. Editing is unavailable while the show is locked or Record/Follow is armed.

To remove a whole song, click its heading in **Edit** mode, then choose **Delete Song…** or press **Delete** with the cue list focused. Confirm the song name and cue count. This removes every cue for that ProPresenter presentation, including disabled cues and later appearances; the confirmation identifies repeated appearances. Cancel leaves the show unchanged. The arrow beside the name still expands/collapses the group. Show Lock and armed Record/Follow prevent deletion.

**Undo / Redo:** use the header arrows or Edit → Undo / Redo (Command-Z / Command-Shift-Z). Restore deleted cues or songs, reverse cue edits and timecode shifts, and undo a recording take as one operation. History keeps the latest 50 edits for the current session. Saving preserves history; opening/new shows, changing frame rate, or restarting clears it. Show Lock and armed Record/Follow prevent show undo. Text fields keep their own typing undo.

**Shift a song:** select its heading in Edit mode and choose Shift Timecode. Enter the old song start under Shift from and the new start under Shift to—for example 03:00:00:00 → 01:00:00:00. Shift from defaults to the first cue; enter the actual music start if it is earlier. All cues for that presentation move by the same frame delta, including disabled cues and later appearances, preserving relative timing and slide/arrangement targets. Preview the new range, then Shift Cues. Invalid labels or shifts outside the timecode day are rejected; overlaps are shown in the preview. The whole shift is one Undo action.

Nonsequential song start times such as **09:00 → 18:00 → 10:00** are supported by Follow. Each jump reacquires stable forward timecode and restores only the latest cue at or before that position. Song ranges must be unique and match the master source. The cue list can display playlist order; the countdown still uses incoming timecode and the next chronological cue. Put an opening cue at each song’s start; before that cue (including pre-roll), chase can select the last cue from an earlier range.
