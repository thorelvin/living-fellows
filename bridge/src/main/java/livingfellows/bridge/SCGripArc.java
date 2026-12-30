// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import org.joml.Quaternionf;
import org.joml.Vector3f;

import static livingfellows.bridge.SCCarryRig.GAP;
import static livingfellows.bridge.SCCarryRig.from;
import static livingfellows.bridge.SCCarryRig.v;

/**
 * One transition between the two existing poses. Positions are animation data
 * in local tile units. This class has no actor, command or movement handles.
 */
final class SCGripArc {
    private static final int LAST = 24;
    private final SCCarryRig helper, patient;
    private final SCCarryRig[] h = new SCCarryRig[LAST+1], a = new SCCarryRig[LAST+1];

    // Both wrists have met at key 6. Do not draw the partner in before then.
    static float draw(float f) { return ease((LAST*f - 6f) / 5f); }

    private static float ease(float t) {
        t = Math.max(0f, Math.min(1f, t));
        return t*t*(3f - 2f*t);
    }

    private static void hip(SCCarryRig r, float y, float z) {
        int root = r.joint("Bip01");
        int parent = r.parent[root];
        r.local[root].set(0f, y, z).sub(r.pos[parent])
            .rotate(new Quaternionf(r.dir[parent]).conjugate());
        r.propagate(root);
    }

    // Interpolate the two parent-relative rotations on the short hemisphere.
    static SCCarryRig between(SCCarryRig start, SCCarryRig end, float amount) {
        SCCarryRig r = new SCCarryRig(start);
        for (int i = 0; i < r.n; ++i) {
            r.local[i].lerp(end.local[i], amount);
            Quaternionf p = start.rel[i], q = end.rel[i];
            float b = p.x*q.x + p.y*q.y + p.z*q.z + p.w*q.w < 0f ? -amount : amount;
            float c = 1f - amount;
            r.rel[i].set(new Quaternionf(c*p.x + b*q.x, c*p.y + b*q.y,
                                         c*p.z + b*q.z, c*p.w + b*q.w)).normalize();
        }
        r.propagate(0);
        return r;
    }

    private static void plant(SCCarryRig r, SCCarryRig stand, String s, int sign) {
        String hip = s+"Thigh", knee = s+"Calf", foot = s+"Foot", toe = s+"Toe0";
        Vector3f ankle = stand.at(foot);
        // A bend towards the front and slightly outwards, with the original sole angle.
        r.chain(hip, knee, foot, ankle, v(sign*.16f, 0f, -1f));
        r.aim(foot, toe, from(ankle, stand.at(toe)));
    }

    private static void crouch(SCCarryRig h, SCCarryRig a, float gap) {
        float far = Math.max(0f, Math.min(1f, (gap - GAP) / (1.50f - GAP)));
        hip(h, .178f, .218f + far*.201f);
        h.aim("Pelvis", "Spine", v(0f, .077f, 0f));
        h.aim("Spine", "Spine1", v(0f, .155f, .036f));
        h.aim("Spine1", "Neck", v(0f, .191f, -.024f));
        h.aim("Neck", "Head", v(0f, .041f, -.027f));
        // Sit forward while reaching. Keep both heels down until the helper
        // is under the thighs. Keep the knees outside the helper's hips.
        hip(a, .107f, .066f);
        a.aim("Pelvis", "Spine", v(0f, .077f, -.014f));
        a.aim("Spine", "Spine1", v(0f, .124f - far*.081f, -.100f - far*.053f));
        a.aim("Spine1", "Neck", v(0f, .152f - far*.082f, -.120f - far*.062f));
        a.aim("Neck", "Head", v(0f, .042f, .023f));
        for (int sign : new int[]{-1,1}) {
            String s = sign < 0 ? "R_" : "L_";
            h.aim(s+"Clavicle", s+"UpperArm", v(sign*.091f, -.088f, .031f));
            a.aim(s+"Clavicle", s+"UpperArm", v(sign*.125f, -.029f, -.015f));
            a.aim(s+"Thigh", s+"Calf", v(sign*.161f, .150f, -.28f));
            ground(a, s+"Calf", s+"Foot", sign*.017f, .098f);
            ground(a, s+"Foot", s+"Toe0", sign*.012f, .012f);
        }
    }

    private static void ground(SCCarryRig r, String joint, String child, float dx, float height) {
        Vector3f p = r.at(joint);
        float dy = height - p.y;
        float z2 = p.distanceSquared(r.at(child)) - dx*dx - dy*dy;
        if (!(z2>.001f)) throw new IllegalStateException("grip leg");
        r.aim(joint, child, v(dx, dy, -(float)Math.sqrt(z2)));
    }

    private static void wrist(SCCarryRig r, String s, Vector3f goal, Vector3f pole) {
        Vector3f start = r.at(s+"UpperArm"), elbow = r.at(s+"Forearm");
        float span = start.distance(elbow) + elbow.distance(r.at(s+"Hand")) - .009f;
        Vector3f d = from(start, goal);
        if (d.length() > span) {
            if (d.length() - span > .064f) throw new IllegalStateException("grip gap " + (d.length()-span));
            goal = start.add(d.normalize(span));
        }
        r.elbow(s, goal, pole);
    }

