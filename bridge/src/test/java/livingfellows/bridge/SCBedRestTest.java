// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import java.util.List;
import zombie.core.skinnedmodel.advancedanimation.AnimBoneWeight;
import zombie.core.skinnedmodel.animation.AnimationClip;
import zombie.core.skinnedmodel.animation.AnimationMultiTrack;
import zombie.core.skinnedmodel.animation.AnimationPlayer;
import zombie.core.skinnedmodel.animation.AnimationTrack;
import zombie.core.skinnedmodel.model.SkinningData;

/** Geometry used to key the animation. The game supplies the skeleton and track. */
public final class SCBedRestTest {
    private static int checks;

    private static void check(boolean ok, String label) {
        ++checks;
        if (!ok) throw new AssertionError(label);
    }

    private static boolean close(float a, float b) {
        return Math.abs(a-b) < .00001f;
    }

    private static void invalid(float x, float y, float height) {
        try {
            new SCBedRest(x,y,height);
            throw new AssertionError("accepted invalid mattress");
        } catch (IllegalArgumentException expected) {
            ++checks;
        }
    }

    private static void transfer(float lane, float centre, float surface) {
        SCBedRest bed = new SCBedRest(lane, -centre, surface);
        float y = surface * (float)Math.sqrt(6.0);
        var first = bed.frame(0f);
        check(close(first.x(),lane) && close(first.z(),centre+.120f)
                && close(first.y(),y+.122f), "reclined on lane");
        check(first.rise() == 0f && first.knee(false) > first.knee(true) + .05f
                && first.knee(true) > first.y(), "supported knee");
        check(close(first.ankle(false),first.ankle(true)) && close(first.ankle(true),y+.097f)
                && first.toe(false) > first.ankle(false) && first.toe(true) > first.ankle(true),
                "both heels on mattress with toes up");
        check(close(bed.frame(4f/24f).x(), lane) && bed.frame(4f/24f).rise() > 0f,
                "sits up before moving across");
        check(close(bed.frame(10f/24f).x(),lane*.5f) && bed.frame(10f/24f).ankle(true) > first.ankle(true),
                "raises heels during slide");
        check(close(bed.frame(16f/24f).x(),0f) && close(bed.frame(16f/24f).y(),y+.107f)
                && bed.turn(16f/24f)==0f && close(bed.turn(20f/24f),.5f), "lower only over post");
        var last = bed.frame(1f);
        check(close(last.x(),0f) && close(last.z(),.066f) && close(last.y(),.107f)
                && last.rise()==1f && bed.turn(1f)==1f, "same root as floor rest");
        check(close(last.knee(true),.141f) && close(last.ankle(true),.080f) && close(last.toe(true),.163f)
                && close(last.knee(false),.326f) && close(last.ankle(false),.097f)
                && close(last.toe(false),.009f), "same leg targets as floor rest");
        var previous = first;
        for (int i = 1; i <= SCBedRest.LAST; ++i) {
            float fraction = i / (float)SCBedRest.LAST;
            var f = bed.frame(fraction);
            double step = Math.hypot(Math.hypot(f.x()-previous.x(),f.z()-previous.z()),f.y()-previous.y());
            if (!(step < .23 && f.x() >= previous.x() && f.rise() >= previous.rise()
                    && f.y() >= .107f && f.z() > .065f && f.z() <= centre+.121f))
                throw new AssertionError("transfer discontinuity at " + i);
            if (i <= 16) {
                if (!(bed.turn(fraction)==0f && f.ankle(true) > y+.075f && f.ankle(false) > y+.075f))
                    throw new AssertionError("turned or dropped early at " + i);
                // Include the far side of the heel span and the full seated leg length.
                if (f.x()-.17f < lane+.50f && f.z()-.80f <= centre-1f)
                    throw new AssertionError("leg through footboard at " + i);
            } else if (!(f.x()==0f && close(f.z(),.066f) && f.y()<previous.y() && bed.turn(fraction)>0f))
                throw new AssertionError("lost post during descent at " + i);
            previous = f;
        }
        check(bed.frame(0f).equals(first), "no drift when reversing");
    }

