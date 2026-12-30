// SPDX-License-Identifier: MIT
package zombie.core.skinnedmodel.animation;

import zombie.core.skinnedmodel.advancedanimation.AnimBoneWeight;
import zombie.core.skinnedmodel.model.SkinningData;

public class AnimationTrack {
    public int priority;
    public boolean isPlaying;

    public boolean hasClip() { return false; }
    public float getBlendWeight() { return 0; }
    public String getName() { return ""; }
    public AnimationClip getClip() { return null; }
    public int getId() { return 0; }
    public float getBoneWeight(int bone) { return 0; }
    public float getDuration() { return 0; }
    public boolean getUseDeferredMovement() { return false; }
    public boolean getUseDeferredRotation() { return false; }
    public void UpdateKeyframes(float delta) {}
    public void get(int bone, org.lwjgl.util.vector.Vector3f position,
            org.lwjgl.util.vector.Quaternion rotation, org.lwjgl.util.vector.Vector3f scale) {}
    public void setBonePoseAdjustment(int bone, org.lwjgl.util.vector.Vector3f position,
            org.lwjgl.util.vector.Quaternion rotation, org.lwjgl.util.vector.Vector3f scale) {}
    public int getLayerIdx() { return 0; }
    public float getSpeedDelta() { return 0; }
    public void initBoneWeights(SkinningData data) {}
    public boolean isFinished() { return false; }
    public boolean isRagdoll() { return false; }
    public void setBlendFieldWeight(float weight) {}
    public void setBlendWeight(float weight) {}
    public void setBoneWeights(java.util.List<AnimBoneWeight> weights) {}
    public void moveCurrentTimeValueTo(float time) {}
    public void setSpeedDelta(float speed) {}
    public void setUseDeferredMovement(boolean use) {}
    public void setUseDeferredRotation(boolean use) {}
}
