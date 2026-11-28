// SPDX-License-Identifier: MIT
package zombie.characters.skills;

public final class PerkFactory {
    private PerkFactory() {}

    public static final class Perk {
        private final String id;

        public Perk(String id) { this.id = id; }
        public String getId() { return id; }
    }
}
