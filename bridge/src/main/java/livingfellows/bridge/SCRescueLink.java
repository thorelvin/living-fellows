// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import zombie.characters.IsoPlayer;
import zombie.core.skinnedmodel.animation.AnimationPlayer;
import zombie.pathfind.Path;

/** A single use, game-thread grip between the local player and a living patient.
 * Neither the player input state nor the patient's medical data is changed here. */
final class SCRescueLink {
    private static final float BRACE = .525f;
    private final SCNativeCompanion patient;
    private final IsoPlayer helper;
    private final SCRescueRest rest;
    private final boolean assisted, fromTread;
    private final SCRescueGround ground;
    private final SCRescueStep steps;
    private SCCarryRig lift, rider, stand;
    private SCCarryHeight height;
    private SCGripArc arc;
    private boolean reverse;
    private float lowerGap, lowerAngle, lowerX, lowerY;
    private SCStepPace pace;
    private final float px, py, hx, hy, initialH;
    private float initialA;
    private float direction, progress, seatedAt;
    private long last;
    private boolean carrying, lowering, walking, stopped;
    // An assisted pair turns on the spot before a walk in another direction.
    private static final float TURN_RATE = 1.2f, MAX_TURN = .06f;
    private float turnLeft, turnX, turnY;
    private boolean turning;
    private float goalX, goalY;
    private SCRescueGround.Point landing;
    private String reason;

    SCRescueLink(SCNativeCompanion a, IsoPlayer h, SCRescueRest rest, boolean assisted) {
        patient = a;
        helper = h;
        this.rest = rest;
        this.assisted = assisted;
        fromTread = rest.onTread();
        ground = new SCRescueGround(h, a);
        steps = new SCRescueStep(a, ground);
        hx = h.getX();
        hy = h.getY();
        px = a.getX();
        py = a.getY();
        initialH = h.getAnimationPlayer().getRenderedAngle();
        initialA = a.getAnimationPlayer().getRenderedAngle();
        direction = assisted ? (float)Math.atan2(py - hy, px - hx)
                : (float)Math.atan2(hx - px, py - hy);
        last = System.nanoTime();
    }

    private static boolean free(IsoPlayer p) {
        return p != null && !p.isRunning() && !p.isSprinting() && !p.isAiming()
            && !p.isAttackStarted() && !p.isKnockedDown() && !p.isFalling() && !p.isOnBed()
            && !p.isSitOnGround() && !p.isSittingOnFurniture()
            && p.getPrimaryHandItem() == null && p.getSecondaryHandItem() == null
            && p.hasAnimationPlayer() && p.getAnimationPlayer().isReady()
            && !p.getAnimationPlayer().isRagdolling();
    }

    private boolean eligible() {
        var leg = rest.leg();
        return SCBridge.isCompanion(patient) && leg.getFractureTime() > 0f
            && (!assisted || leg.isSplint() && leg.getSplintFactor() > 0f)
            && free(helper) && free(patient) && patient.getCharacterActions().isEmpty()
            && !SCNativeCompanion.ownerIsExclusiveNative(patient.getCompanionMovementOwner());
    }

    boolean begin() {
        boolean admitted = eligible() && rest.seated() && helper.getCharacterActions().isEmpty()
            && !helper.isPlayerMoving() && !helper.getPathFindBehavior2().isMovingUsingPathFind()
            && !patient.isMoving() && !patient.hasPendingMovement()
            && ground.pair() && (fromTread ? !assisted && rest.canRegrip(helper) : ground.release() != null);
        if (admitted && rest.bound() && !rest.bedReady()) return fail("bed");
        if (admitted) ground.beginPosts(rest);
        return admitted;
    }

    private static float phase(float p) {
        float v = Math.max(0f, Math.min(1f, p));
        return v * v * (3f - 2f * v);
    }

    private static float wrap(float t) {
        return (float)Math.atan2(Math.sin(t), Math.cos(t));
    }

    private static void turn(IsoPlayer actor, float angle) {
        actor.setForwardDirection((float)Math.sin(angle), -(float)Math.cos(angle));
        AnimationPlayer player = actor.getAnimationPlayer();
        float yaw = angle - 1.57079633f;
        player.setTargetAngle(yaw);
        player.setAngle(yaw);
    }

    private boolean fail(String message) {
        reason = message;
        return false;
    }

