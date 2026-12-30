// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import org.joml.Quaternionf;
import org.lwjgl.util.vector.Vector3f;
import zombie.core.skinnedmodel.animation.AnimationClip;
import zombie.core.skinnedmodel.animation.Keyframe;

/** Game-thread adjustment of the private LF_Supported clip only. */
final class SCCarryHeight {
    // Build 42.23, measured with Model.vectorToWorldCoords. The solved rig
    // uses tiles, its native key positions use 1/1.5 of that length.
    private static final float FLOOR = (float)Math.sqrt(6.0);
    private final SCCarryRig rider;
    private final AnimationClip clip;
    private final int root;
    private final Keyframe[] frames;
    private final Vector3f first, last;
    private final float bx, by, bz, ux, uy, uz;
    private float x, y, z;

    static SCCarryHeight bind(SCCarryRig rider) {
        if (!rider.held() || !"LF_Supported".equals(rider.track.getName())) return null;
        int root = rider.joint("Bip01");
        if (rider.parent[root] < 0) return null;
        AnimationClip clip = rider.track.getClip();
        Keyframe[] keys = clip.getBoneFramesAt(root);
        // The clip can discard the duplicate final key.
        if (keys == null || keys.length < 1 || keys.length > 2) return null;
        for (Keyframe k : keys) {
            if (k == null || k.bone != root || k.position == null) return null;
        }
        SCCarryHeight height = new SCCarryHeight(rider, clip, root, keys);
        return height.update(0f, 0f) ? height : null;
    }

    private SCCarryHeight(SCCarryRig rider, AnimationClip clip, int root, Keyframe[] keys) {
        this.rider = rider;
        this.clip = clip;
        this.root = root;
        frames = keys;
        first = keys[0].position;
        last = keys[keys.length-1].position;
        x = bx = first.x;
        y = by = first.y;
        z = bz = first.z;
        // Inverse of the solved parent orientation maps world up to root-local up.
        var up = SCCarryRig.v(0f, FLOOR/1.5f, 0f)
                .rotate(new Quaternionf(rider.dir[rider.parent[root]]).conjugate());
        ux = up.x;
        uy = up.y;
        uz = up.z;
    }

    private boolean intact(Keyframe key, Vector3f pos) {
        return key != null && key.bone == root && key.position == pos
                && x == pos.x && y == pos.y && z == pos.z;
    }

    // Call after the physical step, before animation sampling. Both contacts
    // are solved on level ground. Translate all rider joints together once.
    boolean update(float helperZ, float patientZ) {
        float dz = helperZ - patientZ;
        if (!(Math.abs(dz) <= .32f) || !rider.held() || rider.track.getClip() != clip
                || clip.getBoneFramesAt(root) != frames || !intact(frames[0], first)
                || !intact(frames[frames.length-1], last)) return false;
        float nx = bx + ux*dz, ny = by + uy*dz, nz = bz + uz*dz;
        if (!Float.isFinite(nx) || !Float.isFinite(ny) || !Float.isFinite(nz)) return false;
        if (x == nx && y == ny && z == nz) return true;
        first.x = last.x = x = nx;
        first.y = last.y = y = ny;
        first.z = last.z = z = nz;
        return true;
    }
}
