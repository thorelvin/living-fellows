// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import zombie.characters.BodyDamage.BodyPart;
import zombie.characters.BodyDamage.BodyPartType;
import zombie.core.skinnedmodel.animation.AnimationPlayer;
import zombie.iso.IsoGridSquare;
import zombie.pathfind.PolygonalMap2;

/** Per-patient rest pose. This owns one overlay and never owns a native reaction. */
final class SCRescueRest {
    // Prefer an open view of the patient. Stable ordering avoids a turn on load.
    private static final float D = .70710678f;
    private static final float[][] FACINGS = {
        {1, 0}, {0, 1}, {D, D}, {D, -D}, {-D, D}, {-1, 0}, {0, -1}, {-D, -D}
    };

    final boolean right;
    private final SCNativeCompanion actor;
    private SCCarryRig neutral, rig;
    private float fromAngle;
    private int facing;
    private float x, y, z;
    private long started, tryAt;
    private int failedPoses;
    private boolean restored;
    private SCTreadRest tread;

    private SCBedFrame bed;
    private boolean bedTried, finishingBedExit;
    private float exitFraction;
    private long lastExit;

    boolean bind(zombie.iso.IsoObject foot) {
        if (bedTried || rig != null || neutral != null || tread != null || post != null) return false;
        bedTried = true;
        SCBedFrame candidate = SCBedFrame.at(actor, foot);
        if (candidate == null || !chooseFacing(actor.getCurrentSquare(),actor.getX(),actor.getY(),actor.getZ()))
            return false;
        bed = candidate;
        restored = true;
        return true;
    }

    boolean bound() { return bed != null && !finishingBedExit; }

    // Keep both overlays above the patient through a lift or a cancelled
    // lift. Only the last part of the transfer lowers the patient.
    float bedLabelRise() {
        return bed != null && rig != null ? bed.pose.labelRise(exitFraction) : 0f;
    }

    boolean bedReady() {
        return bed != null && bed.intact(actor) && steady() && rig.anim == actor.getAnimationPlayer()
            && fits(actor.getCurrentSquare(), FACINGS[facing][0], FACINGS[facing][1]);
    }

    // Pose only. The link owns admission, cancellation, the clock and both actors.
    boolean leaveBed(float fraction) {
        if (!bedReady()) return false;
        if (exitFraction == 0f) {
            SCCarryRig next = bed.pose.beginExit(rig);
            if (next == null) return false;
            rig = next;
        }
        if (!bed.pose.sample(rig, fraction)) return false;
        float[] d = FACINGS[facing];
        float south = 1.57079633f;
        float delta = (float)Math.atan2(d[1], d[0]) - south;
        float angle = south + (float)Math.atan2(Math.sin(delta), Math.cos(delta)) * bed.pose.turn(fraction);
        actor.setForwardDirection((float)Math.cos(angle), (float)Math.sin(angle));
        rig.anim.setTargetAngle(angle);
        rig.anim.setAngle(angle);
        exitFraction = fraction;
        if (fraction >= 1f) {
            bed = null;
            finishingBedExit = false;
        }
        return true;
    }

    // A cancelled lift releases the helper immediately. Finish lowering the
    // patient onto their own checked post without moving either collider.
    void finishBedExit() {
        if (bed == null) return;
        finishingBedExit = true;
        lastExit = System.nanoTime();
    }

    private void abandonBed() {
        if (bed == null) return;
        bed.pose.stopAwake();
        finishingBedExit = false;
        bed = null;
        restored = true;
        failedPoses = 0;
        tryAt = 0;
        stop();
    }

    private SCTreadDrop drop;
    SCRescueGround.Post post;

    void interrupted(SCCarryRig prior) {
        SCTreadRest mark = SCTreadRest.at(actor);
        if (mark == null) return;
        SCTreadDrop next = null;
        try {
            if (prior != null && prior.held() && prior.anim == actor.getAnimationPlayer()
                    && !actor.isDead() && !actor.isKnockedDown() && !prior.anim.isRagdolling()) {
                next = new SCTreadDrop(prior.anim, mark.facing);
            }
        } catch (RuntimeException | LinkageError ignored) {
            // The movement veto and the final seated pose do not need a lead-in.
        }
        stop();
        tread = mark;
        drop = next;
        restored = true;
        tryAt = 0L;
        failedPoses = 0;
    }

    boolean onTread() { return tread != null; }
    boolean canRegrip(zombie.characters.IsoPlayer helper) {
        return tread != null && tread.aligned(actor, helper);
    }
    void leaveTread() { tread = null; restored = false; }

