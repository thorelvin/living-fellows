-- SPDX-License-Identifier: MIT
local old = AddonLoaderFixture.result
AddonLoaderFixture.result = { calls = old and old.calls + 1 or 1 }
return AddonLoaderFixture.result
