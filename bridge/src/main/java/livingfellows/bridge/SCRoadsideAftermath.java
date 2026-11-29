// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import org.joml.Vector3f;
import zombie.inventory.InventoryItem;
import zombie.inventory.ItemContainer;
import zombie.iso.IsoCell;
import zombie.iso.IsoGridSquare;
import zombie.iso.IsoObject;
import zombie.iso.objects.IsoFire;
import zombie.iso.objects.IsoFireManager;
import zombie.network.GameClient;
import zombie.network.ServerOptions;
import zombie.scripting.objects.VehicleScript;
import zombie.vehicles.BaseVehicle;
import zombie.vehicles.VehiclePart;
import zombie.vehicles.VehiclesDB2;

/** Native aftermath for the exact cars owned by the roadside encounter. */
final class SCRoadsideAftermath {
    private static final String OWNER = "SC_OddballRoadside";
    private static final String FIRE = "SC_OddballRoadsideFire";
    private static final String CORPSE = "SC_OddballRoadsideCorpse";
    private static final int DRIVER_SEAT = 0;

    private SCRoadsideAftermath() {}

    static boolean fireAllowed() {
        return !GameClient.client && !ServerOptions.instance.noFire.getValue();
    }

    static boolean matches(BaseVehicle car, String token) {
        return car != null && token != null && !token.isEmpty()
                && token.equals(car.getModData().rawget(OWNER));
    }

    static boolean stopped(BaseVehicle car) {
        float speed = car.getCurrentSpeedKmHour();
        return Float.isFinite(speed) && Math.abs(speed) <= 0.5f;
    }

    private static IsoGridSquare hoodSquare(BaseVehicle car) {
        IsoGridSquare origin = car.getSquare();
        VehicleScript script = car.getScript();
        if (origin == null || script == null) return null;
        IsoCell cell = origin.getCell();
        if (cell == null) return null;
        // The vanilla Engine interaction area stands beyond the bumper. Use
        // the forward third of the body so the flame overlaps the hood itself.
        float hood = script.getCenterOfMassOffset().z + script.getExtents().z * 0.32f;
        Vector3f position = car.getWorldPos(0, 0, hood, new Vector3f());
        if (!Float.isFinite(position.x) || !Float.isFinite(position.y)) return null;
        IsoGridSquare square = cell.getGridSquare(position.x, position.y, origin.getZ());
        return square != null && square.getChunk() != null && square.isOutside()
                && square.TreatAsSolidFloor() ? square : null;
    }

    static boolean ignite(BaseVehicle car, String token) {
        if (!matches(car, token) || !stopped(car)) return false;
        if (token.equals(car.getModData().rawget(FIRE))) return true;
        if (!fireAllowed()) return false;
        IsoGridSquare square = hoodSquare(car);
        if (square == null) return false;
        for (IsoObject object : square.getObjects()) {
            if (object instanceof IsoFire fire && token.equals(fire.getModData().rawget(FIRE))) {
                rememberFire(car, fire, token);
                return true;
            }
        }
        if (square.haveFire() || !IsoFire.CanAddFire(square, true)) return false;
        IsoFireManager.StartFire(square.getCell(), square, true, 100, 320);
        for (IsoObject object : square.getObjects()) {
            if (object instanceof IsoFire fire && !fire.smoke && fire.age == 0) {
                rememberFire(car, fire, token);
                return square.haveFire();
            }
        }
        return false;
    }

    private static void rememberFire(BaseVehicle car, IsoFire fire, String token) {
        fire.spreadDelay = 0;
        fire.spreadTimer = 0;
        fire.getModData().rawset(FIRE, token);
        car.getModData().rawset(FIRE, token);
        VehiclesDB2.instance.updateVehicle(car);
    }

    static boolean deathDone(BaseVehicle car, String token) {
        return matches(car, token) && token.equals(car.getModData().rawget(CORPSE));
    }

    static boolean finishFallDeath(SCNativeCompanion actor, BaseVehicle car, String token) {
        if (deathDone(car, token)) return true;
        if (!matches(car, token) || !stopped(car) || actor.getVehicle() != null
                || !actor.isBumpDone() || Math.abs(actor.getX() - car.getX()) > 5.0f
                || Math.abs(actor.getY() - car.getY()) > 5.0f) return false;
        actor.die();
        if (!actor.isDead() || !actor.isOnDeathDone() || !actor.isCorpseReady()) return false;
        return rememberDeath(car, token);
    }

    static boolean finishSeatedDeath(SCNativeCompanion actor, BaseVehicle car, String token) {
        if (deathDone(car, token)) return true;
        if (!matches(car, token) || !stopped(car) || GameClient.client
                || !token.equals(car.getModData().rawget(FIRE))) return false;
        VehiclePart part = car.getPartForSeatContainer(DRIVER_SEAT);
        ItemContainer seat = part == null ? null : part.getItemContainer();
        if (seat == null) return false;
        for (InventoryItem item : seat.getItems()) {
            if (item.isHumanCorpse() && token.equals(item.getModData().rawget(CORPSE))) {
                return rememberSeatedDeath(actor, car, token);
            }
        }
        if (actor.getVehicle() != car || car.getCharacter(DRIVER_SEAT) != actor
                || !seat.canHumanCorpseFit(actor)) return false;
        // This creates the ordinary death body and transfers that same body
        // and its inventory into the stock seat container in one native call.
        InventoryItem corpse = actor.becomeCorpseItem(seat, actor);
        if (corpse == null || !actor.isDead() || !actor.isOnDeathDone()
                || !actor.isCorpseReady() || !corpse.isHumanCorpse()
                || !seat.contains(corpse)) return false;
        corpse.getModData().rawset(CORPSE, token);
        return rememberSeatedDeath(actor, car, token);
    }

    private static boolean rememberSeatedDeath(
            SCNativeCompanion actor, BaseVehicle car, String token) {
        // Death clears only Della's native seat link. The doors stay closed
        // and locked and the body occupies the seat's normal cargo container.
        if (car.getCharacter(DRIVER_SEAT) == actor && !car.clearPassenger(DRIVER_SEAT)) {
            return false;
        }
        if (actor.getVehicle() == car) actor.setVehicle(null);
        return rememberDeath(car, token);
    }

    private static boolean rememberDeath(BaseVehicle car, String token) {
        car.getModData().rawset(CORPSE, token);
        VehiclesDB2.instance.updateVehicle(car);
        return true;
    }
}
