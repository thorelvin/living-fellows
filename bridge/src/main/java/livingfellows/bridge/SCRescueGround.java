// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import java.lang.ref.WeakReference;
import zombie.MainThread;
import zombie.characters.IsoPlayer;
import zombie.iso.IsoCell;
import zombie.iso.IsoGridSquare;
import zombie.iso.IsoWorld;
import zombie.iso.SpriteDetails.IsoObjectType;
import zombie.pathfind.PolygonalMap2;

/**
 * Passive geometry for one game-thread rescue. The caller retains native
 * ownership, action, animation, interruption, rollback and save policy.
 * Nothing here moves an actor, requests a path or fixes a broken membership.
 */
final class SCRescueGround {
    private static final float STEP = .17f;
    private static final float REACH = 1.5f;
    private static final float HEIGHT_EPS = .02f;
    private static final int[][] SIDES = {{1,0},{-1,0},{0,1},{0,-1}};
    private static final IsoObjectType[] WEST = {
        IsoObjectType.stairsBW, IsoObjectType.stairsMW, IsoObjectType.stairsTW
    };
    private static final IsoObjectType[] NORTH = {
        IsoObjectType.stairsBN, IsoObjectType.stairsMN, IsoObjectType.stairsTN
    };

    static final class Point {
        final float x, y, z;
        final IsoGridSquare square;

        private Point(float x, float y, float z, IsoGridSquare square) {
            this.x = x;
            this.y = y;
            this.z = z;
            this.square = square;
        }

        private boolean same(Point p) {
            return p != null && square == p.square && x == p.x && y == p.y && z == p.z;
        }
    }

    private final IsoPlayer helper, patient;
    private final Thread owner;
    private IsoCell cell;
    private Point lastHelper, lastPatient, currentHelper, currentPatient, pending;
    private final IsoGridSquare[] stairs = new IsoGridSquare[5];
    private boolean columnChecked;
    private String reason = "not_checked";

    SCRescueGround(IsoPlayer helper, IsoPlayer patient) {
        this(helper, patient, MainThread.mainThread);
    }

    private SCRescueGround(IsoPlayer helper, IsoPlayer patient, Thread owner) {
        this.owner = owner;
        this.helper = helper;
        this.patient = patient;
    }

    String reason() { return reason; }

    // A transfer is valid only for the exact patient at the accepted point.
    boolean stationed(SCNativeCompanion actor) {
        return actor != null && actor == patient && lastPatient != null
                && actor.getCurrentSquare() == lastPatient.square
                && actor.getX() == lastPatient.x && actor.getY() == lastPatient.y
                && actor.getZ() == lastPatient.z;
    }

    // Establish the pair or observe a native walk. Both roots are sampled
    // together. A missed update is not licence for a larger catch-up step.
    boolean pair() {
        try {
            observe();
            accept();
            return true;
        } catch (Refused e) {
            return false;
        } catch (RuntimeException | LinkageError e) {
            return unavailable(e);
        }
    }

    // Called immediately after pair(). Preview both straight lanes before
    // either actor starts moving. This grants no permission for a later step.
    boolean supportsWalk(float x, float y, float tx, float ty) {
        try {
            return lanes(currentHelper, currentPatient, x, y, tx, ty);
        } catch (Refused e) {
            return false;
        } catch (RuntimeException | LinkageError e) {
            return unavailable(e);
        }
    }

    private boolean lanes(Point fromHelper, Point fromPatient, float x, float y, float tx, float ty) {
        Point h = fromHelper, a = fromPatient;
        float travel = Math.max(Math.max(Math.abs(x-h.x), Math.abs(y-h.y)),
                Math.max(Math.abs(tx-a.x), Math.abs(ty-a.y)));
        int count = 1 + (int)Math.floor(travel);
        // At most twelve tiles plus fractional offsets at the two ends.
        check(count > 0 && count <= 14 && !h.square.HasStairs() && !a.square.HasStairs(), "invalid_lane");
        for (int i=1; i<=count; ++i) {
            h = laneStep(fromHelper, h, x, y, i, count, helper);
            a = laneStep(fromPatient, a, tx, ty, i, count, patient);
            // Two unobstructed lanes may still have a wall between them.
            spacing(h, a);
            link(h, a, patient);
        }
        return true;
    }

    // Called immediately after pair(). Preview the patient's whole swing around
    // a helper who stands still, then both lanes from where the swing ends.
    // Every later step is still checked again before the patient moves.
    boolean supportsTurn(float from, float by, float reach, float x, float y, float tx, float ty) {
        try {
            Point h = currentHelper, a = currentPatient;
            check(!h.square.HasStairs() && !a.square.HasStairs(), "stairs_in_turn");
            int count = Math.max(1, (int)Math.ceil(Math.abs(by) / .15f));
            check(count <= 22, "invalid_turn");
            for (int i=1; i<=count; ++i) {
                float d = from + by*i/count;
                float u = h.x + reach*(float)Math.cos(d), v = h.y + reach*(float)Math.sin(d);
                IsoGridSquare s = tile((int)Math.floor(u), (int)Math.floor(v), h.square.getZ());
                check(!s.HasStairs(), "stairs_in_turn");
                Point next = point(s, u, v, patient);
                spacing(h, next);
                swept(a.x-h.x, a.y-h.y, next.x-h.x, next.y-h.y);
                link(a, next, patient);
                link(h, next, patient);
                a = next;
            }
            return lanes(h, a, x, y, tx, ty);
        } catch (Refused e) {
            return false;
        } catch (RuntimeException | LinkageError e) {
            return unavailable(e);
        }
    }