    String reason() {
        return reason == null ? ground.reason() : reason;
    }

    boolean belongs(IsoPlayer player) { return helper == player; }
    boolean walking() { return walking; }
    boolean assisted() { return assisted; }
    boolean ready() { return carrying && !lowering && !turning && !ground.deferred(); }
    boolean turning() { return turning; }

    private boolean adjust(float x, float y) {
        if (x == patient.getX() && y == patient.getY()) return ground.pair();
        if (carrying && !assisted && !lowering) return steps.carry(x, y) || fail(steps.reason());
        return steps.move(x, y) || fail(steps.reason());
    }

    private boolean pose(float weight) {
        if (rider == null) {
            if (weight <= 0) return true;
            lift = new SCCarryRig(helper.getAnimationPlayer());
            rider = rest.forSupport();
            if (assisted) {
                SCBracePose.compose(lift, rider, BRACE);
                lift.play(false, "LF_Brace");
                rider.play(false, "LF_Limp");
            } else {
                stand = new SCCarryRig(lift);
                SCCarryRig.compose(lift, rider);
                lift.play(false);
                rider.play(true);
                height = SCCarryHeight.bind(rider);
                if (height == null) return fail("lost_grip");
            }
        }
        if (!lift.held() || !rider.held() || lift.anim != helper.getAnimationPlayer()
                || rider.anim != patient.getAnimationPlayer()) return fail("lost_grip");
        lift.track.setBlendWeight(Math.max(.002f, weight));
        rider.track.setBlendWeight(Math.max(.002f, weight));
        return true;
    }

    private float offsetX() {
        return assisted ? BRACE * (float)Math.cos(direction) : -SCCarryRig.GAP * (float)Math.sin(direction);
    }

    private float offsetY() {
        return assisted ? BRACE * (float)Math.sin(direction) : SCCarryRig.GAP * (float)Math.cos(direction);
    }

    // Carry only. The seated actor keeps their actual starting point until
    // both hands have met. The already checked step path still owns every move.
    private boolean gather() {
        if (progress < .90f) return ground.pair();
        if (arc == null) {
            stand = new SCCarryRig(helper.getAnimationPlayer());
            lift = new SCCarryRig(stand);
            rider = rest.forSupport();
            SCCarryRig.compose(lift, rider);
            float gap = (float)Math.hypot(px - hx, py - hy);
            arc = new SCGripArc(stand, rest.forSupport(), lift, rider, rest.right, gap);
        }
        float f = Math.min(1f, (progress - .90f) / 2.55f);
        float reach = SCGripArc.draw(f);
        float x = px + (helper.getX() + offsetX() - px)*reach;
        float y = py + (helper.getY() + offsetY() - py)*reach;
        if (stand.anim != helper.getAnimationPlayer() || rider.anim != patient.getAnimationPlayer()
                || !arc.sample(f)) return fail("lost_grip");
        rest.unweight(.002f);
        if (!adjust(x, y)) return false;
        if (f >= 1f) {
            lift.play(false);
            rider.play(true);
            if (!pose(1f) || !arc.stop()) return fail("lost_grip");
            height = SCCarryHeight.bind(rider);
            if (height == null) return fail("lost_grip");
            arc = null;
            rest.stop();
            pace = new SCStepPace(helper, .5f);
            carrying = true;
        }
        return true;
    }

    // Turn together while the full carry is still supported. Keep the
    // helper's feet in place. On a shared tile only draw apart after the
    // patient is down, following the same clasp as the original lift.
    private boolean kneel() {
        if (helper.getX() != lowerX || helper.getY() != lowerY) return fail("moved_during_release");
        if (seatedAt == 0f) {
            float turnBy = wrap(lowerAngle - direction);
            direction += Math.max(-.044f, Math.min(.044f, turnBy));
            if (!pose(1f) || !adjust(lowerX + offsetX(), lowerY + offsetY())) return false;
            turn(helper, direction);
            turn(patient, direction);
            if (Math.abs(turnBy) > .044f) return progress < 2.5f || fail("release_blocked");
            seatedAt = Math.max(.0001f, progress);
            arc = new SCGripArc(stand, rest.forSupport(), lift, rider, rest.right, lowerGap);
        }
        if (!pose(.002f)) return fail("lost_grip");
        float f = Math.max(0f, 1f - (progress - seatedAt) / 2.55f);
        float held = SCGripArc.draw(f);
        float x = landing.x + (lowerX + offsetX() - landing.x) * held;
        float y = landing.y + (lowerY + offsetY() - landing.y) * held;
        if (!adjust(x, y) || !arc.sample(f)) return fail("lost_grip");
        if (f <= .25f) {
            if (patient.getCurrentSquare() != landing.square || landing.square == helper.getCurrentSquare()
                    || patient.getX() != landing.x || patient.getY() != landing.y) return fail("release_blocked");
            if (!rest.settle(rider, 1f - 4f*f)) return fail("lost_grip");
            if (f > 0f) rest.unweight(.002f);
            else {
                if (!arc.stop()) return fail("lost_grip");
                arc = null;
                return fail("released");
            }
        }
        return true;
    }

