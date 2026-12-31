// SPDX-License-Identifier: MIT
package livingfellows.bridge;

/**
 * How strongly one person is drawn for each player, depending on whether a
 * wall is between them. Only the picture changes: the person keeps full alpha
 * outside the draw call, because the game slows down people with a low alpha.
 */
final class SCWallSight {
    private static final int PLAYERS = 4;
    private static final long NANOS_PER_MILLI = 1_000_000L;
    /** A person walking past a door post must not flicker. */
    static final long HOLD_NANOS = 500L * NANOS_PER_MILLI;
    static final long FADE_NANOS = 300L * NANOS_PER_MILLI;
    /** After a gap this long nobody saw the last strength, so do not fade. */
    static final long GAP_NANOS = 1_000L * NANOS_PER_MILLI;

    private final float[] strength = new float[PLAYERS];
    private final long[] drawnAt = new long[PLAYERS];
    private final long[] seenAt = new long[PLAYERS];
    private final boolean[] known = new boolean[PLAYERS];

    /** Call once per drawn frame. Returns 0 (not drawn) to 1 (as usual). */
    float advance(int player, boolean inSight, long now) {
        if (player < 0 || player >= PLAYERS) return 1.0f;
        long passed = now - drawnAt[player];
        boolean fresh = !known[player] || passed < 0L || passed > GAP_NANOS;
        if (inSight) seenAt[player] = now;
        boolean show = inSight || !fresh && now - seenAt[player] <= HOLD_NANOS;
        float target = show ? 1.0f : 0.0f;
        if (fresh) {
            strength[player] = target;
            if (!inSight) seenAt[player] = now - HOLD_NANOS - 1L;
        } else {
            float step = (float) passed / FADE_NANOS;
            strength[player] = show ? Math.min(1.0f, strength[player] + step)
                    : Math.max(0.0f, strength[player] - step);
        }
        known[player] = true;
        drawnAt[player] = now;
        return strength[player];
    }

    /** Whether the game tried to draw this person a moment ago. */
    boolean recent(int player, long now) {
        return player >= 0 && player < PLAYERS && known[player]
                && now - drawnAt[player] <= GAP_NANOS;
    }

    /** The strength of the last drawn frame, for the shadow. */
    float current(int player) {
        return player < 0 || player >= PLAYERS || !known[player] ? 1.0f : strength[player];
    }
}