    private static void support() {
        float surface = 29f/96f;
        var first = new SCBedRest(-1f,-.5f,surface).frame(0f);
        float hip = first.y() - surface * (float)Math.sqrt(6.0);
        check(close(hip,.122f), "mattress height at surface 29");
        float lumbar = SCBedRest.SPINE, back = SCBedRest.BACK;
        float neck = SCBedRest.NECK, head = SCBedRest.HEAD;
        check(.09f <= neck && neck < head && head <= back && back <= lumbar && lumbar < hip,
                "head and spine supported below hip centre");
        check(hip - neck <= .033f && lumbar - back < .01f, "low recline without a backrest");
        float length = SCBedRest.span(.0775f*.0775f,0f,lumbar-hip)
            + SCBedRest.span(.1597f*.1597f,0f,back-lumbar)
            + SCBedRest.span(.1958f*.1958f,0f,neck-back)
            + SCBedRest.span(.0506f*.0506f,.004f,head-neck);
        check(length > .480f && length < .482f && first.z() + length < 1.20f,
                "spine extends towards headboard with room for crown");
        check(SCBedRest.SHOULDER >= .08f && SCBedRest.SHOULDER <= neck
                && SCBedRest.ELBOW >= .05f && SCBedRest.ELBOW < SCBedRest.SHOULDER,
                "shoulders and elbows on mattress");
        check(SCBedRest.PALM >= .04f && SCBedRest.PALM < SCBedRest.ELBOW
                && SCBedRest.WAIST > hip+.07f
                && SCBedRest.span(.2055f*.2055f,.128f,SCBedRest.WAIST-SCBedRest.ELBOW) > .07f,
                "brace outside hip and free wrist over abdomen");
        try {
            SCBedRest.span(.05f*.05f,0f,.06f);
            throw new AssertionError("stretched bone");
        } catch (IllegalStateException expected) {
            ++checks;
        }
    }

    // Only the track lifecycle belongs to this test. No animation data is used.
    private static final class Track extends AnimationTrack {
        AnimationClip clip;
        String name = "Bob_Awake";
        float weight, field, speed, duration = 2f;
        int generation = 4, wrong = -1;
        boolean move = true, rotate = true, ignore, fail;
        boolean masked, ready;
        int reads, adjusted;
        boolean badRotation;
        float error;
        public void UpdateKeyframes(float delta) {
            if (delta != 0f) throw new AssertionError("advanced clock");
            reads = 0;
        }
        public void get(int bone, org.lwjgl.util.vector.Vector3f pos,
                        org.lwjgl.util.vector.Quaternion q, org.lwjgl.util.vector.Vector3f scale) {
            if (bone != 1) throw new AssertionError("adjustment was not on the root");
            q.w = badRotation ? Float.NaN : 1f;
            pos.x = ++reads == 1 ? -2f : error;
        }
        public void setBonePoseAdjustment(int bone, org.lwjgl.util.vector.Vector3f pos,
                        org.lwjgl.util.vector.Quaternion q, org.lwjgl.util.vector.Vector3f scale) {
            if (bone != 1 || reads != 1) throw new AssertionError("invalid correction");
            ++adjusted;
        }
        public AnimationClip getClip() { return clip; }
        public int getId() { return generation; }
        public String getName() { return name; }
        public float getDuration() { return duration; }
        public float getSpeedDelta() { return speed; }
        public void setSpeedDelta(float value) { speed = value; }
        public float getBlendWeight() { return weight; }
        public void setBlendWeight(float value) { weight = value; }
        public void setBlendFieldWeight(float value) { field = value; }
        public void setUseDeferredMovement(boolean value) { if (!ignore) move = value; }
        public boolean getUseDeferredMovement() { return move; }
        public void setUseDeferredRotation(boolean value) { rotate = value; }
        public boolean getUseDeferredRotation() { return rotate; }
        public void setBoneWeights(List<AnimBoneWeight> weights) {
            masked = weights.size() == 1 && weights.get(0).includeDescendants;
        }
        public void initBoneWeights(SkinningData data) {
            if (fail) throw new IllegalStateException("incompatible mask");
            ready = masked;
        }
        public float getBoneWeight(int i) {
            return ready && (i < 1) == (i == wrong) ? 1f : 0f;
        }
    }

    private static final class Mixer extends AnimationMultiTrack {
        Track active;
        int removed;
        public int getIndexOfTrack(AnimationTrack t) { return active == t ? 0 : -1; }
        public List<AnimationTrack> getTracks() { return active == null ? List.of() : List.of(active); }
        public void removeTrack(AnimationTrack track) {
            if (track != active) throw new AssertionError("removed another track");
            ++removed;
            active = null;
        }
    }

    private static final class Player extends AnimationPlayer {
        final Mixer mixer = new Mixer();
        Track next = new Track();
        int starts;
        public AnimationMultiTrack getMultiTrack() { return mixer; }
        public AnimationTrack startClip(AnimationClip source, boolean loop, float time) {
            if (!loop || mixer.active != null) throw new AssertionError("unexpected start");
            ++starts;
            if (next != null) {
                next.clip = source;
                next.isPlaying = true;
            }
            return mixer.active = next;
        }
        public int getSkinningBoneIndex(String name, int fallback) {
            return List.of("Dummy01","Bip01","Bip01_Pelvis","Bip01_Spine",
                    "Bip01_Head","Bip01_L_Foot","Bip01_R_Foot").indexOf(name);
        }
    }

