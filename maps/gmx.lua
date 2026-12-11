-- General MIDI plus the extra notes groove packs written for the Toontrack layout (Superior Drummer, EZdrummer) put
-- into their "GM" files, e.g. the Slam Tracks packs. In plain General MIDI these notes are other percussion (39 hand
-- clap, 54 tambourine, 58 vibraslap...), so this is a separate map.
-- The extra notes follow Superior Drummer 2's chart (maps/sd2.lua). For the Slam Tracks packs this was checked by
-- matching every GM hit to the same hit in the packs' Addictive Drums versions (same time and velocity): 39 lands in
-- AD's snare range, 54, 58 and 32 in its cymbal range. 58 and 54 always fall on a kick or snare, never just after
-- another cymbal, so they are crash hits, not chokes. 29 is layered with the open hi-hat on the beat (a cymbal 3
-- stack in SD2's chart): splash.
-- Unlike SD2's chart, 50 stays a tom here (the packs' AD versions play it on a tom).
return {
  id = "gmx",
  name = "General MIDI + Toontrack extras",
  base = "gm",
  verified = true,
  notes = {
    snare = { 38, 39 },              -- 39: snare ruff / flam
    hh_closed = { 42, 61, 62 },      -- 62: closed tight edge
    hh_open = { 46, 60, 26, 14, 20 },
    crash1 = { 49, 54, 28 },
    crash2 = { 57, 58, 30, 31, 32 },
    china = { 52, 27 },
    splash = { 55, 29 },
    ride_bell = { 53, 85 },
  },
}
