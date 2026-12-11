-- GetGood Drums Modern & Massive 2, default mapping.
-- NOT VERIFIED: GGD publishes no numbered chart and the plugin's data is encrypted. These notes are the third-party
-- list at drumverter.com/engines/ggd-modernmassive2 (34 notes; it has no rimshot note, so rimshots fall back to the
-- snare). Check them on the plugin's Mapping page, or by clicking TapGroove's kit pads with GGD on the track.
-- Other GGD products (Invasion, the original Modern & Massive) use different maps.
return {
  id = "ggd",
  name = "GGD Modern & Massive 2",
  verified = false,
  notes = {
    kick = { 36 },
    snare = { 38, 39 },          -- snare, snare (wires off)
    snare_side = { 37 },
    hh_closed = { 52, 50 },      -- closed edge, tight edge
    hh_tip = { 51, 49 },         -- closed tip, tight tip
    hh_open = { 54, 53, 55 },    -- open 2, open 1, open 3
    hh_pedal = { 56, 57 },       -- pedal, pedal splash
    tom1 = { 42 },
    tom2 = { 43, 44 },
    tom3 = { 45, 46 },
    tom4 = { 47, 48 },
    crash1 = { 58, 59 },
    crash2 = { 60, 61, 64, 65 }, -- crash 2, crash 3
    ride = { 68, 70, 71 },       -- ride, edge, mute
    ride_bell = { 69 },
    china = { 74, 75 },
    splash = { 76, 77 },
  },
}
