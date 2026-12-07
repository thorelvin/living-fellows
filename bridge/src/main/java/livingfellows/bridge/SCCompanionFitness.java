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

    static boolean restore(SCNativeCompanion actor, String value) {
        if (actor.isBridgeFitnessTracked() || value == null || value.length() > MAX_BYTES * 2) return false;
        int version = IsoWorld.getWorldVersion();
        String header = FORMAT + version + ":";
        if (!value.startsWith(header)) return false;

        byte[] bytes = Base64.getDecoder().decode(value.substring(header.length()));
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
