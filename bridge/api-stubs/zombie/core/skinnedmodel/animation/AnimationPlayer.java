// SPDX-License-Identifier: MIT
package zombie.core.skinnedmodel.animation;

import org.lwjgl.util.vector.Vector3f;
import zombie.characters.IsoGameCharacter;
import zombie.core.skinnedmodel.model.SkeletonBone;
import zombie.core.skinnedmodel.model.SkinningData;

public class AnimationPlayer {
    public AnimatorsBoneTransform getBoneTransformAt(int index) { return null; }
    public IsoGameCharacter getIsoGameCharacter() { return null; }
    public int getNumBones() { return 0; }
    public SkinningData getSkinningData() { return null; }
    public boolean isRagdolling() { return false; }
    public boolean isReady() { return false; }
    public AnimationTrack startClip(AnimationClip clip, boolean loop, float ragdollMaxTime) { return null; }
    public AnimationMultiTrack getMultiTrack() { return null; }
    public void resetDeferredMovementAccum() {}
    public float getRenderedAngle() { return 0; }
    public void setAngle(float radians) {}
    public void setTargetAngle(float radians) {}
    public void setTargetAndCurrentDirection(float x, float y) {}
    public int getSkinningBoneIndex(String name, int fallback) { return fallback; }
    public Vector3f getBoneWorldPosition(SkeletonBone bone, Vector3f output) { return output; }
}
