-- SPDX-License-Identifier: MIT
-- An inert planner ranked between Chef (10) and Preservation (20). It never
-- runs, so the golden must not change: a follower depends only on the planner
-- it names, never on whichever planner happens to rank just before it.
assert(LivingFellows.CampJobs.registerRolePlanner {
    name = "fixtureInert", role = "fixture-no-resident", rank = 15,
    owner = "FixtureInertPlanner", method = "plan",
})