    SCRescueRest(SCNativeCompanion actor, boolean right) {
        this.actor = actor;
        this.right = right;
    }

    BodyPart leg() {
        return actor.getBodyDamage().getBodyPart(right ? BodyPartType.LowerLeg_R : BodyPartType.LowerLeg_L);
    }

    private boolean floor(IsoGridSquare from, float px, float py) {
        IsoGridSquare tile = from.getCell().getGridSquare((int)Math.floor(px), (int)Math.floor(py), from.getZ());
        if (tile == null || tile.getChunk() == null || tile.HasStairs() || !tile.TreatAsSolidFloor()
                || tile.isSolid() || tile.isSolidTrans() || tile.hasSlopedSurface() || tile.haveFire()
                || tile.getBrokenGlass() != null || tile.getVehicleContainer() != null
                || tile.isVehicleIntersecting() || !tile.getStaticMovingObjects().isEmpty()) return false;
        if (from != tile && (from.isBlockedTo(tile) || tile.isBlockedTo(from))) return false;
        for (var other : tile.getMovingObjects()) {
            if (other == actor || !other.isCollidable()) continue;
            float dx = px - other.getX(), dy = py - other.getY();
            if (dx * dx + dy * dy < .16f) return false;
        }
        return true;
    }

    private boolean fits(IsoGridSquare here, float dx, float dy) {
        if (here == null || Math.abs(z - here.getZ()) > .01f || !floor(here, x, y)) return false;
        // Test both edges of the seated silhouette, including the heel and bracing palm.
        for (int edge = -1; edge <= 1; edge++) {
            float cx = x - edge * .165f * dy, cy = y + edge * .165f * dx;
            float heelX = cx + dx * .80f, heelY = cy + dy * .80f;
            float backX = cx - dx * .43f, backY = cy - dy * .43f;
            if (!floor(here, heelX, heelY) || !floor(here, backX, backY)
                    || PolygonalMap2.instance.lineClearCollide(backX, backY, heelX, heelY,
                            here.getZ(), actor, false, true)) return false;
        }
        return true;
    }

    private boolean chooseFacing(IsoGridSquare square, float px, float py, float pz) {
        x = px;
        y = py;
        z = pz;
        for (int i = 0; i < FACINGS.length; i++) {
            float[] d = FACINGS[i];
            if (fits(square, d[0], d[1])) {
                facing = i;
                return true;
            }
        }
        return false;
    }

    private void face(AnimationPlayer anim, float fraction) {
        float[] d = FACINGS[facing];
        float angle = (float)Math.atan2(d[1], d[0]);
        if (fraction < 1f) {
            float diff = angle - fromAngle;
            angle = fromAngle + (float)Math.atan2(Math.sin(diff), Math.cos(diff)) * fraction;
        }
        actor.setForwardDirection((float)Math.cos(angle), (float)Math.sin(angle));
        anim.setTargetAngle(angle);
        anim.setAngle(angle);
    }

    SCCarryRig forSupport() {
        if (neutral == null || neutral.anim != actor.getAnimationPlayer())
            throw new IllegalStateException("lost patient skeleton");
        return new SCCarryRig(neutral);
    }

    // Late check using the same seated silhouette as an actual set-down. Only
    // this scratch pose is oriented here. The actor's injury selects the leg later.
    static boolean canRestore(SCNativeCompanion actor, IsoGridSquare tile,
            float startX, float startY, float px, float py, float pz) {
        if (tile == null || tile.getZ() != pz || tile.getChunk() == null || tile.getCell() == null
                || tile.getX() != Math.floor(startX) || tile.getY() != Math.floor(startY)
                || tile.getX() != Math.floor(px) || tile.getY() != Math.floor(py)
                || tile.getCell().getGridSquare(tile.getX(), tile.getY(), tile.getZ()) != tile
                || !tile.isSafeToSpawn()) return false;
        int level = tile.getZ();
        PolygonalMap2 map = PolygonalMap2.instance;
        return map.canStandAt(startX, startY, level, actor, false, true)
                && map.canStandAt(px, py, level, actor, false, true)
                && !map.lineClearCollide(startX, startY, px, py, level, actor, false, true)
                && new SCRescueRest(actor, false).chooseFacing(tile, px, py, pz);
    }

    boolean canSettle(SCRescueGround.Point point) {
        return point != null && chooseFacing(point.square, point.x, point.y, point.z);
    }

