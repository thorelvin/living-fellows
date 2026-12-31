// SPDX-License-Identifier: MIT
package livingfellows.bridge;

/** Who is drawn when a wall comes between a person and the player. */
public final class SCWallSightTest {
    private static final long MILLI = 1_000_000L;

    private static void require(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }

    /** Draw a frame every 20 ms and return the last strength. */
    private static float draw(SCWallSight sight, boolean seen, long from, long millis) {
        float strength = -1f;
        for (long at = 0; at <= millis; at += 20) strength = sight.advance(0, seen, (from + at) * MILLI);
        return strength;
    }

    public static void main(String[] arguments) {
        SCWallSight sight = new SCWallSight();
        require(sight.current(0) == 1f, "drawn as usual before the first frame");
        require(sight.advance(0, false, 5_000 * MILLI) == 0f, "a person first met behind a wall is not drawn");
        require(sight.current(0) == 0f && sight.current(1) == 1f, "each player has their own view");
        float early = draw(sight, true, 5_020, 100);
        require(early > 0f && early < 1f, "coming into sight fades in");
        require(draw(sight, true, 5_140, 400) == 1f, "and ends fully drawn");
        require(draw(sight, false, 5_560, 400) == 1f, "a short break in sight does not flicker");
        float late = draw(sight, false, 5_980, 200);
        require(late > 0f && late < 1f, "then the person fades out");
        require(draw(sight, false, 6_200, 400) == 0f, "and is gone");
        require(sight.recent(0, 6_700 * MILLI) && !sight.recent(0, 9_000 * MILLI) && !sight.recent(1, 6_700 * MILLI),
                "a person nobody tries to draw is told apart");
        require(sight.advance(0, true, 60_000 * MILLI) == 1f, "no fade after a time off screen");
        require(sight.advance(0, false, 120_000 * MILLI) == 0f, "nor a stale figure behind a wall");
        require(sight.advance(-1, false, 1L) == 1f && sight.advance(9, false, 1L) == 1f,
                "an unknown view is drawn as usual");
        System.out.println("WALL_SIGHT_PASS");
    }
}
