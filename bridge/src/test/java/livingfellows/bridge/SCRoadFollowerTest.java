// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import java.util.HashMap;

/**
 * Route following, wreck avoidance and turning round, driven through the same
 * stack the bridge uses (SCRoadFollower, SCDriveControl, SCLaneScan) with a
 * simple bicycle-model car on a synthetic road. Real Build 42 physics differs;
 * the live -DrivingProbe -DrivingRoute run checks the real thing.
 */
public final class SCRoadFollowerTest {
    private static int checks;
    private static java.security.MessageDigest commandDigest;

    private static void recordCommand(SCRoadFollower.Command command) {
        if (commandDigest == null) return;
        commandDigest.update(java.nio.ByteBuffer.allocate(12)
                .putInt(Math.round(command.steering * 10000.0f))
                .putInt(Math.round(command.targetKmh * 10000.0f))
                .putInt(command.maneuver ? 1 : 0).array());
    }

    /** Pinned on 0.27.34's unchanged code before the corner implementation. */
    private static void fingerprint(String name, String expected, Runnable scenario) {
        try { commandDigest = java.security.MessageDigest.getInstance("SHA-256"); }
        catch (java.security.NoSuchAlgorithmException impossible) { throw new AssertionError(impossible); }
        scenario.run();
        String actual = java.util.HexFormat.of().formatHex(commandDigest.digest());
        commandDigest = null;
        if (Boolean.getBoolean("recordFingerprints")) {
            System.out.println("DRIVING_FINGERPRINT " + name + "=" + actual);
        } else {
            require(expected.equals(actual), name + " command stream changed: " + actual);
        }
    }

    private static void require(boolean condition, String message) {
        checks++;
        if (!condition) throw new AssertionError(message);
    }

    /** Road y 97..104 (8 wide), grass shoulders, solid beyond, unloaded past the ends. */
    private static final class Road implements SCLaneScan.World {
        final HashMap<Long, Integer> kinds = new HashMap<>();
        /** First and last open row: the verges by default, the road alone when walled. */
        int firstOpen = 95;
        int lastOpen = 106;
        int endX = 120;

        static long key(int x, int y) {
            return ((long) x << 32) ^ (y & 0xffffffffL);
        }

        Road block(int x0, int x1, int y0, int y1, int kind) {
            for (int x = x0; x <= x1; x++) {
                for (int y = y0; y <= y1; y++) kinds.put(key(x, y), kind);
            }
            return this;
        }

        Road clear(int x0, int x1, int y0, int y1) {
            for (int x = x0; x <= x1; x++) {
                for (int y = y0; y <= y1; y++) kinds.remove(key(x, y));
            }
            return this;
        }

        @Override
        public int squareKind(int x, int y, int z) {
            if (x < 0 || x >= endX) return SCLaneScan.UNLOADED;
            if (y < firstOpen || y > lastOpen) return SCLaneScan.SOLID;
            return kinds.getOrDefault(key(x, y), SCLaneScan.CLEAR);
        }

        @Override
        public boolean edgeBlocked(int fromX, int fromY, int toX, int toY, int z) {
            return false;
        }
    }

    /** Bicycle model: positive steering turns right, and reversing turns the other way. */
    private static final class Car {
        static final float WHEELBASE = 2.7f;
        static final float MAX_STEER = (float) Math.toRadians(32.0);
        static final float STEER_RATE = (float) Math.toRadians(90.0);
        static final float HALF_WIDTH = 0.95f;
        static final float HALF_LENGTH = 2.4f;
        float x;
        float y;
        float heading;
        float speed;
        float wheel;
        /**
         * Something the lane scan cannot see (a wall corner beside the front
         * wheel) holds the car against forward motion until it has backed off
         * this far; NaN never releases.
         */
        float pinRelease = -1.0f;
        float pinX;
        float pinY;

        Car(float x, float y, float heading) {
            this.x = x;
            this.y = y;
            this.heading = heading;
        }

        float kmh() {
            return speed * 3.6f;
        }

        void pin(float release) {
            pinRelease = release;
            pinX = x;
            pinY = y;
        }

        boolean pinned() {
            return pinRelease == pinRelease && pinRelease >= 0.0f
                    || pinRelease != pinRelease;
        }

        void step(SCDriveControl.Input input, float dt) {
            float wanted = input.steering() * MAX_STEER;
            float change = Math.max(-STEER_RATE * dt, Math.min(STEER_RATE * dt, wanted - wheel));
            wheel += change;
            if (input.brake()) {
                speed = approachZero(speed, 6.0f * dt);
            } else if (input.forward()) {
                speed = speed < -0.1f ? approachZero(speed, 6.0f * dt) : speed + 2.5f * dt;
            } else if (input.backward()) {
                speed = speed > 0.1f ? approachZero(speed, 6.0f * dt) : speed - 2.0f * dt;
            } else {
                speed = approachZero(speed, 1.0f * dt);
            }
            speed = Math.max(-6.0f / 3.6f, Math.min(60.0f / 3.6f, speed));
            if (pinned() && speed > 0.0f) speed = 0.0f;
            heading += speed / WHEELBASE * (float) Math.tan(wheel) * dt;
            x += speed * (float) Math.cos(heading) * dt;
            y += speed * (float) Math.sin(heading) * dt;
            if (pinRelease == pinRelease && pinRelease >= 0.0f
                    && Math.hypot(x - pinX, y - pinY) >= pinRelease) pinRelease = -1.0f;
        }

        static float approachZero(float value, float amount) {
            if (value > 0.0f) return Math.max(0.0f, value - amount);
            return Math.min(0.0f, value + amount);
        }

        boolean peopleCount;

        /** Any part of the body inside a blocking square. */
        boolean collides(SCLaneScan.World world) {
            float fx = (float) Math.cos(heading);
            float fy = (float) Math.sin(heading);
            for (int along = -2; along <= 2; along++) {
                for (int side = -1; side <= 1; side++) {
                    float px = x + fx * HALF_LENGTH * along / 2.0f - fy * HALF_WIDTH * side;
                    float py = y + fy * HALF_LENGTH * along / 2.0f + fx * HALF_WIDTH * side;
                    int kind = world.squareKind((int) Math.floor(px), (int) Math.floor(py), 0);
                    if (kind != SCLaneScan.CLEAR
                            && (kind != SCLaneScan.CHARACTER || peopleCount)) return true;
                }
            }
            return false;
        }
    }

    /** The bridge's per-frame loop, as SCCompanionDriver runs it. */
    private static final class Drive {
        final Road road;
        SCLaneScan.World world;
        final Car car;
        final SCRoadFollower follower;
        final SCRoadFollower.Command command = new SCRoadFollower.Command();
        long nowMs;
        boolean collided;
        float maxAbsLateral;
        float maxSpeedKmh;
        float minSpeedKmh;
        String trace = "";

        Drive(Road road, Car car, SCRoadFollower follower) {
            this.road = road;
            this.world = road;
            this.car = car;
            this.follower = follower;
        }

