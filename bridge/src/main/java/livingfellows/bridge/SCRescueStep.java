// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import zombie.MainThread;
import zombie.iso.IsoCell;
import zombie.iso.IsoGridSquare;
import zombie.iso.IsoWorld;

/**
 * One bounded patient correction per call. The caller owns
 * eligibility, both action leases, the update clock and any helper movement.
 * Create one transaction per linked action. Stop on false. A failed rollback
 * requires explicit recovery, never another correction or a claimed release.
 */
final class SCRescueStep {
    private final SCNativeCompanion patient;
    private final SCRescueGround ground;
    private boolean applying;
    private boolean rollbackFailed;
    private String reason = "not_started";

    SCRescueStep(SCNativeCompanion patient, SCRescueGround ground) {
        this.patient = patient;
        this.ground = ground;
    }

    String reason() { return reason; }
    boolean rollbackFailed() { return rollbackFailed; }

    boolean move(float x, float y) {
        return move(x, y, false);
    }

    // Isolated stair trial. Only the raised, fully supported carry may use it.
    boolean carry(float x, float y) {
        return move(x, y, true);
    }

    private boolean move(float x, float y, boolean carrying) {
        if (Thread.currentThread() != MainThread.mainThread || applying || rollbackFailed) return false;
        applying = true;
        Before before = null;
        boolean changed = false;
        try {
            if (ground == null || patient == null || !ground.stationed(patient)) {
                return fail("patient_changed");
            }
            SCRescueGround.Point next = ground.step(x, y);
            if (next == null) return fail(ground.reason());
            before = new Before(patient, next);
            if (!before.allowed(carrying && ground.stairTransfer(next))) {
                return fail(carrying ? "unverified_step" : "flat_step_required");
            }
            if (!before.matches(patient)) return fail("source_changed");

            changed = true;
            if (before.source != next.square) {
                patient.setMovingSquare(next.square);
                patient.setCurrentSquare(next.square);
                patient.setSquare(next.square);
            }
            patient.setX(next.x);
            patient.setY(next.y);
            if (before.z != next.z) {
                patient.setZ(next.z);
                patient.setLastZ(next.z);
            }
            patient.setNextX(next.x);
            patient.setNextY(next.y);
            patient.setLastX(next.x);
            patient.setLastY(next.y);

            // Commit last. A failed readback must never advance the ground checkpoint.
            if (!before.arrived(patient)) return fail("transfer_unverified");
            if (!ground.committed(next)) return fail(ground.reason());
            changed = false;
            reason = "ok";
            return true;
        } catch (RuntimeException | LinkageError e) {
            return fail("transfer_error_" + e.getClass().getSimpleName());
        } finally {
            if (changed) {
                rollbackFailed = true;
                try {
                    if (before != null && before.restore(patient) && ground.stationed(patient)) {
                        rollbackFailed = false;
                    }
                } catch (RuntimeException | LinkageError ignored) {
                    // The verification latch stays set if even a readback fails.
                }
                if (rollbackFailed) reason = "rollback_unverified_" + reason;
            }
            applying = false;
        }
    }

    private boolean fail(String cause) {
        reason = cause;
        return false;
    }

    private static final class Before {
        final IsoCell cell;
        final IsoGridSquare source, target;
        final int sourceCount, targetCount;
        final float x, y, z, lastX, lastY, lastZ, nextX, nextY, toX, toY, toZ;

        Before(SCNativeCompanion a, SCRescueGround.Point point) {
            cell = a.getCell();
            source = a.getCurrentSquare();
            target = point.square;
            sourceCount = source.getMovingObjects().size();
            targetCount = target.getMovingObjects().size();
            x = a.getX();
            y = a.getY();
            z = a.getZ();
            lastX = a.getLastX();
            lastY = a.getLastY();
            lastZ = a.getLastZ();
            nextX = a.getNextX();
            nextY = a.getNextY();
            toX = point.x;
            toY = point.y;
            toZ = point.z;
        }

