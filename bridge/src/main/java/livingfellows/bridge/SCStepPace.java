// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import java.util.ArrayList;
import java.util.List;
import zombie.MainThread;
import zombie.characters.IsoPlayer;
import zombie.core.skinnedmodel.advancedanimation.AdvancedAnimator;
import zombie.core.skinnedmodel.advancedanimation.AnimLayer;
import zombie.core.skinnedmodel.advancedanimation.LiveAnimNode;
import zombie.core.skinnedmodel.animation.AnimationPlayer;
import zombie.core.skinnedmodel.animation.AnimationTrack;

/** Modulates only the helper's current walk tracks. Keep the engine's gait,
 * blend and ground travel synchronized. Restore only tracks that we still own. */
final class SCStepPace {
    private final IsoPlayer helper;
    private final AnimationPlayer player;
    private final AdvancedAnimator animator;
    private final AnimLayer root;
    private float scale;
    private final ArrayList<Claim> held = new ArrayList<>();
    private int calls, conflicts;
    private boolean stopped;
    private String problem = "none";

    private static final class Claim {
        final LiveAnimNode node;
        final AnimationTrack track;
        final int nodeId, trackId;
        final Object clip;
        final float base;
        float paced;
        int seen;
        Claim(LiveAnimNode n, AnimationTrack t, float scale) {
            node = n;
            track = t;
            nodeId = n.getId();
            trackId = t.getId();
            clip = t.getClip();
            base = t.getSpeedDelta();
            paced = base * scale;
        }
        boolean sameTrack() {
            return track.getId() == trackId && track.hasClip() && track.getClip() == clip;
        }
    }

    private static void mainThread() {
        if (Thread.currentThread() != MainThread.mainThread) throw new IllegalStateException("pace_thread");
    }
    SCStepPace(IsoPlayer helper, float scale) {
        mainThread();
        if (helper == null || helper != IsoPlayer.players[0]
                || !helper.hasAnimationPlayer() || !(scale > 0f && scale <= 1f))
            throw new IllegalStateException("pace_precondition");
        this.helper = helper;
        this.scale = scale;
        player = helper.getAnimationPlayer();
        animator = helper.getAdvancedAnimator();
        root = animator == null ? null : animator.getRootLayer();
        if (!bound() || helper.isDead() || helper.isAsleep() || player.isRagdolling())
            throw new IllegalStateException("pace_binding");
    }
    private boolean bound() {
        return player != null && root != null && helper == IsoPlayer.players[0]
                && helper.hasAnimationPlayer() && helper.getAnimationPlayer() == player
                && player.getIsoGameCharacter() == helper && helper.getAdvancedAnimator() == animator
                && animator.getRootLayer() == root && player.getMultiTrack() != null;
    }
    private static boolean walkClip(String s) {
        return "Bob_Walk".equals(s) || "Bob_WalkSlow".equals(s)
            || "Bob_WalkLightLimpL".equals(s) || "Bob_WalkLightLimpR".equals(s)
            || "Bob_WalkHeavyLimpL".equals(s) || "Bob_WalkHeavyLimpR".equals(s);
    }
    private static boolean present(List<?> list, Object wanted) {
        for (int i = 0; i < list.size(); i++) if (list.get(i) == wanted) return true;
        return false;
    }
    private boolean stillOwned(Claim c) {
        if (!present(root.getLiveAnimNodes(), c.node) || c.node.getId() != c.nodeId
                || c.node.getSourceNode() == null || !"defaultWalk".equalsIgnoreCase(c.node.getName())
                || c.node.getLayerIdx() != 0 || c.track.getLayerIdx() != 0) return false;
        for (int i = 0; i < c.node.getMainAnimationTracksCount(); i++)
            if (c.node.getMainAnimationTrackAt(i) == c.track) return true;
        return false;
    }
    private void conflict(String why) {
        if (conflicts++ == 0) problem = why;
    }
    private void release(Claim c, List<AnimationTrack> live) {
        // Never write into a discarded, recycled or reassigned track.
        if (!present(live, c.track) || !c.sameTrack()) return;
        if (!stillOwned(c)) { conflict("owner_changed"); return; }
        float speed = c.track.getSpeedDelta();
        if (speed == c.paced) c.track.setSpeedDelta(c.base);
        else if (speed != c.base) { conflict("foreign_speed"); return; }
        if (c.track.getSpeedDelta() != c.base) conflict("restore_failed");
    }
    private void pace(LiveAnimNode node, AnimationTrack t) {
        Claim c = null;
        for (int i = 0; i < held.size(); i++) {
            Claim old = held.get(i);
            if (old.track != t) continue;
            if (!old.sameTrack()) { held.remove(i); break; }
            if (old.node != node || old.nodeId != node.getId()) { conflict("reassigned"); return; }
            c = old;
            break;
        }
        if (c == null) {
            c = new Claim(node, t, scale);
            if (!(c.paced > 0f) || !Float.isFinite(c.paced)) { conflict("invalid_speed"); return; }

            held.add(c);
        }
        float speed = t.getSpeedDelta();
        if (speed != c.paced && speed != c.base) { conflict("foreign_speed"); return; }

        c.paced=c.base*scale;
        if (speed != c.paced) {
            t.setSpeedDelta(c.paced);
            if (t.getSpeedDelta() != c.paced) { conflict("speed_rejected"); return; }
        }
        c.seen = calls;
    }
    void adjust(float rate) {
        mainThread();
        if(!(rate>0f && rate<=1f))throw new IllegalStateException("bad rate");
        scale=rate;
    }
    void step() {
        mainThread();
        if (stopped) throw new IllegalStateException("pace_stopped");
        calls++;
        try {
            if (!bound() || helper.isDead() || helper.isAsleep() || player.isRagdolling())
                throw new IllegalStateException("pace_lost");
            List<AnimationTrack> live = player.getMultiTrack().getTracks();
            for (LiveAnimNode n : root.getLiveAnimNodes()) {
                if (!n.isActive() || n.getSourceNode() == null || n.getLayerIdx() != 0
                        || !"defaultWalk".equalsIgnoreCase(n.getName())) continue;
                for (int i = 0; i < n.getMainAnimationTracksCount(); i++) {
                    AnimationTrack t = n.getMainAnimationTrackAt(i);
                    if (t == null || !present(live, t) || !t.hasClip() || t.isRagdoll()
                            || t.getLayerIdx() != 0 || !walkClip(t.getName()) || t.isFinished()) continue;
                    // Include zero-weight blend siblings so changing the sync leader is safe.
                    pace(n, t);
                    if (conflicts != 0) throw new IllegalStateException("pace_" + problem);

                }
            }
            for (int i = held.size() - 1; i >= 0; i--)
                if (held.get(i).seen != calls) release(held.remove(i), live);
            if (conflicts != 0) throw new IllegalStateException("pace_" + problem);
        } catch (RuntimeException | LinkageError ex) {
            stop();
            throw ex;
        }
    }
    boolean stop() {
        mainThread();
        if (stopped) return conflicts == 0;
        try {
            if (!bound()) conflict("binding_lost");
            else {
                List<AnimationTrack> live = player.getMultiTrack().getTracks();
                for (Claim c : held) {
                    try { release(c, live); }
                    catch (RuntimeException | LinkageError ex) { conflict("release_error"); }
                }
            }
        } catch (RuntimeException | LinkageError ex) { conflict("stop_error"); }
        finally {
            held.clear();
            stopped = true;
        }
        return conflicts == 0;
    }
}
