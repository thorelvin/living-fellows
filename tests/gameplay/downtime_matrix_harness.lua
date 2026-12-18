-- SPDX-License-Identifier: MIT
local M = assert(SC_DOWNTIME_MATRIX)
M.lifecycle()
M.finish()
M.cancelAndFail()
M.holdAndSave()
M.finalize()
