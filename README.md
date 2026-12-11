# TapGroove

Tap a kick/snare beat in REAPER and find the closest grooves in your MIDI libraries, like EZdrummer's
"Tap to Find". The grooves play through your own drum plugin, and dropping one on a track remaps its notes to that
track's drum plugin.

- **Tap** with the computer keyboard (default kick F and D for double kick, snare J, hi-hat K; any keys can be
  learned), MIDI pads or an e-drum kit (sample-accurate, no track arming), or by clicking the drum-kit picture.
- **Tempo** is detected from the taps (with x2 and /2 buttons) or taken from the project. Taps made while the
  project plays land straight on its grid.
- **Quantize** to 1/8, 1/16, 1/16T or 1/32 (auto picks 1/32 for double kick), with a strength setting. Fix
  individual steps by clicking the step grid.
- **Search** your groove folders. Each folder has a drum map (General MIDI, Superior Drummer 2, GetGood Drums or
  your own). Kick and snare decide the match; the hi-hat can be included. Tempo closeness counts, and half-time and
  double-time matches are labelled. Fills are skipped unless you include them.
- **Preview** through the drum plugin on the selected track. The *TapGroove Player* JSFX goes first in its chain
  and loops the groove sample-accurately, even with the transport stopped. The kit picture's pads flash.
- **Insert** a groove by double-clicking it (at the edit cursor), dragging it onto a track, or using "Fill time
  selection". Notes are remapped to the target track's drum plugin, which is detected from its FX names or set per
  track.

## Install

1. Install **ReaImGui** (Extensions > ReaPack > Browse packages > "ReaImGui").
2. Copy this folder to REAPER's `Scripts/TapGroove/`, and `Effects/TapGroove/TapGroove Player.jsfx` to
   REAPER's `Effects/TapGroove/` (`tools/deploy_mac.sh` does both over ssh).
3. Actions > New action > Load ReaScript... > `TapGroove.lua`.

Drum maps:
- **Superior Drummer 2**: taken from Toontrack's own files installed with SD2 (`SD2-Keys.pdf` and
  `instrumentgroups` in the Avatar library), including the articulation and alias notes. It recognises every note
  of the 2,210 Toontrack grooves that come with SD2.
- **GGD Modern & Massive 2** (default mapping): from a third-party list (drumverter.com). GGD publishes no chart,
  so this map is marked unverified. Check it against the plugin's Mapping page and correct it in Settings > Drum
  maps if needed.

## Development

- `tests/run.sh`: offline unit tests with Lua 5.3 and 5.4 (`LUA53=... LUA54=... tests/run.sh`).
- `tests/reaper_smoke_test.lua`: inside REAPER, in a new empty project, with `TAPGROOVE_SMOKE_DIR` set. It covers
  the library scan, search, the preview JSFX (offline render), and insert with remapping.
- `python3 -I tools/check_api.py` checks every `reaper.*` and `ImGui.*` name against the local API docs
  (`reference/` or `$TAPGROOVE_REF`).

The kit layout and pad images come from DRUMix (MIT).
