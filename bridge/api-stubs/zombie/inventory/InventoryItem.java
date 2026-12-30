// SPDX-License-Identifier: MIT
package zombie.inventory;

public class InventoryItem {
    public static boolean isHeavyItem(InventoryItem item) { return false; }
    public boolean isHumanCorpse() { return false; }
    public se.krka.kahlua.vm.KahluaTable getModData() { return null; }
    public String getFullType() { return null; }
    public int getCondition() { return 0; }
    public boolean isFavorite() { return false; }
    public int getUses() { return 0; }
    public float getAge() { return 0; }
    public int getOffAge() { return 0; }
    public int getOffAgeMax() { return 0; }
    public float getBloodLevel() { return 0; }
    public int getHaveBeenRepaired() { return 0; }
    public boolean isCooked() { return false; }
    public boolean isBurnt() { return false; }
    public boolean isActivated() { return false; }
    public int getKeyId() { return -1; }
    public int getMaxAmmo() { return 0; }
    public int getCurrentAmmoCount() { return 0; }
    public ItemContainer getContainer() { return null; }
    public boolean isHidden() { return false; }
}