    // A tree stops a walking body without making its square solid.
    private void treeless(Point from, Point to) {
        for (int i=0; i<=4; ++i) {
            float x = from.x + (to.x-from.x)*i/4f, y = from.y + (to.y-from.y)*i/4f;
            for (int k=0; k<4; ++k) {
                IsoGridSquare s = cell.getGridSquare((int)Math.floor(x + ((k & 1) == 0 ? -.34f : .34f)),
                        (int)Math.floor(y + (k < 2 ? -.34f : .34f)), from.square.getZ());
                check(s == null || !s.HasTree(), "tree_in_lane");
            }
        }
    }

    private Point laneStep(Point from, Point prev, float x, float y, int i, int count, IsoPlayer actor) {
        float u = i == count ? x : from.x + (x-from.x)*i/count;
        float v = i == count ? y : from.y + (y-from.y)*i/count;
        IsoGridSquare s = tile((int)Math.floor(u), (int)Math.floor(v), from.square.getZ());
        check(!s.HasStairs(), "stairs_in_lane");
        Point next = point(s, u, v, actor);
        // Each segment is shorter than one tile on either axis. A
        // diagonal crossing also checks the two squares at the corner.
        link(prev, next, actor);
        treeless(prev, next);
        return next;
    }

    // Prepare one transfer only. Never keep permission across an update.
    Point step(float x, float y) {
        try {
            observe();
            check(lastPatient != null, "pair_first");
            Point next = target(x, y, STEP);
            reason = "ok";
            return pending = next;
        } catch (Refused e) {
            return null;
        } catch (RuntimeException | LinkageError e) {
            unavailable(e);
            return null;
        }
    }

    // Permission only for the unconsumed result of this exact sweep. A change
    // of grid level is legal solely between the top tread and upper landing.
    boolean stairTransfer(Point point) {
        if (point == null || point != pending || !columnChecked
                || !(Math.abs(currentHelper.z - point.z) <= .32f)) return false;
        int from = rank(currentPatient.square), to = rank(point.square);
        if (from < 0 || to < 0 || Math.abs(from - to) > 1) return false;
        if (currentPatient.square.getZ() == point.square.getZ()) return true;
        return (from == 3 && to == 4) || (from == 4 && to == 3);
    }

    // Immediately after the caller's same-turn transfer, before any repair.
    // Any failure requires its own rollback under the caller's original lease.
    boolean committed(Point point) {
        Point expected = pending, before = currentPatient, front = currentHelper;
        pending = null;
        try {
            check(point != null && point == expected, "stale_step");
            begin();
            check(currentPatient.same(point) && currentHelper.same(front), "landing_changed");
            if (before.square != point.square) {
                check(loaded(before.square), "lost_origin");
                counts(before.square);
            }
            link(currentHelper, currentPatient, patient);
            accept();
            return true;
        } catch (Refused e) {
            return false;
        } catch (RuntimeException | LinkageError e) {
            return unavailable(e);
        }
    }

    // A goal, never permission to snap there. Approach via step/committed.
    // Only persist a post already occupied by the patient and rechecked here.
    Point release() {
        try {
            observe();
            check(lastPatient != null, "pair_first");
            Point p = currentPatient;
            check(!p.square.HasStairs() && !currentHelper.square.HasStairs(), "landing_required");
            if (p.square != currentHelper.square) {
                reason = "ok";
                return p;
            }
            Point best = null;
            float shortest = Float.POSITIVE_INFINITY;
            for (int[] side : SIDES) {
                float x = inset(p.x, p.square.getX() + side[0]);
                float y = inset(p.y, p.square.getY() + side[1]);
                float d = distance2(x - p.x, y - p.y);
                if (d > 1f || d >= shortest) continue;
                try {
                    Point q = target(x, y, 1f);
                    if (!q.square.HasStairs() && q.square != currentHelper.square) {
                        best = q;
                        shortest = d;
                    }
                } catch (Refused blocked) {
                    // This edge or post failed. No other route through it.
                }
            }
            check(best != null, "no_release_post");
            reason = "ok";
            return best;
        } catch (Refused e) {
            return null;
        } catch (RuntimeException | LinkageError e) {
            unavailable(e);
            return null;
        }
    }

    private static float inset(float x, int tile) {
        return Math.max(tile + .32f, Math.min(tile + .68f, x));
    }

    private void accept() {
        Point previous = lastPatient;
        lastHelper = currentHelper;
        lastPatient = currentPatient;
        rememberSeat(previous);
        reason = "ok";
    }

    // A landing can be safe to cross and still fail the game's spawn test.
    // Keep a short trail of actual patient positions for saves only. A weak
    // mark cannot keep a grip, player, chunk or world alive.
    private static final class Mark {
        final float x, y, z;
        final WeakReference<IsoGridSquare> tile;
        final WeakReference<Object> chunk;
        final IsoObjectType stairs;
        boolean certified;

        Mark(Point p) {
            x=p.x; y=p.y; z=p.z;
            tile=new WeakReference<>(p.square);
            chunk=new WeakReference<>(p.square.getChunk());
            stairs=p.square.HasStairs() ? p.square.getStairs() : null;
        }

