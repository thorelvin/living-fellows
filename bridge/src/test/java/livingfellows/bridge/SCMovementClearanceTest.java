// SPDX-License-Identifier: MIT
package livingfellows.bridge;

/** Geometry rules for walking out of an obstacle and crossing an upper stair edge. */
public final class SCMovementClearanceTest {
    private static int checks;

    private static void require(boolean condition, String message) {
        checks++;
        if (!condition) throw new AssertionError(message);
    }

    public static void main(String[] args) {
        require(SCNativeCompanion.movementLeavesObstacle(false, true, true),
                "a clear sweep is always allowed");
        require(SCNativeCompanion.movementLeavesObstacle(false, false, false),
                "a clear sweep does not depend on the stand points");
        require(!SCNativeCompanion.movementLeavesObstacle(true, true, true),
                "a companion standing free must not walk into an obstacle");
        require(!SCNativeCompanion.movementLeavesObstacle(true, true, false),
                "a step into a spot it cannot stand on stays blocked");
        require(SCNativeCompanion.movementLeavesObstacle(true, false, true),
                "a companion wedged in furniture may step to free ground");
        require(!SCNativeCompanion.movementLeavesObstacle(true, false, false),
                "a wedged companion may not step deeper into geometry");
        // Only the exact high endpoint is an exception to the projection height.
        require(SCRescueGround.upperEdge(10745f, 10745, 1f, 0), "exact upper edge");
        require(SCRescueGround.upperEdge(9409f, 9409, 3f, 2), "upper storey edge");
        require(!SCRescueGround.upperEdge(Math.nextUp(10745f), 10745, 1f, 0), "inside the tread");
        require(!SCRescueGround.upperEdge(Math.nextDown(10745f), 10745, 1f, 0), "on the landing");
        require(!SCRescueGround.upperEdge(10745f, 10745, Math.nextUp(1f), 0), "above the edge");
        require(!SCRescueGround.upperEdge(10745f, 10745, Math.nextDown(1f), 0), "below the edge");
        // At an exact edge, the stock walk may still be over the opening
        // on its first step strictly inside. The ramp must be dropping.
        float x = 10745f, step = x + 19f / 1024f;
        require(SCRescueGround.continuesUpperEdge(x, 10745, 1f, 0, step, .99567f),
                "one forward stride from the exact border");
        require(SCRescueGround.continuesUpperEdge(9409f, 9409, 3f, 2, Math.nextUp(9409f), 2.99977f),
                "one increment inward on an upper storey");
        require(SCRescueGround.continuesUpperEdge(0f, 0, 0f, -1, .06f, -.02f),
                "both inclusive limits above a basement");
        require(!SCRescueGround.continuesUpperEdge(Math.nextUp(x), 10745, 1f, 0, step, .99567f),
                "an ordinary crossing has no extra frame");
        require(!SCRescueGround.continuesUpperEdge(x, 10745, .999f, 0, step, .99567f),
                "the first height must be the upper floor");
        require(!SCRescueGround.continuesUpperEdge(x, 10745, 1f, 0, x, .99567f),
                "a stationary player cannot stay over the edge");
        require(!SCRescueGround.continuesUpperEdge(x, 10745, 1f, 0, Math.nextDown(x), .99567f),
                "the extra observation cannot step backward");
        require(!SCRescueGround.continuesUpperEdge(0f, 0, 1f, 0, Math.nextUp(.06f), .99567f),
                "the extra advance is bounded");
        require(!SCRescueGround.continuesUpperEdge(x, 10745, 1f, 0, step, 1f),
                "the second projection must descend");
        require(!SCRescueGround.continuesUpperEdge(0f, 0, 0f, -1, .01f, Math.nextDown(-.02f)),
                "the extra drop is bounded");
        require(!SCRescueGround.continuesUpperEdge(x, 10745, 1f, 0, Float.NaN, .99567f),
                "a missing step cannot extend contact");
        require(!SCRescueGround.continuesUpperEdge(x, 10745, 1f, 0, step, Float.NaN),
                "a missing height cannot extend contact");
        System.out.println("MOVEMENT_CLEARANCE_PASS checks=" + checks);
    }
}