        void run(float seconds, java.util.function.BooleanSupplier until) {
            float dt = 1.0f / 30.0f;
            for (int frame = 0; frame < seconds / dt && !until.getAsBoolean(); frame++) {
                float fx = (float) Math.cos(car.heading);
                float fy = (float) Math.sin(car.heading);
                SCLaneScan.Result front = SCLaneScan.scan(world, car.x, car.y, 0, fx, fy,
                        Car.HALF_WIDTH, Car.HALF_LENGTH + 0.1f,
                        SCCompanionDriver.lookAheadFor(follower.cruiseKmh()));
                SCLaneScan.Result rear = SCLaneScan.scan(world, car.x, car.y, 0, -fx, -fy,
                        Car.HALF_WIDTH, Car.HALF_LENGTH + 0.1f, 4.0f);
                float frontDistance = front.blocked ? front.distance : -1.0f;
                float rearDistance = rear.blocked ? rear.distance : -1.0f;
                follower.update(world, car.x, car.y, 0, fx, fy, car.kmh(), Car.HALF_WIDTH,
                        Car.HALF_LENGTH, frontDistance, rearDistance, front.kind, nowMs, command);
                recordCommand(command);
                SCDriveControl.Input input = command.targetKmh < 0.0f
                        ? SCDriveControl.reverse(car.kmh(), -command.targetKmh, command.steering,
                                rearDistance)
                        : SCDriveControl.cruise(car.kmh(), command.targetKmh, command.steering,
                                frontDistance, command.maneuver
                                        ? SCDriveControl.MANEUVER_GAP_TILES
                                        : SCDriveControl.HOLD_GAP_TILES);
                car.step(input, dt);
                maxSpeedKmh = Math.max(maxSpeedKmh, car.kmh());
                minSpeedKmh = Math.min(minSpeedKmh, car.kmh());
                nowMs += (long) (dt * 1000.0f);
                if (car.collides(world)) {
                    collided = true;
                    trace = "collision at " + car.x + "," + car.y + " mode=" + follower.mode();
                    return;
                }
                if (follower.mode() == SCRoadFollower.Mode.FOLLOW) {
                    maxAbsLateral = Math.max(maxAbsLateral, Math.abs(follower.lateral()));
                }
            }
        }
    }

    private static final String ROUTE = "2,101,8;90,101,8";
    private static SCDrivePath normalRoute(String text) {
        return SCDrivePath.parse(text).withCorners(new SCDrivePath.CornerProfile(
                true, Car.HALF_WIDTH, Car.HALF_LENGTH, 2.65993f, 90, .3f, 6));
    }

    private static void pathBasics() {
        SCDrivePath path = SCDrivePath.parse("10,20,6;10.2,20,6;30,20,8;30,40,8");
        require(path != null && path.points() == 3 && Math.abs(path.length() - 40.0f) < 0.01f,
                "close points merge and the route length adds up");
        require(SCDrivePath.parse("10,20,6") == null && SCDrivePath.parse("a,b,c;1,2,3") == null
                        && SCDrivePath.parse("1,2;3,4") == null
                        && SCDrivePath.parse("-1,2,3;4,5,6") == null && SCDrivePath.parse(null) == null,
                "malformed or one-point routes are refused");
        SCDrivePath.Projection at = path.project(20.0f, 22.0f, -1, null);
        require(at.segment == 0 && Math.abs(at.along - 10.0f) < 0.01f
                        && Math.abs(at.lateral - 2.0f) < 0.01f,
                "facing east, a point to the south is on the right");
        float[] point = new float[5];
        path.pointAt(5.0f, 2.0f, point);
        require(Math.abs(point[0] - 15.0f) < 0.01f && Math.abs(point[1] - 22.0f) < 0.01f
                        && point[2] == 1.0f && point[4] == 8.0f,
                "a positive offset shifts the line to the right of travel");
        SCDrivePath back = path.reversed();
        SCDrivePath.Projection backAt = back.project(20.0f, 22.0f, -1, null);
        require(Math.abs(back.length() - path.length()) < 0.01f
                        && Math.abs(backAt.along - 30.0f) < 0.01f
                        && Math.abs(backAt.lateral + 2.0f) < 0.01f,
                "the reversed route runs the other way, so the same point is on the left");
    }

    private static Drive outbound(Road road) {
        SCRoadFollower follower = new SCRoadFollower(normalRoute(ROUTE), 10.0f, true);
        Drive drive = new Drive(road, new Car(6.0f, 103.0f, 0.0f), follower);
        drive.run(90.0f, () -> follower.mode() == SCRoadFollower.Mode.ARRIVED);
        return drive;
    }

    private static void clearRoad() {
        Drive drive = outbound(new Road());
        require(!drive.collided && drive.follower.mode() == SCRoadFollower.Mode.ARRIVED
                        && drive.follower.swerves() == 0
                        && Math.abs(drive.follower.lateral() - 2.0f) < 0.6f,
                "an open road is driven to the end in the right-hand lane: " + drive.trace
                        + " lateral=" + drive.follower.lateral());
    }

    private static void longDrivewayConnector() {
        Road road = new Road();
        road.endX = 160;
        SCRoadFollower follower = new SCRoadFollower(SCDrivePath.parse(
                "10,101,5;60,101,5;110,101,8"), 30.0f, true);
        Drive drive = new Drive(road, new Car(10.0f, 101.0f, 0.0f), follower);
        drive.run(70.0f, () -> follower.mode() == SCRoadFollower.Mode.ARRIVED);
        require(!drive.collided && follower.mode() == SCRoadFollower.Mode.ARRIVED
                        && drive.car.x > 105.0f,
                "a long checked driveway connector joins the road before arrival: "
                        + drive.trace + " x=" + drive.car.x);
    }

    private static void fastStraightAndEarlyBend() {
        Road longRoad = new Road();
        longRoad.endX = 300;
        SCRoadFollower straight = new SCRoadFollower(
                SCDrivePath.parse("2,101,8;220,101,8"), 50.0f, true);
        Drive drive = new Drive(longRoad, new Car(6.0f, 103.0f, 0.0f), straight);
        drive.run(45.0f, () -> straight.mode() == SCRoadFollower.Mode.ARRIVED);
        require(!drive.collided && straight.mode() == SCRoadFollower.Mode.ARRIVED
                        && drive.maxSpeedKmh >= 48.0f,
                "clear straight road reaches taxi cruise and stops at its end: speed="
                        + drive.maxSpeedKmh + " " + drive.trace);

        SCRoadFollower bend = new SCRoadFollower(SCDrivePath.parse(
                "10,101,8;70,101,8;70,110,8;110,110,8"), 50.0f, true);
        SCRoadFollower.Command command = bend.update(longRoad,
                35.0f, 103.0f, 0, 1.0f, 0.0f, 50.0f, 0.95f, 2.4f,
                -1.0f, -1.0f, 1000L, new SCRoadFollower.Command());
        require(bend.mode() == SCRoadFollower.Mode.FOLLOW
                        && command.targetKmh <= SCRoadFollower.AVOID_KMH,
                "at 50 km/h the first sharp bend is found within braking distance "
                        + "even when another bend follows it: target=" + command.targetKmh);
        SCRoadFollower taxiBend = new SCRoadFollower(SCDrivePath.parse(
                "10,101,8;70,101,8;70,110,8;110,110,8"), 50.0f, true, false, 2.0f);
        SCRoadFollower.Command taxiCommand = taxiBend.update(longRoad,
                35.0f, 103.0f, 0, 1.0f, 0.0f, 50.0f, 0.95f, 2.4f,
                -1.0f, -1.0f, 1000L, new SCRoadFollower.Command());
        require(Math.abs(command.targetKmh - 6.0f) < 0.01f
                        && Math.abs(taxiCommand.targetKmh - 12.0f) < 0.01f,
                "taxi corner cap doubles while normal driving stays at six: "
                        + command.targetKmh + "/" + taxiCommand.targetKmh);
    }

    private static SCRoadFollower.Command bendCommand(SCRoadFollower follower, SCDrivePath path,
            float along, float speed, long now) {
        float[] point = new float[5];
        path.pointAt(along, 0.0f, point);
        return follower.update(PARKING_ROOM, point[0], point[1], 0, point[2], point[3],
                speed, Car.HALF_WIDTH, Car.HALF_LENGTH, -1, -1, now, new SCRoadFollower.Command());
    }