        boolean sameTile(IsoGridSquare s) {
            return s != null && s == tile.get() && s.getChunk() != null && s.getChunk() == chunk.get()
                    && s.getX() == Math.floor(x) && s.getY() == Math.floor(y) && s.getZ() == Math.floor(z)
                    && (stairs == null ? !s.HasStairs() : s.HasStairs() && s.getStairs() == stairs);
        }

        boolean matches(Point p) {
            return p != null && p.x == x && p.y == y && p.z == z && sameTile(p.square);
        }
    }

    static final class Post {
        final WeakReference<Thread> owner;
        final WeakReference<IsoWorld> world;
        final WeakReference<IsoCell> cell;
        final WeakReference<IsoPlayer> helper;
        private final WeakReference<IsoPlayer> patient;
        private final WeakReference<SCRescueRest> rest;
        private final Mark[] approach = new Mark[4];
        // Five members of the same run and the open square above its top.
        private Mark[] run;
        private Mark stopped;

        void remember(Point p) {
            if (p.square.HasStairs() || approach[0] != null && approach[0].matches(p)) return;
            Mark next = new Mark(p);
            if (approach[0] != null && approach[0].tile.get() != p.square) {
                System.arraycopy(approach, 0, approach, 1, approach.length - 1);
            }
            approach[0] = next;
        }

        void rememberRun(IsoGridSquare[] stairs, IsoGridSquare air) {
            IsoGridSquare top = stairs[3];
            if (run != null && run[3].x == top.getX() && run[3].y == top.getY()
                    && run[3].z == top.getZ()) return;
            Mark[] marks = new Mark[6];
            for (int i = 0; i < marks.length; ++i) {
                IsoGridSquare s = i < stairs.length ? stairs[i] : air;
                marks[i] = new Mark(new Point(s.getX(), s.getY(), s.getZ(), s));
            }
            run = marks;
        }

        boolean recordedFloor(IsoGridSquare s) {
            if (s.HasStairs()) return false;
            if (run != null && (run[0].sameTile(s) || run[4].sameTile(s))) return true;
            for (Mark m : approach) if (m != null && m.sameTile(s)) return true;
            return false;
        }

        Post(SCRescueGround g, SCRescueRest injury) {
            owner=new WeakReference<>(g.owner);
            world=new WeakReference<>(IsoWorld.instance);
            cell=new WeakReference<>(g.cell);
            helper=new WeakReference<>(g.helper);
            patient=new WeakReference<>(g.patient);
            rest=new WeakReference<>(injury);
        }

        boolean owns(IsoPlayer player) {
            return Thread.currentThread() == owner.get() && world.get() == IsoWorld.instance
                    && player != null && player == helper.get() && cell.get() != null
                    && player.getCell() == cell.get();
        }
    }

    private Post post;
    private SCRescueRest seat;

    // Arm only after a real lift has been admitted. A re-grip of the very
    // same resting actor on the stairs must not erase the dry landing.
    void beginPosts(SCRescueRest rest) {
        seat = new SCRescueRest((SCNativeCompanion) patient, rest.right);
        Post old = rest.post;
        post = old != null && old.owns(helper) && old.rest.get() == rest && old.patient.get() == patient
                && old.stopped != null && old.stopped.matches(lastPatient) ? old : new Post(this, rest);
        post.stopped = null;
        rest.post = null;
        rememberSeat(null);
    }

    private boolean fitsPost(Point p, SCRescueRest test) {
        IsoGridSquare s = p.square;
        float x = s.getX()+.5f, y = s.getY()+.5f;
        return p.z == s.getZ() && !s.HasStairs()
                && PolygonalMap2.instance.canStandAt(x, y, s.getZ(), patient, false, true)
                && !PolygonalMap2.instance.lineClearCollide(x,y,p.x,p.y,s.getZ(),patient,false,true)
                && test.canSettle(p);
    }

    // Certify a real flat seat once as the patient departs. A movement goal
    // or an older position on the same tile is never evidence for this mark.
    private void certify(Mark m, Point p) {
        if (m == null || m.certified || !m.matches(p) || p.square == helper.getCurrentSquare()) return;
        try {
            IsoGridSquare q = p.square;
            if (loaded(q) && !q.HasStairs() && m.matches(point(q, m.x, m.y, patient))
                    && available(q, p, seat)) m.certified = true;
        } catch (RuntimeException | LinkageError blocked) {
            // The step succeeded. Only a possible future save is affected.
        }
    }

    private void rememberSeat(Point previous) {
        if (post == null) return;
        try {
            if (columnChecked) {
                IsoGridSquare top = stairs[3];
                post.rememberRun(stairs, tile(top.getX(), top.getY(), top.getZ()+1));
            }
            if (previous != null && previous.square != lastPatient.square) certify(post.approach[0], previous);
            post.remember(lastPatient);
            if (previous == null) certify(post.approach[0], lastPatient);
        } catch (RuntimeException | LinkageError ignored) {
            // Missing a link must invalidate the proof, never undo a live step.
            post.run = null;
            for (int i = 0; i < post.approach.length; i++) post.approach[i] = null;
        }
    }

    void endPosts(SCRescueRest rest, boolean failed) {
        rest.post = post;
        if (failed || !stationed((SCNativeCompanion) patient)) return;
        if (deferred == null && !lastPatient.square.HasStairs() && !lastHelper.square.HasStairs()
                && helper.getCurrentSquare() != lastPatient.square && lastPatient.square.isSafeToSpawn()
                && fitsPost(lastPatient, seat)) {
            rest.post = null;
        } else {
            post.stopped = new Mark(lastPatient);
        }
    }

