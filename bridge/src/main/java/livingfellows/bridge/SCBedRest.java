// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import org.lwjgl.util.vector.Quaternion;
import org.joml.Quaternionf;
import org.joml.Vector3f;
import java.util.List;
import zombie.core.skinnedmodel.ModelManager;
import zombie.core.skinnedmodel.advancedanimation.AnimBoneWeight;
import zombie.core.skinnedmodel.animation.AnimationClip;
import zombie.core.skinnedmodel.animation.AnimationPlayer;
import zombie.core.skinnedmodel.animation.AnimationTrack;

import static livingfellows.bridge.SCCarryRig.from;
import static livingfellows.bridge.SCCarryRig.v;

/**
 * Awake on the near lane of a south-facing bed. The caller owns the surface,
 * the aisle post and the rescue clock. Only the skeleton moves here.
 */
final class SCBedRest {
    static final int LAST = 24;
    private final float lane, centre, top, labelRise;
    // Joint centres above the support plane, in the same tile units as the
    // neutral skeleton. The lumbar curve stays within the depth of the torso.
    static final float SPINE = .115f, BACK = .109f, NECK = .092f, HEAD = .103f;
    static final float SHOULDER = .088f, ELBOW = .058f, PALM = .046f, WAIST = .200f;
    private SCCarryRig playing;
    private AnimationPlayer owner;
    private AnimationClip clip;
    private AnimationTrack awake;
    private int trackId;

    // Measured from the floor post. At a south heading, +X is east, +Z north.
    SCBedRest(float laneDX, float centreDY, float surfaceZ) {
        if (!(laneDX >= -1.20f && laneDX <= -.80f && centreDY >= -.70f && centreDY <= -.30f
                && surfaceZ >= .10f && surfaceZ <= .50f))
            throw new IllegalArgumentException("unsupported mattress geometry");
        lane = laneDX;
        centre = -centreDY;
        top = surfaceZ * (float)Math.sqrt(6.0);
        // The bed surface is measured in world levels. A level spans sqrt(6)
        // rig tiles. Keep the existing label clearance through the sit-up.
        labelRise = Math.max(0f, 192f * surfaceZ - 6f);
    }

    private static float mix(float a, float b, float t) {
        return a + (b - a) * t;
    }

    private static float ease(float t) {
        t = Math.max(0f, Math.min(1f, t));
        return t*t*(3f - 2f*t);
    }

    // The whole silhouette is over the aisle before either lowering or turning.
    float turn(float fraction) {
        return ease((fraction * LAST - 16f) / 8f);
    }

    float labelRise(float fraction) {
        return labelRise * (1f - turn(fraction));
    }

    record Frame(float x, float y, float z, float rise, float arc) {
        float knee(boolean hurt) {
            return y - .107f + mix(hurt ? .154f : .224f, hurt ? .141f : .326f, rise) + .046f*arc;
        }

        float ankle(boolean hurt) {
            return y - .107f + mix(.082f, hurt ? .080f : .097f, rise) + .060f*arc;
        }

        float toe(boolean hurt) {
            return y - .107f + mix(.174f, hurt ? .163f : .009f, rise) + .060f*arc;
        }
    }

    Frame frame(float fraction) {
        if (!(fraction >= 0f && fraction <= 1f)) throw new IllegalArgumentException("bed progress");
        float tick = LAST * fraction;
        float rise = ease(tick / 13f);
        float across = ease((tick - 4f) / 12f);
        float arc = 4f * across * (1f - across);
        // Sit up along the mattress, clear the footboard, then lower over the post.
        float z = mix(centre + .120f - .20f*across, .066f, ease((tick - 11f) / 5f));
        float y = .107f + top * (1f - turn(fraction)) + .015f*(1f-rise) + .035f*arc;
        return new Frame(lane*(1f-across), y, z, rise, arc);
    }

    private static void place(SCCarryRig r, Frame f) {
        int root = r.joint("Bip01"), parent = r.parent[root];
        if (parent < 0) throw new IllegalStateException("bed model parent");
        r.local[root].set(f.x, f.y, f.z).sub(r.pos[parent]).rotate(new Quaternionf(r.dir[parent]).conjugate());
        r.propagate(root);
    }

    private static void leg(SCCarryRig r, Frame f, String s, int sign, boolean hurt) {
        // Solve the knee and heel heights independently at the live segment lengths.
        // Keep the injured knee just unlocked and both feet up until clear.
        SCRestPose.forward(r, s+"Thigh", s+"Calf", sign*.050f, f.knee(hurt));
        SCRestPose.forward(r, s+"Calf", s+"Foot", sign*(hurt ? .021f : .009f), f.ankle(hurt));
        SCRestPose.forward(r, s+"Foot", s+"Toe0", sign*(hurt ? .034f : .011f), f.toe(hurt));
    }

