# TapGroove

Draw a kick, snare and hi-hat beat on a step grid in REAPER (or tap it in), then find the closest grooves in your
MIDI libraries. The beat and the grooves play through your own drum plugin. Inserting a groove on a track remaps
its notes to that track's drum plugin.

## The Finder tab

- **Draw** on the grid: click a step to set or clear it, or drag across steps. A drag that starts on a set step
  clears instead. The beat is 1, 2 or 4 bars long, at 1/8, 1/16, 1/16T or 1/32 resolution, in 4/4, 3/4, 2/4, 5/4,
  6/8, 7/8 or 12/8. Click a lane's name to hear it. M and S mute and solo lanes for playback and insert.
- **Tap** instead of drawing, with the computer keyboard (default kick F and D for double kick, snare J, hi-hat K),
  MIDI pads or an e-drum kit (no track arming). The tempo of free taps is detected and the taps are quantized onto
  the grid, with ×2 and ÷2 buttons and "Set project tempo". Taps made while the project plays land on its grid.
  Taps made while the beat loops are added where you hear them. A pause of 3 seconds starts a new beat.
- **Play** loops the beat at the BPM field's tempo ("From project" copies the project tempo). "Click" adds a hi-hat
  pedal on every beat.
- **Load selected item** puts a MIDI item's kick, snare and hi-hat on the grid. **Insert** puts the beat on the
  selected track at the edit cursor, or you can drag it onto a track.
- **Find Matches** searches your groove folders. Kick and snare decide the match, and the hi-hat counts when
  "Hi-hat" is ticked. Grooves are matched in the same time signature only. The tempo range limits how far a
  groove's tempo may be from yours, and "Skip fills" leaves fills out. Half-time and double-time matches are
  labelled.
- **Filter** the matches by typing: `>80` (score above 80%), `120-140` (tempo range), or any word in the folder
  or file name.
- **Preview** a match by clicking it. Up and Down step through the matches. Each row shows the groove with the
  bars that matched highlighted. Loop the matched bars or the whole groove, at your tempo or the groove's own.
- **Insert** a match by double-clicking it (at the edit cursor), dragging it onto a track, or using "Fill time
  selection".

Keys: Space play/stop, Esc stop, Enter search, Cmd/Ctrl+Z undo, Backspace/Delete clear the grid.

The preview uses the *TapGroove Player* JSFX. It goes first in the drum track's FX chain and loops the beat or
groove sample-accurately, even with the transport stopped. While TapGroove uses the track, the track's anticipative
FX processing is turned off, so taps sound straight away. The setting comes back when TapGroove closes.

## The Library and Settings tabs

- **Library**: your groove folders, each with a drum map (General MIDI, Superior Drummer 2, GetGood Drums or your
  own). "Add folders…" opens a path finder. It searches every folder on the computer by name (Spotlight on macOS),
  browses from places like Documents and external drives, or lists every folder that holds MIDI files. Each folder
  shows how many MIDI files it holds. Tick as many folders as you like, check the drum map guessed for each, and
  add them all at once.
- **Settings**: tempo detection for free taps, the grid for tapped beats (auto picks 32nds for double kick and
  16th triplets when the taps swing), keys and MIDI notes per lane, the MIDI channel, whether the preview follows
  the transport, and the drum maps.

## Install

With [ReaPack](https://reapack.com) (updates arrive with Extensions > ReaPack > Synchronize packages):

1. Extensions > ReaPack > Import repositories..., paste
   `https://github.com/teebs-12/tap-tempo/raw/master/index.xml` and click OK.
2. Extensions > ReaPack > Browse packages: install **ReaImGui** (if you don't have it yet) and **TapGroove**, then
   click Apply. Restart REAPER if ReaImGui was new.
3. Run "Script: TapGroove.lua" from the Actions list. The TapGroove Player JSFX was installed with it.

By hand:

1. Install **ReaImGui** (Extensions > ReaPack > Browse packages > "ReaImGui").
2. Copy this folder to REAPER's `Scripts/TapGroove/`, and `Effects/TapGroove/TapGroove Player.jsfx` to REAPER's
   `Effects/TapGroove/`. On Windows these are in `%APPDATA%\REAPER\`, on macOS in
   `~/Library/Application Support/REAPER/`. On the Mac that runs REAPER, `tools/install_local.sh` does both.
   `tools/deploy_mac.sh` does it over ssh.
3. Actions > New action > Load ReaScript... > `TapGroove.lua`.

Drum maps:
- **Superior Drummer 2**: taken from Toontrack's own files installed with SD2 (`SD2-Keys.pdf` and
  `instrumentgroups` in the Avatar library), including the articulation and alias notes. It recognises every note
  of the 2,210 Toontrack grooves that come with SD2.
- **GGD Modern & Massive 2** (default mapping): from a third-party list (drumverter.com). GGD publishes no chart,
  so this map is marked unverified. Check it against the plugin's Mapping page and correct it in Settings > Drum
  maps if needed.
- **General MIDI + Toontrack extras**: General MIDI plus the extra notes that groove packs written for the Toontrack
  layout use (for example 39 snare, 54 and 58 crashes, 26 open hi-hat), worked out by comparing the same grooves
  across the formats their packs ship in.

## Credits

- **Design**: the grid-first layout follows [Rhythm Lens](https://github.com/Anarchy-music/Rhytm-Lens) by
  [Anarchy-music](https://github.com/Anarchy-music). That covers the step grid with kick at the bottom, "Find
  Matches", the `>80` / `120-140` filter, result rows with the matched bars highlighted, previewing the matched
  bars or the whole groove, and the dark theme with its lane colours. Rhythm Lens is a PyQt6 desktop app and
  publishes no licence. TapGroove uses none of its code or images: it is written from scratch in Lua for REAPER.
- **[json.lua](https://github.com/rxi/json.lua)** by rxi (MIT licence, see `lib/json.LICENSE`) is included in
  `lib/json.lua`.
- **[ReaImGui](https://github.com/cfillion/reaimgui)** by cfillion (LGPL-3.0) draws the window. It is installed
  separately through ReaPack and is not included here.
- **Drum maps**: the Superior Drummer 2 map comes from Toontrack's files installed with SD2, and the GGD map from
  [drumverter.com](https://drumverter.com).

REAPER is a trademark of Cockos. Superior Drummer and EZdrummer are trademarks of Toontrack, and Modern & Massive
is a GetGood Drums product. TapGroove is not affiliated with or endorsed by any of them.

## Development

- `tests/run.sh`: offline unit tests with Lua 5.3 and 5.4 (`LUA53=... LUA54=... tests/run.sh`).
- `tests/reaper_smoke_test.lua`: inside REAPER, in a new, empty, unsaved project tab, with `TAPGROOVE_SMOKE_DIR`
  set. It covers the library scan, search, the preview JSFX (offline render), and insert with remapping. If REAPER
  prompts to save new projects (Preferences > Project), the new tab gets a name and the test refuses to run.
- Release through ReaPack: raise `@version` (and `@changelog`) in the header of `TapGroove.lua`, commit and push,
  then run `python3 -I tools/make_index.py` and commit and push `index.xml`.
- `python3 -I tools/check_api.py` checks every `reaper.*` and `ImGui.*` name against the local API docs
  (`reference/` or `$TAPGROOVE_REF`).

## Licence

TapGroove is released under the MIT licence: see `LICENSE`. `lib/json.lua` keeps its own MIT licence
(`lib/json.LICENSE`).
