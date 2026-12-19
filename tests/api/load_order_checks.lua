-- SPDX-License-Identifier: MIT
assert(AddonLoaderFixture.started and AddonLoaderFixture.result.calls == 1
    and AddonLoaderFixture.nilCalls == 1, "each registered module and load callback ran once")