    // Never lower through the stock idle stance. The grip and the chosen
    // seated pose share one bounded fade while the knees and hips descend.
    boolean settle(SCCarryRig outgoing, float u) {
        if (neutral == null || actor.getAnimationPlayer() != neutral.anim) return false;
        if (rig == null) {
            if (!chooseFacing(actor.getCurrentSquare(), actor.getX(), actor.getY(), actor.getZ())) return false;
            fromAngle = neutral.anim.getRenderedAngle() - 1.57079633f;
            rig = SCRestPose.start(actor, right, neutral, outgoing);
        }
        if (!rig.held()) return false;
        float weight = u * u * (3f - 2f * u);
        face(rig.anim, weight);
        rig.track.setBlendWeight(Math.max(.002f, weight));
        started = System.nanoTime() - (long)(u * 950_000_000L);
        return true;
    }

    void alreadyDown() {
        restored = true;
    }

    void unweight(float weight) {
        if (rig != null && rig.held()) rig.track.setBlendWeight(Math.max(.002f, weight));
    }

    boolean seated() { return !finishingBedExit && steady(); }

    private boolean steady() {
        return drop == null && rig != null && rig.held() && rig.track.getBlendWeight() >= .99f;
    }

    void stop() {
        if (bed != null) bed.pose.stopAwake();
        if (finishingBedExit) {
            bed = null;
            finishingBedExit = false;
            restored = true;
        }
        drop = null;
        SCCarryRig previous = rig;
        rig = null;
        if (previous != null) previous.stop();
    }

    void update() {
        long now = System.nanoTime();
        if (rig == null && (now < tryAt || failedPoses >= 3)) return;
        try {
            if (actor.isDead() || actor.isAsleep() || actor.getVehicle() != null
                    || actor.isMoving() || !actor.isCollidable() || actor.isKnockedDown()
                    || !SCNativeCompanion.OWNER_NONE.equals(actor.getCompanionMovementOwner())
                    || !actor.hasAnimationPlayer() || !actor.getAnimationPlayer().isReady()
                    || actor.getAnimationPlayer().isRagdolling()) {
                stop();
                tryAt = now + 150_000_000L;
                return;
            }
            if (finishingBedExit) {
                float dt = Math.min(.06f, Math.max(0f, (now - lastExit) * 1e-9f));
                lastExit = now;
                if (!leaveBed(Math.min(1f, exitFraction + dt / 1.65f))) abandonBed();
                return;
            }
            if (bed != null && !bed.intact(actor)) abandonBed();
            if (tread != null && !tread.refresh(actor)) {
                stop();
                if (actor.getCurrentSquare() != null && !actor.getCurrentSquare().HasStairs()) leaveTread();
                tryAt = now + 150_000_000L;
                return;
            }
            AnimationPlayer anim = actor.getAnimationPlayer();
            if (rig != null && (rig.anim != anim || !rig.held()
                    || Math.abs(actor.getX() - x) > .02f || Math.abs(actor.getY() - y) > .02f
                    || Math.abs(actor.getZ() - z) > .01f)) stop();
            if (rig == null) {
                if (tread != null) {
                    x=tread.x; y=tread.y; z=tread.z;
                    facing=tread.facing;
                } else if (!chooseFacing(actor.getCurrentSquare(), actor.getX(), actor.getY(), actor.getZ())) {
                    tryAt = now + 750_000_000L;
                    return;
                }
                fromAngle = anim.getRenderedAngle() - 1.57079633f;
                if (neutral == null || neutral.anim != anim) neutral = new SCCarryRig(anim);
                if (drop != null && !drop.fresh(anim,now)) drop = null;
                if (drop != null) fromAngle = drop.initialYaw;
                rig = SCRestPose.start(actor, right, neutral, null, tread, drop, bed == null ? null : bed.pose);
                if (bed != null) bed.pose.startAwake(anim, right);
                started = restored ? now - 950_000_000L : now;
                restored = false;
                failedPoses = 0;
            }
            if (bed != null) {
                if (!bed.pose.sample(rig, 0f)) { abandonBed(); return; }
                actor.setForwardDirection(0f, 1f);
                anim.setTargetAngle(1.57079633f);
                anim.setAngle(1.57079633f);
                rig.track.setBlendWeight(1f);
                return;
            }
            if (drop != null) {
                face(anim, drop.sample(rig));
                if (drop.finished()) drop = null;
                return;
            }
            float u = Math.min(1f, (now - started) / 950_000_000f);
            float weight = u * u * (3f - 2f * u);
            face(anim, weight);
            rig.track.setBlendWeight(Math.max(.002f, weight));
        } catch (RuntimeException | LinkageError failure) {
            if (bed != null) { abandonBed(); return; }
            // Leave the movement veto in place even if this model cannot take the pose.
            tryAt = now + 500_000_000L;
            failedPoses++;
            stop();
        }
    }
}
