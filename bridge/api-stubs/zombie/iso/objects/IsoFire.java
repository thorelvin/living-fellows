// SPDX-License-Identifier: MIT
package zombie.iso.objects;

import zombie.iso.IsoGridSquare;
import zombie.iso.IsoObject;

public class IsoFire extends IsoObject {
    public int age;
    public int spreadDelay;
    public int spreadTimer;
    public boolean smoke;

    public static boolean CanAddFire(IsoGridSquare square, boolean force) { return false; }
}
