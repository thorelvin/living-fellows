<!-- SPDX-License-Identifier: MIT -->

# The Turnoff

Nora Vance was meant to meet her brother at a turnoff. Hear her story and walk her back to the spot marked in the Notebook. Once you get there, decide whether to ask her to come along or let her go on alone.

Copy the `the-turnoff` folder into `Zomboid/mods`. Enable The Turnoff and Living Fellows for the same Build 42 single-player save. The example needs Living Fellows API 1.0. Start outdoors on level ground to give Nora room to walk in.

- Open **The Turnoff** in Nora's context menu and select **Hear Nora out**. If the scene stops, select it again when the area is quiet.
- Choose **Talk about the turnoff** to offer the escort. Follow the Notebook's map point on foot. Use the same conversation after you arrive.
- If you invite Nora to stay, close the conversation and use ordinary Talk to recruit her. Her journal and Talk memories record the walk. If you part, give her room to walk away. The Notebook closes once she has gone.
- If you leave for too long, Nora moves on. The story has a 24-game-hour window. Death or departure before a decision ends an open entry.

`LFExampleTheTurnoff.lua` holds the text and stages. The example saves scene progress, checks the escort's saved handle and rebuilds its place watch on reload. If an escort ends without reaching the point, Nora can offer it again while there is still time. Use an add-on ID and Lua filename of your own if you adapt it.