    // Observe the previously verified mouth frame only. No step, extension,
    // floor substitution, animation write or second admission during saving.
    private void readMouth() {
        startRead(true);
        long age = System.nanoTime() - observedAt;
        IsoGridSquare air = memberSquare(helper);
        check(age >= 0 && age <= 250_000_000L && !air.TreatAsSolidFloor() && !air.HasStairs()
                && air.getX() == deferred.square.getX() && air.getY() == deferred.square.getY()
                && air.getZ() == deferred.square.getZ()+1 && helper.getZ() == lastHelper.z
                && helper.getX() == deferred.x && helper.getY() == deferred.y, "changed_mouth");
        currentPatient = body(patient);
        Point top = point(deferred.square, deferred.x, deferred.y, helper, true);
        check(top.same(deferred) && columnChecked && stairs[3] == top.square
                && stairs[4] == lastPatient.square, "changed_column");
        spacing(top, currentPatient);
        link(top, currentPatient, patient);
    }

    Point linkedPost() {
        if (pending != null || post == null || !post.owns(helper)) return null;
        if (deferred != null) {
            readMouth();
        } else {
            begin(true);
            verifyMotion();
            check(currentPatient.square == currentHelper.square || currentPatient.square.HasStairs()
                    || currentHelper.square.HasStairs() || !currentPatient.square.isSafeToSpawn()
                    || !fitsPost(currentPatient, seat),
                    "not_a_crossing");
        }
        check(currentPatient.same(lastPatient), "patient_changed");
        return readPost(post, seat);
    }

    static Point interruptedPost(SCNativeCompanion patient, IsoPlayer helper, SCRescueRest rest) {
        Post p = rest.post;
        if (p == null || p.stopped == null || !p.owns(helper)) return null;
        SCRescueGround g = new SCRescueGround(helper, patient, p.owner.get());
        g.startRead(true);
        g.currentPatient = g.body(patient);
        if (!p.stopped.matches(g.currentPatient)) return null;
        return g.readPost(p, new SCRescueRest(patient, rest.right));
    }

    // Only a fresh, private reader may tolerate a temporary obstruction.
    // Never relax the live geometry or expose this path to a physical step.
    private Post dormant;
    private boolean obstructed;

    Point dormantPost(SCRescueRest rest) {
        if (pending != null || post == null || post.stopped != null) return null;
        return dormantPost((SCNativeCompanion) patient, helper, rest, post, this);
    }

    static Point interruptedDormantPost(SCNativeCompanion patient, IsoPlayer helper, SCRescueRest rest) {
        if (rest == null || rest.post == null || rest.post.stopped == null) return null;
        return dormantPost(patient, helper, rest, rest.post, null);
    }

    private static Point dormantPost(SCNativeCompanion patient, IsoPlayer helper, SCRescueRest rest,
            Post post, SCRescueGround live) {
        try {
            if (!post.owns(helper) || patient == null || patient != post.patient.get() || rest == null
                    || rest != post.rest.get() || !(rest.leg().getFractureTime() > 0f)) return null;
            SCRescueGround g = new SCRescueGround(helper, patient, post.owner.get());
            g.dormant = post;
            if (live != null) {
                g.lastPatient = live.lastPatient;
                g.lastHelper = live.lastHelper;
                g.deferred = live.deferred;
                g.observedAt = live.observedAt;
                if (g.deferred != null) g.readMouth();
                else {
                    g.begin(true);
                    g.verifyMotion();
                }
                if (!g.currentPatient.same(live.lastPatient)) return null;
            } else {
                g.startRead(true);
                g.currentPatient = g.body(patient);
                if (!post.stopped.matches(g.currentPatient)) return null;
            }
            return g.readPost(post, new SCRescueRest(patient, rest.right));
        } catch (RuntimeException | LinkageError unavailable) {
            return null;
        }
    }

    private boolean available(IsoGridSquare q, Point at, SCRescueRest test) {
        if (!q.isSafeToSpawn() || !fitsPost(at, test)) return false;
        check(q == currentPatient.square || q.isFree(false) && q.isFree(true), "unusable_landing");
        traffic(q.getX()+.5f, q.getY()+.5f, at.x, at.y, q.getZ());
        if (helper.getCurrentSquare().getZ() == q.getZ()) {
            float dx = helper.getX()-at.x, dy = helper.getY()-at.y;
            swept(dx, dy, dx, dy);
        }
        return true;
    }

