-- General MIDI percussion map (GM Level 1, channel 10 note numbers).
-- The first note of each articulation is the one written when GM is the target; all notes are recognised as source.
-- Notes after the first that are not in GM (34, 60, 61) are extras that GM groove packs use. They were identified by
-- comparing packs sold in both GM and Addictive Drums versions note for note.
return {
  id = "gm",
  name = "General MIDI",
  verified = true,
  notes = {
    kick = { 36, 35, 34 },     -- 34 is not GM, but GM groove packs use it for the second kick pedal (double kick)
    snare = { 38 },
    snare_rim = { 40 },       -- GM "Electric Snare"; most GM groove packs use it as rimshot / second snare
    snare_side = { 37 },      -- Side Stick
    hh_closed = { 42, 61 },   -- 61: closed hi-hat tip in GM metal packs
    hh_pedal = { 44 },
    hh_open = { 46, 60 },     -- 60: second open hi-hat in GM metal packs
    tom1 = { 48, 50 },        -- Hi-Mid Tom, High Tom
    tom2 = { 45, 47 },        -- Low Tom, Low-Mid Tom
    tom3 = { 43 },            -- High Floor Tom
    tom4 = { 41 },            -- Low Floor Tom
    crash1 = { 49 },
    crash2 = { 57 },
    ride = { 51, 59 },
    ride_bell = { 53 },
    china = { 52 },
    splash = { 55 },
  },
}
