// SPDX-License-Identifier: MIT
package zombie.ai.states;

import zombie.ai.State;
import zombie.iso.IsoGridSquare;
import zombie.iso.IsoObject;

/** Compile-only Build 42 vertical climb parameters. */
public final class ClimbState extends State {
    public static final Param<IsoObject> CLIMBING_LADDER = new Param<>();

    public static class ClimbData {
        public float targetClimbHeight;
        public IsoObject climbTargetIsoObject;
        public IsoGridSquare targetGridSquare;
        public ClimbStatus exitBlocked;
    }

    public enum ClimbStatus { OPEN_WINDOW, WINDOW_FRAME }
}