    private Point readPost(Post p, SCRescueRest test) {
        IsoGridSquare here = currentPatient.square, front = helper.getCurrentSquare();
        check(loaded(front) && front == helper.getMovingSquare() && front == helper.getSquare()
                && front == helper.square && front.getX() == Math.floor(helper.getX())
                && front.getY() == Math.floor(helper.getY()) && front.getZ() == Math.floor(helper.getZ()),
                "lost_helper");
        // Follow only the patient's own verified approach. Any changed tile,
        // new occupant or obstruction breaks the chain to older positions.
        Point newer = null;
        for (Mark m : p.approach) {
            if (m == null) break;
            IsoGridSquare q = tile((int)Math.floor(m.x), (int)Math.floor(m.y), (int)m.z);
            check(q == m.tile.get() && m.stairs == null && !q.HasStairs(), "landing_changed");
            Point at = point(q, m.x, m.y, patient);
            check(m.matches(at), "landing_changed");
            if (newer == null) {
                if (here.HasStairs()) {
                    check(columnChecked && (q == stairs[0] || q == stairs[4]), "other_landing");
                } else {
                    check(at.same(currentPatient), "changed_approach");
                }
            } else if (q.getZ() == newer.square.getZ()) {
                link(at, newer, patient);
            } else {
                // The two actors may still share the far landing.
                IsoGridSquare low = q.getZ() < newer.square.getZ() ? q : newer.square;
                IsoGridSquare high = low == q ? newer.square : q;
                column(tile(low.getX()+Integer.signum(high.getX()-low.getX()),
                        low.getY()+Integer.signum(high.getY()-low.getY()), low.getZ()));
                check(stairs[0] == low && stairs[4] == high, "other_column");
            }
            newer = at;
            if (q == front) continue;
            if (dormant != null) {
                if (!m.certified) continue;
                return obstructed || !q.isSafeToSpawn() || q != here && (!q.isFree(false) || !q.isFree(true))
                        || !fitsPost(at, test) ? at : null;
            }
            if (!available(q, at, test)) continue;
            m.certified = true;
            return at;
        }
        check(false, "no_saved_landing");
        return null;
    }

    // PZ clears MainThread.mainThread before running its final OnSave on the
    // same thread. Allow that owner to read the pair, never to step or post.
    // Do not advance either accepted point or issue a transfer during a save.
    boolean saveReady() {
        if (pending != null || lastPatient == null || owner != Thread.currentThread()) return false;
        try {
            begin(true);
            verifyMotion();
            boolean ready = currentPatient.same(lastPatient) && currentPatient.square != currentHelper.square
                    && !currentPatient.square.HasStairs() && !currentHelper.square.HasStairs()
                    && currentPatient.square.isSafeToSpawn() && fitsPost(currentPatient, seat);
            if (ready && post != null) certify(post.approach[0], currentPatient);
            return ready;
        } catch (Refused e) {
            return false;
        } catch (RuntimeException | LinkageError e) {
            return unavailable(e);
        }
    }

    private void begin() { begin(false); }

    private void startRead(boolean saving) {
        pending = null;
        columnChecked = false;
        Thread activeThread = MainThread.mainThread;
        check(Thread.currentThread() == activeThread
                || (saving && activeThread == null && owner == Thread.currentThread()), "wrong_thread");
        check(helper != null && helper != patient && IsoPlayer.players[0] == helper
                && patient instanceof SCNativeCompanion, "wrong_pair");
        IsoCell active = helper.getCell();
        check(active != null && active == patient.getCell() && active == IsoWorld.instance.getCell()
                && (cell == null || cell == active), "world_changed");
        cell = active;
    }

    private void begin(boolean saving) {
        startRead(saving);
        currentHelper = body(helper);
        currentPatient = body(patient);
        spacing(currentHelper, currentPatient);
    }

    // On native descent the helper may briefly own the empty tile above
    // the top tread. Observe only. Never make the mouth an accepted floor.
    private Point deferred;
    private long observedAt;

    boolean deferred() { return deferred != null; }

    boolean checkMouth() {
        if (deferred != null) return true;
        IsoGridSquare s = helper.getCurrentSquare();
        return s != null && lastHelper != null && s != lastHelper.square && !s.TreatAsSolidFloor();
    }

    private void central(Point p) {
        IsoGridSquare top = stairs[3];
        float side = top.getX() != stairs[4].getX() ? p.y - top.getY() : p.x - top.getX();
        check(side >= .32f && side <= .68f, "mouth_side");
    }

    boolean observeMouth(float aimX, float aimY, long tick) {
        try {
            check(pending == null && lastPatient != null && lastHelper != null
                    && lastHelper.square == lastPatient.square && lastHelper.z == lastPatient.z
                    && !lastHelper.square.HasStairs(), "mouth_origin");
            if (deferred != null) {
                check(tick - observedAt >= 0 && tick - observedAt <= 250_000_000L, "mouth_expired");
            }
            if (deferred != null && helper.getCurrentSquare() == deferred.square) {
                observe();
                check(columnChecked && currentHelper.square == deferred.square
                        && currentHelper.square == stairs[3] && lastHelper.square == stairs[4]
                        && currentPatient.same(lastPatient), "mouth_unresolved");
                central(currentHelper);
                check(distance2(aimX-currentPatient.x, aimY-currentPatient.y) <= .12f*.12f,
                        "mouth_contact");
                advance(deferred, currentHelper, helper);
                swept(deferred.x-currentPatient.x, deferred.y-currentPatient.y,
                        currentHelper.x-currentPatient.x, currentHelper.y-currentPatient.y);
                deferred = null;
                return true; // Caller must still perform normal checks and commit.
            }

            startRead(false);
            IsoGridSquare air = memberSquare(helper);
            Point from = deferred == null ? lastHelper : deferred;
            float x = helper.getX(), y = helper.getY();
            check(!air.HasStairs() && air.getZ() == lastHelper.z && helper.getZ() == lastHelper.z
                    && Math.floor(x) == air.getX() && Math.floor(y) == air.getY()
                    && helper.getLastSquare() == (deferred == null ? lastHelper.square : air)
                    && helper.getLastX() == from.x && helper.getLastY() == from.y,
                    "mouth_history");
            float contact = deferred == null ? .06f : .12f;
            check(distance2(x-from.x, y-from.y) <= .06f*.06f
                    && distance2(aimX-lastPatient.x, aimY-lastPatient.y) <= contact*contact,
                    "mouth_contact");
            currentPatient = body(patient);
            check(currentPatient.same(lastPatient), "mouth_patient");
            IsoGridSquare top = tile(air.getX(), air.getY(), air.getZ()-1);
            column(top);
            check(stairs[3] == top && stairs[4] == lastHelper.square, "mouth_column");
            Point shadow = point(top, x, y, helper, true);
            if (deferred != null) {
                // On the exact high edge, the next native step may still own
                // the air tile. Its projection must now be below the edge, so
                // this cannot repeat. Keep the first observation's deadline.
                boolean west = top.getX() != stairs[4].getX();
                check(top == deferred.square && continuesUpperEdge(
                        west ? from.x : from.y, west ? top.getX() : top.getY(), from.z,
                        top.getZ(), west ? x : y, shadow.z), "mouth_unresolved");
            }
            central(lastHelper);
            central(currentPatient);
            central(shadow);
            check(Math.abs(helper.getZ()-shadow.z) <= HEIGHT_EPS, "mouth_drop");
            spacing(shadow, currentPatient);
            swept(from.x-currentPatient.x, from.y-currentPatient.y,
                    shadow.x-currentPatient.x, shadow.y-currentPatient.y);
            advance(from, shadow, helper);
            link(shadow, currentPatient, patient);
            if (deferred == null) {
                if (post != null) post.rememberRun(stairs, air);
                observedAt = tick;
            }
            deferred = shadow;
            reason = "mouth_pending";
            return true;
        } catch (Refused e) {
            return false;
        } catch (RuntimeException | LinkageError e) {
            return unavailable(e);
        }
    }