    private static void committedBendDoesNotChatter() {
        SCDrivePath raw = SCDrivePath.parse("10,101,8;70,101,8;70,160,8");
        SCRoadFollower plain = new SCRoadFollower(raw, 40, false);
        require(bendCommand(plain, raw, 46, 10, 1000).targetKmh == 40,
                "a bend beyond the original braking window does not lower ordinary cruise");
        require(bendCommand(plain, raw, 46, 40, 1050).targetKmh == 6,
                "the approach still discovers a sharp bend at the original full-speed braking distance");
        require(bendCommand(plain, raw, 46, 6, 1100).targetKmh == 6
                        && bendCommand(plain, raw, 47, 12, 1150).targetKmh == 6,
                "braking and reacceleration no longer drop a discovered raw bend out of range");
        require(bendCommand(plain, raw, 62, 6, 1200).targetKmh == 40,
                "the raw bend releases to ordinary cruise after the projected vertex");
        SCRoadFollower again = new SCRoadFollower(raw, 40, false);
        require(bendCommand(again, raw, 46, 40, 1000).targetKmh == 6, "replacement fixture arms a bend");
        again.retarget(raw);
        require(bendCommand(again, raw, 46, 6, 1025).targetKmh == 6,
                "an unchanged route keeps its committed bend");
        SCDrivePath replacement = SCDrivePath.parse("10,101,8;70,101,8;70,165,8");
        again.retarget(replacement);
        require(bendCommand(again, replacement, 46, 6, 1050).targetKmh == 40,
                "a different route cannot inherit a stale bend commitment");

        SCDrivePath checked = normalRoute("10,101,8;70,101,8;70,160,8");
        require(checked.corners() == 1 && checked.corner(0).arc(), "the test route contains a checked arc");
        SCRoadFollower rounded = new SCRoadFollower(checked, 30, false);
        SCDrivePath.Corner arc = checked.corner(0);
        float approach = arc.start() - 11;
        SCRoadFollower.Command early = bendCommand(rounded, checked, approach, 30, 1000);
        require(early.cornerSpeed && early.targetKmh > 6 && early.targetKmh < 30,
                "the checked arc uses a gradual braking cap on first discovery");
        SCRoadFollower.Command slowed = bendCommand(rounded, checked, approach, 8, 1050);
        require(slowed.cornerSpeed && Math.abs(early.targetKmh - slowed.targetKmh) < 0.001f,
                "the checked cap is unchanged at the same distance after leaving the old speed window");
        float closer = bendCommand(rounded, checked, arc.start() - 5, 8, 1100).targetKmh;
        require(closer > 6 && closer < early.targetKmh, "the checked cap tapers as distance closes");
        long now = 1150;
        SCRoadFollower.Command exit = null;
        for (float along = arc.start(); along <= arc.end() + 3; along += 0.5f) {
            exit = bendCommand(rounded, checked, along, 6, now);
            now += 50;
        }
        require(exit != null && exit.targetKmh == 30 && !exit.cornerSpeed && rounded.activeCorner() == null,
                "the checked arc releases after the car has passed and aligned");
    }

    private static void oneWreck() {
        Road road = new Road().block(24, 28, 102, 103, SCLaneScan.VEHICLE);
        Drive drive = outbound(road);
        require(!drive.collided && drive.follower.mode() == SCRoadFollower.Mode.ARRIVED,
                "a wreck in the lane is driven round without touching it: " + drive.trace);
        require(drive.follower.swerves() == 1 && Math.abs(drive.follower.lateral() - 2.0f) < 0.6f,
                "one wreck is one swerve, and the car is back in its lane at the end: swerves="
                        + drive.follower.swerves() + " lateral=" + drive.follower.lateral());
        require(drive.maxAbsLateral <= 5.0f,
                "the swerve stays on the road and its verge: " + drive.maxAbsLateral);
    }

    private static void twoWrecks() {
        Road road = new Road().block(24, 28, 102, 103, SCLaneScan.VEHICLE)
                .block(52, 56, 102, 103, SCLaneScan.VEHICLE);
        Drive drive = outbound(road);
        require(!drive.collided && drive.follower.mode() == SCRoadFollower.Mode.ARRIVED
                        && drive.follower.swerves() == 2,
                "two wrecks far apart are two separate swerves with a return between: "
                        + drive.trace + " swerves=" + drive.follower.swerves());
    }

    private static void stoppedBesidePassingLane() {
        Road road = new Road().block(54, 58, 102, 104, SCLaneScan.VEHICLE);
        SCRoadFollower follower = new SCRoadFollower(SCDrivePath.parse(ROUTE), 10.0f, true);
        Drive drive = new Drive(road, new Car(49.5f, 103.0f, 0.0f), follower);
        drive.run(60.0f, () -> follower.mode() == SCRoadFollower.Mode.ARRIVED);
        require(!drive.collided && follower.mode() == SCRoadFollower.Mode.ARRIVED
                        && drive.minSpeedKmh < -0.5f,
                "a stopped car with a clear passing lane backs away from its blocked bumper before passing: "
                        + drive.trace + " x=" + drive.car.x + " y=" + drive.car.y
                        + " collided=" + drive.collided + " min=" + drive.minSpeedKmh
                        + " mode=" + follower.mode() + " backoffs=" + follower.backoffs());

        Road trappedRoad = new Road().block(54, 58, 102, 104, SCLaneScan.VEHICLE)
                .block(44, 45, 101, 105, SCLaneScan.VEHICLE);
        SCRoadFollower trappedFollower = new SCRoadFollower(SCDrivePath.parse(ROUTE), 10.0f, true);
        Drive trapped = new Drive(trappedRoad, new Car(49.5f, 103.0f, 0.0f), trappedFollower);
        trapped.run(10.0f, () -> false);
        require(!trapped.collided && trapped.minSpeedKmh > -0.1f && trappedFollower.backoffs() == 0,
                "the same passing-lane recovery cannot reverse into a car behind");
    }

    private static void staggeredRoadsideObstacles() {
        Road road = new Road().block(24, 27, 100, 102, SCLaneScan.VEHICLE)
                .block(35, 36, 97, 97, SCLaneScan.SOLID);
        SCRoadFollower follower = new SCRoadFollower(
                SCDrivePath.parse("2,101,6;90,101,6"), 30.0f, true);
        Drive drive = new Drive(road, new Car(4, 102.5f, 0), follower);
        drive.run(90, () -> follower.mode() == SCRoadFollower.Mode.ARRIVED);
        require(!drive.collided && follower.mode() == SCRoadFollower.Mode.ARRIVED,
                "a parked car followed by a roadside obstacle permits a slow staggered pass: "
                        + drive.trace + " mode=" + follower.mode() + " at=" + drive.car.x + "," + drive.car.y
                        + " offset=" + follower.offset() + " lateral=" + follower.lateral()
                        + " backoffs=" + follower.backoffs());
    }

    private static void blockedRoad() {
        Road road = new Road().block(30, 33, 95, 106, SCLaneScan.VEHICLE);
        SCRoadFollower follower = new SCRoadFollower(SCDrivePath.parse(ROUTE), 10.0f, true);
        Drive drive = new Drive(road, new Car(6.0f, 103.0f, 0.0f), follower);
        drive.run(30.0f, () -> false);
        require(!drive.collided && follower.mode() == SCRoadFollower.Mode.BLOCKED
                        && Math.abs(drive.car.kmh()) < 0.6f && drive.car.x < 30.0f - 2.4f,
                "a road blocked edge to edge stops the car short of the block: " + drive.trace
                        + " mode=" + follower.mode() + " x=" + drive.car.x);
        require(drive.minSpeedKmh > -0.1f && follower.backoffs() == 0,
                "a block the bumper scan sees is held, never backed away from: min="
                        + drive.minSpeedKmh + " backoffs=" + follower.backoffs());
        require(follower.blockedX() >= 30 && follower.blockedX() < 31
                        && follower.blockedY() >= 95 && follower.blockedY() < 107
                        && follower.blockedKind() == SCLaneScan.VEHICLE,
                "a blocked route exposes the obstruction in world coordinates, not its distance: "
                        + follower.blockedX() + "," + follower.blockedY());
        road.clear(30, 33, 95, 106);
        drive.run(60.0f, () -> follower.mode() == SCRoadFollower.Mode.ARRIVED);
        require(!drive.collided && follower.mode() == SCRoadFollower.Mode.ARRIVED,
                "once the block is gone the car drives on");
    }