    private boolean raise() {
        if (Math.hypot(helper.getX() - hx, helper.getY() - hy) > .085 || helper.isPlayerMoving()
                || !helper.getCharacterActions().isEmpty()) return fail("moved_during_lift");
        // Keep both physical posts until the patient has reached the aisle.
        if (rest.bound()) {
            float f = Math.min(1f, progress / 1.65f);
            if (!ground.pair() || !rest.leaveBed(f)) return fail("blocked_bed");
            if (f >= 1f) {
                initialA = patient.getAnimationPlayer().getRenderedAngle();
                progress = 0f;
            }
            return true;
        }
        float turning = phase((progress - .08f) / (assisted ? 1.25f : .82f));
        turn(helper, initialH + wrap(direction - initialH) * turning);
        turn(patient, initialA + wrap(direction - initialA) * turning);
        if (!assisted && !fromTread) return gather();
        float reach = phase((progress - .50f) / 1.46f);
        float x = px + (helper.getX() + offsetX() - px) * reach;
        float y = py + (helper.getY() + offsetY() - py) * reach;
        float supported = phase((progress - .58f) / 1.84f);
        if (fromTread) {
            // Never move a resting body to make a mismatched rescue fit.
            if (!ground.pair() || !rest.canRegrip(helper) || !pose(supported)) return false;
            if (rider != null && (height == null || !height.update(helper.getZ(), patient.getZ())))
                return fail("lost_grip");
        } else if (!adjust(x, y) || !pose(supported)) return false;
        rest.unweight(1f - supported);
        if (progress >= 2.44f) {
            rest.stop();
            if (fromTread) rest.leaveTread();
            pace = new SCStepPace(helper, assisted ? .535f : .5f);
            carrying = true;
        }
        return true;
    }

    // The helper's feet stay put. The patient swings around them in checked
    // steps far below the ordinary step limit.
    private boolean swing(float seconds) {
        if (helper.isPlayerMoving() || !helper.getCharacterActions().isEmpty()
                || Math.hypot(helper.getX() - turnX, helper.getY() - turnY) > .02) return fail("moved_during_turn");
        float limit = Math.min(MAX_TURN, TURN_RATE * seconds);
        float by = Math.max(-limit, Math.min(limit, turnLeft));
        if (!pose(1f)) return false;
        direction = wrap(direction + by);
        if (!adjust(helper.getX() + offsetX(), helper.getY() + offsetY())) return false;
        turn(helper, direction);
        turn(patient, direction);
        turnLeft -= by;
        if (Math.abs(turnLeft) < .0005f) {
            turnLeft = 0f;
            turning = false;
        }
        pace.step();
        return true;
    }

    // Both lanes were checked as straight lines. The route finder can still
    // lead one person through the middle of their square first, which pulls
    // the pair apart. Replace the route as the game does for a clear line.
    private static void straighten(IsoPlayer actor, float x, float y) {
        Path route = actor.getPath2();
        int size = route == null ? 0 : route.size();
        if (size < 2) return;
        var end = route.getNode(size - 1);
        float z = actor.getZ();
        if (Math.floor(end.x) != Math.floor(x) || Math.floor(end.y) != Math.floor(y)
                || Math.abs(end.z - z) > .05f) return;
        // Near a tile edge the finder also ends in the middle of the square.
        if (size == 2 && Math.abs(end.x - x) < .001f && Math.abs(end.y - y) < .001f) return;
        route.clear();
        route.addNode(actor.getX(), actor.getY(), z);
        route.addNode(x, y, z);
    }

