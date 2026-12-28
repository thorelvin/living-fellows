<!-- SPDX-License-Identifier: MIT -->

# The Last Nurse

Sarah Miller walks in with one question. Promise to stop for someone wounded and she will accept an invitation to join. You can come back later if you turn down the promise.

Copy the `the-last-nurse` folder into `Zomboid/mods` and enable The Last Nurse and Living Fellows for the same Build 42 save. It uses Living Fellows API 1.0.

Start with the person, question and replies in `LFExampleTheLastNurse.lua`. `LastNurseStory.lua` registers the conversation and saves the promise. Give your add-on its own ID, and rename the helper file and function together if you copy them.

The promise opens recruitment. The example ends there, without tracking whether you stop for wounded people.