    /**
     * Live 0.26.54 expedition: after a detour turn the car sat against a wall
     * corner its forward scan did not see, asked for forward for minutes, and
     * the trip gave up. A pinned car backs off once, then drives on.
     */
    private static void wedgedCarBacksOff() {
        SCRoadFollower follower = new SCRoadFollower(SCDrivePath.parse(ROUTE), 10.0f, true);
        Car car = new Car(10.0f, 103.0f, 0.0f);
        car.pin(0.6f);
        Drive drive = new Drive(new Road(), car, follower);
        drive.run(30.0f, () -> car.x > 12.0f);
        require(!drive.collided && drive.minSpeedKmh < -0.5f && car.x > 12.0f
                        && follower.backoffs() == 1 && !follower.backingOff(),
                "a car pinned by something its scan cannot see reverses once and drives on: x="
                        + car.x + " min=" + drive.minSpeedKmh + " backoffs="
                        + follower.backoffs() + " " + drive.trace);
        drive.run(30.0f, () -> car.x > 40.0f);
        require(!drive.collided && car.x > 40.0f && follower.backoffs() == 0,
                "real progress along the route earns the back-off budget back: backoffs="
                        + follower.backoffs());
    }

    private static void wedgedWithoutRoomBehind() {
        Road road = new Road().block(3, 6, 95, 106, SCLaneScan.SOLID);
        SCRoadFollower follower = new SCRoadFollower(SCDrivePath.parse(ROUTE), 10.0f, true);
        Car car = new Car(10.0f, 103.0f, 0.0f);
        car.pin(0.6f);
        Drive drive = new Drive(road, car, follower);
        drive.run(10.0f, () -> false);
        require(!drive.collided && drive.minSpeedKmh > -0.1f && follower.backoffs() == 0,
                "without room behind a pinned car holds instead of reversing into it: min="
                        + drive.minSpeedKmh + " backoffs=" + follower.backoffs());
    }

    /**
     * Live 0.27.92 taxi: a turnaround at a junction mouth ended facing along
     * the route but three tiles beside it, the nose against the corner. The
     * car sat braked until the trip replanned 512 tiles round the block.
     * Beside its line, a car stopped against scenery turns in slow legs to
     * face its lane, then follows on. Squeezed against a wall as well, the
     * rejoin gives up within its leg limit and the car holds. In its lane the
     * same scenery holds, as before.
     */
    private static void offLineCornerBacksOff() {
        // The side street the car turned through stays open behind and to
        // its left; the corner lot fills the ground ahead of the nose.
        Road road = new Road();
        road.firstOpen = 85;
        road.block(13, 30, 85, 98, SCLaneScan.SOLID);
        SCRoadFollower follower = new SCRoadFollower(SCDrivePath.parse(ROUTE), 10.0f, true);
        Car car = new Car(9.4f, 96.0f, 0.0f);
        Drive drive = new Drive(road, car, follower);
        drive.run(30.0f, () -> car.x > 13.0f);
        require(!drive.collided && car.x > 13.0f && car.y > 99.0f && drive.minSpeedKmh < -0.5f
                        && follower.backoffs() == 1 && follower.mode() == SCRoadFollower.Mode.FOLLOW,
                "a car beside its route with its nose on scenery turns once to face its lane: x="
                        + car.x + " y=" + car.y + " backoffs=" + follower.backoffs()
                        + " mode=" + follower.mode() + " " + drive.trace);
        drive.run(30.0f, () -> car.x > 40.0f);
        require(!drive.collided && car.x > 40.0f && follower.backoffs() == 0
                        && Math.abs(follower.lateral() - 2.0f) < 1.0f,
                "then it drives on in its own lane and earns the budget back: x=" + car.x
                        + " lateral=" + follower.lateral() + " backoffs=" + follower.backoffs());

        Road squeezed = new Road().block(13, 14, 95, 98, SCLaneScan.SOLID);
        SCRoadFollower boxed = new SCRoadFollower(SCDrivePath.parse(ROUTE), 10.0f, true);
        Car boxedCar = new Car(9.4f, 97.0f, 0.0f);
        Drive stuck = new Drive(squeezed, boxedCar, boxed);
        stuck.run(40.0f, () -> false);
        require(!stuck.collided && boxed.mode() == SCRoadFollower.Mode.FOLLOW
                        && boxed.backoffs() >= 1 && boxed.backoffs() <= SCRoadFollower.MAX_BACKOFFS
                        && Math.abs(boxedCar.kmh()) < 0.6f,
                "with a wall beside it too, the rejoin stays bounded and the car holds: mode="
                        + boxed.mode() + " backoffs=" + boxed.backoffs() + " kmh=" + boxedCar.kmh()
                        + " " + stuck.trace);

        Road walled = new Road().block(13, 14, 95, 106, SCLaneScan.SOLID);
        SCRoadFollower inLane = new SCRoadFollower(SCDrivePath.parse(ROUTE), 10.0f, true);
        Drive held = new Drive(walled, new Car(6.0f, 103.0f, 0.0f), inLane);
        held.run(20.0f, () -> false);
        require(!held.collided && held.minSpeedKmh > -0.1f && inLane.backoffs() == 0,
                "a car in its lane still holds before scenery across the road: min="
                        + held.minSpeedKmh + " backoffs=" + inLane.backoffs());
    }

    private static void wedgedForeverIsBounded() {
        SCRoadFollower follower = new SCRoadFollower(SCDrivePath.parse(ROUTE), 10.0f, true);
        Car car = new Car(10.0f, 103.0f, 0.0f);
        car.pin(Float.NaN);
        Drive drive = new Drive(new Road(), car, follower);
        drive.run(60.0f, () -> false);
        require(!drive.collided && follower.backoffs() == SCRoadFollower.MAX_BACKOFFS
                        && !follower.backingOff() && Math.abs(car.kmh()) < 0.6f,
                "a car that stays pinned backs off a bounded number of times, then holds: backoffs="
                        + follower.backoffs() + " kmh=" + car.kmh());
    }

