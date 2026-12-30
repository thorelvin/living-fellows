// SPDX-License-Identifier: MIT
package org.joml;

public class Quaternionf implements Quaternionfc {
    public float x;
    public float y;
    public float z;
    public float w;

    public Quaternionf() {}
    public Quaternionf(float x, float y, float z, float w) {}
    public Quaternionf(Quaternionfc source) {}
    public Quaternionf conjugate() { return this; }
    public boolean isFinite() { return false; }
    public Quaternionf mul(Quaternionfc right) { return this; }
    public Quaternionf normalize() { return this; }
    public Quaternionf premul(Quaternionfc left) { return this; }
    public Quaternionf rotationTo(Vector3fc from, Vector3fc to) { return this; }
    public Quaternionf set(Quaternionfc source) { return this; }
}
