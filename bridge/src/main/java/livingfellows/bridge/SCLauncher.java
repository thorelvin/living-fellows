// SPDX-License-Identifier: MIT
package livingfellows.bridge;

import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.util.Arrays;

/** Reversible normal-launch wrapper configured through ProjectZomboid64.json. */
public final class SCLauncher {
    private SCLauncher() {}

    public static void main(String[] arguments) throws Throwable {
        if (Arrays.asList(arguments).contains("--sc-bridge-smoke-test")) {
            System.out.println("SC_BRIDGE_LAUNCHER_SMOKE_PASS protocol=" + SCBridge.PROTOCOL);
            return;
        }
        if (Arrays.equals(arguments, new String[]{"--sc-bridge-game-version"})) {
            System.out.println("SC_BRIDGE_GAME_VERSION=" + SCGameVersion.detected());
            return;
        }

        SCBootstrap.start();
        Class<?> mainScreen = Class.forName("zombie.gameStates.MainScreenState");
        Method main = mainScreen.getMethod("main", String[].class);
        try {
            main.invoke(null, (Object) arguments);
        } catch (InvocationTargetException failure) {
            throw failure.getCause();
        }
    }
}
