// SPDX-License-Identifier: MIT
package zombie.core.skinnedmodel.advancedanimation;

import zombie.core.skinnedmodel.animation.AnimationTrack;

public class LiveAnimNode {
    public int getId() { return 0; }
    public int getLayerIdx() { return 0; }
    public AnimationTrack getMainAnimationTrackAt(int index) { return null; }
    public int getMainAnimationTracksCount() { return 0; }
    public String getName() { return ""; }
    public AnimNode getSourceNode() { return null; }
    public boolean isActive() { return false; }
}
