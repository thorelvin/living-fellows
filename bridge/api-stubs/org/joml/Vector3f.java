// SPDX-License-Identifier: MIT
package org.joml;

/** Compile-only JOML vector used by vehicle physics and companion animation. */
public class Vector3f implements Vector3fc {
    public float x;
    public float y;
    public float z;

    public Vector3f() {}
    public Vector3f(float x, float y, float z) {}
    public Vector3f(Vector3fc source) {}
    public Vector3f add(float x, float y, float z) { return this; }
    public Vector3f add(Vector3fc value) { return this; }
    public float distance(Vector3fc other) { return 0; }
    public float distanceSquared(Vector3fc other) { return 0; }
    public Vector3f div(float scalar) { return this; }
    public float dot(Vector3fc other) { return 0; }
    public Vector3f fma(float scalar, Vector3fc value) { return this; }
    public boolean isFinite() { return false; }
    public float length() { return 0; }
    public Vector3f lerp(Vector3fc other, float t) { return this; }
    public Vector3f mul(float scalar) { return this; }
    public Vector3f normalize(float length) { return this; }
    public Vector3f rotate(Quaternionfc rotation) { return this; }
    public Vector3f set(float x, float y, float z) { return this; }
    public Vector3f set(Vector3fc value) { return this; }
    public Vector3f sub(Vector3fc value) { return this; }
}