    private static void reach(SCCarryRig r, String s, Vector3f wrist, Vector3f pole) {
        Vector3f p = r.at(s+"UpperArm"), elbow = r.at(s+"Forearm");
        float span = p.distance(elbow) + elbow.distance(r.at(s+"Hand")) - .008f;
        if (p.distance(wrist) > span) wrist = from(p,wrist).normalize(span).add(p);
        r.elbow(s, wrist, pole);
    }

    static float span(float lengthSquared, float a, float b) {
        float remaining = lengthSquared - a*a - b*b;
        if (!(remaining > .001f)) throw new IllegalStateException("unsupported bed proportions");
        return (float)Math.sqrt(remaining);
    }

    // Preserve each live bone length. The next joint runs north towards the
    // headboard, at a specified height above the actual mattress.
    private void north(SCCarryRig r, String parent, String child, float dx, float height) {
        Vector3f start = r.at(parent);
        float dy = top + height - start.y;
        float dz = span(start.distanceSquared(r.at(child)), dx, dy);
        r.aim(parent, child, v(dx,dy,dz));
    }

    private void arm(SCCarryRig r, String s, int sign, boolean brace) {
        String collar = s+"Clavicle", upper = s+"UpperArm", elbow = s+"Forearm", hand = s+"Hand";
        Vector3f start = r.at(collar);
        float dy = top + SHOULDER - start.y, dz = -.021f;
        float dx = span(start.distanceSquared(r.at(upper)), dy, dz);
        r.aim(collar, upper, v(sign*dx,dy,dz));

        // Both elbows rest outside the ribs. Leave one hand beside the hip
        // to push off. The other forearm crosses the abdomen.
        SCRestPose.forward(r, upper, elbow, sign*.085f, top + ELBOW);
        SCRestPose.forward(r, elbow, hand, -sign*(brace ? .034f : .128f), top + (brace ? PALM : WAIST));
        r.aim(hand, s+"Finger1", brace ? v(-sign*.010f,-.012f,-.108f) : v(-sign*.108f,0f,-.043f));
    }

    private void recline(SCCarryRig r, Frame f, boolean right) {
        place(r, f);
        north(r, "Pelvis", "Spine", 0f, SPINE);
        north(r, "Spine", "Spine1", 0f, BACK);
        north(r, "Spine1", "Neck", 0f, NECK);
        north(r, "Neck", "Head", .004f, HEAD);
        // Leave space for the skull and hair beyond the head joint.
        if (!(r.at("Head").z < centre + .70f))
            throw new IllegalStateException("bed headboard clearance");
        for (int sign = -1; sign <= 1; sign += 2) {
            String s = sign < 0 ? "R_" : "L_";
            boolean hurt = (sign < 0) == right;
            leg(r, f, s, sign, hurt);
            arm(r, s, sign, hurt);
        }
    }

    private static Vector3f relative(SCCarryRig r, String name) {
        return r.at(name).sub(r.pos[r.joint("Bip01")]);
    }

    // Start at the patient's current joint heights, including a bent knee,
    // and ease both feet over the edge before lowering onto the floor.
    private static void forward(SCCarryRig r, SCCarryRig bed, SCCarryRig floor,
                                Frame f, String parent, String child, float lift) {
        float dx = mix(bed.at(child).x - bed.at(parent).x, floor.at(child).x - floor.at(parent).x, f.rise);
        float dy = mix(relative(bed,child).y, relative(floor,child).y, f.rise);
        SCRestPose.forward(r,parent,child,dx,f.y + dy + lift*f.arc);
    }

    private static SCCarryRig slide(SCCarryRig bed, SCCarryRig floor, Frame f) {
        SCCarryRig r = SCGripArc.between(bed, floor, f.rise);
        place(r, f);
        if (f.rise == 1f && f.arc == 0f) return r;
        for (int sign = -1; sign <= 1; sign += 2) {
            String s = sign < 0 ? "R_" : "L_";
            forward(r,bed,floor,f,s+"Thigh",s+"Calf",.046f);
            forward(r,bed,floor,f,s+"Calf",s+"Foot",.060f);
            forward(r,bed,floor,f,s+"Foot",s+"Toe0",.060f);
            // Guide the elbow around the ribs instead of blending through the torso.
            String hand = s+"Hand", arm = s+"Forearm";
            Vector3f wrist = relative(bed,hand).lerp(relative(floor,hand),f.rise).add(f.x,f.y,f.z);
            Vector3f pole = relative(bed,arm).lerp(relative(floor,arm),f.rise)
                .add(f.x + sign*.062f*f.arc, f.y, f.z).sub(r.at(s+"UpperArm"));
            reach(r,s,wrist,pole);
        }
        return r;
    }

