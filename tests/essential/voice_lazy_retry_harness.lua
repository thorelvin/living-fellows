-- SPDX-License-Identifier: MIT
local SC = LivingFellows
assert(SC.Dialogue == nil, "Dialogue became available before the retry")
SC.Dialogue = assert(SCVoiceLateDialogue)
assert(not SC.Dialogue.has("gestures.yawn.catch"))
assert(not SC.Dialogue.has("voice.wood.chop"))
SC.Gestures.update(nil, {}, 13000)
assert(SC.Dialogue.has("gestures.yawn.catch"), "Gestures did not register on first use")
local _, reason = SC.WorkVoice.cue(nil, "wood_chop", "voice.wood.chop", 13000)
assert(reason == "work_voice_no_speaker", tostring(reason))
assert(SC.Dialogue.has("voice.wood.chop"), "Work Voice did not register on first use")
