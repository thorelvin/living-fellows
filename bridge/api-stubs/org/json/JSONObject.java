// SPDX-License-Identifier: MIT
package org.json;

import java.util.Set;

/** Compile-only signatures from the game's bundled JSON library. */
public class JSONObject {
    public JSONObject(String text) {}
    public Set<String> keySet() { return Set.of(); }
    public Object opt(String key) { return null; }
}