    private static void newRouteBehind() {
        String route = "90,101,8;2,101,8";
        SCRoadFollower follower = new SCRoadFollower(SCDrivePath.parse(route), 10.0f, true);
        SCDrivePath newPath = follower.path();
        Drive drive = new Drive(new Road(), new Car(86.0f, 103.0f, 0.0f), follower);
        drive.run(0.1f, () -> false);
        require(follower.mode() == SCRoadFollower.Mode.TURNING && follower.turn() != null,
                "a new route behind a stopped car begins a bounded turn before pursuit");
        drive.run(120.0f, () -> follower.mode() == SCRoadFollower.Mode.ARRIVED);
        require(!drive.collided && follower.mode() == SCRoadFollower.Mode.ARRIVED
                        && drive.car.x < 6.0f && follower.path() == newPath,
                "the car turns onto the new route, keeps that route, and arrives untouched: "
                        + drive.trace + " mode=" + follower.mode() + " x=" + drive.car.x);

        SCRoadFollower rolling = new SCRoadFollower(SCDrivePath.parse(route), 10.0f, true);
        SCRoadFollower.Command command = rolling.update(new Road(), 70, 103, 0, 1, 0,
                5.0f, Car.HALF_WIDTH, Car.HALF_LENGTH, -1, -1, 0, null);
        require(rolling.turn() == null && command.targetKmh == 0.0f,
                "a rolling car brakes before a new backward route starts its turn");
        rolling.update(new Road(), 70, 103, 0, 1, 0, 2.9f,
                Car.HALF_WIDTH, Car.HALF_LENGTH, -1, -1, 1000, command);
        require(rolling.mode() == SCRoadFollower.Mode.TURNING,
                "the initial route alignment turn begins below three km/h");
        SCRoadFollower holding = new SCRoadFollower(SCDrivePath.parse(route), 0.0f, true);
        command = holding.update(new Road(), 70, 103, 0, 1, 0, 0,
                Car.HALF_WIDTH, Car.HALF_LENGTH, -1, -1, 0, null);
        require(holding.turn() == null && command.targetKmh == 0.0f,
                "a zero-cruise route holds even when it points behind the car");

        // A diagonal route needs its own direction, rather than a 180-degree flip.
        SCRoadFollower diagonal = new SCRoadFollower(
                SCDrivePath.parse("80,100,8;40,140,8"), 10.0f, true);
        diagonal.update(new Road(), 80, 100, 0, 1, 0, 0,
                Car.HALF_WIDTH, Car.HALF_LENGTH, -1, -1, 0, null);
        require(diagonal.turn() != null && Math.abs(SCTurnAround.wrap(
                        diagonal.turn().targetHeading() - (float) (3 * Math.PI / 4))) < 0.001f,
                "the initial turn targets the projected route's actual diagonal heading");

        SCRoadFollower ahead = new SCRoadFollower(SCDrivePath.parse(ROUTE), 10.0f, true);
        ahead.update(new Road(), 6, 103, 0, 1, 0, 0,
                Car.HALF_WIDTH, Car.HALF_LENGTH, -1, -1, 0, null);
        require(ahead.mode() == SCRoadFollower.Mode.FOLLOW && ahead.turn() == null,
                "a route already facing forward starts ordinary pursuit");
    }

    private static void returnBesideParkedCars() {
        Road road = new Road().block(84, 90, 105, 106, SCLaneScan.VEHICLE);
        SCRoadFollower follower = new SCRoadFollower(SCDrivePath.parse("90,101,8;2,101,8"), 10, true);
        Drive drive = new Drive(road, new Car(86,103,0), follower);
        drive.run(.1f, () -> false);
        require(drive.command.targetKmh < 0 && drive.command.steering == 0 && follower.backingOff(),
                "a return route beside a parked car first reverses straight into the checked open strip");
        drive.run(120, () -> follower.mode() == SCRoadFollower.Mode.ARRIVED);
        require(!drive.collided && follower.mode() == SCRoadFollower.Mode.ARRIVED,
                "after clearing the neighbouring car it turns and completes the return route: " + drive.trace);

        SCLaneScan.World sideCar = new SCLaneScan.World() {
            @Override public int squareKind(int x, int y, int z) {
                return x >= 87 && x <= 90 && y >= 103 && y <= 104 ? SCLaneScan.VEHICLE : SCLaneScan.CLEAR;
            }
            @Override public boolean edgeBlocked(int fx, int fy, int tx, int ty, int z) { return false; }
        };
        SCRoadFollower angled = new SCRoadFollower(SCDrivePath.parse("90,98,8;2,98,8"),10,true);
        Drive slanted = new Drive(null,new Car(86,100,(float)Math.toRadians(-70)),angled);
        slanted.world = sideCar;
        slanted.run(.1f, () -> false);
        require(slanted.command.targetKmh < 0 && angled.backingOff(),
                "a clear front bumper does not invite a large steering sweep beside a parked car");
        slanted.run(120, () -> angled.mode() == SCRoadFollower.Mode.ARRIVED);
        require(!slanted.collided && angled.mode() == SCRoadFollower.Mode.ARRIVED,
                "an angled return clears the neighbouring car before following home: " + slanted.trace);

        Road boxedRoad = new Road().block(84,90,105,106,SCLaneScan.VEHICLE)
                .block(81,82,102,104,SCLaneScan.VEHICLE);
        SCRoadFollower boxedFollower = new SCRoadFollower(SCDrivePath.parse("90,101,8;2,101,8"),10,true);
        Drive boxed = new Drive(boxedRoad,new Car(86,103,0),boxedFollower);
        boxed.run(.1f, () -> false);
        require(boxed.command.targetKmh >= 0 && !boxedFollower.backingOff() && !boxed.collided,
                "a nearby car behind prevents the initial straight backout");

        Road longRow = new Road().block(40,110,105,106,SCLaneScan.VEHICLE);
        SCRoadFollower bounded = new SCRoadFollower(SCDrivePath.parse("90,101,8;2,101,8"),10,true);
        Drive limited = new Drive(longRow,new Car(86,103,0),bounded);
        limited.run(18, () -> bounded.mode() == SCRoadFollower.Mode.TURNING);
        require(!limited.collided && limited.minSpeedKmh < -.5f
                && limited.car.x >= 77.2f && bounded.mode() == SCRoadFollower.Mode.TURNING && !bounded.backingOff(),
                "a continuous parked row cannot cause an unbounded backout: x=" + limited.car.x);
    }

    private static Drive turnAndReturn(boolean reverseWheelWrong) {
        Road road = new Road().block(24, 28, 102, 103, SCLaneScan.VEHICLE);
        Drive drive = outbound(road);
        SCRoadFollower follower = drive.follower;
        follower.beginTurn(drive.car.heading, -1, true);
        if (reverseWheelWrong) follower.turn().startWithReverseSign(-1.0f);
        // The outbound wreck is gone; two more sit in the lane for the way back.
        road.clear(24, 28, 102, 103).block(60, 64, 98, 99, SCLaneScan.VEHICLE)
                .block(30, 34, 98, 99, SCLaneScan.VEHICLE);
        drive.run(60.0f, () -> follower.mode() != SCRoadFollower.Mode.TURNING);
        return drive;
    }

    private static void perpendicularParkedDeparture() {
        // Returning from a roadside forest stop, the parked car still faces
        // west but its home route begins south. A solid verge is ahead; there
        // is real room behind and beside the car for the ordinary bounded turn.
        SCLaneScan.World forestStop = new SCLaneScan.World() {
            @Override
            public int squareKind(int x, int y, int z) {
                if (x < 0 || x >= 120 || y < 0 || y >= 200) return SCLaneScan.UNLOADED;
                boolean clearing = x >= 13 && x <= 29 && y >= 94 && y <= 110;
                boolean road = x >= 16 && x <= 27 && y >= 94 && y <= 170;
                return clearing || road ? SCLaneScan.CLEAR : SCLaneScan.SOLID;
            }

            @Override
            public boolean edgeBlocked(int fx, int fy, int tx, int ty, int z) { return false; }
        };
        SCRoadFollower follower = new SCRoadFollower(
                SCDrivePath.parse("20,100,8;20,160,8"), 10.0f, true);
        Drive drive = new Drive(null, new Car(20.0f, 100.0f, (float) Math.PI), follower);
        drive.world = forestStop;
        drive.run(0.1f, () -> false);
        boolean initiallyTurning = follower.mode() == SCRoadFollower.Mode.TURNING && follower.turn() != null;
        drive.run(120.0f, () -> follower.mode() == SCRoadFollower.Mode.ARRIVED);
        require(!drive.collided && follower.mode() == SCRoadFollower.Mode.ARRIVED && drive.car.y > 155.0f
                        && drive.minSpeedKmh < -0.5f && follower.turn() != null
                        && follower.turn().legs() <= SCTurnAround.MAX_LEGS,
                "a real bounded forward/reverse departure leaves the forest stop and follows home untouched: "
                        + drive.trace + " mode=" + follower.mode() + " at=" + drive.car.x + "," + drive.car.y);
        require(initiallyTurning,
                "a perpendicular parked departure aligns before driving into the visible solid verge");

        SCLaneScan.World rearBlocked = new SCLaneScan.World() {
            @Override
            public int squareKind(int x, int y, int z) {
                if (x >= 24 && y >= 98 && y <= 103) return SCLaneScan.SOLID;
                return forestStop.squareKind(x, y, z);
            }

            @Override
            public boolean edgeBlocked(int fx, int fy, int tx, int ty, int z) { return false; }
        };
        SCRoadFollower unsafe = new SCRoadFollower(
                SCDrivePath.parse("20,100,8;20,160,8"), 10.0f, true);
        Drive held = new Drive(null, new Car(20.0f, 100.0f, (float) Math.PI), unsafe);
        held.world = rearBlocked;
        held.run(8.0f, () -> false);
        require(!held.collided && unsafe.turn() == null && held.minSpeedKmh >= -0.1f
                        && Math.hypot(held.car.x - 20.0f, held.car.y - 100.0f) < 0.2f,
                "a constrained perpendicular departure without rear clearance holds without forcing a turn or reverse");
    }