    private static boolean bind(SCBedRest bed, Player player, AnimationClip clip) {
        return bed.bindAwake(player, clip, 1, new org.joml.Vector3f());
    }

    private static void nativeRest() {
        SCBedRest bed = new SCBedRest(-1f,-.5f,29f/96f);
        AnimationClip clip = new AnimationClip(2f, List.of(), "Bob_Awake", false);
        Player p = new Player();
        Track t = p.next;
        check(!bind(bed,p,null) && p.starts == 0, "missing native clip");
        check(bind(bed,p,clip) && t.priority == 31 && t.speed == 1f
                && t.field == 1f && t.weight == 1f && !t.move && !t.rotate && t.ready,
                "awake body mask and breathing");
        check(!bind(bed,p,clip) && p.starts == 1, "one native track");
        bed.checkAwake();
        check(t.weight == 1f && t.adjusted == 1 && t.reads == 2, "single checked correction");
        bed.stopAwake();
        bed.stopAwake();
        check(p.mixer.active == null && p.mixer.removed == 1, "release before lateral motion");
        check(bind(bed,p,clip), "bind again after transfer");
        bed.stopAwake();
        check(p.mixer.active == null && p.mixer.removed == 2, "release on early stop");
        for (int index = 0; index < 7; ++index) {
            t.wrong = index;
            check(!bind(bed,p,clip) && p.mixer.active == null, "bad bone mask " + index);
        }
        t.wrong = -1;
        t.fail = true;
        try {
            bind(bed,p,clip);
            throw new AssertionError("mask error ignored");
        } catch (IllegalStateException expected) {
            check(p.mixer.active == null, "failure cleanup");
        }
        t.fail = false;
        t.ignore = true;
        t.move = true;
        check(!bind(bed,p,clip) && p.mixer.active == null, "deferred movement rejected");
        t.ignore = false;
        t.name = "Bob_Asleep";
        check(!bind(bed,p,clip) && p.mixer.active == null, "sleep clip rejected");
        t.name = "Bob_Awake";
        t.error = .0011f;
        check(!bind(bed,p,clip) && p.mixer.active == null, "unverified root rejected");
        t.error = .0001f;
        check(bind(bed,p,clip), "small residual accepted");
        bed.stopAwake();
        t.badRotation = true;
        check(!bind(bed,p,clip) && p.mixer.active == null, "invalid rotation rejected");
        t.badRotation = false;
        t.duration = Float.NaN;
        check(!bind(bed,p,clip) && p.mixer.active == null, "invalid clip rejected");
        t.duration = 2f;
        check(bind(bed,p,clip), "native restart");
        t.isPlaying = false;
        bed.checkAwake();
        check(p.mixer.active == null, "playback ended");
        check(bind(bed,p,clip), "owned before replacement");
        ++t.generation;
        t.weight = .81f;
        bed.checkAwake();
        check(p.mixer.active == t && t.weight == .81f, "reused track untouched");
        check(!bind(bed,p,clip) && p.mixer.active == t, "existing native owner untouched");
        p = new Player();
        check(bind(bed,p,clip), "bind distinct player");
        p.next.clip = new AnimationClip(2f, List.of(), "Bob_Awake", false);
        bed.stopAwake();
        check(p.mixer.active == p.next, "replacement clip untouched");
        p = new Player();
        p.next = null;
        check(!bind(bed,p,clip), "unavailable native layer");
    }

    public static void main(String[] args) {
        support();
        nativeRest();
        transfer(-1f,.50f,.18f);
        transfer(-1.20f,.30f,.10f);
        transfer(-.80f,.70f,.50f);
        invalid(-1.21f,-.5f,.18f);
        invalid(-.79f,-.5f,.18f);
        invalid(-1f,-.71f,.18f);
        invalid(-1f,-.29f,.18f);
        invalid(-1f,-.5f,.09f);
        invalid(-1f,-.5f,.51f);
        invalid(Float.NaN,-.5f,.18f);
        invalid(-1f,Float.NEGATIVE_INFINITY,.18f);
        invalid(-1f,-.5f,Float.NaN);
        SCBedRest bed = new SCBedRest(-1f,-.5f,.18f);
        check(!bed.sample(null,0f), "no detached sampling");
        for (float f : new float[]{-.01f, 1.01f, Float.NaN}) {
            try {
                bed.frame(f);
                throw new AssertionError("accepted invalid time");
            } catch (IllegalArgumentException expected) {
                ++checks;
            }
        }
        System.out.println("BED_REST_PASS checks=" + checks);
    }
}