    // OnBedAwake uses Bob_Awake. The native layer owns the seated posture.
    // Move only this track's root to our measured anchor. Keep the game clip intact.
    void startAwake(AnimationPlayer anim, boolean rightLeg) {
        try {
            if (playing == null || playing.anim != anim || !playing.held()) return;
            int root = playing.joint("Bip01"), parent = playing.parent[root];
            Frame f = frame(0f);
            Vector3f target = v(f.x,f.y,f.z).sub(playing.pos[parent])
                .rotate(new Quaternionf(playing.dir[parent]).conjugate()).mul(1f/1.5f);
            if (bindAwake(anim, ModelManager.instance.getAnimationClip("Bob_Awake"), root, target)
                    && !supportLeg(awake, rightLeg)) stopAwake();
        } catch (RuntimeException | LinkageError unavailable) {
            stopAwake();
        }
    }

    // Keep the stock brace and breathing. Align the injured leg with the mattress
    // using a per-track correction only. The borrowed clip remains unmodified.
    private boolean supportLeg(AnimationTrack track, boolean rightLeg) {
        String side = rightLeg ? "R_" : "L_";
        SCCarryRig view = new SCCarryRig(playing);
        var pos = new org.lwjgl.util.vector.Vector3f();
        var rotation = new Quaternion();
        var scale = new org.lwjgl.util.vector.Vector3f();
        int root = view.joint("Bip01");
        // Read only the selected chain, including the adjusted hip, in live units.
        for (int i = view.joint("Bip01_" + side + "Toe0"); ; i = view.parent[i]) {
            if (i < root) return false;
            track.get(i, pos, rotation, scale);
            Quaternionf q = new Quaternionf(rotation.x, rotation.y, rotation.z, rotation.w).normalize();
            Vector3f p = v(pos.x, pos.y, pos.z).mul(1.5f);
            if (!q.isFinite() || !p.isFinite()) return false;
            view.rel[i].set(q);
            view.local[i].set(p);
            if (i == root) break;
        }
        view.propagate(root);
        int[] chain = {view.joint("Bip01_" + side + "Thigh"),
            view.joint("Bip01_" + side + "Calf"), view.joint("Bip01_" + side + "Foot")};
        Quaternionf[] old = {new Quaternionf(view.rel[chain[0]]),
            new Quaternionf(view.rel[chain[1]]),new Quaternionf(view.rel[chain[2]])};
        leg(view, frame(0f), side, rightLeg ? -1 : 1, true);
        for (int j = 0; j < chain.length; ++j) {
            int i = chain[j];
            Quaternionf next = view.rel[i];
            Quaternionf dq = old[j].conjugate().mul(next).normalize();
            if (!dq.isFinite()) return false;
            track.setBonePoseAdjustment(i, new org.lwjgl.util.vector.Vector3f(),
                new Quaternion(dq.x, dq.y, dq.z, dq.w),
                new org.lwjgl.util.vector.Vector3f(1f, 1f, 1f));
            track.get(i, pos, rotation, scale);
            float dot = rotation.x*next.x + rotation.y*next.y + rotation.z*next.z + rotation.w*next.w;
            if (!(Math.abs(Math.abs(dot)-1f) < .001f)) return false;
        }
        return true;
    }

    private boolean ownsAwake() {
        return awake != null && awake.getId() == trackId && awake.getClip() == clip
            && owner.getMultiTrack() != null && owner.getMultiTrack().getIndexOfTrack(awake) >= 0;
    }

    void stopAwake() {
        if (awake == null) return;
        try {
            if (ownsAwake()) owner.getMultiTrack().removeTrack(awake);
        } finally {
            owner = null;
            clip = null;
            awake = null;
        }
    }

    private boolean weight(String name, float expected) {
        int bone = owner.getSkinningBoneIndex(name, -1);
        return bone >= 0 && awake.getBoneWeight(bone) == expected;
    }

    private boolean playingAwake() {
        return ownsAwake() && awake.isPlaying && awake.priority == 31
            && awake.getSpeedDelta() == 1f && !awake.getUseDeferredMovement()
            && !awake.getUseDeferredRotation();
    }

