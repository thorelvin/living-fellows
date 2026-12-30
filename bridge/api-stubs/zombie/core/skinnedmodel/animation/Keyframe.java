// SPDX-License-Identifier: MIT
package zombie.core.skinnedmodel.animation;

import org.lwjgl.util.vector.Quaternion;
import org.lwjgl.util.vector.Vector3f;

public final class Keyframe {
    public int bone;
    public Vector3f position;
    public String boneName;
    public float time;

    public void set(Vector3f position, Quaternion rotation, Vector3f scale) {}
}