    private static void turnRound() {
        Drive drive = turnAndReturn(false);
        SCRoadFollower follower = drive.follower;
        SCTurnAround turn = follower.turn();
        require(!drive.collided && follower.mode() == SCRoadFollower.Mode.FOLLOW
                        && turn.legs() <= SCTurnAround.MAX_LEGS && turn.legs() >= 2,
                "a three-point turn fits on the road and verge: " + drive.trace + " mode="
                        + follower.mode() + " legs=" + turn.legs() + " reason=" + turn.reason());
        require(Math.abs(SCTurnAround.wrap(drive.car.heading - (float) Math.PI))
                        <= SCTurnAround.DONE_ERROR + 0.02f,
                "after the turn the car faces back down the road: " + drive.car.heading);
        drive.run(120.0f, () -> follower.mode() == SCRoadFollower.Mode.ARRIVED);
        require(!drive.collided && follower.mode() == SCRoadFollower.Mode.ARRIVED
                        && drive.car.x < 6.0f && follower.swerves() == 2,
                "the car drives the route back, round two wrecks in its new lane: "
                        + drive.trace + " x=" + drive.car.x + " swerves=" + follower.swerves());
        Drive wrongWheel = turnAndReturn(true);
        require(!wrongWheel.collided
                        && wrongWheel.follower.mode() == SCRoadFollower.Mode.FOLLOW
                        && wrongWheel.follower.turn().reverseSign() > 0.0f,
                "a reverse wheel that turns the wrong way is noticed and flipped: "
                        + wrongWheel.trace + " mode=" + wrongWheel.follower.mode());
    }

    private static void reverseRules() {
        SCDriveControl.Input back = SCDriveControl.reverse(0.0f, 3.0f, 0.5f, -1.0f);
        require(back.backward() && !back.forward() && !back.brake() && back.steering() == 0.5f,
                "a stopped car reverses when asked");
        SCDriveControl.Input rollingOn = SCDriveControl.reverse(4.0f, 3.0f, 0.0f, -1.0f);
        require(rollingOn.brake() && !rollingOn.backward(),
                "a car still rolling forward brakes before it reverses");
        SCDriveControl.Input wall = SCDriveControl.reverse(-3.0f, 3.0f, 0.0f, 0.8f);
        require(wall.brake() && !wall.backward(),
                "reversing stops for something close behind");
        require(SCDriveControl.reverse(0.0f, 50.0f, 0.0f, -1.0f).backward()
                        && SCDriveControl.MAX_REVERSE_KMH <= 6.0f,
                "reversing stays slow whatever speed is asked");
    }

    /**
     * A junction: the main road (y 97..104, verges 95..106) meets a side
     * street (x 56..63, verges 54..65) that runs north or south from it.
     * Everything else is solid, so cutting a corner hits something.
     */
    private static final class Junction implements SCLaneScan.World {
        final boolean north;

        Junction(boolean north) {
            this.north = north;
        }

        @Override
        public int squareKind(int x, int y, int z) {
            if (x < 0 || x >= 120 || y < 0 || y >= 200) return SCLaneScan.UNLOADED;
            boolean main = y >= 95 && y <= 106 && x <= 65;
            boolean side = x >= 54 && x <= 65 && (north ? y <= 106 : y >= 95);
            return main || side ? SCLaneScan.CLEAR : SCLaneScan.SOLID;
        }

        @Override
        public boolean edgeBlocked(int fromX, int fromY, int toX, int toY, int z) {
            return false;
        }
    }

    private static void streetToStreet(boolean north) {
        Junction world = new Junction(north);
        String route = north ? "2,101,8;60,101,8;60,40,8" : "2,101,8;60,101,8;60,160,8";
        SCRoadFollower follower = new SCRoadFollower(SCDrivePath.parse(route), 10.0f, true);
        Car car = new Car(6.0f, 103.0f, 0.0f);
        Drive drive = new Drive(null, car, follower);
        drive.world = world;
        drive.run(120.0f, () -> follower.mode() == SCRoadFollower.Mode.ARRIVED);
        float wanted = north ? (float) (-Math.PI / 2.0) : (float) (Math.PI / 2.0);
        float endY = north ? 41.5f : 158.5f;
        require(!drive.collided && follower.mode() == SCRoadFollower.Mode.ARRIVED
                        && Math.abs(car.y - endY) < 3.0f
                        && Math.abs(SCTurnAround.wrap(car.heading - wanted)) < 0.35f,
                "the car turns " + (north ? "left" : "right") + " from one street into the next "
                        + "without touching the corner: " + drive.trace + " mode=" + follower.mode()
                        + " at " + car.x + "," + car.y + " heading=" + car.heading);
        require(Math.abs(follower.lateral() - 2.0f) < 0.8f,
                "after the turn it keeps to the right-hand lane of the new street: "
                        + follower.lateral());
    }

    private static void personInLane() {
        // Stopped with someone 2.5 tiles ahead: inside the cruise hold gap.
        Road road = new Road().block(30, 30, 102, 103, SCLaneScan.CHARACTER);
        SCRoadFollower follower = new SCRoadFollower(SCDrivePath.parse(ROUTE), 10.0f, true);
        Car car = new Car(30.0f - Car.HALF_LENGTH - 2.5f, 103.0f, 0.0f);
        car.peopleCount = true;
        Drive drive = new Drive(road, car, follower);
        float startX = car.x;
        drive.run(10.0f, () -> false);
        require(!drive.collided && Math.abs(car.kmh()) < 0.6f && car.x - startX < 1.0f,
                "a car stopped close behind someone in the lane waits and never touches them: "
                        + drive.trace + " moved=" + (car.x - startX));
        road.clear(30, 30, 102, 103);
        drive.run(90.0f, () -> follower.mode() == SCRoadFollower.Mode.ARRIVED);
        require(!drive.collided && follower.mode() == SCRoadFollower.Mode.ARRIVED,
                "once they step aside the car drives on: " + drive.trace + " mode=" + follower.mode());
    }