        boolean allowed(boolean verifiedStairs) {
            float dx = toX - x, dy = toY - y;
            if (!Float.isFinite(lastX) || !Float.isFinite(lastY) || !Float.isFinite(lastZ)
                    || !Float.isFinite(nextX) || !Float.isFinite(nextY)
                    || !(dx*dx + dy*dy <= .17f*.17f)
                    || !source.TreatAsSolidFloor() || !target.TreatAsSolidFloor()) return false;
            if (!source.HasStairs() && !target.HasStairs()) {
                return z == toZ && z == source.getZ() && z == target.getZ();
            }
            // No release, ordinary lift, assisted walk or arbitrary floor jump.
            // The ground sweep has checked the native height and full run.
            return verifiedStairs && Math.floor(z) == source.getZ()
                    && Math.floor(toZ) == target.getZ() && Math.abs(toZ - z) <= .11f;
        }

        private boolean loaded(IsoGridSquare s) {
            return s.getChunk() != null && s.getCell() == cell
                    && cell.getGridSquare(s.getX(), s.getY(), s.getZ()) == s;
        }

        private boolean current(SCNativeCompanion a) {
            return cell != null && a.getCell() == cell && IsoWorld.instance.getCell() == cell
                    && loaded(source) && (source == target || loaded(target));
        }

        private static boolean list(IsoGridSquare s, SCNativeCompanion a, int total, int count) {
            var movers = s.getMovingObjects();
            if (total < 0 || total > 2 || movers.size() != total) return false;
            for (int i=0; i<total; ++i) if (movers.get(i) == a) --count;
            return count == 0;
        }

        private static boolean pointers(SCNativeCompanion a, IsoGridSquare s) {
            return a.getMovingSquare() == s && a.getCurrentSquare() == s && a.square == s
                    && a.getSquare() == s;
        }

        boolean matches(SCNativeCompanion a) {
            return current(a) && pointers(a, source)
                    && list(source, a, sourceCount, 1)
                    && (source == target || list(target, a, targetCount, 0))
                    && a.getX() == x && a.getY() == y && a.getZ() == z
                    && a.getLastX() == lastX && a.getLastY() == lastY && a.getLastZ() == lastZ
                    && a.getNextX() == nextX && a.getNextY() == nextY;
        }

        boolean arrived(SCNativeCompanion a) {
            return current(a) && pointers(a, target)
                    && list(target, a, targetCount + (source == target ? 0 : 1), 1)
                    && (source == target || list(source, a, sourceCount - 1, 0))
                    && a.getX() == toX && a.getY() == toY && a.getZ() == toZ
                    && a.getLastZ() == (toZ == z ? lastZ : toZ)
                    && a.getLastX() == toX && a.getLastY() == toY
                    && a.getNextX() == toX && a.getNextY() == toY;
        }

        private boolean local(IsoGridSquare s) {
            return s == source || s == target || s == null;
        }

        boolean restore(SCNativeCompanion a) {
            // Never pull a body back from another world, floor or later transfer.
            if (!current(a) || (a.getZ() != z && a.getZ() != toZ) || !local(a.getMovingSquare())
                    || !local(a.getCurrentSquare()) || !local(a.square)
                    || (a.getX() != x && a.getX() != toX)
                    || (a.getY() != y && a.getY() != toY)) return false;
            // A failing setter must not prevent attempts to undo other fields.
            // setX/setY can write nextX/nextY. setZ also writes lastZ.
            // The game exposes no nextZ. Restore interpolation after the axes.
            for (int field=0; field<11; ++field) {
                try {
                    switch (field) {
                        case 0 -> { if (a.getMovingSquare() != source) a.setMovingSquare(source); }
                        case 1 -> { if (a.getCurrentSquare() != source) a.setCurrentSquare(source); }
                        case 2 -> { if (a.square != source) a.setSquare(source); }
                        case 3 -> a.setX(x);
                        case 4 -> a.setY(y);
                        case 5 -> a.setLastX(lastX);
                        case 6 -> a.setLastY(lastY);
                        case 7 -> a.setNextX(nextX);
                        case 8 -> a.setNextY(nextY);
                        case 9 -> { if (a.getZ() != z) a.setZ(z); }
                        case 10 -> { if (a.getLastZ() != lastZ) a.setLastZ(lastZ); }
                        default -> throw new AssertionError(field);
                    }
                } catch (RuntimeException | LinkageError ignored) {
                    // Verify the actual state, including all square memberships.
                }
            }
            return matches(a);
        }
    }
}
