// SPDX-License-Identifier: MIT
package zombie.inventory;

/** Compile-only return type; supplied by the pinned game at runtime. */
public class ItemContainer {
    public java.util.ArrayList<InventoryItem> getItems() { return null; }
    public boolean canHumanCorpseFit(zombie.characters.IsoGameCharacter actor) { return false; }
    public boolean contains(InventoryItem item) { return false; }
    public void Remove(InventoryItem item) {}
}