    private void observe() {
        begin();
        verifyMotion();
    }

    private void verifyMotion() {
        if (lastHelper != null) {
            advance(lastHelper, currentHelper, helper);
            advance(lastPatient, currentPatient, patient);
            swept(lastHelper.x - lastPatient.x, lastHelper.y - lastPatient.y,
                    currentHelper.x - currentPatient.x, currentHelper.y - currentPatient.y);
        }
        link(currentHelper, currentPatient, patient);
    }

    private IsoGridSquare memberSquare(IsoPlayer actor) {
        check(!actor.isDead() && !actor.isAsleep() && actor.getVehicle() == null
                && !actor.isNoClip() && actor.isCollidable() && !actor.isDraggingCorpse()
                && !actor.isGrappling() && !actor.isBeingGrappled(), "body_unavailable");
        IsoGridSquare s = actor.getCurrentSquare();
        check(loaded(s) && actor.getMovingSquare() == s && actor.getSquare() == s
                && actor.square == s && Math.floor(actor.getZ()) == s.getZ(), "membership");
        return s;
    }

    private Point body(IsoPlayer actor) {
        IsoGridSquare s = memberSquare(actor);
        float x = actor.getX(), y = actor.getY(), z = actor.getZ();
        Point at = point(s, x, y, actor);
        check(Math.abs(at.z - z) <= HEIGHT_EPS, "body_height");
        return new Point(x, y, z, s);
    }

    private void advance(Point from, Point to, IsoPlayer actor) {
        if (from.same(to)) return;
        check(loaded(from.square) && distance2(to.x-from.x, to.y-from.y) <= STEP*STEP,
                "body_jump");
        if (from.square != to.square) {
            clear(from.square, true);
            if (from.square.HasStairs()) column(from.square);
        }
        link(from, to, actor);
    }

    private static float distance2(float x, float y) { return x*x + y*y; }

    private void spacing(Point a, Point b) {
        float d = distance2(a.x-b.x, a.y-b.y);
        check(d <= REACH*REACH, "too_far");
        swept(a.x-b.x, a.y-b.y, a.x-b.x, a.y-b.y);
    }

    // Closest distance between the two centres over the entire linear step.
    private void swept(float x, float y, float endX, float endY) {
        float a = helper.getWidth(), b = patient.getWidth();
        float gap = a + b + .005f;
        check(a > 0f && b > 0f && nearest(-x,-y,endX-x,endY-y) >= gap*gap, "overlap");
    }

    private static float nearest(float x, float y, float dx, float dy) {
        float len = distance2(dx,dy);
        float t = len > 0f ? Math.max(0f, Math.min(1f, (x*dx + y*dy)/len)) : 0f;
        return distance2(x-t*dx, y-t*dy);
    }

    private Point target(float x, float y, float limit) {
        Point p = currentPatient, h = currentHelper;
        check(distance2(x-p.x, y-p.y) <= limit*limit, "step_too_long");
        int tx = (int) Math.floor(x), ty = (int) Math.floor(y);
        int z = p.square.getZ();
        IsoGridSquare s;
        if (p.square.HasStairs() && p.square == stairs[3]
                && tx == stairs[4].getX() && ty == stairs[4].getY()) {
            s = stairs[4];
        } else {
            s = tile(tx, ty, z);
            if (!s.TreatAsSolidFloor()) {
                // Only the open mouth above the verified top tread can lead down.
                check(!p.square.HasStairs(), "missing_floor");
                s = tile(tx, ty, z-1);
                column(s);
                check(s == stairs[3] && p.square == stairs[4], "not_stair_mouth");
            }
        }
        Point q = point(s, x, y, patient);
        spacing(h, q);
        swept(p.x-h.x, p.y-h.y, x-h.x, y-h.y);
        link(p, q, patient);
        link(h, q, patient);
        return q;
    }

