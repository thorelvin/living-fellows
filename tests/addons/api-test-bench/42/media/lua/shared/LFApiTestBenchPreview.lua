-- SPDX-License-Identifier: MIT
-- The bench's only look inside Living Fellows. API 1.4 is still being built,
-- so add-ons cannot ask for it yet; Living Fellows keeps a test switch that
-- opens the next version before the first add-on registers. The bench's
-- core file requires this file first. Once API 1.4 is published, this file
-- is deleted and the bench asks for 1.4 like any add-on.
local opened = false
local host = LivingFellows and LivingFellows.ApiHost
if host and type(host.preview) == "function" then
    opened = host.preview("1.4") == true
end
LFApiTestBenchPreview = { opened = opened }
return LFApiTestBenchPreview
