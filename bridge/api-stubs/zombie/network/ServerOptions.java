// SPDX-License-Identifier: MIT
package zombie.network;

public class ServerOptions {
    public static final ServerOptions instance = new ServerOptions();
    public BooleanServerOption noFire;

    public static class BooleanServerOption {
        public boolean getValue() { return false; }
    }
}