    private static void tooNarrowToTurn() {
        Road road = new Road();
        road.firstOpen = 97;
        road.lastOpen = 104;
        SCRoadFollower follower = new SCRoadFollower(SCDrivePath.parse(ROUTE), 10.0f, true);
        Drive drive = new Drive(road, new Car(6.0f, 103.0f, 0.0f), follower);
        drive.run(90.0f, () -> follower.mode() == SCRoadFollower.Mode.ARRIVED);
        follower.beginTurn(drive.car.heading, -1, true);
        drive.run(120.0f, () -> follower.mode() != SCRoadFollower.Mode.TURNING);
        require(!drive.collided && follower.mode() == SCRoadFollower.Mode.TURN_FAILED
                        && follower.turn().legs() > SCTurnAround.MAX_LEGS,
                "a road walled too tight to turn in fails the turn within its leg limit, untouched: "
                        + drive.trace + " mode=" + follower.mode() + " legs=" + follower.turn().legs());
    }

    private static void preciseParking() {
        String route = "12,101,5;25,101,5";
        SCRoadFollower edge = new SCRoadFollower(SCDrivePath.parse(route),
                5.0f, false, true);
        edge.update(new Road(), 24.15f, 101.70f, 0, 1.0f, 0.0f,
                0.0f, 1.0f, 2.4f, -1.0f, -1.0f, 1000L,
                new SCRoadFollower.Command());
        require(edge.mode() != SCRoadFollower.Mode.ARRIVED,
                "a stopped car outside the one-tile physical circle cannot report precise arrival");
        SCRoadFollower overshoot = new SCRoadFollower(SCDrivePath.parse(route),
                5.0f, false, true);
        overshoot.update(new Road(), 26.5f, 101.0f, 0, 1.0f, 0.0f,
                0.0f, 1.0f, 2.4f, -1.0f, -1.0f, 1000L,
                new SCRoadFollower.Command());
        require(overshoot.mode() != SCRoadFollower.Mode.ARRIVED,
                "projection clamping cannot hide a precise-arrival overshoot");
        SCRoadFollower follower = new SCRoadFollower(SCDrivePath.parse(route),
                5.0f, false, true);
        Drive drive = new Drive(new Road(), new Car(12.0f, 101.0f, 0.0f), follower);
        drive.run(90.0f, () -> follower.mode() == SCRoadFollower.Mode.ARRIVED);
        require(!drive.collided && follower.mode() == SCRoadFollower.Mode.ARRIVED
                        && Math.abs(drive.car.x - 25.0f) <= 0.9f
                        && Math.abs(drive.car.y - 101.0f) <= 0.75f,
                "precise parking reaches the bay without early road arrival: x="
                        + drive.car.x + " y=" + drive.car.y + " mode=" + follower.mode());
        Road obstructed = new Road().block(21, 25, 100, 102, SCLaneScan.VEHICLE);
        SCRoadFollower blocked = new SCRoadFollower(SCDrivePath.parse(route),
                5.0f, false, true);
        Drive stopped = new Drive(obstructed, new Car(12.0f, 101.0f, 0.0f), blocked);
        stopped.run(30.0f, () -> blocked.mode() == SCRoadFollower.Mode.BLOCKED);
        require(!stopped.collided && blocked.mode() == SCRoadFollower.Mode.BLOCKED
                        && blocked.swerves() == 0,
                "a blocked parking bay stops without swerving into another bay");
    }

    private static void rollingConvoyTrail() {
        SCRoadFollower follower = new SCRoadFollower(
                SCDrivePath.parse("10,101,6;30,101,6"), 50.0f, false);
        Road road = new Road();
        SCRoadFollower.Command command = new SCRoadFollower.Command();
        follower.update(road, 20.0f, 101.0f, 0, 1.0f, 0.0f,
                20.0f, 0.95f, 2.4f, -1.0f, -1.0f, 1000L, command);
        follower.retarget(SCDrivePath.parse("17,101,6;30,101,6;45,101,6"));
        follower.update(road, 21.0f, 101.0f, 0, 1.0f, 0.0f,
                20.0f, 0.95f, 2.4f, -1.0f, -1.0f, 1200L, command);
        require(follower.mode() == SCRoadFollower.Mode.FOLLOW
                        && follower.path().points() == 3 && follower.along() > 3.0f
                        && command.targetKmh > 0.0f,
                "a rolling player trail extends the route without stopping the car");
    }

    private static void convoyCommandStream() {
        Road road = new Road();
        road.endX = 700;
        Car car = new Car(20, 101, 0);
        SCRoadFollower follower = new SCRoadFollower(SCDrivePath.parse("10,101,6;100,101,6"),
                30, false);
        follower.convoy(false);
        Drive drive = new Drive(road, car, follower);
        for (int second = 0; second < 40; second++) {
            int from = Math.max(0, (int) car.x - 5);
            follower.retarget(SCDrivePath.parse(from + ",101,6;" + (from + 80) + ",101,6"));
            drive.run(1, () -> false);
        }
        require(!drive.collided && follower.mode() == SCRoadFollower.Mode.FOLLOW,
                "rolling convoy fingerprint covers a moving, repeatedly extended trail");
    }

    private static void hairpinCommandStream() {
        SCRoadFollower follower = new SCRoadFollower(
                normalRoute("100,100,8;170,100,8;100,100,8"), 10, true);
        Drive drive = new Drive(null, new Car(104, 102, 0), follower);
        drive.world = PARKING_ROOM;
        drive.run(100, () -> follower.mode() == SCRoadFollower.Mode.ARRIVED);
        require(!drive.collided, "hairpin reference stream remains finite in open room");
    }

    private static void unchangedCommandStreams() {
        fingerprint("straight", "d91c8424f04c725f0260ada608f89791b82b351f708fb390f0a794518c423497", SCRoadFollowerTest::clearRoad);
        fingerprint("wreck-passing", "51df0cca0ae4a78403f9db8a83ea6f260c5975b3c0da262ea34ab1a83208e584", SCRoadFollowerTest::oneWreck);
        fingerprint("hairpin", "4e373d321c60afeff3fddd4bb041e946bf1f6461be1434a2f9f70a446f242839", SCRoadFollowerTest::hairpinCommandStream);
        fingerprint("convoy", "e206f4c8165ed8683fb7e11d11c6b209340369f96c642ef4d50afca3dbac63e6", SCRoadFollowerTest::convoyCommandStream);
        fingerprint("final-approach", "813af02f33fa50af9d19262c0f01a72ef6955054e47de340b4bb320862095220", SCRoadFollowerTest::preciseParking);
        fingerprint("parking-alignment", "0a10115f7ce71084387bd2b7e9a17a473d38e2197e31516e02572769b3426ee4", SCRoadFollowerTest::boundedParkingAlignment);
    }

    private static final SCLaneScan.World PARKING_ROOM = new SCLaneScan.World() {
        @Override public int squareKind(int x, int y, int z) { return SCLaneScan.CLEAR; }
        @Override public boolean edgeBlocked(int fx, int fy, int tx, int ty, int z) { return false; }
    };

    private static SCRoadFollower alignment(float targetX, float targetY) {
        SCRoadFollower follower = new SCRoadFollower(SCDrivePath.parse(
                "50,100,5;" + targetX + "," + targetY + ",5"), 4.0f, false, true);
        require(follower.beginParkingAlignment(PARKING_ROOM, 50, 100, 0, 1, 0, 0,
                        Car.HALF_WIDTH, Car.HALF_LENGTH, 0).isEmpty(),
                "a stopped driver can request a bounded turn in verified loaded parking room");
        return follower;
    }