    private Point point(IsoGridSquare s, float x, float y, IsoPlayer actor) {
        return point(s, x, y, actor, false);
    }

    // A ramp can reach exactly the next storey at its high edge. This
    // describes only a projection from air during one native helper step.
    static boolean upperEdge(float axis, int border, float height, int level) {
        return axis == border && height == level + 1;
    }

    static boolean continuesUpperEdge(float axis, int border, float height, int level,
            float nextAxis, float nextHeight) {
        return upperEdge(axis, border, height, level) && nextAxis > axis && nextAxis - axis <= .06f
                && nextHeight < height && height - nextHeight <= HEIGHT_EPS;
    }

    private Point point(IsoGridSquare s, float x, float y, IsoPlayer actor, boolean projection) {
        check(Math.abs(x) < 1_000_000f && Math.abs(y) < 1_000_000f
                && Math.floor(x) == s.getX() && Math.floor(y) == s.getY(), "wrong_tile");
        clear(s, true);
        if (s.HasStairs()) column(s);
        int level = s.getZ();
        float height = s.getApparentZ(x - s.getX(), y - s.getY());
        if (Math.floor(height) != level || !s.HasStairs() && height != level) {
            check(projection && actor == helper && columnChecked && s == stairs[3]
                    && lastHelper.square == stairs[4] && height == lastHelper.z, "invalid_height");
            boolean west = s.getX() != stairs[4].getX();
            check(upperEdge(west ? x : y, west ? s.getX() : s.getY(), height, level), "invalid_height");
        }
        check(PolygonalMap2.instance.canStandAt(x, y, level, actor, false, true), "stand_blocked");
        return new Point(x, y, height, s);
    }

    private boolean loaded(IsoGridSquare s) {
        return s != null && s.getCell() == cell && s.getChunk() != null
                && cell.getGridSquare(s.getX(), s.getY(), s.getZ()) == s;
    }

    private IsoGridSquare tile(int x, int y, int z) {
        IsoGridSquare s = cell.getGridSquare(x, y, z);
        check(loaded(s) && x == s.getX() && y == s.getY() && z == s.getZ(), "unloaded");
        return s;
    }

    private void counts(IsoGridSquare s) {
        var list = s.getMovingObjects();
        int h = helper.getCurrentSquare() == s ? 1 : 0;
        int a = patient.getCurrentSquare() == s ? 1 : 0;
        check(list.size() == h+a || dormant != null && list.size() <= 8 && dormant.recordedFloor(s),
                "occupancy_count");
        for (int i=0; i<list.size(); ++i) {
            Object o = list.get(i);
            if (o == helper) --h;
            else if (o == patient) --a;
            else {
                check(dormant != null && list.get(i).getMovingSquare() == s && dormant.recordedFloor(s),
                        "other_body");
                obstructed = true;
            }
        }
        check(h == 0 && a == 0, "identity_count");
    }

    private void clear(IsoGridSquare s, boolean floor) {
        counts(s);
        var objects = s.getObjects();
        check(objects.size() <= 64 && s.getSpecialObjects().size() <= 64
                && s.getStaticMovingObjects().isEmpty(), "clutter");
        check(floor == s.TreatAsSolidFloor() && !s.hasSlopedSurface(), "floor");
        check(!s.isSolid() && !s.isSolidTrans(), "obstacle");
        if (s.haveFire() || s.getBrokenGlass() != null
                || s.getVehicleContainer() != null || s.isVehicleIntersecting()) {
            check(dormant != null && dormant.recordedFloor(s), "obstacle");
            obstructed = true;
        }
        for (int i=0; i<objects.size(); ++i) {
            var o = objects.get(i);
            check(o != null && !o.isMovedThumpable() && o.getContainer() == null
                    && o.getSurfaceOffset() <= 0f, "furniture");
            var properties = o.getProperties();
            check(properties == null || properties.getSurface() <= 0, "surface");
        }
    }

    private void edge(IsoGridSquare a, IsoGridSquare b) {
        check(!a.isBlockedTo(b) && !b.isBlockedTo(a) && !a.isHoppableTo(b)
                && !b.isHoppableTo(a) && !a.isWindowTo(b) && !b.isWindowTo(a), "edge_blocked");
    }

    // Three exact treads, both dry landings and an unobstructed upper mouth.
    // Nothing is trusted across calls. No search for a staircase elsewhere.
    private void column(IsoGridSquare s) {
        if (columnChecked) {
            check(s == stairs[1] || s == stairs[2] || s == stairs[3], "other_stair");
            return;
        }
        IsoObjectType type = s.getStairs();
        int index = 0;
        boolean west = false;
        for (int i=0; i<3; ++i) {
            if (type == WEST[i] || type == NORTH[i]) {
                west = type == WEST[i];
                index = i+1;
            }
        }
        check(index != 0, "unknown_tread");
        int dx = west ? -1 : 0, dy = west ? 0 : -1, z = s.getZ();
        for (int i=0; i<5; ++i) {
            IsoGridSquare part = tile(s.getX()+(i-index)*dx, s.getY()+(i-index)*dy, i == 4 ? z+1 : z);
            stairs[i] = part;
            clear(part, true);
            if (i == 0 || i == 4) {
                check(!part.HasStairs(), "missing_landing");
            } else {
                check(part.HasStairs() && part.getStairs() == (west ? WEST : NORTH)[i-1], "broken_run");
                edge(stairs[i-1], part);
            }
        }
        IsoGridSquare top = stairs[3];
        IsoGridSquare mouth = tile(top.getX(), top.getY(), z+1);
        clear(mouth, false);
        edge(stairs[4], mouth);
        if (dormant != null || deferred != null) {
            Post witness = dormant != null ? dormant : post;
            check(witness != null && witness.run != null && witness.run[5].sameTile(mouth), "changed_mouth");
            for (int i = 0; i < stairs.length; i++)
                check(witness.run[i].sameTile(stairs[i]), "changed_column");
        }
        columnChecked = true;
    }

