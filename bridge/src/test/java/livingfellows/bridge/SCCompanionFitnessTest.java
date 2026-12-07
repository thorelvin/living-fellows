// SPDX-License-Identifier: MIT
package livingfellows.bridge;

/** Snapshot header rules; live runs verify the stock decode and soreness. */
public final class SCCompanionFitnessTest {
    private static int checks;
    private static void check(boolean okay, String reason) {
        checks++;
        if (!okay) throw new AssertionError(reason);
    }
    public static void main(String[] args) {
        check(SCCompanionFitness.snapshotVersion("LF1:244:QUJD", 244) == 244, "same game version reads");
        check(SCCompanionFitness.snapshotVersion("LF1:243:QUJD", 244) == 243,
                "a game update keeps an older snapshot, decoded under its own version");
        check(SCCompanionFitness.snapshotVersion("LF1:245:QUJD", 244) == -1, "a newer game's snapshot is refused");
        check(SCCompanionFitness.snapshotVersion("LF1:0:QUJD", 244) == -1, "version zero is refused");
        check(SCCompanionFitness.snapshotVersion("LF1:+5:QUJD", 244) == -1, "signs are refused");
        check(SCCompanionFitness.snapshotVersion("LF1:1234567890:QUJD", 244) == -1, "overlong versions are refused");
        check(SCCompanionFitness.snapshotVersion("LF1::QUJD", 244) == -1, "an empty version is refused");
        check(SCCompanionFitness.snapshotVersion("LF2:244:QUJD", 244) == -1, "another format is refused");
        check(SCCompanionFitness.snapshotVersion("LF1:244", 244) == -1, "a header without payload separator is refused");
        check(SCCompanionFitness.snapshotVersion(null, 244) == -1, "null is refused");
        System.out.println("COMPANION_FITNESS_PASS checks=" + checks);
    }
}