    private static void boundedParkingAlignment() {
        SCRoadFollower left = alignment(50, 85);
        require(left.turn().side() == -1 && Math.abs(left.turn().targetHeading()
                        + (float) Math.PI / 2) < 0.001f,
                "north of an east-facing car selects the shortest left turn, not 270 degrees right");
        SCRoadFollower right = alignment(50, 115);
        require(right.turn().side() == 1,
                "south of an east-facing car selects the shortest right turn");
        Drive drive = new Drive(null, new Car(50, 100, 0), left);
        drive.world = PARKING_ROOM;
        drive.run(21.0f, () -> left.mode() != SCRoadFollower.Mode.TURNING);
        float dx = 50 - drive.car.x;
        float dy = 85 - drive.car.y;
        float forward = ((float) Math.cos(drive.car.heading) * dx
                + (float) Math.sin(drive.car.heading) * dy) / (float) Math.hypot(dx, dy);
        require(!drive.collided && left.mode() == SCRoadFollower.Mode.TURNED
                        && drive.car.heading < -0.8f && drive.car.x > 51
                        && Math.hypot(drive.car.x - 50, drive.car.y - 100)
                            <= SCRoadFollower.PARKING_ALIGN_TRAVEL + 0.1f
                        && forward >= 0.75f && Math.abs(drive.car.kmh()) <= SCDriveControl.STOPPED_KMH,
                "normal pedals physically align and stop before the original forward cone is admitted: "
                        + drive.trace + " mode=" + left.mode() + " at=" + drive.car.x + "," + drive.car.y
                        + " heading=" + drive.car.heading + " dot=" + forward);

        SCRoadFollower freshBearing = alignment(50, 95);
        SCRoadFollower.Command command = freshBearing.update(PARKING_ROOM,
                55, 100, 0, 0, -1, 0, Car.HALF_WIDTH, Car.HALF_LENGTH, -1, -1, 1, null);
        require(freshBearing.mode() == SCRoadFollower.Mode.TURN_FAILED
                        && "parking_alignment_target_not_forward".equals(freshBearing.turn().reason())
                        && command.targetKmh == 0,
                "the original heading cannot hide a moved car whose current target is outside the cone");

        SCRoadFollower moving = alignment(60, 100);
        command = moving.update(PARKING_ROOM, 50, 100, 0, 1, 0, 2,
                Car.HALF_WIDTH, Car.HALF_LENGTH, -1, -1, 1, null);
        require(moving.mode() == SCRoadFollower.Mode.TURNING && command.targetKmh == 0,
                "alignment cannot complete until native braking has actually stopped the car");
        moving.update(PARKING_ROOM, 50, 100, 0, 1, 0, 0,
                Car.HALF_WIDTH, Car.HALF_LENGTH, -1, -1, 2, command);
        require(moving.mode() == SCRoadFollower.Mode.TURNED,
                "a stopped already-forward car completes without a position or heading change");

        SCRoadFollower displaced = alignment(50, 85);
        command = displaced.update(PARKING_ROOM, 56.1f, 100, 0, 1, 0, 0,
                Car.HALF_WIDTH, Car.HALF_LENGTH, -1, -1, 1, null);
        require(displaced.mode() == SCRoadFollower.Mode.TURN_FAILED
                        && "parking_alignment_displacement".equals(displaced.turn().reason())
                        && command.targetKmh == 0,
                "a parking correction cannot roam beyond its checked travel bound");
        SCRoadFollower expired = alignment(50, 85);
        command = expired.update(PARKING_ROOM, 50, 100, 0, 1, 0, 0,
                Car.HALF_WIDTH, Car.HALF_LENGTH, -1, -1,
                SCRoadFollower.PARKING_ALIGN_LIMIT_MS, null);
        require(expired.mode() == SCRoadFollower.Mode.TURN_FAILED && command.targetKmh == 0,
                "a parking correction has a fixed wall-clock deadline");
        SCRoadFollower legs = alignment(50, 85);
        for (int frame = 0; frame < 15 && legs.mode() == SCRoadFollower.Mode.TURNING; frame++) {
            command = legs.update(PARKING_ROOM, 50, 100, 0, 1, 0, 0,
                    Car.HALF_WIDTH, Car.HALF_LENGTH, 0, 0, frame * 1000L, command);
        }
        require(legs.mode() == SCRoadFollower.Mode.TURN_FAILED
                        && legs.turn().legs() <= SCRoadFollower.PARKING_ALIGN_MAX_LEGS + 1
                        && command.targetKmh == 0,
                "blocked forward and rear bumpers cannot create unbounded parking legs");

        for (int kind : new int[] { SCLaneScan.UNLOADED, SCLaneScan.TREE,
                SCLaneScan.CHARACTER, SCLaneScan.VEHICLE }) {
            SCLaneScan.World blocked = new SCLaneScan.World() {
                @Override public int squareKind(int x, int y, int z) {
                    return x == 55 && y == 100 ? kind : SCLaneScan.CLEAR;
                }
                @Override public boolean edgeBlocked(int fx, int fy, int tx, int ty, int z) { return false; }
            };
            SCRoadFollower refused = new SCRoadFollower(SCDrivePath.parse("50,100,5;50,85,5"),
                    4, false, true);
            require(!refused.beginParkingAlignment(blocked, 50, 100, 0, 1, 0, 0,
                            Car.HALF_WIDTH, Car.HALF_LENGTH, 0).isEmpty() && refused.turn() == null,
                    "unloaded, tree, human and vehicle envelopes refuse before any manoeuvre: " + kind);
            SCRoadFollower changed = alignment(50, 85);
            command = changed.update(blocked, 50, 100, 0, 1, 0, 0,
                    Car.HALF_WIDTH, Car.HALF_LENGTH, -1, -1, 100, command);
            require(changed.mode() == SCRoadFollower.Mode.TURN_FAILED && command.targetKmh == 0,
                    "new objects in checked parking room stop an in-progress correction: " + kind);
        }
        SCLaneScan.World fence = new SCLaneScan.World() {
            @Override public int squareKind(int x, int y, int z) { return SCLaneScan.CLEAR; }
            @Override public boolean edgeBlocked(int fx, int fy, int tx, int ty, int z) {
                return fx == 55 && fy == 100 && tx == 56;
            }
        };
        SCRoadFollower invalid = new SCRoadFollower(SCDrivePath.parse("50,100,5;50,85,5"),
                4, false, true);
        require(!invalid.beginParkingAlignment(fence, 50, 100, 0, 1, 0, 0,
                        Car.HALF_WIDTH, Car.HALF_LENGTH, 0).isEmpty(),
                "a fence between clear squares blocks the possible parking body envelope");
        require(!invalid.beginParkingAlignment(PARKING_ROOM, 50, 100, 0, 1, 0, 1,
                        Car.HALF_WIDTH, Car.HALF_LENGTH, 0).isEmpty()
                        && !invalid.beginParkingAlignment(PARKING_ROOM, 50, 100, 1, 1, 0, 0,
                            Car.HALF_WIDTH, Car.HALF_LENGTH, 0).isEmpty()
                        && !invalid.beginParkingAlignment(PARKING_ROOM, 50, 101, 0, 1, 0, 0,
                            Car.HALF_WIDTH, Car.HALF_LENGTH, 0).isEmpty(),
                "moving, upper-floor and over-15m targets never start a parking turn");
    }

    public static void main(String[] args) {
        unchangedCommandStreams();
        pathBasics();
        reverseRules();
        clearRoad();
        longDrivewayConnector();
        fastStraightAndEarlyBend();
        committedBendDoesNotChatter();
        oneWreck();
        twoWrecks();
        staggeredRoadsideObstacles();
        stoppedBesidePassingLane();
        blockedRoad();
        wedgedCarBacksOff();
        wedgedWithoutRoomBehind();
        wedgedForeverIsBounded();
        offLineCornerBacksOff();
        newRouteBehind();
        returnBesideParkedCars();
        perpendicularParkedDeparture();
        turnRound();
        personInLane();
        tooNarrowToTurn();
        preciseParking();
        boundedParkingAlignment();
        rollingConvoyTrail();
        streetToStreet(true);
        streetToStreet(false);
        System.out.println("ROAD_FOLLOWER_PASS checks=" + checks);
    }
}