    private boolean transport() {
        if (walking) {
            straighten(helper, goalX, goalY);
            straighten(patient, goalX + offsetX(), goalY + offsetY());
        }
        if (!assisted && ground.checkMouth()) {
            if (lift == null || rider == null || !lift.held() || !rider.held()
                    || lift.anim != helper.getAnimationPlayer() || rider.anim != patient.getAnimationPlayer())
                return fail("mouth_grip");
            // The helper can finish a turn during the one deferred frame.
            // Check the actual rear footprint, including the turn, against the
            // same .06/.12 tile limits. Never catch up more than one turn step.
            float angle = lift.anim.getRenderedAngle();
            if (!(Math.abs(wrap(angle - direction)) <= .15f)) return fail("mouth_turn");
            float rearX = helper.getX() - SCCarryRig.GAP * (float)Math.sin(angle);
            float rearY = helper.getY() + SCCarryRig.GAP * (float)Math.cos(angle);
            if (!ground.observeMouth(rearX, rearY, last)) return false;
            if (ground.deferred()) return true; // Busy. No turn, pace, step, pose write or release.
        }
        if (!pose(1f)) return false;
        float angle = helper.getAnimationPlayer().getRenderedAngle();
        if (!assisted) {
            // Follow the rendered turn in bounded steps, respecting the rear footprint.
            direction += Math.max(-.15f, Math.min(.15f, wrap(angle - direction)));
            if (Math.abs(wrap(angle - direction)) > .24f) return fail("turn_too_fast");
            turn(patient, direction);
            if (!adjust(helper.getX() + offsetX(), helper.getY() + offsetY())) return false;
            if (!height.update(helper.getZ(), patient.getZ())) return fail("lost_grip");
        } else {
            if (!ground.pair()) return false;
            if (!walking && helper.isPlayerMoving()) return fail("unpaired_step");
            float dx = patient.getX() - helper.getX(), dy = patient.getY() - helper.getY();
            float sin = (float)Math.sin(direction), cos = (float)Math.cos(direction);
            float ahead = dx * sin - dy * cos;
            if (Math.abs(ahead) > .17f || Math.abs(dx * cos + dy * sin - BRACE) > .08f
                    || Math.abs(wrap(angle - direction)) > .25f) return fail("lost_contact");
            pace.adjust(Math.max(.24f, Math.min(.94f, .535f + ahead * 4f)));
        }
        pace.step();
        return true;
    }

    /** Starts a turn toward a walk that is not straight ahead yet. False when
     * no turn is needed or neither way round is clear. Nothing has moved then. */
    boolean face(float x, float y, float z) {
        if (!assisted || !ready() || walking || z != patient.getZ() || z != helper.getZ()
                || !Float.isFinite(x) || !Float.isFinite(y)) return false;
        double tiles = Math.hypot(Math.floor(x) - Math.floor(helper.getX()),
                Math.floor(y) - Math.floor(helper.getY()));
        float wanted = (float)Math.atan2(x - helper.getX(), helper.getY() - y);
        float by = wrap(wanted - direction);
        if (tiles < 1 || tiles > 12 || Math.abs(by) <= .02f || !eligible() || helper.isPlayerMoving()
                || !helper.getCharacterActions().isEmpty() || !ground.pair()) return false;
        float dx = BRACE * (float)Math.cos(wanted), dy = BRACE * (float)Math.sin(wanted);
        float around = by > 0f ? by - 6.2831853f : by + 6.2831853f;
        // The short way round first. Never more than half a turn the other way.
        if (!ground.supportsTurn(direction, by, BRACE, x, y, x + dx, y + dy)) {
            if (Math.abs(around) > 3.3f
                    || !ground.supportsTurn(direction, around, BRACE, x, y, x + dx, y + dy)) return false;
            by = around;
        }
        turnLeft = by;
        turnX = helper.getX();
        turnY = helper.getY();
        turning = true;
        return true;
    }

    boolean plan(float x, float y, float z) {
        if (!assisted || !ready() || walking || z != patient.getZ() || z != helper.getZ()
                || !Float.isFinite(x) || !Float.isFinite(y)) return false;
        float dx = x - helper.getX(), dy = y - helper.getY();
        double tiles = Math.hypot(Math.floor(x) - Math.floor(helper.getX()),
                Math.floor(y) - Math.floor(helper.getY()));
        if (tiles < 1 || tiles > 12
                || Math.abs(wrap((float)Math.atan2(dx, -dy) - direction)) > .075f) return false;
        if (!ground.pair() || !eligible()) return false;
        float tx = x + offsetX(), ty = y + offsetY();
        if (!ground.supportsWalk(x, y, tx, ty) || !patient.isCompanionMovementClear(tx, ty, z)) return false;
        goalX = x;
        goalY = y;
        walking = true;
        if (!patient.startSupportedPath(this, tx, ty, z)) {
            walking = false;
            return fail("path_rejected");
        }
        return true;
    }