    private int rank(IsoGridSquare s) {
        for (int i=0; i<5; ++i) if (stairs[i] == s) return i;
        return -10;
    }

    private void link(Point a, Point b, IsoPlayer actor) {
        IsoGridSquare s = a.square, t = b.square;
        int dx = Math.abs(t.getX()-s.getX()), dy = Math.abs(t.getY()-s.getY());
        check(dx <= 1 && dy <= 1, "skipped_tile");
        if (s.HasStairs() || t.HasStairs()) {
            check(columnChecked && Math.abs(rank(s)-rank(t)) <= 1, "stair_side");
            if (s.getZ() != t.getZ()) {
                seam(a, b, actor);
                return;
            }
        } else {
            check(s.getZ() == t.getZ(), "unlinked_floors");
            if (dx+dy == 2) {
                corner(s, t, tile(t.getX(), s.getY(), s.getZ()));
                corner(s, t, tile(s.getX(), t.getY(), s.getZ()));
            } else if (s != t) edge(s, t);
        }
        polygon(a.x, a.y, b.x, b.y, s.getZ(), actor);
    }

    private void corner(IsoGridSquare a, IsoGridSquare b, IsoGridSquare via) {
        clear(via, true);
        check(!via.HasStairs(), "stair_corner");
        edge(a, via);
        edge(via, b);
    }

    // PolygonalMap2 has no 3D ray. Check each floor strictly up to its own
    // side of the verified seam. An engine veto here is never waived.
    private void seam(Point a, Point b, IsoPlayer actor) {
        Point top = a.square == stairs[3] ? a : b;
        Point upper = top == a ? b : a;
        check(top.square == stairs[3] && upper.square == stairs[4], "bad_seam");
        boolean west = stairs[3].getX() != stairs[4].getX();
        float border = west ? stairs[3].getX() : stairs[3].getY();
        float start = west ? top.x : top.y, end = west ? upper.x : upper.y;
        check(start >= border && end < border, "bad_seam_direction");
        float t = (start - border)/(start - end);
        float cross = west ? top.y + t*(upper.y-top.y) : top.x + t*(upper.x-top.x);
        float above = Math.nextDown(border);
        polygon(top.x, top.y, west ? border : cross, west ? cross : border, top.square.getZ(), actor);
        polygon(upper.x, upper.y, west ? above : cross, west ? cross : above, upper.square.getZ(), actor);
    }

    private void polygon(float x, float y, float u, float v, int z, IsoPlayer actor) {
        traffic(x,y,u,v,z);
        if (x != u || y != v) {
            check(!PolygonalMap2.instance.lineClearCollide(x, y, u, v, z, actor, false, true),
                    "sweep_blocked");
        }
    }

    // A third actor can overlap a sweep from the neighbouring square. Look
    // only at immediate neighbours, never the cell object list. The segment
    // already spans at most two tiles per axis, so this visits <= 16 squares.
    private void traffic(float x, float y, float u, float v, int z) {
        float width = Math.max(helper.getWidth(), patient.getWidth());
        int loX = (int)Math.floor(Math.min(x,u)) - 1, hiX = (int)Math.floor(Math.max(x,u)) + 1;
        int loY = (int)Math.floor(Math.min(y,v)) - 1, hiY = (int)Math.floor(Math.max(y,v)) + 1;
        for (int i=loX; i<=hiX; ++i) {
            for (int k=loY; k<=hiY; ++k) {
                IsoGridSquare s = cell.getGridSquare(i,k,z);
                if (s == null) continue; // absent air outside the checked path
                var movers = s.getMovingObjects();
                check(movers.size() <= 8, "crowded");
                for (int n=0; n<movers.size(); ++n) {
                    var o = movers.get(n);
                    if (o == helper || o == patient) {
                        check(o.getMovingSquare() == s, "duplicate_member");
                        continue;
                    }
                    float gap = width + o.getWidth() + .005f;
                    float dx = o.getX()-x, dy = o.getY()-y;
                    check(gap > width && gap <= 1f, "nearby_body");
                    if (!(nearest(dx,dy,u-x,v-y) >= gap*gap)) {
                        check(dormant != null && o.getMovingSquare() == s && dormant.recordedFloor(s),
                                "nearby_body");
                        obstructed = true;
                    }
                }
            }
        }
    }

    private static final class Refused extends RuntimeException {
        private static final long serialVersionUID = 1L;
        Refused() { super(null, null, false, false); }
    }

    private void check(boolean valid, String cause) {
        if (!valid) {
            reason = cause;
            throw new Refused();
        }
    }

    private boolean unavailable(Throwable error) {
        reason = "read_failed_" + error.getClass().getSimpleName();
        return false;
    }
}
