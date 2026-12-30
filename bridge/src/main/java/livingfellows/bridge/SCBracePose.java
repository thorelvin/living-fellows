// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import org.joml.Vector3f;
import static livingfellows.bridge.SCCarryRig.from;
import static livingfellows.bridge.SCCarryRig.v;

/** Support between two living people. Both actors keep their own gait.
 * Both standing rigs must be sampled together before either overlay starts. */
final class SCBracePose {
    private SCBracePose() {}

    static void compose(SCCarryRig h, SCCarryRig a, float gap) {
        if (h == a || !Float.isFinite(gap) || gap <= 0f)
            throw new IllegalArgumentException("brace geometry");

        // Counterbalance above the waist. Nothing below the Spine1 mask moves.
        h.aim("Spine1", "Neck", v(-.017f, .192f, -.026f));
        a.aim("Spine1", "Neck", v( .036f, .187f, -.044f));
        h.aim("Neck", "Head", v(.002f, .050f, -.012f));
        a.aim("Neck", "Head", v(.005f, .047f, -.024f));

        // The helper reaches round the patient's near flank from behind.
        Vector3f waist = a.at("L_Thigh").lerp(a.at("Spine1"), .57f);
        Vector3f grip = waist.add(.065f - gap, .003f, .053f);
        h.elbow("R_", grip, v(.08f, -.38f, 1f));
        h.aim("R_Hand", "R_Finger1", v(-.077f, .015f, .053f));

        // In the patient's frame the helper is to the left. Lay the elbow
        // behind and above the shoulder and let the forearm cross its top.
        // The two rays redirect the existing segments without stretching.
        Vector3f shoulder = h.at("R_UpperArm").add(gap, 0f, 0f);
        Vector3f rear = new Vector3f(shoulder).add(0f, .108f, .051f);
        a.aim("L_UpperArm", "L_Forearm", from(a.at("L_UpperArm"), rear));
        Vector3f elbow = a.at("L_Forearm");
        Vector3f front = new Vector3f(shoulder).add(.021f, .019f, -.139f);
        a.aim("L_Forearm", "L_Hand", from(elbow, front));
        a.aim("L_Hand", "L_Finger1", v(.026f, -.107f, .014f));

        // Refuse a failed reach before the caller starts either track.
        Vector3f forearm = from(elbow, a.at("L_Hand"));
        float along = from(elbow, shoulder).dot(forearm) / forearm.dot(forearm);
        Vector3f rest = new Vector3f(elbow).fma(along, forearm);
        if (!(along > 0f && along < 1f && rest.y > shoulder.y
                && rest.distance(shoulder) < .11f && h.at("R_Hand").distance(grip) < .003f))
            throw new IllegalStateException("brace support " + along + " " + rest.distance(shoulder));
    }
}