    private static void connect(SCCarryRig h, SCCarryRig a, float gap, float exchange, float rise) {
        for (int sign : new int[]{-1,1}) {
            String s = sign < 0 ? "R_" : "L_";
            Vector3f shoulder = h.at(s+"UpperArm");
            Vector3f palm = shoulder.lerp(a.at(s+"UpperArm").add(0f, 0f, gap), .5f)
                .add(sign*.087f, -.058f, 0f);
            Vector3f support = a.at(s+"Thigh").lerp(a.at(s+"Calf"), .76f - rise*.30f)
                .add(sign*.038f, -.018f - rise*.038f, gap + .018f);
            Vector3f hook = h.at(s+"Clavicle").lerp(h.at(s+"UpperArm"), .68f)
                .add(-sign*.025f, -.039f, -gap - .137f);
            // The patient reaches over the shoulders before the helper slides
            // both hands under the thighs. Reverse this hand-off on set-down.
            Vector3f meet = new Vector3f(palm).add(-sign*.014f, .022f, -gap - .019f);
            float reach = ease(exchange*1.55f);
            float take = ease((exchange-.38f)/.62f);
            wrist(a, s, meet.lerp(hook, reach), v(sign*.18f, 1f, 0f));
            wrist(h, s, palm.lerp(support, take), v(sign*.45f, 0f, 1f));
            h.aim(s+"Hand", s+"Finger1", v(-sign*.102f, .011f, -.047f));
            a.aim(s+"Hand", s+"Finger1", v(-sign*.021f, -.113f, .017f));
        }
    }

    SCGripArc(SCCarryRig stand, SCCarryRig neutral, SCCarryRig lift, SCCarryRig supported,
            boolean right, float distance) {
        h[0] = stand;
        a[0] = new SCCarryRig(neutral);
        SCRestPose.compose(a[0], right);
        h[LAST] = lift;
        a[LAST] = supported;
        for (int i = 6; i <= 11; ++i) {
            float gap = distance + (GAP - distance)*draw(i/(float)LAST);
            h[i] = new SCCarryRig(stand);
            a[i] = new SCCarryRig(neutral);
            crouch(h[i], a[i], gap);
            connect(h[i], a[i], gap, 0f, 0f);
        }
        for (int i = 1; i < 6; ++i) {
            float t = ease(i/6f);
            h[i] = between(stand, h[6], t);
            a[i] = between(a[0], a[6], t);
            // Arc around the bracing elbow instead of sweeping the arm overhead.
            for (int sign : new int[]{-1,1}) {
                String s = sign < 0 ? "R_" : "L_";
                float out = sign*4f*t*(1f-t);
                Vector3f target = a[0].at(s+"Hand").lerp(a[6].at(s+"Hand"), t)
                    .add(out*.064f, 0f, 0f);
                Vector3f pole = a[0].at(s+"Forearm").lerp(a[6].at(s+"Forearm"), t)
                    .add(out*.082f, 0f, 0f).sub(a[i].at(s+"UpperArm"));
                wrist(a[i], s, target, pole);
            }
        }
        for (int i = 12; i < LAST; ++i) {
            float t = ease((i-14)/10f);
            h[i] = between(h[11], lift, t);
            a[i] = between(a[11], supported, t);
            connect(h[i], a[i], GAP, Math.min(1f, (i-11)/3f), t);
        }
        for (int i = 1; i < LAST; ++i) {
            for (int sign : new int[]{-1,1}) {
                String s = sign < 0 ? "R_" : "L_";
                plant(h[i], stand, s, sign);
                if (i < 6) {
                    String foot = s+"Foot", toe = s+"Toe0";
                    float from = a[0].at(foot).y;
                    ground(a[i], s+"Calf", foot, sign*.017f, from+(.098f-from)*ease(i/6f));
                    from = a[0].at(toe).y;
                    ground(a[i], foot, toe, sign*.012f, from+(.012f-from)*ease(i/6f));
                }
                if (a[i].at(s+"Foot").y<.065f || a[i].at(s+"Toe0").y<-.002f)
                    throw new IllegalStateException("lift floor " + s + i);
            }
        }
        helper = new SCCarryRig(stand);
        patient = new SCCarryRig(neutral);
    }

    boolean sample(float fraction) {
        if (helper.track == null && patient.track == null) {
            helper.playSequence("LF_Gather", h);
            patient.playSequence("LF_Receive", a);
        }
        if (!helper.held() || !patient.held()) return false;
        // Both clips have a short duplicate tail. Never wrap through frame zero.
        float t = Math.max(0f, Math.min(1f, fraction));
        helper.track.moveCurrentTimeValueTo(t);
        patient.track.moveCurrentTimeValueTo(t);
        return true;
    }

    boolean stop() {
        boolean ok = true;
        try {
            if (helper.track != null) ok = helper.stop();
        } finally {
            if (patient.track != null) ok &= patient.stop();
        }
        return ok;
    }
}
