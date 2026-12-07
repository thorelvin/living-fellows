// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import java.nio.ByteBuffer;
import java.util.Base64;
import zombie.characters.BodyDamage.Fitness;
import zombie.iso.IsoWorld;

/** Adapts only the fitness state of an owned detached companion. */
final class SCCompanionFitness {
    private static final int MAX_BYTES = 2048;
    private static final int MIN_BYTES = 5 * Integer.BYTES;
    private static final String FORMAT = "LF1:";

    private SCCompanionFitness() {}

    static String capture(SCNativeCompanion actor) {
        if (!actor.isBridgeFitnessTracked()) return null;
        ByteBuffer buffer = ByteBuffer.allocate(MAX_BYTES);
        actor.getFitness().save(buffer);
        byte[] bytes = new byte[buffer.position()];
        buffer.flip();
        buffer.get(bytes);
        return FORMAT + IsoWorld.getWorldVersion() + ":" + Base64.getEncoder().encodeToString(bytes);
    }

    /**
     * The world version a snapshot was written under, or -1 when this game
     * must not read it. The stock loader ignores the version and the trial
     * decode in restore catches a real format change, so an older game update
     * keeps a companion's soreness and habit. A newer game's snapshot is refused.
     */
    static int snapshotVersion(String value, int current) {
        if (value == null || !value.startsWith(FORMAT)) return -1;
        int colon = value.indexOf(':', FORMAT.length());
        int digits = colon - FORMAT.length();
        if (digits < 1 || digits > 9) return -1;
        for (int index = FORMAT.length(); index < colon; index++) {
            char digit = value.charAt(index);
            if (digit < '0' || digit > '9') return -1;
        }
        int version = Integer.parseInt(value.substring(FORMAT.length(), colon));
        return version >= 1 && version <= current ? version : -1;
    }

    static boolean restore(SCNativeCompanion actor, String value) {
        if (actor.isBridgeFitnessTracked() || value == null || value.length() > MAX_BYTES * 2) return false;
        int version = snapshotVersion(value, IsoWorld.getWorldVersion());
        if (version < 0) return false;

        byte[] bytes = Base64.getDecoder().decode(value.substring(value.indexOf(':', FORMAT.length()) + 1));
        if (bytes.length < MIN_BYTES || bytes.length > MAX_BYTES) return false;

        // Check the complete payload with the stock decoder before touching the live actor.
        Fitness check = new Fitness(actor);
        ByteBuffer test = ByteBuffer.wrap(bytes);
        check.load(test, version);
        if (test.hasRemaining()) return false;

        actor.getFitness().load(ByteBuffer.wrap(bytes), version);
        actor.trackBridgeFitness();
        return true;
    }
}