    private static boolean positionAwake(AnimationTrack track, int root, Vector3f target) {
        var p = new org.lwjgl.util.vector.Vector3f();
        var q = new Quaternion();
        var scale = new org.lwjgl.util.vector.Vector3f();
        track.UpdateKeyframes(0f);
        track.get(root,p,q,scale);
        if (!(Math.abs(q.x*q.x+q.y*q.y+q.z*q.z+q.w*q.w-1f) < .002f)) return false;
        Vector3f delta = new Vector3f(target).sub(v(p.x,p.y,p.z))
            .rotate(new Quaternionf(q.x,q.y,q.z,q.w).normalize().conjugate());
        if (!Float.isFinite(delta.x + delta.y + delta.z)) return false;
        track.setBonePoseAdjustment(root, SCCarryRig.nativeV(delta,1f), new Quaternion(0,0,0,1),
            new org.lwjgl.util.vector.Vector3f(1,1,1));
        track.get(root,p,q,scale);
        float dx = p.x-target.x, dy = p.y-target.y, dz = p.z-target.z;
        return dx*dx + dy*dy + dz*dz < .000001f;
    }

    boolean bindAwake(AnimationPlayer anim, AnimationClip source, int root, Vector3f target) {
        if (awake != null || anim == null || source == null || anim.getMultiTrack() == null) return false;
        for (AnimationTrack t : anim.getMultiTrack().getTracks())
            if (t.getClip() == source) return false;
        AnimationTrack track = anim.startClip(source, true, 1f);
        if (track == null) return false;
        owner = anim;
        trackId = track.getId();
        awake = track;
        clip = source;
        boolean valid = false;
        try {
            if (!ownsAwake() || !"Bob_Awake".equalsIgnoreCase(track.getName())
                    || !(track.getDuration() > 0f && Float.isFinite(track.getDuration()))) return false;
            track.priority = 31;
            track.setSpeedDelta(1f);
            track.setUseDeferredMovement(false);
            track.setUseDeferredRotation(false);
            AnimBoneWeight body = new AnimBoneWeight("Bip01", 1f);
            body.includeDescendants = true;
            track.setBoneWeights(List.of(body));
            track.initBoneWeights(anim.getSkinningData());
            if (!playingAwake() || !weight("Dummy01",0f) || !weight("Bip01",1f)
                    || !weight("Bip01_Pelvis",1f) || !weight("Bip01_Spine",1f)
                    || !weight("Bip01_Head",1f) || !weight("Bip01_L_Foot",1f)
                    || !weight("Bip01_R_Foot",1f)) return false;
            if (!positionAwake(track,root,target)) return false;
            track.setBlendFieldWeight(1f);
            track.setBlendWeight(1f);
            valid = track.getBlendWeight() == 1f;
            return valid;
        } finally {
            if (!valid) stopAwake();
        }
    }

    void checkAwake() {
        if (awake != null && !playingAwake()) stopAwake();
    }

    private void transfer(SCCarryRig from, SCCarryRig to, String label) {
        SCCarryRig[] keys = new SCCarryRig[LAST+1];
        keys[0] = from;
        keys[LAST] = to;
        for (int i = 1; i < LAST; ++i)
            keys[i] = slide(from, to, frame(i / (float)LAST));
        to.playSequence(label, keys);
        if (!to.held()) throw new IllegalStateException("missing bed track");
        to.track.moveCurrentTimeValueTo(0f);
    }

    // The low pose remains available if the native layer is unavailable.
    // Keep the exact floor endpoint used by SCGripArc on either path.
    void play(SCCarryRig rig, boolean right, String label) {
        SCCarryRig low = new SCCarryRig(rig);
        recline(low, frame(0f), right);
        SCRestPose.compose(rig, right);
        transfer(low, rig, label);
        playing = rig;
    }

    // Capture the live, blended actor once on admission. Avoid interpolating
    // through a lying posture on the way from sitting to sitting.
    SCCarryRig beginExit(SCCarryRig current) {
        checkAwake();
        if (awake == null) return current;
        if (playing != current || current.anim != owner || !current.held()) return null;
        SCCarryRig actor = new SCCarryRig(owner);
        Frame f = frame(0f);
        if (!(actor.at("Pelvis").distanceSquared(v(f.x,f.y,f.z)) < .0009f)) return null;
        SCCarryRig next = new SCCarryRig(current);
        try {
            transfer(actor, next, current.track.getName());
            if (!playingAwake() || !current.stop()) return null;
            stopAwake();
            playing = next;
            return next;
        } finally {
            if (playing != next && next.track != null) next.stop();
        }
    }

    boolean sample(SCCarryRig rig, float fraction) {
        if (rig == null || rig != playing || !(fraction >= 0f && fraction <= 1f) || !rig.held()) return false;
        rig.track.moveCurrentTimeValueTo(fraction);
        checkAwake();
        return true;
    }
}