    void endPath() {
        if (walking) {
            patient.endSupportedPath(this);
            walking = false;
        }
    }

    boolean lower() {
        if (!carrying || lowering || turning || stopped || ground.deferred() || !ground.pair()) return false;
        landing = ground.release();
        if (landing == null || !rest.canSettle(landing)) return false;
        if (!assisted && (helper.getZ() != patient.getZ()
                || !height.update(helper.getZ(), patient.getZ()))) return false;
        reverse = !assisted;
        if (reverse) {
            lowerX = helper.getX();
            lowerY = helper.getY();
            lowerGap = (float)Math.hypot(landing.x - lowerX, landing.y - lowerY);
            lowerAngle = (float)Math.atan2(lowerX - landing.x, landing.y - lowerY);
            if (stand == null || lowerGap < SCCarryRig.GAP - .01f || lowerGap > 1.5f) return false;
        }
        endPath();
        lowering = true;
        progress = 0;
        return true;
    }

    private boolean descend() {
        if (helper.isPlayerMoving() || !helper.getCharacterActions().isEmpty()) return fail("moved_during_release");
        if (reverse) return kneel();
        float x = landing.x - patient.getX(), y = landing.y - patient.getY();
        float distance = (float)Math.hypot(x, y);
        if (distance > .001f) {
            float step = Math.min(1f, .027f / distance);
            if (!adjust(patient.getX() + x * step, patient.getY() + y * step)) return false;
            return progress < 2.5f || fail("release_blocked");
        }
        if (!ground.pair() || patient.getCurrentSquare() == helper.getCurrentSquare()) return false;
        if (seatedAt == 0f) seatedAt = progress;
        float u = Math.min(1f, (progress - seatedAt) / 1.52f);
        if (!pose(1f - phase(u)) || !rest.settle(rider, u)) return fail("lost_grip");
        if (u >= 1f) return fail("released");
        return true;
    }

    boolean update() {
        long now = System.nanoTime();
        float seconds = Math.min(.06f, Math.max(0f, (now - last) * 1e-9f));
        progress += seconds;
        last = now;
        if (stopped || !eligible()) return fail("interrupted");
        if (!carrying) return raise();
        if (turning) return swing(seconds);
        return lowering ? descend() : transport();
    }

    SCRescueGround.Point savePost() {
        return stopped || steps.rollbackFailed() ? null : ground.linkedPost();
    }

    SCRescueGround.Point dormantPost() {
        return stopped || steps.rollbackFailed() ? null : ground.dormantPost(rest);
    }

    boolean saveReady() {
        return !stopped && !ground.deferred() && ground.saveReady();
    }

    boolean stop() {
        if (stopped) return true;
        stopped = true;
        boolean clean = !steps.rollbackFailed();
        try { rest.finishBedExit(); }
        catch (RuntimeException | LinkageError failure) { clean = false; }
        try { ground.endPosts(rest, !clean); }
        catch (RuntimeException | LinkageError failure) { clean = false; }
        try { if (arc != null && !arc.stop()) clean = false; }
        catch (RuntimeException | LinkageError failure) { clean = false; }
        try {
            if (!assisted && (carrying || fromTread) && !steps.rollbackFailed() && ground.stationed(patient))
                rest.interrupted(rider);
        } catch (RuntimeException | LinkageError failure) { clean = false; }
        try { endPath(); }
        catch (RuntimeException | LinkageError failure) { clean = false; }
        try { if (pace != null && !pace.stop()) clean = false; }
        catch (RuntimeException | LinkageError failure) { clean = false; }
        try { if (lift != null && lift.track != null && !lift.stop()) clean = false; }
        catch (RuntimeException | LinkageError failure) { clean = false; }
        try { if (rider != null && rider.track != null && !rider.stop()) clean = false; }
        catch (RuntimeException | LinkageError failure) { clean = false; }
        return clean;
    }
}
