-- SPDX-License-Identifier: MIT
assert(AddonLoaderFixture.client and SCStoryCampfireServer,
    "LF's server code runs after shared and client code and before add-on server code")
AddonLoaderFixture.server = true
