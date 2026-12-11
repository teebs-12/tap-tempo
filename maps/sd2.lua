-- Superior Drummer 2 default map (core library "NY Vol1 SDX Avatar").
-- Source: Toontrack's own files installed with SD2: SL-Avatar/SD2-Keys.pdf (note chart: note, instrument,
-- articulation) and SL-Avatar/instrumentgroups (which notes, including "alias" notes, belong to each instrument).
-- The first note of each articulation is the one written when SD2 is the target; every note listed is recognised
-- when reading SD2/Toontrack grooves. Notes 1-5 (sampler features) and 6-9 (CC zone triggers) are left out.
return {
  id = "sd2",
  name = "Superior Drummer 2",
  verified = true,
  notes = {
    kick = { 36, 35, 34 },
    snare = { 38, 33, 39, 66, 67, 68, 69, 70, 125, 126 }, -- center, edge, ruff, muted, flam, roll, swirl, aliases
    snare_rim = { 40, 71 },                                -- rimshot, rim only
    snare_side = { 37, 127 },
    hh_closed = { 42, 22, 62, 64, 65, 119, 11 },           -- closed (GM), closed edge, tight edge, seq, closed bell
    hh_tip = { 61, 63 },                                   -- closed tip, tight tip
    hh_open = { 46, 24, 25, 26, 60, 120, 121, 12, 13, 14, 15, 16, 17, 18, 19, 20 },
    hh_pedal = { 44, 21, 23, 10 },                         -- pedal (GM), closed pedal, open pedal
    tom1 = { 48, 82, 81 },                                 -- racktom 1: center, rimshot, rim only
    tom2 = { 47, 80, 79, 45, 78, 77 },                     -- racktoms 2 and 3
    tom3 = { 43, 75, 74 },                                 -- floortom 1
    tom4 = { 41, 73, 72 },                                 -- floortom 2
    crash1 = { 49, 50, 54, 28, 94 },                       -- cymbal 2
    crash2 = { 57, 58, 31, 107, 30, 106, 32, 118 },        -- cymbals 5, 4, 6
    ride = { 51, 59, 84, 86, 91, 92, 115, 116, 87, 88, 89, 90, 96, 97, 98, 99, 100, 101, 102, 103, 104, 105, 108,
      109, 110, 111, 112, 113, 114 },
    ride_bell = { 53, 85, 93, 117 },
    china = { 52, 27, 83 },                                -- cymbal 1
    splash = { 55, 29, 95 },                               -- cymbal 3
  },
}
