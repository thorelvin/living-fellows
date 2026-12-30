// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import org.joml.Quaternionf;
import org.joml.Vector3f;
import zombie.core.skinnedmodel.animation.AnimationPlayer;

import static livingfellows.bridge.SCCarryRig.from;
import static livingfellows.bridge.SCCarryRig.v;

/** A detached patient's transition into a brace. A single pose, taken
 * before the old clip is removed. No link, other actor or old track. */
final class SCTreadDrop {
    private static final int LAST = 16;
    final float initialYaw;
    private final boolean turn;
    private SCCarryRig start;
    private long last;
    private float phase;

    SCTreadDrop(AnimationPlayer player, int facing) {
        initialYaw = player.getRenderedAngle() - 1.57079633f;
        float delta = initialYaw - facing * 1.57079633f;
        if (!Float.isFinite(delta)) throw new IllegalStateException("tread heading");
        turn = Math.cos(delta) < .50;
        // Includes the actor's actual instantaneous root height, even during
        // the blend of a subsequently interrupted second lift.
        start = new SCCarryRig(player);
        last = System.nanoTime();
    }

    boolean fresh(AnimationPlayer player, long now) {
        return start != null && start.anim == player && start.n == player.getNumBones()
            && now >= last && now - last <= 200_000_000L;
    }

    private static float ease(float t) {
        t = Math.max(0f, Math.min(1f, t));
        return t*t*(3f - 2f*t);
    }

    // Reconstruct each wrist around its own elbow. Preserve limb lengths
    // even if the bend of the shoulder shortens the available reach.
    private static void arm(SCCarryRig key, SCCarryRig a, SCCarryRig b,
                            String s, int sign, float t) {
        float bow = sign * 4f*t*(1f-t);
        Vector3f p = key.at(s+"UpperArm");
        Vector3f elbow = key.at(s+"Forearm");
        Vector3f pole = a.at(s+"Forearm").lerp(b.at(s+"Forearm"),t)
            .add(.122f*bow,0f,0f).sub(p);
        Vector3f wrist = a.at(s+"Hand").lerp(b.at(s+"Hand"),t)
            .add(.100f*bow,.016f*Math.abs(bow),0f);
        float u = p.distance(elbow), v = elbow.distance(key.at(s+"Hand"));
        float d = p.distance(wrist);
        if (!(d > .001f)) throw new IllegalStateException("tread wrist");
        float wanted = Math.min(u+v-.004f, Math.max(Math.abs(u-v)+.004f, d));
        if (wanted != d) wrist = from(p,wrist).normalize(wanted).add(p);
        key.elbow(s,wrist,pole);
    }

    private static SCCarryRig blend(SCCarryRig a, SCCarryRig b, float t) {
        SCCarryRig r = SCGripArc.between(a,b,t);
        for (int sign=-1; sign<=1; sign+=2) {
            String s = sign<0?"R_":"L_";
            arm(r,a,b,s,sign,t);
            String foot=s+"Foot", knee=s+"Calf", hip=s+"Thigh", toe=s+"Toe0";
            Vector3f ankle = a.at(foot).lerp(b.at(foot),t).add(0f,.038f*4f*t*(1f-t),0f);
            Vector3f pole = a.at(knee).lerp(b.at(knee),t).sub(r.at(hip));
            r.chain(hip,knee,foot,ankle,pole);
            Vector3f ray = from(a.at(foot),a.at(toe)).lerp(from(b.at(foot),b.at(toe)),t);
            if (!(ray.length() > .01f)) throw new IllegalStateException("tread toe");
            r.aim(foot,toe,ray);
        }
        return r;
    }

    // When facing uphill, move the hips over the patient's own root and
    // draw the knees in before turning to face downhill in a narrow lane.
    private static SCCarryRig tuck(SCCarryRig end, float y) {
        SCCarryRig r = new SCCarryRig(end);
        int root=r.joint("Bip01"), parent=r.parent[root];
        r.local[root].set(0f,y,0f).sub(r.pos[parent]).rotate(new Quaternionf(r.dir[parent]).conjugate());
        r.propagate(root);
        for (int sign=-1; sign<=1; sign+=2) {
            String s = sign<0?"R_":"L_";
            r.chain(s+"Thigh",s+"Calf",s+"Foot",
                v(sign*.115f,y-.456f,-.052f),v(sign*.08f,0f,-1f));
        }
        return r;
    }

    void play(SCCarryRig end, String label) {
        SCCarryRig[] k = new SCCarryRig[LAST+1];
        k[0] = start;
        k[LAST] = end;
        if (turn) {
            k[6] = tuck(end,Math.min(1.16f,Math.max(.80f,start.at("Pelvis").y*.78f)));
            k[10] = tuck(end,.72f);
            for (int i=1; i<6; i++) k[i]=blend(start,k[6],ease(i/6f));
            for (int i=7; i<10; i++) k[i]=SCGripArc.between(k[6],k[10],(i-6)/4f);
            for (int i=11; i<LAST; i++) k[i]=blend(k[10],end,ease((i-10)/6f));
        } else {
            for (int i=1; i<LAST; i++) k[i]=blend(start,end,ease(i/(float)LAST));
        }
        start = null;
        end.playSequence(label,k);
        last = System.nanoTime();
    }

    float sample(SCCarryRig rest) {
        long now=System.nanoTime();
        float dt=Math.max(0f,Math.min(.035f,(now-last)*1e-9f));
        last=now;
        phase=Math.min(1f,phase+dt/(turn?1.16f:.64f));
        rest.track.moveCurrentTimeValueTo(phase);
        return turn ? ease((phase-.32f)/.36f) : ease(phase);
    }

    boolean finished() { return phase>=1f; }
}
