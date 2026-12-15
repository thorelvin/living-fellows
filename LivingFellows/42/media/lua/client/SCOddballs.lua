-- SPDX-License-Identifier: MIT
if type(require) == "function" then require "SCBedGeometry" end

local SC = LivingFellows
if not SC.SaveSections and type(require) == "function" then require "SCSaveSections" end
SC.Oddballs = SC.Oddballs or {}

local Oddballs = SC.Oddballs
local VERSION = 1
local SCAN_INTERVAL_MS = 30000
local SAMPLE_BUDGET = 96
local MIN_DISTANCE = 35
local MAX_DISTANCE = 90
local MAX_UNRESOLVED = 2
local MAX_SETUP_ATTEMPTS = 5
local GOLDEN_ANGLE = 2.399963229728653
local ROADSIDE_OFFSETS = { 0, -2, 2, -4, 4 }
local ROAD_DIRECTIONS = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
local SEARCH_OFFSETS = {
    { 0, 0 }, { 6, 0 }, { -6, 0 }, { 0, 6 }, { 0, -6 },
    { 6, 6 }, { 6, -6 }, { -6, 6 }, { -6, -6 },
    { 12, 0 }, { -12, 0 }, { 0, 12 }, { 0, -12 },
}

local definitions = {
    { id = "gut_cloaked_red", name = "Red Odell Pruitt",
        archetype = "oddball_roamer", kind = "roamer",
        identity = { forename = "Red", surname = "Pruitt", gender = "male",
            outfit = "Young", extras = { "Base.Hat_BandanaMask" },
            gore = 1, dirt = 0.25, visualSeed = 3100141 }, module = "OddballRed" },
    { id = "window_spiffo_kevin", name = "Kevin Dupree",
        archetype = "oddball_resident", kind = "resident",
        identity = { forename = "Kevin", surname = "Dupree", gender = "male",
            outfit = "Spiffo", extras = { "Base.Hat_Spiffo", "Base.SpiffoTail" },
            visualSeed = 3100142 }, module = "OddballSpiffo" },
    { id = "shotgun_farmer_wendell", name = "Wendell Skaggs",
        archetype = "oddball_resident", kind = "resident",
        identity = { forename = "Wendell", surname = "Skaggs", gender = "male",
            outfit = "Farmer", extras = { "Base.Hat_StrawHat" },
            visualSeed = 3100143 }, module = "OddballWendell" },
    { id = "loretta_ten_and_two", name = "Loretta Biddle",
        archetype = "oddball_resident", kind = "vehicle_resident",
        recruitment = true, trade = true, firstEligibleOffsetDays = 4,
        identity = { forename = "Loretta", surname = "Biddle",
            gender = "female", outfit = "Teacher",
            extras = { "Base.Glasses_Reading" }, dirt = 0.5,
            visualSeed = 3100224 },
        kit = { items = { "Base.Clipboard", "Base.Pencil" } },
        module = "OddballLoretta" },
    { id = "milli_tea_and_trouble", name = "Milli Wilson",
        archetype = "oddball_resident", kind = "resident",
        recruitment = true, trade = true, firstEligibleOffsetDays = 3, residentSite = true,
        identity = { forename = "Milli", surname = "Wilson",
            gender = "female", outfit = "Retiree",
            extras = { "Base.Jumper_DiamondPatternTINT",
                "Base.Trousers_WhiteTINT", "Base.Shoes_Slippers" },
            dirt = 0.1, visualSeed = 3100225 },
        module = "OddballMilli" },
    { id = "evacuation", name = "The Evacuation",
        archetype = "oddball_resident", kind = "resident",
        recruitment = false, trade = false, firstEligibleOffsetDays = 4,
        residentSite = true, roomGuard = false, memberCountMin = 2, memberCountMax = 2,
        identity = { forename = "Joy", surname = "Barrett", gender = "female",
            outfit = "Nurse", visualSeed = 3100244 },
        memberIdentities = {
            { forename = "Joy", surname = "Barrett", gender = "female",
                outfit = "Nurse", visualSeed = 3100244 },
            { forename = "Brock", surname = "Danner", gender = "male",
                outfit = "Generic02", gore = 0.75, dirt = 0.4, visualSeed = 3100245 },
        },
        memberRoles = { "nurse", "patient" }, kit = { weapon = "Base.Crowbar" },
        module = "OddballEvacuation" },
    { id = "grocery_gale_mercer", name = "Gale Mercer",
        archetype = "oddball_psycho", kind = "resident",
        trade = true, recruitment = false, firstEligibleOffsetDays = 3,
        identity = { forename = "Gale", surname = "Mercer", gender = "male",
            outfit = "GigaMart_Employee", visualSeed = 3100156 },
        module = "OddballGale" },
    { id = "butcher_ambrose_kittredge", name = "Ambrose Kittredge",
        archetype = "oddball_psycho", kind = "resident",
        recruitment = false, firstEligibleOffsetDays = 3,
        identity = { forename = "Ambrose", surname = "Kittredge",
            gender = "male", outfit = "Meat_Master", gore = 0.5,
            visualSeed = 3100157 }, module = "OddballButch" },
    { id = "gunshop_cecil_haskins", name = "Cecil Ray Haskins",
        archetype = "oddball_psycho", kind = "resident",
        trade = true, recruitment = false, firstEligibleOffsetDays = 3,
        identity = { forename = "Cecil Ray", surname = "Haskins",
            gender = "male", outfit = "Hunter", visualSeed = 3100158 },
        module = "OddballCecil" },
    { id = "checkpoint_deputy_rhonda", name = "Deputy Rhonda Vance",
        archetype = "oddball_psycho", kind = "resident", captives = true,
        recruitment = true, firstEligibleOffsetDays = 3,
        identity = { forename = "Rhonda", surname = "Vance", gender = "female",
            outfit = "Sheriff_Deputy", visualSeed = 3100144 },
        module = "OddballDeputy" },
    { id = "cult_brother_silas", name = "Brother Silas Crane",
        archetype = "oddball_psycho", kind = "resident",
        firstEligibleOffsetDays = 3, memberCountMin = 3, memberCountMax = 4,
        recruitment = false,
        identity = { forename = "Silas", surname = "Crane", gender = "male",
            outfit = "Priest", visualSeed = 3100145 },
        memberIdentities = {
            { forename = "Silas", surname = "Crane", gender = "male",
                outfit = "Priest", visualSeed = 3100145 },
            { forename = "Ada", surname = "Flint", gender = "female",
                outfit = "Cultist", visualSeed = 3100146 },
            { forename = "Jonah", surname = "Vale", gender = "male",
                outfit = "Cultist", visualSeed = 3100147 },
            { forename = "Morris", surname = "Pike", gender = "male",
                outfit = "Cultist", visualSeed = 3100148 },
        }, memberRoles = { "leader", "cultist", "cultist", "cultist" },
        module = "OddballSilas" },
    { id = "ringmaster_rusty_pell", name = "Rusty Pell",
        archetype = "oddball_psycho", kind = "resident",
        firstEligibleOffsetDays = 3, recruitment = true,
        identity = { forename = "Rusty", surname = "Pell", gender = "male",
            outfit = "CostumeWildWestClown", visualSeed = 3100149 },
        module = "OddballRusty" },
    { id = "wedding_lonnie_tackett", name = "Lonnie Tackett",
        archetype = "oddball_psycho", kind = "resident", recruitment = false,
        firstEligibleOffsetDays = 3,
        identity = { forename = "Lonnie", surname = "Tackett", gender = "male",
            outfit = "Groom", visualSeed = 3100150 },
        module = "OddballLonnie" },
    { id = "postman_virgil_toombs", name = "Virgil Toombs",
        archetype = "oddball_resident", kind = "resident", recruitment = true,
        identity = { forename = "Virgil", surname = "Toombs", gender = "male",
            outfit = "Postal", visualSeed = 3100151 },
        module = "OddballVirgil" },
    { id = "duelist_clem_sutter", name = "Clem Sutter",
        archetype = "oddball_resident", kind = "resident", recruitment = true,
        identity = { forename = "Clem", surname = "Sutter", gender = "male",
            outfit = "MallSecurity", extras = { "Base.Hat_Cowboy" },
            visualSeed = 3100152 }, module = "OddballClem" },
    { id = "sniper_purdy_clan", name = "The Purdy Clan",
        archetype = "oddball_psycho", kind = "resident",
        firstEligibleOffsetDays = 3, memberCountMin = 3, memberCountMax = 3,
        trade = true, recruitment = false,
        identity = { forename = "Harlan", surname = "Purdy", gender = "male",
            outfit = "Hunter", visualSeed = 3100153 },
        memberIdentities = {
            { forename = "Harlan", surname = "Purdy", gender = "male",
                outfit = "Hunter", visualSeed = 3100153 },
            { forename = "Ellis", surname = "Purdy", gender = "male",
                outfit = "Redneck", visualSeed = 3100154 },
            { forename = "Wade", surname = "Purdy", gender = "male",
                outfit = "Redneck", visualSeed = 3100155 },
        }, memberRoles = { "leader", "son", "son" },
        module = "OddballPurdy" },
    { id = "duchess_hollis_burkett", name = "Hollis Burkett",
        archetype = "oddball_resident", kind = "resident",
        recruitment = true, firstEligibleOffsetDays = 3,
        identity = { forename = "Hollis", surname = "Burkett",
            gender = "male", outfit = "Farmer", visualSeed = 3100159 },
        module = "OddballHollis" },
    { id = "party_room12_delbert", name = "Delbert Sloan",
        archetype = "oddball_resident", kind = "resident",
        recruitment = true, firstEligibleOffsetDays = 3,
        identity = { forename = "Delbert", surname = "Sloan",
            gender = "male", outfit = "Bathrobe",
            extras = { "Base.Hat_PartyHat_TINT" },
            visualSeed = 3100160 }, module = "OddballRoom12" },
    { id = "ranger_june_whitlock", name = "Ranger June Whitlock",
        archetype = "oddball_resident", kind = "resident",
        recruitment = true, firstEligibleOffsetDays = 3,
        identity = { forename = "June", surname = "Whitlock",
            gender = "female", outfit = "Ranger", visualSeed = 3100161 },
        module = "OddballJune" },
    { id = "knox_defense_league", name = "Knox Defense League",
        archetype = "oddball_psycho", kind = "patrol",
        memberCountMin = 4, memberCountMax = 4,
        recruitment = false, firstEligibleOffsetDays = 12,
        identity = { forename = "Orson", surname = "Keene", gender = "male",
            outfit = "PrivateMilitia", visualSeed = 3100162 },
        memberIdentities = {
            { forename = "Orson", surname = "Keene", gender = "male",
                outfit = "PrivateMilitia", visualSeed = 3100162 },
            { forename = "Buck", surname = "Ramey", gender = "male",
                outfit = "PrivateMilitia", visualSeed = 3100163 },
            { forename = "Mara", surname = "Graves", gender = "female",
                outfit = "PrivateMilitia", visualSeed = 3100164 },
            { forename = "Eldon", surname = "Price", gender = "male",
                outfit = "PrivateMilitia", visualSeed = 3100165 },
        }, memberRoles = { "leader", "inspector", "rifleman", "rifleman" },
        module = "OddballDefenseLeague" },
    { id = "doctor_vernon_ashby", name = "Dr. Vernon Ashby",
        archetype = "oddball_resident", kind = "resident",
        recruitment = false, firstEligibleOffsetDays = 9,
        identity = { forename = "Vernon", surname = "Ashby", gender = "male",
            outfit = "MadScientist", visualSeed = 3100166 },
        module = "OddballAshby" },
    { id = "sin_gluttony_bonnie", name = "Bonnie Mae Leach",
        archetype = "oddball_psycho", kind = "resident", trade = true,
        recruitment = false, firstEligibleOffsetDays = 5,
        identity = { forename = "Bonnie Mae", surname = "Leach",
            gender = "female", outfit = "Waiter_PizzaWhirled",
            visualSeed = 3100167 }, module = "OddballSins" },
    { id = "sin_greed_lyman", name = "Lyman Spurlock",
        archetype = "oddball_resident", kind = "resident", trade = true,
        recruitment = false, firstEligibleOffsetDays = 5,
        identity = { forename = "Lyman", surname = "Spurlock",
            gender = "male", outfit = "Classy", visualSeed = 3100168 },
        module = "OddballSins" },
    { id = "sin_sloth_harlan", name = "Harlan Goode",
        archetype = "oddball_resident", kind = "resident", trade = true,
        recruitment = false, firstEligibleOffsetDays = 5,
        identity = { forename = "Harlan", surname = "Goode",
            gender = "male", outfit = "Bathrobe", visualSeed = 3100169 },
        module = "OddballSins" },
    { id = "sin_wrath_duane", name = "Duane Sykes",
        archetype = "oddball_psycho", kind = "resident",
        recruitment = true, firstEligibleOffsetDays = 5,
        identity = { forename = "Duane", surname = "Sykes",
            gender = "male", outfit = "BoxingRed", visualSeed = 3100170 },
        module = "OddballSins" },
    { id = "sin_pride_darlene", name = "Darlene Vickers",
        archetype = "oddball_resident", kind = "resident",
        recruitment = false, firstEligibleOffsetDays = 5,
        identity = { forename = "Darlene", surname = "Vickers",
            gender = "female", outfit = "Classy", visualSeed = 3100171 },
        module = "OddballSins" },
    { id = "christmas_kris_kimbrough", name = "Kris Kimbrough",
        archetype = "oddball_psycho", kind = "resident",
        recruitment = false, firstEligibleOffsetDays = 6,
        identity = { forename = "Kris", surname = "Kimbrough",
            gender = "male", outfit = "Santa", visualSeed = 3100172 },
        module = "OddballKris" },
    { id = "peddler_mister_ebb", name = "Mister Ebb",
        archetype = "oddball_roamer", kind = "roamer", trade = true,
        recruitment = false, firstEligibleOffsetDays = 5,
        identity = { forename = "Mister", surname = "Ebb", gender = "male",
            outfit = "Trader", extras = { "Base.Hat_GasMask" },
            visualSeed = 3100173 }, module = "OddballEbb" },
    { id = "dewey_prentice_hollowell", name = "Prentice Hollowell",
        archetype = "oddball_roamer", kind = "roamer",
        recruitment = true, firstEligibleOffsetDays = 6,
        identity = { forename = "Prentice", surname = "Hollowell",
            gender = "male", outfit = "Classy",
            extras = { "Base.Hat_Fedora" }, visualSeed = 3100174 },
        module = "OddballPrentice" },
    { id = "watcher_pettigrew_lusk", name = "Pettigrew Lusk",
        archetype = "oddball_resident", kind = "resident",
        recruitment = false, firstEligibleOffsetDays = 8,
        identity = { forename = "Pettigrew", surname = "Lusk",
            gender = "male", outfit = "OfficeWorker",
            extras = { "Base.Hat_TinFoilHat" }, visualSeed = 3100175 },
        module = "OddballLusk" },
    { id = "seer_aunt_velma_crisp", name = "Aunt Velma Crisp",
        archetype = "oddball_resident", kind = "resident",
        recruitment = true, firstEligibleOffsetDays = 7,
        identity = { forename = "Velma", surname = "Crisp",
            gender = "female", outfit = "Gaudy", visualSeed = 3100176 },
        module = "OddballVelma" },
    { id = "fan_corey_biggs", name = "Corey Biggs",
        archetype = "oddball_roamer", kind = "witness",
        recruitment = true, firstEligibleOffsetDays = 0,
        identity = { forename = "Corey", surname = "Biggs",
            gender = "male", outfit = "Student", visualSeed = 3100177 },
        module = "OddballCorey" },
    { id = "knight_sir_dwight", name = "Sir Dwight of Muldraugh",
        archetype = "oddball_roamer", kind = "knight",
        recruitment = true, firstEligibleOffsetDays = 8,
        identity = { forename = "Dwight", surname = "Muldraugh",
            gender = "male", outfit = "ArmorTest_Metal",
            visualSeed = 3100178 }, module = "OddballDwight" },
    { id = "trickster_lucky_royce", name = "Lucky Royce Pickett",
        archetype = "oddball_roamer", kind = "trickster",
        recruitment = true, firstEligibleOffsetDays = 9,
        identity = { forename = "Royce", surname = "Pickett",
            gender = "male", outfit = "Thug", visualSeed = 3100179 },
        module = "OddballRoyce" },
    { id = "sniper_old_mose_calloway", name = "Old Mose Calloway",
        archetype = "oddball_psycho", kind = "mose",
        recruitment = false, firstEligibleOffsetDays = 10,
        identity = { forename = "Mose", surname = "Calloway",
            gender = "male", outfit = "Ghillie", visualSeed = 3100180 },
        module = "OddballMose" },
    { id = "preacher_reverend_amos", name = "Reverend Amos Teague",
        archetype = "oddball_resident", kind = "resident",
        recruitment = false, trade = true,
        firstEligibleOffsetDays = 10,
        identity = { forename = "Amos", surname = "Teague",
            gender = "male", outfit = "Priest", visualSeed = 3100181 },
        module = "OddballAmos" },
    { id = "slot_lester_voss", name = "Lester Voss",
        archetype = "oddball_resident", kind = "resident",
        trade = true, recruitment = false, memberCountMin = 2,
        memberCountMax = 2, firstEligibleOffsetDays = 10,
        identity = { forename = "Lester", surname = "Voss", gender = "male",
            outfit = "Bathrobe", visualSeed = 3100182 },
        memberIdentities = {
            { forename = "Lester", surname = "Voss", gender = "male",
                outfit = "Bathrobe", visualSeed = 3100182 },
            { forename = "Martha", surname = "Voss", gender = "female",
                outfit = "OfficeWorkerSkirt", visualSeed = 3100183 },
        }, memberRoles = { "husband", "trader" },
        module = "OddballLester" },
    { id = "silver_visitors_fellowship", name = "Fellowship of the Silver Visitors",
        archetype = "oddball_resident", kind = "visitors",
        memberCountMin = 3, memberCountMax = 4,
        recruitment = false, firstEligibleOffsetDays = 11,
        identity = { forename = "Elias", surname = "Sutton", gender = "male",
            outfit = "Generic01", extras = { "Base.Hat_TinFoilHat" },
            visualSeed = 3100184 },
        memberIdentities = {
            { forename = "Elias", surname = "Sutton", gender = "male",
                outfit = "Generic01", extras = { "Base.Hat_TinFoilHat" },
                visualSeed = 3100184 },
            { forename = "Nora", surname = "Bell", gender = "female",
                outfit = "Generic03", extras = { "Base.Hat_TinFoilHat" },
                visualSeed = 3100185 },
            { forename = "Caleb", surname = "Sutton", gender = "male",
                outfit = "Generic04", extras = { "Base.Hat_TinFoilHat" },
                visualSeed = 3100186 },
            { forename = "June", surname = "Bell", gender = "female",
                outfit = "Generic05", extras = { "Base.Hat_TinFoilHat" },
                visualSeed = 3100187 },
        }, memberRoles = { "leader", "believer", "believer", "believer" },
        module = "OddballVisitors" },
    { id = "tupelo_boys", name = "The Tupelo Boys",
        archetype = "oddball_resident", kind = "resident",
        memberCountMin = 3, memberCountMax = 4,
        recruitment = true, firstEligibleOffsetDays = 11,
        identity = { forename = "Ray Lee", surname = "Toller", gender = "male",
            outfit = "Gaudy", extras = { "Base.Glasses_Aviators" },
            visualSeed = 3100188 },
        memberIdentities = {
            { forename = "Ray Lee", surname = "Toller", gender = "male",
                outfit = "Gaudy", extras = { "Base.Glasses_Aviators" },
                visualSeed = 3100188 },
            { forename = "Jerry", surname = "Blue", gender = "male",
                outfit = "Rocker", extras = { "Base.Glasses_Aviators" },
                visualSeed = 3100189 },
            { forename = "Otis", surname = "King", gender = "male",
                outfit = "Gaudy", extras = { "Base.Glasses_Aviators" },
                visualSeed = 3100190 },
            { forename = "Hank", surname = "Lee", gender = "male",
                outfit = "Rocker", extras = { "Base.Glasses_Aviators" },
                visualSeed = 3100191 },
        }, memberRoles = { "leader", "guard", "musician", "guard" },
        module = "OddballTupelo" },
    { id = "rosewood_auxiliary", name = "Rosewood Baptist Ladies' Auxiliary",
        archetype = "oddball_resident", kind = "resident",
        memberCountMin = 3, memberCountMax = 3,
        trade = true, recruitment = true,
        firstEligibleOffsetDays = 11,
        identity = { forename = "Dorothy", surname = "Raines",
            gender = "female", outfit = "Retiree", visualSeed = 3100192 },
        memberIdentities = {
            { forename = "Dorothy", surname = "Raines", gender = "female",
                outfit = "Retiree", visualSeed = 3100192 },
            { forename = "Evelyn", surname = "Price", gender = "female",
                outfit = "Retiree", visualSeed = 3100193 },
            { forename = "Opal", surname = "Mercer", gender = "female",
                outfit = "Retiree", visualSeed = 3100194 },
        }, memberRoles = { "leader", "baker", "quiet_baker" },
        module = "OddballAuxiliary" },
    { id = "doctor_pest", name = "Doctor Pest",
        archetype = "oddball_resident", kind = "rival_pair",
        recruitment = true, firstEligibleOffsetDays = 12,
        identity = { forename = "Doctor", surname = "Pest", gender = "male",
            outfit = "ExterminatorSuited", visualSeed = 3100195 },
        module = "OddballRivals" },
    { id = "bluegrass_bolt", name = "The Bluegrass Bolt",
        archetype = "oddball_resident", kind = "paired_only",
        recruitment = true, firstEligibleOffsetDays = 12,
        identity = { forename = "Bluegrass", surname = "Bolt",
            gender = "male", outfit = "CostumeUppermostFirearm",
            extras = { "Base.Glasses_Aviators" },
            visualSeed = 3100196 }, module = "OddballRivals" },
    { id = "bledsoe_brothers_still", name = "The Bledsoe Brothers",
        archetype = "oddball_resident", kind = "resident",
        memberCountMin = 2, memberCountMax = 2,
        trade = true, recruitment = false,
        firstEligibleOffsetDays = 12,
        identity = { forename = "Coy", surname = "Bledsoe",
            gender = "male", outfit = "Redneck", visualSeed = 3100197 },
        memberIdentities = {
            { forename = "Coy", surname = "Bledsoe", gender = "male",
                outfit = "Redneck", visualSeed = 3100197 },
            { forename = "Dale", surname = "Bledsoe", gender = "male",
                outfit = "Farmer", visualSeed = 3100198 },
        }, memberRoles = { "distiller", "guard" },
        module = "OddballBledsoe" },
    { id = "werewolf_dalton_reese", name = "Dalton Reese",
        archetype = "oddball_resident", kind = "resident",
        recruitment = false, firstEligibleOffsetDays = 12,
        identity = { forename = "Dalton", surname = "Reese",
            gender = "male", outfit = "Hunter", visualSeed = 3100199 },
        module = "OddballWerewolf" },
    { id = "cameraman_skeeter_bowles", name = "Skeeter Bowles",
        archetype = "oddball_roamer", kind = "challenge",
        recruitment = false, firstEligibleOffsetDays = 8,
        identity = { forename = "Skeeter", surname = "Bowles",
            gender = "male", outfit = "Tourist", visualSeed = 3100200 },
        module = "OddballSkeeter" },
    { id = "digger_merle_lusby", name = "Digger Merle Lusby",
        archetype = "oddball_resident", kind = "resident",
        recruitment = false, firstEligibleOffsetDays = 9,
        identity = { forename = "Merle", surname = "Lusby",
            gender = "male", outfit = "Hobbo", visualSeed = 3100201 },
        module = "OddballMerle" },
    { id = "crabtree_sheep_farm", name = "The Crabtree Sheep Farm",
        archetype = "oddball_resident", kind = "resident",
        memberCountMin = 2, memberCountMax = 2,
        recruitment = true, trade = true, firstEligibleOffsetDays = 10,
        identity = { forename = "Lyle", surname = "Crabtree",
            gender = "male", outfit = "Bathrobe", visualSeed = 3100202 },
        memberIdentities = {
            { forename = "Lyle", surname = "Crabtree", gender = "male",
                outfit = "Bathrobe", visualSeed = 3100202 },
            { forename = "Dewayne", surname = "Crabtree", gender = "male",
                outfit = "Farmer", visualSeed = 3100203 },
        }, memberRoles = { "owner", "shepherd" },
        module = "OddballCrabtree" },
    { id = "jedediah_cattle_drive", name = "Jedediah Cole",
        archetype = "oddball_resident", kind = "resident",
        recruitment = true, trade = true, firstEligibleOffsetDays = 10,
        identity = { forename = "Jedediah", surname = "Cole",
            gender = "male", outfit = "CostumeWildWestCowpoke",
            visualSeed = 3100204 }, module = "OddballJedediah" },
    { id = "gideon_mister_buttons", name = "Gideon and Mister Buttons",
        archetype = "oddball_resident", kind = "resident",
        recruitment = true, firstEligibleOffsetDays = 10,
        identity = { forename = "Gideon", surname = "Pike",
            gender = "male", outfit = "Generic03",
            extras = { "Base.Hat_TinFoilHat" },
            visualSeed = 3100205 }, module = "OddballGideon" },
    { id = "renfro_rat_king", name = "Renfro, the Rat King",
        archetype = "oddball_resident", kind = "resident",
        recruitment = false, trade = true, firstEligibleOffsetDays = 12,
        identity = { forename = "Renfro", surname = "Vail",
            gender = "male", outfit = "Hobbo", visualSeed = 3100206 },
        module = "OddballRenfro" },
    { id = "trestle_goatman", name = "The Trestle Goatman",
        archetype = "oddball_psycho", kind = "resident",
        recruitment = false, trade = true,
        firstEligibleOffsetDays = 14,
        identity = { forename = "Trestle", surname = "Goatman",
            gender = "male", outfit = "ArmorTest_Bone",
            visualSeed = 3100207 }, module = "OddballGoatman" },
    { id = "tolliver_farm_siege", name = "The Tolliver Farm Siege",
        archetype = "oddball_resident", kind = "resident",
        memberCountMin = 4, memberCountMax = 4,
        recruitment = false, firstEligibleOffsetDays = 14,
        identity = { forename = "Earl", surname = "Tolliver",
            gender = "male", outfit = "Farmer", visualSeed = 3100208 },
        memberIdentities = {
            { forename = "Earl", surname = "Tolliver", gender = "male",
                outfit = "Farmer", visualSeed = 3100208 },
            { forename = "Maybelle", surname = "Tolliver", gender = "female",
                outfit = "Farmer", visualSeed = 3100209 },
            { forename = "Junior", surname = "Tolliver", gender = "male",
                outfit = "Redneck", visualSeed = 3100210 },
            { forename = "Nora", surname = "Tolliver", gender = "female",
                outfit = "Redneck", visualSeed = 3100211 },
        }, memberRoles = { "leader", "watcher", "watcher", "watcher" },
        module = "OddballTolliver" },
    { id = "sleeping_it_off", name = "Sleeping It Off",
        archetype = "oddball_resident", kind = "resident",
        recruitment = true, firstEligibleOffsetDays = 7,
        identity = { forename = "Darla Jo", surname = "Simms",
            gender = "female", outfit = "StripperPink",
            visualSeed = 3100212 }, module = "OddballSleeper" },
    { id = "man_in_the_chair", name = "Elmer Gaskins",
        archetype = "oddball_resident", kind = "resident",
        recruitment = true, firstEligibleOffsetDays = 13,
        identity = { forename = "Elmer", surname = "Gaskins",
            gender = "male", outfit = "OfficeWorker", gore = 0.3,
            dirt = 0.7, visualSeed = 3100214 }, module = "OddballElmer" },
    { id = "big_chris_rascal", name = "Big Chris and Rascal",
        archetype = "oddball_roamer", kind = "trash_runner",
        recruitment = true, trade = true, firstEligibleOffsetDays = 8,
        identity = { forename = "Chris", surname = "Puckett",
            gender = "male", outfit = "Woodcut",
            extras = { "Base.Hat_Raccoon" }, dirt = 0.9,
            visualSeed = 3100215 }, module = "OddballBigChris" },
    { id = "tommy_two_lengths", name = "Tommy Two Lengths Beaumont",
        archetype = "oddball_resident", kind = "resident",
        recruitment = true, firstEligibleOffsetDays = 10,
        identity = { forename = "Tommy", surname = "Beaumont",
            gender = "male", outfit = "Jockey03",
            visualSeed = 3100216 }, module = "OddballTommy" },
    { id = "gordon_pettibone", name = "Gordon Pettibone",
        archetype = "oddball_resident", kind = "resident",
        recruitment = true, trade = true, firstEligibleOffsetDays = 12,
        identity = { forename = "Gordon", surname = "Pettibone",
            gender = "male", outfit = "HazardSuit",
            extras = { "Base.Hat_GasMask" }, visualSeed = 3100217 },
        module = "OddballGordon" },
    { id = "morton_buster", name = "Morton Feeney and Buster",
        archetype = "oddball_resident", kind = "resident",
        recruitment = true, firstEligibleOffsetDays = 12,
        identity = { forename = "Morton", surname = "Feeney",
            gender = "male", outfit = "Classy",
            extras = { "Base.Tie_BowTieFull" }, visualSeed = 3100218 },
        module = "OddballMorton" },
    { id = "mien_ward", name = "Mien Ward",
        archetype = "oddball_roamer", kind = "resident",
        recruitment = true, trade = true, firstEligibleOffsetDays = 8,
        identity = { forename = "Mien", surname = "Ward", gender = "male",
            extras = { "Base.Tshirt_Metal", "Base.Jacket_Black",
                "Base.Trousers_Black", "Base.Shoes_BlackBoots",
                "Base.Necklace_Choker" }, visualSeed = 3100219 },
        module = "OddballMien" },
    { id = "grinder_berg", name = "Grinder Berg",
        archetype = "oddball_resident", kind = "resident",
        recruitment = true, trade = true, firstEligibleOffsetDays = 10,
        identity = { forename = "Grinder", surname = "Berg",
            gender = "male", outfit = "ConstructionWorker",
            extras = { "Base.Hat_HardHat", "Base.Glasses_SafetyGoggles" },
            keepsakeType = "Base.Screwdriver", visualSeed = 3100220 },
        module = "OddballGrinder" },
    { id = "survivalist_locked_horde", name = "Caleb Harker",
        archetype = "oddball_resident", kind = "resident",
        recruitment = false, firstEligibleOffsetDays = 5,
        identity = { forename = "Caleb", surname = "Harker",
            gender = "male", outfit = "Hunter",
            extras = { "Base.Hat_BonnieHat" }, dirt = 0.18,
            visualSeed = 3100221 },
        kit = { weapon = "Base.HuntingKnife",
            items = { "Base.Rope", "Base.Twine", "Base.Matchbox",
                "Base.Bandage", "Base.CannedSardines", "Base.TinOpener" } },
        module = "OddballSurvivalist" },
    { id = "voice_actor_vera_quill", name = "Vera Quill",
        archetype = "oddball_resident", kind = "resident",
        recruitment = false, firstEligibleOffsetDays = 4,
        identity = { forename = "Vera", surname = "Quill",
            gender = "female", outfit = "Classy",
            extras = { "Base.Glasses_Reading", "Base.Scarf_White" },
            dirt = 0.08, visualSeed = 3100222 },
        kit = { weapon = "Base.KitchenKnife", equipWeapon = false,
            items = { "Base.Notebook", "Base.Pencil", "Base.Hairspray2",
                "Base.MakeupEyeshadow", "Base.Mirror" } },
        module = "OddballVoiceActor" },
    { id = "pyromaniac_earl_kessler", name = "Earl Kessler",
        archetype = "oddball_resident", kind = "resident",
        recruitment = true, firstEligibleOffsetDays = 6,
        identity = { forename = "Earl", surname = "Kessler",
            gender = "male", outfit = "Rocker",
            extras = { "Base.Jacket_Leather", "Base.Glasses_Sun" },
            dirt = 0.35, visualSeed = 3100223 },
        kit = { weapon = "Base.PipeWrench",
            items = { "Base.Lighter", "Base.CigarettePack",
                "Base.Matchbox", "Base.Bandage" } },
        module = "OddballPyromaniac" },
    { id = "fenced_rescue_otto_bryant", name = "Otto Bryant",
        archetype = "oddball_resident", kind = "fenced_rescue",
        recruitment = true, trade = false, outdoorSite = true, roomGuard = false,
        firstEligibleOffsetDays = 3,
        identity = { forename = "Otto", surname = "Bryant",
            gender = "male", outfit = "ConstructionWorker", dirt = 0.28,
            visualSeed = 3100247 },
        kit = { weapon = "Base.Machete",
            items = { "Base.WaterBottle", "Base.Bandage", "Base.Torch", "Base.Battery" } },
        module = "OddballFenced" },
    { id = "roadside_dean_holler", name = "The Drive-By",
        archetype = "oddball_resident", kind = "roadside", roadsideOutcome = "pass",
        recruitment = false, trade = false, outdoorSite = true, roomGuard = false,
        firstEligibleOffsetDays = 3,
        identity = { forename = "Dean", surname = "Holler", gender = "male",
            outfit = "Generic01", dirt = 0.2, visualSeed = 3100248 },
        kit = { items = { "Base.TireIron", "Base.WaterBottle", "Base.Notepad", "Base.Pen" } },
        roadsideLines = {
            braking = "Easy. I see you.",
            held = { "I ain't opening the damn door.", clean = "I ain't opening the door." },
            passing = "Road's open behind me. Can't speak for what's ahead.",
        },
        module = "OddballRoadside" },
    { id = "roadside_len_brackett", name = "The Last Turn",
        archetype = "oddball_resident", kind = "roadside", roadsideOutcome = "pole",
        recruitment = false, trade = false, outdoorSite = true, roomGuard = false,
        firstEligibleOffsetDays = 3,
        identity = { forename = "Len", surname = "Brackett", gender = "male",
            outfit = "Generic02", dirt = 0.26, visualSeed = 3100249 },
        kit = { items = { "Base.Machete", "Base.Bandage", "Base.CannedSardines", "Base.TinOpener" } },
        roadsideLines = {
            braking = "Stay there. I'll go round.",
            impact = { "Damn. I thought I had room.", clean = "I thought I had room." },
            standing = "Give me a second. I can stand.",
        },
        module = "OddballRoadside" },
    { id = "roadside_della_baines", name = "Under the Hood",
        archetype = "oddball_resident", kind = "roadside", roadsideOutcome = "fire",
        recruitment = false, trade = false, outdoorSite = true, roomGuard = false,
        firstEligibleOffsetDays = 3,
        identity = { forename = "Della", surname = "Baines", gender = "female",
            outfit = "Gas2Go", dirt = 0.32, visualSeed = 3100250 },
        kit = { items = { "Base.Wrench", "Base.Screwdriver", "Base.DuctTape", "Base.Torch",
            "Base.Battery" } },
        roadsideLines = {
            braking = "I'm slowing down. Leave me the shoulder.",
            impact = "I smell gas. Get back.",
            ignition = { "The damn door won't give.", clean = "The door won't give." },
            last = "I can hear you. Stay back.",
        },
        module = "OddballRoadside" },
    { id = "garage_rescue_eli_rourke", name = "Eli Rourke",
        archetype = "oddball_resident", kind = "resident",
        recruitment = true, firstEligibleOffsetDays = 4,
        identity = { forename = "Eli", surname = "Rourke",
            gender = "male", outfit = "Mechanic", dirt = 0.32,
            visualSeed = 3100226 },
        kit = { weapon = "Base.Wrench", equipWeapon = false,
            items = { "Base.Torch", "Base.Notebook", "Base.Pencil",
                "Base.CigarettePack" } },
        module = "OddballGarageRescue" },
    { id = "survivalist05_mid_storyteller", name = "Walt Reed",
        archetype = "oddball_resident", kind = "forest_camp",
        recruitment = true, firstEligibleOffsetDays = 3, outdoorSite = true,
        identity = { forename = "Walt", surname = "Reed",
            gender = "male", outfit = "Survivalist05_Mid",
            dirt = 0.22, visualSeed = 3100228 },
        kit = { weapon = "Base.HuntingKnife",
            items = { "Base.FishingRod", "Base.FishingLine", "Base.Bobber",
                "Base.Worm", "Base.Tacklebox", "Base.Matchbox",
                "Base.WaterBottle", "Base.CannedSardines",
                "Base.TinOpener" } },
        module = "OddballCampStoryteller" },
    { id = "wade_hensley", name = "The One That Got Away",
        archetype = "oddball_resident", kind = "fishing_bank", outdoorSite = true,
        recruitment = false, trade = false, roomGuard = false, firstEligibleOffsetDays = 4,
        identity = { forename = "Wade", surname = "Hensley", gender = "male",
            outfit = "Fisherman", extras = { "Base.Hat_FishermanRainHat", "Base.Shirt_Lumberjack",
                "Base.Dungarees", "Base.Shoes_Wellies" }, baseTextures = { ["Base.Shirt_Lumberjack"] = 3 },
            hair = { model = "Baldspot", beard = "Full", gray = 0.72 },
            dirt = 0.18, visualSeed = 3100246 },
        kit = { items = { "Base.FishingRod", "Base.FishingHook", "Base.Worm",
            "Base.Tacklebox", "Base.WaterBottle" } },
        module = "OddballWade" },
    { id = "radio_rescue_nate_duvall", name = "Nate Duvall",
        archetype = "oddball_resident", kind = "resident",
        recruitment = true, firstEligibleOffsetDays = 4,
        identity = { forename = "Nate", surname = "Duvall",
            gender = "male", outfit = "ConstructionWorker", dirt = 0.4,
            visualSeed = 3100227 },
        kit = { items = { "Base.WaterBottle", "Base.Map",
            "Base.Pencil", "Base.Notebook", "Base.Torch" } },
        module = "OddballDehydrated" },
    { id = "bedridden_arthur_hale", name = "Arthur Hale",
        archetype = "oddball_resident", kind = "resident",
        recruitment = false, firstEligibleOffsetDays = 4,
        identity = { forename = "Arthur", surname = "Hale",
            gender = "male", outfit = "Bathrobe",
            extras = { "Base.LongJohns", "Base.Shoes_Slippers" },
            dirt = 0.18, visualSeed = 3100229 },
        kit = { items = { "Base.Pills", "Base.Tissue",
            "Base.WaterBottle", "Base.Photo" } },
        module = "OddballBedridden" },
    { id = "window_smoker_mara_voss", name = "Mara Voss",
        archetype = "oddball_resident", kind = "resident",
        recruitment = true, firstEligibleOffsetDays = 4,
        identity = { forename = "Mara", surname = "Voss",
            gender = "female", outfit = "Classy", dirt = 0.08,
            visualSeed = 3100234 },
        module = "OddballSmoker" },
    { id = "spiffo_dressup_ambush", name = "The Living Room Pack",
        archetype = "oddball_psycho", kind = "resident",
        recruitment = false, firstEligibleOffsetDays = 5,
        memberCountMin = 4, memberCountMax = 4,
        identity = { forename = "Marlow", surname = "Dunn",
            gender = "male", outfit = "Spiffo", visualSeed = 3100230 },
        memberIdentities = {
            { forename = "Marlow", surname = "Dunn", gender = "male",
                outfit = "Spiffo", visualSeed = 3100230 },
            { forename = "Kit", surname = "Vale", gender = "female",
                outfit = "Spiffo", visualSeed = 3100231 },
            { forename = "Bex", surname = "Harrow", gender = "female",
                outfit = "Spiffo", visualSeed = 3100232 },
            { forename = "Noel", surname = "Pike", gender = "male",
                outfit = "Spiffo", visualSeed = 3100233 },
        }, memberRoles = { "leader", "scout", "storyteller", "watcher" },
        module = "OddballFurryPack" },
    { id = "firecracker_bernice_hupp", name = "Bernice \"Miss Liberty\" Hupp",
        archetype = "oddball_roamer", kind = "roamer",
        recruitment = false, firstEligibleOffsetDays = 2,
        identity = { forename = "Bernice", surname = "Hupp",
            gender = "female", outfit = "ShellSuit_Pink",
            extras = { "Base.Hat_Stovepipe_UncleSam" }, dirt = 0.4,
            visualSeed = 3100235 },
        kit = { items = { "Base.Lighter" } },
        module = "OddballFirecracker" },
    { id = "bitten_hershel_combs", name = "Hershel Combs",
        archetype = "oddball_resident", kind = "resident",
        recruitment = false, firstEligibleOffsetDays = 9,
        identity = { forename = "Hershel", surname = "Combs",
            gender = "male", outfit = "Generic02", gore = 0.35,
            dirt = 0.6, visualSeed = 3100236 },
        kit = { items = { "Base.WaterBottle", "Base.Pills" } },
        scene = { radius = 12, closeDoors = true },
        module = "OddballBitten" },
    { id = "dad_joke_feud", name = "Gary and Ron",
        archetype = "oddball_resident", kind = "resident",
        memberCountMin = 2, memberCountMax = 2,
        recruitment = false, firstEligibleOffsetDays = 4,
        identity = { forename = "Gary", surname = "Ledford", gender = "male",
            outfit = "Golfer", visualSeed = 3100237 },
        memberIdentities = {
            { forename = "Gary", surname = "Ledford", gender = "male",
                outfit = "Golfer", visualSeed = 3100237 },
            { forename = "Ron", surname = "Pettit", gender = "male",
                outfit = "Bowling", visualSeed = 3100238 },
        }, memberRoles = { "gary", "ron" },
        scene = { radius = 12, closeDoors = true },
        module = "OddballDads" },
    { id = "radio_preacher_dwayne", name = "Dwayne Stidham",
        archetype = "oddball_resident", kind = "radio_van",
        recruitment = true, firstEligibleOffsetDays = 3,
        identity = { forename = "Dwayne", surname = "Stidham", gender = "male",
            outfit = "OfficeWorker", extras = { "Base.Glasses_Reading" },
            dirt = 0.3, visualSeed = 3100239 },
        kit = { items = { "Base.Book_Bible", "Base.Torch" } },
        scene = { radius = 15 },
        module = "OddballPreacher" },
    { id = "gunshop_bob_kenley", name = "Bob Kenley",
        archetype = "oddball_resident", kind = "resident",
        recruitment = true, firstEligibleOffsetDays = 3,
        identity = { forename = "Bob", surname = "Kenley", gender = "male",
            outfit = "Redneck",
            extras = { "Base.Glasses_Normal", "Base.Hat_BaseballCapKY" },
            dirt = 0.2, visualSeed = 3100240 },
        scene = { radius = 12, closeDoors = true },
        module = "OddballGunShop" },
    { id = "forest_soldier_hatcher", name = "Garland Hatcher",
        archetype = "oddball_resident", kind = "forest_soldier",
        recruitment = true, firstEligibleOffsetDays = 5,
        identity = { forename = "Garland", surname = "Hatcher", gender = "male",
            outfit = "ArmyCamoGreen",
            extras = { "Base.Hat_BonnieHat_CamoGreen", "Base.Vest_BulletArmy",
                "Base.Necklace_DogTag", "Base.WristWatch_Left_ClassicMilitary" },
            dirt = 0.45, visualSeed = 3100241 },
        scene = { radius = 15 },
        module = "OddballSoldier" },
    { id = "hitchhiker_ruth_ann", name = "Ruth Ann Sizemore",
        archetype = "oddball_roamer", kind = "roamer",
        recruitment = false, firstEligibleOffsetDays = 3,
        identity = { forename = "Ruth Ann", surname = "Sizemore", gender = "female",
            outfit = "Backpacker", dirt = 0.15, visualSeed = 3100242 },
        module = "OddballHitchhiker" },
    { id = "family_pyre_caleb_hensley", name = "Caleb Hensley",
        archetype = "oddball_resident", kind = "family_pyre",
        recruitment = false, firstEligibleOffsetDays = 1,
        identity = { forename = "Caleb", surname = "Hensley", gender = "male",
            outfit = "Farmer", dirt = 0.95, visualSeed = 3100243 },
        module = "OddballCaleb" },
}
-- Scene modules own their signature weapons and reward stock. These small
-- personal kits fill the gaps without changing an encounter's combat script.
-- For a group, the kit belongs to its first named member only.
local supplementalKits = {
    window_spiffo_kevin = { items = { "Base.Spiffo", "Base.Bandage" } },
    shotgun_farmer_wendell = { items = { "Base.CannedCorn", "Base.TinOpener", "Base.WaterBottle" } },
    grocery_gale_mercer = { items = { "Base.Pen", "Base.Notebook", "Base.CigarettePack" } },
    butcher_ambrose_kittredge = { items = { "Base.Salt", "Base.Twine" } },
    checkpoint_deputy_rhonda = { items = { "Base.Torch", "Base.Whistle" } },
    cult_brother_silas = { items = { "Base.Book", "Base.Candle" } },
    ringmaster_rusty_pell = { items = { "Base.Dice", "Base.CardDeck" } },
    wedding_lonnie_tackett = { items = { "Base.Photo", "Base.Tissue" } },
    postman_virgil_toombs = { items = { "Base.Pen", "Base.Map" } },
    duelist_clem_sutter = { items = { "Base.Dice", "Base.Bandage" } },
    sniper_purdy_clan = { items = { "Base.CannedSardines", "Base.TinOpener" } },
    duchess_hollis_burkett = { items = { "Base.SeedBag", "Base.CigarettePack" } },
    doctor_vernon_ashby = { items = { "Base.Notebook", "Base.Pencil" } },
    sin_gluttony_bonnie = { items = { "Base.Salt", "Base.TinOpener" } },
    sin_greed_lyman = { items = { "Base.Wallet", "Base.MoneyBundle" } },
    sin_sloth_harlan = { items = { "Base.Pills", "Base.Tissue" } },
    sin_wrath_duane = { items = { "Base.Bandage", "Base.WaterBottle" } },
    sin_pride_darlene = { items = { "Base.Mirror", "Base.Hairspray2" } },
    christmas_kris_kimbrough = { items = { "Base.Card_Christmas", "Base.Charcoal" } },
    dewey_prentice_hollowell = { items = { "Base.Notebook", "Base.Pen", "Base.CigarettePack" } },
    watcher_pettigrew_lusk = { items = { "Base.Notebook", "Base.Pencil", "Base.Battery" } },
    seer_aunt_velma_crisp = { items = { "Base.Candle", "Base.Matches", "Base.Notebook" } },
    fan_corey_biggs = { items = { "Base.Pencil", "Base.Crisps" } },
    knight_sir_dwight = { items = { "Base.Bandage", "Base.WaterBottle" } },
    trickster_lucky_royce = { items = { "Base.Dice", "Base.CardDeck", "Base.PokerChips" } },
    sniper_old_mose_calloway = { items = { "Base.CannedSardines", "Base.TinOpener" } },
    preacher_reverend_amos = { items = { "Base.Book", "Base.Candle", "Base.Matches" } },
    silver_visitors_fellowship = { items = { "Base.Notebook", "Base.Pencil" } },
    doctor_pest = { items = { "Base.Bandage", "Base.Tissue" } },
    bluegrass_bolt = { items = { "Base.Whistle", "Base.Bandage" } },
    bledsoe_brothers_still = { items = { "Base.Matchbox", "Base.CigarettePack" } },
    werewolf_dalton_reese = { items = { "Base.Bandage", "Base.Mirror", "Base.Tissue" } },
    crabtree_sheep_farm = { items = { "Base.Twine", "Base.WaterBottle" } },
    jedediah_cattle_drive = { items = { "Base.Rope", "Base.Twine" } },
    gideon_mister_buttons = { items = { "Base.Screwdriver", "Base.Notebook" } },
    renfro_rat_king = { items = { "Base.Cheese", "Base.Twine" } },
    man_in_the_chair = { items = { "Base.Pills", "Base.CigarettePack", "Base.Tissue" } },
    tommy_two_lengths = { items = { "Base.Dice", "Base.CigarettePack" } },
    gordon_pettibone = { items = { "Base.TinOpener", "Base.Bandage" } },
    morton_buster = { items = { "Base.Pencil", "Base.SheetPaper2" } },
}
local byId = {}
for _, definition in ipairs(definitions) do
    if not definition.kit then definition.kit = supplementalKits[definition.id] end
    byId[definition.id] = definition
end

-- These introductions rely on a fixed post or a resident who starts unable
-- to fight. Active zombie encounters keep their own setup and threats.
local approachRadii = {
    sleeping_it_off = 12,
    milli_tea_and_trouble = 12,
    voice_actor_vera_quill = 12,
    garage_rescue_eli_rourke = 12,
    radio_rescue_nate_duvall = 12,
    bedridden_arthur_hale = 12,
    roadside_dean_holler = 9,
    roadside_len_brackett = 9,
    roadside_della_baines = 9,
    survivalist05_mid_storyteller = 8,
    wade_hensley = 8,
    window_smoker_mara_voss = 8,
    hitchhiker_ruth_ann = 8,
}

local function freshState()
    return { version = VERSION, lastSeedDay = nil,
        seeded = {}, retired = {}, pending = nil }
end

local state = freshState()
local nextScanAt = 0
local nextRecruitedPulseAt = 0
local scanSerial = 0
local pendingSetups = {}
local backgroundPulse
local groupPulses = setmetatable({}, { __mode = "k" })
local seedPersonalKit

local function U() return SC.GameplayUtil end

local function backgroundAvailable(remainingBudget)
    return type(remainingBudget) ~= "function"
        or (tonumber(remainingBudget()) or 0) > 0
end

local function backgroundCount(name)
    if SC.Performance and type(SC.Performance.count) == "function" then
        SC.Performance.count(name)
    end
end

local function backgroundPending(reason)
    backgroundCount("oddball_background_yield")
    return false, reason or "oddball_background_pending", true
end

local function roomGuard(method, ...)
    local owner = SC.OddballRoomGuard
    local callback = type(owner) == "table" and owner[method] or nil
    if type(callback) ~= "function" then return false, "room_guard_unavailable" end
    local called, result, reason = pcall(callback, ...)
    if not called and SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
        SC.Diagnostics.report("oddballs", nil,
            "encounter room guard failed", tostring(result))
    end
    return called and result ~= false, called and reason or tostring(result)
end

local function usesRoomGuard(story)
    local definition = byId[story.id]
    return not definition or definition.roomGuard ~= false
end

local function worldDay()
    if type(getGameTime) == "function" then
        local ok, gameTime = pcall(getGameTime)
        if ok and gameTime ~= nil then
            local hours, called = U().call(gameTime, "getWorldAgeHours")
            if called and tonumber(hours) then
                return math.floor(tonumber(hours) / 24)
            end
        end
    end
    return math.floor(U().nowMs() / 86400000)
end

local function worldClockHour()
    if type(getGameTime) ~= "function" then return nil end
    local okay, time = pcall(getGameTime)
    if not okay or not time then return nil end
    local clock = select(1, U().call(time, "getTimeOfDay"))
    return tonumber(clock)
end

local function point(square)
    local x, y, z = U().position(square)
    if x == nil then return nil end
    return { x = math.floor(x), y = math.floor(y), z = math.floor(z or 0) }
end

local function roomName(square)
    local room, roomCalled = U().call(square, "getRoom")
    if not roomCalled or room == nil then return nil end
    local name, called = U().call(room, "getName")
    return called and type(name) == "string" and string.lower(name) or nil
end

local function candidateUnseen(square, player, allowSeen)
    if square == nil or player == nil then return false end
    if not U().isClearActorSpawnSquare(square) then return false end
    if allowSeen == true then return true end
    local index, called = U().call(player, "getPlayerNum")
    if not called or tonumber(index) == nil then return false end
    local seen, seenCalled = U().call(square, "isCanSee", math.floor(index))
    if not seenCalled or seen == true then return false end
    return not U().canSee(player, square)
end

local function objectTileUnseen(square, player, allowSeen)
    if square == nil or player == nil then return false end
    if allowSeen == true then return true end
    local index = select(1, U().call(player, "getPlayerNum"))
    if tonumber(index) == nil then return false end
    return select(1, U().call(square, "isCanSee",
        math.floor(index))) ~= true
        and U().canSee(player, square) ~= true
end

local function moduleFor(group)
    local story = type(group) == "table" and group.oddball or nil
    local definition = story and byId[story.id] or nil
    return definition and SC[definition.module] or nil
end

local function callModule(group, methodName, ...)
    local module = moduleFor(group)
    if type(module) ~= "table" or type(module[methodName]) ~= "function" then
        return nil, "oddball_behavior_unavailable"
    end
    local called, value, reason = pcall(module[methodName], ...)
    if not called then
        if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
            SC.Diagnostics.report("oddballs", group and group.id,
                "character behavior failed", tostring(value))
        end
        return nil, "oddball_behavior_failed"
    end
    return value, reason
end

local function isResidentRoom(id, name)
    if type(name) ~= "string" then return false end
    local definition = byId[id]
    if definition and definition.residentSite == true then return true end
    if id == "window_spiffo_kevin" then
        return string.find(name, "spiff", 1, true) ~= nil
            or string.find(name, "clothingstore", 1, true) ~= nil
    end
    if id == "shotgun_farmer_wendell" or id == "duchess_hollis_burkett"
        or id == "crabtree_sheep_farm"
        or id == "jedediah_cattle_drive" then
        return string.find(name, "barn", 1, true) ~= nil
            or string.find(name, "farmstorage", 1, true) ~= nil
    end
    if id == "grocery_gale_mercer" then
        return name == "grocery" or name == "gigamart"
    end
    if id == "butcher_ambrose_kittredge" then return name == "butcher" end
    if id == "gunshop_cecil_haskins" then return name == "gunstore" end
    if id == "checkpoint_deputy_rhonda" then
        return name == "policestorage" or name == "policelocker"
    end
    if id == "cult_brother_silas" or id == "wedding_lonnie_tackett"
        or id == "digger_merle_lusby"
        or id == "preacher_reverend_amos" then
        return name == "church"
    end
    if id == "ringmaster_rusty_pell" then
        return name == "theatre" or name == "theater"
    end
    if id == "postman_virgil_toombs" then
        return name == "post" or name == "postoffice"
    end
    if id == "duelist_clem_sutter" then
        return name == "clothingstore" or name == "bar"
    end
    if id == "sniper_purdy_clan" then
        return name == "barn" or name == "farmstorage"
    end
    if id == "party_room12_delbert" then
        return name == "motelroom" or name == "bedroom"
    end
    if id == "ranger_june_whitlock" then
        return name == "hunting" or name == "hunterstorage"
            or name == "rangeroffice" or name == "rangerhall"
    end
    if id == "doctor_vernon_ashby" then
        return name == "laboratory" or name == "medical"
            or name == "classroom" or name == "medicalstorage"
    end
    if id == "sin_gluttony_bonnie" then
        return name == "pizzawhirled" or name == "bakery"
    end
    if id == "sin_greed_lyman" then return name == "pawnshop" end
    if id == "sin_sloth_harlan" then
        return name == "livingroom" or name == "lounge"
    end
    if id == "sin_wrath_duane" then return name == "gym" end
    if id == "sin_pride_darlene" then
        return name == "theatre" or name == "theater"
    end
    if id == "christmas_kris_kimbrough" then return name == "toystore" end
    if id == "watcher_pettigrew_lusk" then
        return name == "livingroom" or name == "bedroom"
    end
    if id == "seer_aunt_velma_crisp" then
        return name == "motelroom" or name == "bedroom"
    end
    if id == "slot_lester_voss" then return name == "bedroom" end
    if id == "tupelo_boys" then return name == "bar" end
    if id == "rosewood_auxiliary" then return name == "kitchen" end
    if id == "doctor_pest" then
        return name == "medical" or name == "office"
            or name == "classroom"
    end
    if id == "bledsoe_brothers_still" then
        return name == "shed" or name == "farmstorage"
    end
    if id == "werewolf_dalton_reese" then return name == "bedroom" end
    if id == "gideon_mister_buttons" then return name == "kitchen" end
    if id == "renfro_rat_king" then
        return name == "basement" or name == "cellar"
            or name == "storage" or name == "utility"
    end
    if id == "trestle_goatman" then
        return name == "shed" or name == "farmstorage"
    end
    if id == "tolliver_farm_siege" then
        return name == "livingroom" or name == "kitchen"
    end
    if id == "sleeping_it_off" then
        return name == "bedroom" or name == "motelroom"
    end
    if id == "man_in_the_chair" then return name == "livingroom" end
    if id == "tommy_two_lengths" then
        return name == "barn" or name == "farmstorage"
    end
    if id == "gordon_pettibone" then
        return name == "livingroom" or name == "kitchen"
    end
    if id == "morton_buster" then
        return name == "theatre" or name == "theater" or name == "bar"
    end
    if id == "mien_ward" then
        return name == "grocery" or name == "cornerstore"
            or name == "liquorstore" or name == "brewery"
            or name == "whiskeybottling" or name == "warehouse"
            or name == "factory" or name == "metalshop"
    end
    if id == "grinder_berg" then
        return name == "electronicstore" or name == "electronicsstorage"
            or name == "radiofactory" or name == "radiostorage"
            or name == "radioshipping"
    end
    if id == "survivalist_locked_horde" then
        return name == "bedroom" or name == "storage"
            or name == "livingroom" or name == "kitchen"
    end
    if id == "garage_rescue_eli_rourke" then
        return name == "garage" or name == "garagestorage"
    end
    if id == "radio_rescue_nate_duvall" then
        return name == "bedroom" or name == "utility"
            or name == "storage"
    end
    if id == "voice_actor_vera_quill" then return name == "bedroom" end
    if id == "bedridden_arthur_hale" then return name == "bedroom" end
    if id == "window_smoker_mara_voss" then
        -- The sampled tile can be another room in the same house. Her
        -- selector finds the actual window-side room in that building.
        return true
    end
    if id == "spiffo_dressup_ambush" then return name == "livingroom" end
    if id == "pyromaniac_earl_kessler" then return true end
    if id == "bitten_hershel_combs" then return name == "bathroom" end
    if id == "dad_joke_feud" then return name == "livingroom" end
    if id == "gunshop_bob_kenley" then return name == "gunstore" end
    return false
end

local function captiveCellRoom(name)
    return name == "cells" or name == "prisoncells" or name == "policecells"
        or name == "jailcell" or name == "jailcells"
end

local function shelterRoom(name)
    return type(name) == "string" and (string.find(name, "butcher", 1, true) ~= nil
        or string.find(name, "barn", 1, true) ~= nil
        or string.find(name, "farmstorage", 1, true) ~= nil)
end

local function roadSquare(square)
    local floor, floorCalled = U().call(square, "getFloor")
    local sprite, spriteCalled = U().call(floorCalled and floor or nil, "getSprite")
    local name, nameCalled = U().call(spriteCalled and sprite or nil, "getName")
    if not nameCalled or type(name) ~= "string" then return false end
    name = string.lower(name)
    return string.find(name, "blends_street", 1, true) ~= nil
        or string.find(name, "floors_exterior_street", 1, true) ~= nil
        or string.find(name, "street_", 1, true) == 1
end

local function nearbyZombies(origin)
    local center = point(origin)
    if not center then return 0 end
    local count = 0
    for dx = -5, 5 do
        for dy = -5, 5 do
            if dx * dx + dy * dy <= 25 then
                local square = U().gridSquare(center.x + dx, center.y + dy, center.z)
                local moving, called = U().call(square, "getMovingObjects")
                if called and moving ~= nil then
                    for index = 0, math.min(31, SC.NativeList.size(moving) - 1) do
                        if U().isZombie(SC.NativeList.get(moving, index)) then
                            count = count + 1
                            if count >= 4 then return count end
                        end
                    end
                end
            end
        end
    end
    return count
end

local function churchUnderSiege(square)
    if type(getCell) == "function" and SC.NativeList then
        local okay, cell = pcall(getCell)
        local list = okay and cell and select(1, U().call(cell,
            "getZombieList")) or nil
        if list then
            local sx, sy, sz = U().position(square)
            local count = 0
            for index = 0, math.min(1023, SC.NativeList.size(list) - 1) do
                local zombie = SC.NativeList.get(list, index)
                local x, y, z
                if zombie then x, y, z = U().position(zombie) end
                if x and z == sz and (x - sx) ^ 2 + (y - sy) ^ 2 <= 40 * 40 then
                    count = count + 1
                    if count >= 10 then return true end
                end
            end
            return false
        end
    end
    return nearbyZombies(square) >= 5
end

local function shelterNear(road, player, allowSeen)
    local center = point(road)
    if not center then return nil end
    local visited = {}
    -- A grid finds real rooms between the eight rays without searching the
    -- whole map. One horde candidate checks at most 225 loaded squares.
    for dx = -28, 28, 4 do
        for dy = -28, 28, 4 do
            local x = center.x + dx
            local y = center.y + dy
            local square = U().gridSquare(x, y, center.z)
            local name = roomName(square)
            if shelterRoom(name) then
                local building, called = U().call(square, "getBuilding")
                if called and building and not visited[building] then
                    visited[building] = true
                    local house = SC.Factions.oddballHouseAt(square, player, allowSeen)
                    if house then return house, name end
                end
            end
        end
    end
    return nil
end

local function coopIn(house)
    for _, position in ipairs(house.interior or {}) do
        local square = U().gridSquare(position.x, position.y, position.z or 0)
        local name = roomName(square)
        if name and (string.find(name, "barn", 1, true)
            or string.find(name, "farmstorage", 1, true)
            or string.find(name, "coop", 1, true)
            or string.find(name, "stall", 1, true)) then
            local east = U().gridSquare(position.x + 1, position.y, position.z or 0)
            local south = U().gridSquare(position.x, position.y + 1, position.z or 0)
            local southeast = U().gridSquare(position.x + 1, position.y + 1,
                position.z or 0)
            if roomName(east) == name and roomName(south) == name
                and roomName(southeast) == name
                and U().isSafeSpawnSquare(east)
                and U().isSafeSpawnSquare(south)
                and U().isSafeSpawnSquare(southeast) then
                return { x = position.x, y = position.y, z = position.z or 0,
                    enclosed = true }
            end
        end
    end
    return nil
end

local function animalPostsIn(house, room, player, allowSeen, count, avoid)
    local posts = {}
    local function blocked(position)
        if type(avoid) ~= "table" then return false end
        local list = avoid.x and { avoid } or avoid
        for _, pointToAvoid in ipairs(list) do
            if position.x == pointToAvoid.x and position.y == pointToAvoid.y
                and (position.z or 0) == (pointToAvoid.z or 0) then
                return true
            end
        end
        return false
    end
    for _, position in ipairs(house.interior or {}) do
        local square = U().gridSquare(position.x, position.y,
            position.z or 0)
        if position.z == 0 and roomName(square) == room
            and not blocked(position)
            and candidateUnseen(square, player, allowSeen) then
            posts[#posts + 1] = point(square)
            if #posts == count then return posts end
        end
    end
    return nil
end

local eachObject

local function otherRoomTile(house, spawn)
    local square = U().gridSquare(spawn.x, spawn.y, spawn.z or 0)
    local room = select(1, U().call(square, "getRoom"))
    if not room then return nil end
    for _, position in ipairs(house.interior or {}) do
        if position.z == 0 and (position.x ~= spawn.x or position.y ~= spawn.y) then
            local candidate = U().gridSquare(position.x, position.y, 0)
            if U().isClearActorSpawnSquare(candidate)
                and select(1, U().call(candidate, "getRoom")) == room then
                return point(candidate)
            end
        end
    end
    return nil
end
Oddballs._otherRoomTileForTests = otherRoomTile

local function partyOpening(house, spawn, kind)
    local room = select(1, U().call(
        U().gridSquare(spawn.x, spawn.y, spawn.z or 0), "getRoom"))
    if not room then return nil end
    local best, bestDistance
    local bounds = house.bounds
    local floor = math.floor(tonumber(spawn.z) or 0)
    for x = bounds.x1, bounds.x2 do
        for y = bounds.y1, bounds.y2 do
            local square = U().gridSquare(x, y, floor)
            if square then
                eachObject(square, function(object)
                    if U().instanceOf(object, kind == "door"
                        and "IsoDoor" or "IsoWindow") then
                        local north = select(1, U().call(object, "getNorth"))
                        if type(north) == "boolean" then
                            local other = U().gridSquare(x - (north and 0 or 1),
                                y - (north and 1 or 0), floor)
                            local hereRoom = select(1, U().call(square, "getRoom"))
                            local thereRoom = select(1, U().call(other, "getRoom"))
                            if (hereRoom == room) ~= (thereRoom == room) then
                                local index = select(1,
                                    U().call(object, "getObjectIndex"))
                                local distance = (x - spawn.x) ^ 2
                                    + (y - spawn.y) ^ 2
                                if type(index) == "number" and index >= 0
                                    and (not bestDistance or distance < bestDistance) then
                                    best = { x = x, y = y, z = floor,
                                        objectIndex = index, kind = kind }
                                    bestDistance = distance
                                end
                            end
                        end
                    end
                    return false
                end)
            end
        end
    end
    return best
end

-- Bob's way in from the street: his front glass (a window between his shop
-- room and the outdoors), or the shop's street door. The outside tile and
-- the step outward are kept so the dead come at it.
local function shopOpeningToOutside(house, spawn, kind)
    local origin = U().gridSquare(spawn.x, spawn.y, spawn.z or 0)
    local room = select(1, U().call(origin, "getRoom"))
    local building = select(1, U().call(origin, "getBuilding"))
    if not room then return nil end
    local className = kind == "door" and "IsoDoor" or "IsoWindow"
    -- Glass must be his own room's; a door may open from any room of the shop.
    local function indoors(square, squareRoom)
        if squareRoom == nil then return false end
        if kind == "door" then
            return building ~= nil and select(1, U().call(square, "getBuilding")) == building
        end
        return squareRoom == room
    end
    local best, bestDistance
    local bounds = house.bounds
    local floor = math.floor(tonumber(spawn.z) or 0)
    for x = bounds.x1 - 1, bounds.x2 + 1 do
        for y = bounds.y1 - 1, bounds.y2 + 1 do
            local square = U().gridSquare(x, y, floor)
            if square then
                eachObject(square, function(object)
                    if not U().instanceOf(object, className) then return false end
                    -- Gun stores come boarded up; boarded or broken glass
                    -- cannot give way in front of him (live, Rosewood, 42.21).
                    if kind ~= "door" and (select(1, U().call(object, "isBarricaded")) == true
                        or select(1, U().call(object, "isSmashed")) == true) then
                        return false
                    end
                    local north = select(1, U().call(object, "getNorth"))
                    if type(north) ~= "boolean" then return false end
                    local ox, oy = x - (north and 0 or 1), y - (north and 1 or 0)
                    local other = U().gridSquare(ox, oy, floor)
                    local hereRoom = select(1, U().call(square, "getRoom"))
                    local thereRoom = other and select(1, U().call(other, "getRoom"))
                    local inX, inY, outX, outY
                    if indoors(square, hereRoom) and thereRoom == nil and other then
                        inX, inY, outX, outY = x, y, ox, oy
                    elseif other and indoors(other, thereRoom) and hereRoom == nil then
                        inX, inY, outX, outY = ox, oy, x, y
                    else
                        return false
                    end
                    local index = select(1, U().call(object, "getObjectIndex"))
                    local distance = (x - spawn.x) ^ 2 + (y - spawn.y) ^ 2
                    if type(index) == "number" and index >= 0
                        and (not bestDistance or distance < bestDistance) then
                        best = { x = x, y = y, z = floor, objectIndex = index,
                            kind = kind == "door" and "door" or "window",
                            outX = outX, outY = outY,
                            stepX = outX - inX, stepY = outY - inY }
                        bestDistance = distance
                    end
                    return false
                end)
            end
        end
    end
    return best
end

local function shopWindowToOutside(house, spawn)
    return shopOpeningToOutside(house, spawn, "window")
end

local function shopDoorToOutside(house, spawn)
    return shopOpeningToOutside(house, spawn, "door")
end

local function streetPostsBeyond(window)
    local posts = {}
    if not window then return posts end
    local stepX, stepY = window.stepX or 0, window.stepY or 0
    for distance = 5, 12, 2 do
        for lateral = -3, 3, 2 do
            local x = window.outX + stepX * distance + (stepX == 0 and lateral or 0)
            local y = window.outY + stepY * distance + (stepY == 0 and lateral or 0)
            local square = U().gridSquare(x, y, window.z or 0)
            if square and roomName(square) == nil and U().isSafeSpawnSquare(square) then
                posts[#posts + 1] = { x = x, y = y, z = window.z or 0 }
                if #posts >= 12 then return posts end
            end
        end
    end
    return posts
end
Oddballs._shopWindowForTests = shopWindowToOutside
Oddballs._shopDoorForTests = shopDoorToOutside
Oddballs._streetPostsForTests = streetPostsBeyond

-- Match the game's Get On Bed context menu: normalize the clicked bed segment
-- using SeatingManager and its sprite-grid position, then approach the
-- normalized segment from one of the stock entry posts. The animation itself
-- moves the actor onto the mattress; tile Facing is not the animation facing.
function Oddballs.nativeBedFootEntry(bed, actor)
    return SC.BedGeometry.entry(bed, actor)
end

local function bedriddenSite(house, player, allowSeen)
    -- house.interior contains only squares safe for a standing actor. A bed
    -- occupies its own square, so looking for beds in that list silently
    -- rejects the ordinary furnished bedroom in the live game.
    local bounds = house and house.bounds
    if type(bounds) ~= "table" then return nil end
    local anchor = house.anchor and U().gridSquare(house.anchor.x,
        house.anchor.y, house.anchor.z or 0)
    local building = anchor and select(1, U().call(anchor, "getBuilding"))
    local bedPositions = {}
    for x = bounds.x1, bounds.x2 do
        for y = bounds.y1, bounds.y2 do
            local square = U().gridSquare(x, y, 0)
            local squareBuilding = square and select(1,
                U().call(square, "getBuilding"))
            if square and (building == nil or squareBuilding == building)
                and roomName(square) == "bedroom" then
                bedPositions[#bedPositions + 1] = { x = x, y = y, z = 0 }
            end
        end
    end
    for _, position in ipairs(bedPositions) do
        local bedSquare = U().gridSquare(position.x, position.y,
            position.z or 0)
        local room = bedSquare and select(1, U().call(bedSquare, "getRoom"))
        if room and roomName(bedSquare) == "bedroom" then
            local bed
            U().squareObjects(bedSquare, function(object, index)
                local sprite = select(1, U().call(object, "getSprite"))
                local spriteGrid = sprite and select(1,
                    U().call(sprite, "getSpriteGrid"))
                local spriteName = tostring(select(1,
                    U().call(sprite, "getName")) or "")
                local label = string.lower(tostring(select(1,
                    U().call(object, "getName")) or ""))
                if spriteGrid and (string.find(spriteName,
                    "furniture_bedding", 1, true)
                    or (string.find(label, "bed", 1, true)
                        and not string.find(label, "bedside", 1, true)))
                    and Oddballs.nativeBedFootEntry(object) then
                    bed = { x = position.x, y = position.y,
                        z = position.z or 0, objectIndex = index }
                    return false
                end
            end, 64)
            if bed then
                local clear = {}
                for _, candidatePost in ipairs(house.interior or {}) do
                    if (candidatePost.z or 0) == (bed.z or 0) then
                        local candidate = U().gridSquare(candidatePost.x,
                            candidatePost.y, candidatePost.z or 0)
                        local dx, dy = candidatePost.x - bed.x,
                            candidatePost.y - bed.y
                        if candidate and dx * dx + dy * dy <= 16
                            and candidateUnseen(candidate, player, allowSeen)
                            and select(1, U().call(candidate, "getRoom")) == room then
                            clear[#clear + 1] = { post = point(candidate),
                                distance = dx * dx + dy * dy }
                        end
                    end
                end
                table.sort(clear, function(left, right)
                    return left.distance < right.distance
                end)
                local spawn = clear[1] and clear[1].post or nil
                local floor = clear[2] and clear[2].post or spawn
                local doorPost = spawn and partyOpening(house, spawn, "door")
                local holder = doorPost and U().gridSquare(doorPost.x,
                    doorPost.y, doorPost.z or 0)
                local objects = holder and select(1,
                    U().call(holder, "getObjects"))
                local door = objects and SC.NativeList
                    and SC.NativeList.get(objects, doorPost.objectIndex) or nil
                if spawn and door
                    and select(1, U().call(door, "IsOpen")) == false then
                    local breached = false
                    for _, opening in ipairs(house.openings or {}) do
                        if opening.kind == "window" and (opening.z or 0) == bed.z then
                            local openingSquare = U().gridSquare(opening.x,
                                opening.y, opening.z or 0)
                            local windowObjects = openingSquare and select(1,
                                U().call(openingSquare, "getObjects"))
                            local window = windowObjects and SC.NativeList
                                and SC.NativeList.get(windowObjects,
                                    opening.objectIndex) or nil
                            local north = window and select(1,
                                U().call(window, "getNorth"))
                            if type(north) == "boolean" then
                                local opposite = U().gridSquare(opening.x
                                    - (north and 0 or 1), opening.y
                                    - (north and 1 or 0), opening.z or 0)
                                local here = select(1,
                                    U().call(openingSquare, "getRoom"))
                                local there = select(1,
                                    U().call(opposite, "getRoom"))
                                if (here == room or there == room)
                                    and (select(1, U().call(window,
                                        "IsOpen")) == true
                                        or select(1, U().call(window,
                                            "isSmashed")) == true) then
                                    breached = true
                                    break
                                end
                            end
                        end
                    end
                    if not breached then
                        return { kind = "resident", room = "bedroom",
                            house = house, anchor = house.anchor,
                            spawn = spawn, bed = bed, floor = floor,
                            bedroomDoor = doorPost }
                    end
                end
            end
        end
    end
    return nil
end

local SMOKER_CHAIR_BY_FACING = {
    N = "furniture_seating_indoor_01_43",
    E = "furniture_seating_indoor_01_40",
    S = "furniture_seating_indoor_01_41",
    W = "furniture_seating_indoor_01_42",
}

local function smokerRoom(name)
    return name == "livingroom" or name == "bedroom"
        or name == "diningroom"
end

local function smokerSite(house, player, allowSeen)
    -- Stage the chair only after a house is claimed. A candidate search must
    -- never leave furniture behind in houses whose encounter was not chosen.
    for _, opening in ipairs(house and house.openings or {}) do
        if opening.kind == "window" and (opening.z or 0) == 0 then
            local holder = U().gridSquare(opening.x, opening.y,
                opening.z or 0)
            local objects = holder and select(1, U().call(holder,
                "getObjects"))
            local window = objects and SC.NativeList
                and SC.NativeList.get(objects, opening.objectIndex) or nil
            if window and U().instanceOf(window, "IsoWindow")
                and select(1, U().call(window, "isSmashed")) ~= true
                and select(1, U().call(window, "isBarricaded")) ~= true
                and select(1, U().call(window, "isPermaLocked")) ~= true then
                local north = select(1, U().call(window, "getNorth"))
                if type(north) == "boolean" then
                    local opposite = U().gridSquare(opening.x
                        - (north and 0 or 1), opening.y
                        - (north and 1 or 0), opening.z or 0)
                    local inside, outside, facing
                    if smokerRoom(roomName(holder)) and opposite
                        and select(1, U().call(opposite,
                            "getRoom")) == nil then
                        inside, outside = holder, opposite
                        facing = north and "N" or "W"
                    elseif smokerRoom(roomName(opposite)) and holder
                        and select(1, U().call(holder,
                            "getRoom")) == nil then
                        inside, outside = opposite, holder
                        facing = north and "S" or "E"
                    end
                    if inside and outside and facing
                        and candidateUnseen(inside, player, allowSeen) then
                        local ix, iy, iz = U().position(inside)
                        local ox, oy = U().position(outside)
                        local outwardX = ox - ix
                        local outwardY = oy - iy
                        -- The modern chair has native side entries. Its
                        -- front faces the window, while the rear has no
                        -- seating entry; reserve a clear side for Mara.
                        local approaches = {
                            { outwardY, -outwardX },
                            { -outwardY, outwardX },
                        }
                        for _, offset in ipairs(approaches) do
                            local stand = U().gridSquare(ix + offset[1],
                                iy + offset[2], iz or 0)
                            if stand and candidateUnseen(stand,
                                player, allowSeen)
                                and select(1, U().call(stand,
                                    "getRoom")) == select(1,
                                    U().call(inside, "getRoom")) then
                                return { kind = "resident",
                                    room = roomName(inside), house = house,
                                    anchor = house.anchor,
                                    spawn = point(stand),
                                    chair = { x = ix, y = iy, z = iz or 0,
                                        spriteName = SMOKER_CHAIR_BY_FACING[facing],
                                        create = true },
                                    window = { x = opening.x,
                                        y = opening.y, z = opening.z or 0,
                                        objectIndex = opening.objectIndex },
                                    lookOut = point(outside) }
                            end
                        end
                    end
                end
            end
        end
    end
    return nil
end

local function rabbitSpawns(house, spawn, player, allowSeen)
    local square = U().gridSquare(spawn.x, spawn.y, 0)
    local room = select(1, U().call(square, "getRoom"))
    if not room then return nil end
    local positions = {}
    for _, position in ipairs(house.interior or {}) do
        if position.z == 0 and (position.x ~= spawn.x or position.y ~= spawn.y) then
            local candidate = U().gridSquare(position.x, position.y, 0)
            if select(1, U().call(candidate, "getRoom")) == room
                and candidateUnseen(candidate, player, allowSeen) then
                positions[#positions + 1] = point(candidate)
                if #positions == 10 then return positions end
            end
        end
    end
    return nil
end

local function nearbyTruck(house)
    if type(getCell) ~= "function" or type(house) ~= "table" then return nil end
    local okay, cell = pcall(getCell)
    if not okay or cell == nil then return nil end
    local vehicles, called = U().call(cell, "getVehicles")
    if not called then vehicles, called = U().call(cell, "getVehicleList") end
    if not called or vehicles == nil then return nil end
    local bounds = house.bounds
    local anchor = house.anchor
    if type(bounds) ~= "table" or type(anchor) ~= "table" then return nil end
    local best, bestDistanceSq
    for index = 0, math.min(255, SC.NativeList.size(vehicles) - 1) do
        local vehicle = SC.NativeList.get(vehicles, index)
        local name, nameCalled = U().call(vehicle, "getScriptName")
        name = nameCalled and type(name) == "string" and string.lower(name) or ""
        if string.find(name, "truck", 1, true)
            or string.find(name, "pickup", 1, true) then
            local x, y, z = U().position(vehicle)
            if tonumber(x) and tonumber(y) and math.floor(tonumber(z) or 0)
                == math.floor(tonumber(anchor.z) or 0) then
                local dx = x < bounds.x1 and bounds.x1 - x
                    or x > bounds.x2 and x - bounds.x2 or 0
                local dy = y < bounds.y1 and bounds.y1 - y
                    or y > bounds.y2 and y - bounds.y2 or 0
                local distanceSq = dx * dx + dy * dy
                local square = U().gridSquare(math.floor(x), math.floor(y),
                    math.floor(tonumber(z) or 0))
                if square and distanceSq <= 16 * 16
                    and (bestDistanceSq == nil or distanceSq < bestDistanceSq) then
                    best = { x = math.floor(x), y = math.floor(y),
                        z = math.floor(tonumber(z) or 0) }
                    bestDistanceSq = distanceSq
                end
            end
        end
    end
    return best
end

Oddballs._nearbyTruckForTests = nearbyTruck

local function objectsAt(square)
    local objects, called = U().call(square, "getObjects")
    return called and objects or nil
end

eachObject = function(square, visitor)
    for _, getter in ipairs({ "getObjects", "getSpecialObjects" }) do
        local objects = getter == "getObjects" and objectsAt(square)
            or select(1, U().call(square, getter))
        if objects then
            for index = 0, math.min(255, SC.NativeList.size(objects) - 1) do
                if visitor(SC.NativeList.get(objects, index), index) == true then
                    return true
                end
            end
        end
    end
    return false
end

local function altarIn(house, spawn)
    for x = house.bounds.x1, house.bounds.x2 do
        for y = house.bounds.y1, house.bounds.y2 do
            local square = U().gridSquare(x, y, 0)
            if roomName(square) == "church" then
                local found = eachObject(square, function(object)
                    local sprite = select(1, U().call(object, "getSprite"))
                    local name = select(1, U().call(sprite, "getName"))
                    local objectName = select(1, U().call(object, "getName"))
                    local label = string.lower(tostring(name or "") .. " "
                        .. tostring(objectName or ""))
                    return string.find(label, "altar", 1, true) ~= nil
                        or string.find(label, "pulpit", 1, true) ~= nil
                end)
                if found then
                    for _, delta in ipairs({ { 0, 0 }, { 0, 1 }, { 1, 0 },
                        { 0, -1 }, { -1, 0 }, { 1, 1 }, { -1, 1 },
                        { 1, -1 }, { -1, -1 } }) do
                        local stand = U().gridSquare(x + delta[1], y + delta[2], 0)
                        if roomName(stand) == "church"
                            and U().isSafeSpawnSquare(stand) then
                            return point(stand)
                        end
                    end
                end
            end
        end
    end
    return spawn
end

local function vestryIn(house, building)
    for x = house.bounds.x1, house.bounds.x2 do
        for y = house.bounds.y1, house.bounds.y2 do
            local square = U().gridSquare(x, y, 0)
            if square and select(1, U().call(square, "getBuilding")) == building then
                -- The ceremony later resolves the saved door by square. Only
                -- use a square with one distinct door so it cannot open a
                -- different door at a junction.
                local oneDoor, multipleDoors
                eachObject(square, function(object)
                    if U().instanceOf(object, "IsoDoor") then
                        if oneDoor and oneDoor ~= object then multipleDoors = true end
                        oneDoor = oneDoor or object
                    end
                    return false
                end)
                if oneDoor and not multipleDoors then
                    local open, openCalled = U().call(oneDoor, "IsOpen")
                    if not openCalled then
                        open, openCalled = U().call(oneDoor, "isOpen")
                    end
                    local opposite = select(1, U().call(oneDoor, "getOppositeSquare"))
                    if openCalled and open ~= true and opposite
                        and select(1, U().call(opposite, "getBuilding")) == building then
                        local here, there = roomName(square), roomName(opposite)
                        local side = here == "church" and there ~= "church" and opposite
                            or there == "church" and here ~= "church" and square or nil
                        local sideName = roomName(side)
                        if side and sideName and sideName ~= "bathroom"
                            and U().isSafeSpawnSquare(side) then
                            return point(side), point(square)
                        end
                    end
                end
            end
        end
    end
    return nil, nil
end

local function separated(positions, candidate, minimumSquared)
    for _, existing in ipairs(positions) do
        local dx, dy = existing.x - candidate.x, existing.y - candidate.y
        if existing.z == candidate.z and dx * dx + dy * dy < minimumSquared then
            return false
        end
    end
    return true
end

local function cultPositions(house, player, allowSeen, spawn, count,
    wantedRoom, spacing)
    local positions = { spawn }
    wantedRoom = wantedRoom or "church"
    spacing = spacing or 4
    for _, position in ipairs(house.interior or {}) do
        if #positions >= count then break end
        local square = U().gridSquare(position.x, position.y, position.z or 0)
        local candidate = square and point(square)
        if candidate and roomName(square) == wantedRoom
            and candidateUnseen(square, player, allowSeen)
            and separated(positions, candidate, spacing) then
            positions[#positions + 1] = candidate
        end
    end
    return #positions >= count and positions or nil
end

-- Gary's spot and Ron's: the nearest free floor two to four meters from
-- Gary in the same living room, close enough to trade jokes face to face.
-- A two-man household needs both posts before the group can spawn.
local function feudPositions(house, player, allowSeen, spawn)
    local floor = spawn.z or 0
    local origin = U().gridSquare(spawn.x, spawn.y, floor)
    local room = origin and select(1, U().call(origin, "getRoom"))
    if not room then return nil end
    local best, bestDistance
    for index = 1, math.min(#(house.interior or {}), 256) do
        local position = house.interior[index]
        local distance = (position.x - spawn.x) ^ 2 + (position.y - spawn.y) ^ 2
        if (position.z or 0) == floor and distance >= 4 and distance <= 16
            and (bestDistance == nil or distance < bestDistance) then
            local square = U().gridSquare(position.x, position.y, floor)
            if square and select(1, U().call(square, "getRoom")) == room
                and candidateUnseen(square, player, allowSeen) then
                best, bestDistance = point(square), distance
            end
        end
    end
    return best and { spawn, best } or nil
end

local function livingRoomPackPositions(house, player, allowSeen, spawn)
    local floor = spawn.z or 0
    local origin = U().gridSquare(spawn.x, spawn.y, floor)
    local room = origin and select(1, U().call(origin, "getRoom"))
    if not room then return nil end
    local positions = { spawn }
    for _, position in ipairs(house.interior or {}) do
        if #positions == 4 then break end
        if (position.z or 0) == floor then
            local square = U().gridSquare(position.x, position.y, floor)
            local candidate = square and point(square)
            if candidate and candidateUnseen(square, player, allowSeen)
                and select(1, U().call(square, "getRoom")) == room
                and separated(positions, candidate, 2) then
                positions[#positions + 1] = candidate
            end
        end
    end
    return #positions == 4 and positions or nil
end

-- A baker needs a free floor tile beside a work surface, not the counter's
-- occupied tile.  Every post and fixture must belong to the exact kitchen
-- room and floor containing the first member, even if the house has a second
-- kitchen or another kitchen upstairs.
local function auxiliaryKitchenPositions(house, player, allowSeen, spawn)
    local floor = spawn.z or 0
    local origin = U().gridSquare(spawn.x, spawn.y, floor)
    local kitchen = origin and select(1, U().call(origin, "getRoom"))
    if not kitchen or roomName(origin) ~= "kitchen"
        or not candidateUnseen(origin, player, allowSeen) then return nil end
    local function sameKitchen(square)
        if not square then return false end
        local _, _, z = U().position(square)
        return z == floor
            and select(1, U().call(square, "getRoom")) == kitchen
    end
    local candidates = {}
    for _, position in ipairs(house.interior or {}) do
        local square = U().gridSquare(position.x, position.y, position.z or 0)
        if sameKitchen(square)
            and candidateUnseen(square, player, allowSeen) then
            local score = 0
            for _, delta in ipairs({ { 0, -1 }, { 1, 0 },
                { 0, 1 }, { -1, 0 } }) do
                local neighbor = U().gridSquare(position.x + delta[1],
                    position.y + delta[2], position.z or 0)
                if sameKitchen(neighbor)
                    and type(U().squareObjects) == "function" then
                    U().squareObjects(neighbor, function(object)
                        local container = select(1,
                            U().call(object, "getContainer"))
                        local kind = string.lower(tostring(container
                            and select(1, U().call(container, "getType")) or ""))
                        if kind == "stove" or kind == "microwave"
                            or U().instanceOf(object, "IsoStove") then
                            score = math.max(score, 3)
                        elseif kind == "counter" then
                            score = math.max(score, 2)
                        elseif kind == "fridge" or kind == "freezer" then
                            score = math.max(score, 1)
                        end
                    end, 32)
                end
            end
            if score > 0 then
                candidates[#candidates + 1] = {
                    post = point(square), score = score,
                    nearSpawn = (position.x - spawn.x) ^ 2
                        + (position.y - spawn.y) ^ 2,
                }
            end
        end
    end
    table.sort(candidates, function(left, right)
        if left.score ~= right.score then return left.score > right.score end
        if left.nearSpawn ~= right.nearSpawn then
            return left.nearSpawn < right.nearSpawn
        end
        if left.post.y ~= right.post.y then return left.post.y < right.post.y end
        return left.post.x < right.post.x
    end)
    for _, spacing in ipairs({ 4, 2 }) do
        local posts = {}
        for _, option in ipairs(candidates) do
            if separated(posts, option.post, spacing) then
                posts[#posts + 1] = option.post
                if #posts == 3 then return posts end
            end
        end
    end
    -- The fallback keeps the same room/floor constraint as the preferred
    -- workstations, rather than pulling a baker from a different kitchen.
    local posts = { point(origin) }
    for _, position in ipairs(house.interior or {}) do
        local square = U().gridSquare(position.x, position.y, position.z or 0)
        local candidate = sameKitchen(square) and point(square) or nil
        if candidate and candidateUnseen(square, player, allowSeen)
            and separated(posts, candidate, 2) then
            posts[#posts + 1] = candidate
            if #posts == 3 then return posts end
        end
    end
    return nil
end
Oddballs._auxiliaryKitchenPositionsForTests = auxiliaryKitchenPositions

local function exteriorWindow(square, building)
    local x, y, z = U().position(square)
    if x == nil then return false end
    for _, delta in ipairs({ { 0, 0 }, { -1, 0 }, { 1, 0 },
        { 0, -1 }, { 0, 1 } }) do
        local holder = U().gridSquare(x + delta[1], y + delta[2], z or 0)
        if eachObject(holder, function(object)
            if not U().instanceOf(object, "IsoWindow") then return false end
            local opposite = select(1, U().call(object, "getOppositeSquare"))
            local holderBuilding = select(1, U().call(holder, "getBuilding"))
            local oppositeBuilding = select(1, U().call(opposite, "getBuilding"))
            return holderBuilding == building and oppositeBuilding ~= building
                or oppositeBuilding == building and holderBuilding ~= building
        end) then return true end
    end
    return false
end

local function purdyPerches(house, building, player, allowSeen)
    local positions = {}
    for x = house.bounds.x1, house.bounds.x2 do
        for y = house.bounds.y1, house.bounds.y2 do
            local square = U().gridSquare(x, y, 1)
            local candidate = square and point(square)
            if candidate and select(1, U().call(square, "getBuilding"))
                == building and candidateUnseen(square, player, allowSeen)
                and exteriorWindow(square, building)
                and separated(positions, candidate, 4) then
                positions[#positions + 1] = candidate
                if #positions == 3 then return positions end
            end
        end
    end
    return nil
end

local function duelGroundNear(house, building)
    for _, opening in ipairs(house.openings or {}) do
        if opening.kind == "door" then
            for radius = 7, 9 do
                for dx = -radius, radius do
                    for _, dy in ipairs({ -radius, radius }) do
                        local square = U().gridSquare(opening.x + dx,
                            opening.y + dy, opening.z or 0)
                        if square and U().isSafeSpawnSquare(square)
                            and select(1, U().call(square, "getBuilding"))
                                ~= building then
                            return point(square)
                        end
                    end
                end
            end
        end
    end
    return nil
end

local houseRooms = {
    livingroom = true, kitchen = true, bedroom = true,
    diningroom = true, hallway = true, laundry = true,
}

local MAIL_RADII = { 24, 40, 56, 72, 96, 120, 144 }
local MAIL_OFFSETS = {
    { 0, 0 }, { 6, 0 }, { -6, 0 }, { 0, 6 }, { 0, -6 },
}

local function mailTargetsNear(house, building, player)
    local anchor = house.anchor
    local visited, targets = {}, {}
    local function consider(x, y)
        local square = U().gridSquare(x, y, 0)
        local name = roomName(square)
        if not houseRooms[name] then return false end
        local other = select(1, U().call(square, "getBuilding"))
        if not other or other == building or visited[other] then return false end
        visited[other] = true
        local destination = SC.Factions.oddballHouseAt(square, player, true)
        if not destination or destination.id == house.id then return false end
        local door
        for _, opening in ipairs(destination.openings or {}) do
            if opening.kind == "door" then door = opening break end
        end
        if not door then return false end
        local inside
        for _, position in ipairs(destination.interior or {}) do
            if not inside then inside = position end
            local dx, dy = position.x - door.x, position.y - door.y
            local prior = inside and ((inside.x - door.x) ^ 2
                + (inside.y - door.y) ^ 2) or -1
            if dx * dx + dy * dy > prior then inside = position end
        end
        if not inside then return false end
        local label = SC.Factions.describeLocation(door)
        targets[#targets + 1] = {
            x = door.x, y = door.y, z = door.z or 0,
            houseId = destination.id,
            label = label and label.address or ("House near "
                .. tostring(door.x) .. ", " .. tostring(door.y)),
            inside = { x = inside.x, y = inside.y, z = inside.z or 0 },
        }
        return #targets >= 4
    end
    -- Sparse, bounded loaded-square search. The expensive building descriptor
    -- runs once per discovered house, and the pass stops at four real doors.
    for _, radius in ipairs(MAIL_RADII) do
        for angleIndex = 0, 31 do
            local angle = angleIndex * math.pi / 16
            local centerX = math.floor(anchor.x + math.cos(angle) * radius)
            local centerY = math.floor(anchor.y + math.sin(angle) * radius)
            for _, offset in ipairs(MAIL_OFFSETS) do
                if consider(centerX + offset[1], centerY + offset[2]) then
                    local home = table.remove(targets, 4)
                    local homeInside = home.inside
                    home.inside = nil
                    for _, target in ipairs(targets) do target.inside = nil end
                    return targets, home, homeInside
                end
            end
        end
    end
    return nil, nil, nil
end

-- The horde is placed only in a real, separate room. Its one closed door
-- divides the room from Caleb's reachable standing square.
local function survivalistSite(house, square, player, allowSeen)
    local rooms, choices = {}, {}
    for _, position in ipairs(house.interior or {}) do
        local tile = U().gridSquare(position.x, position.y, position.z or 0)
        local room = tile and select(1, U().call(tile, "getRoom"))
        local name = roomName(tile)
        if room and (name == "bedroom" or name == "storage"
            or name == "livingroom" or name == "kitchen")
            and candidateUnseen(tile, player, allowSeen) then
            if not rooms[room] then
                rooms[room] = { room = room, tiles = {} }
                choices[#choices + 1] = rooms[room]
            end
            rooms[room].tiles[#rooms[room].tiles + 1] = point(tile)
        end
    end
    for _, choice in ipairs(choices) do
        if #choice.tiles >= 4 and #choice.tiles <= 28 then
            local doors, windows, unsafeOpening = {}, 0, false
            local visited = {}
            local x1, x2, y1, y2
            for _, tile in ipairs(choice.tiles) do
                x1 = math.min(x1 or tile.x, tile.x)
                x2 = math.max(x2 or tile.x, tile.x)
                y1 = math.min(y1 or tile.y, tile.y)
                y2 = math.max(y2 or tile.y, tile.y)
            end
            for x = x1 - 1, x2 + 1 do
                for y = y1 - 1, y2 + 1 do
                    local tile = U().gridSquare(x, y, 0)
                    if tile then
                        U().squareObjects(tile, function(object, index)
                            if visited[object] then return end
                            visited[object] = true
                            local door = U().instanceOf(object, "IsoDoor")
                            local window = U().instanceOf(object, "IsoWindow")
                            if not door and not window then return end
                            local north = select(1, U().call(object, "getNorth"))
                            if type(north) ~= "boolean" then return end
                            local other = U().gridSquare(x - (north and 0 or 1),
                                y - (north and 1 or 0), 0)
                            local hereRoom = select(1, U().call(tile, "getRoom"))
                            local thereRoom = select(1, U().call(other, "getRoom"))
                            if (hereRoom == choice.room) ==
                                (thereRoom == choice.room) then return end
                            if window then
                                windows = windows + 1
                                if select(1, U().call(object, "IsOpen")) == true
                                    or select(1, U().call(object, "isSmashed")) == true then
                                    unsafeOpening = true
                                end
                            elseif select(1, U().call(object, "IsOpen")) == false then
                                local outside = hereRoom == choice.room and other
                                    or tile
                                if candidateUnseen(outside, player, allowSeen) then
                                    doors[#doors + 1] = {
                                        door = { x = x, y = y, z = 0,
                                            objectIndex = index, kind = "door" },
                                        outside = point(outside) }
                                end
                            else
                                unsafeOpening = true
                            end
                        end, 96)
                    end
                end
            end
            if #doors == 1 and windows <= 2 and not unsafeOpening then
                return { kind = "resident", room = roomName(square),
                    house = house, anchor = point(square) or house.anchor,
                    spawn = doors[1].outside,
                    sealedRoom = choice.tiles[1],
                    roomDoor = doors[1].door,
                    hordeSpawns = choice.tiles }
            end
        end
    end
    return nil
end

local function configureResidentRescueAndGrave(site, house, spawn, definition, name, player,
    allowSeen, building, captiveSpawns)
    if definition.id == "garage_rescue_eli_rourke"
        or definition.id == "radio_rescue_nate_duvall" then
        local opening = partyOpening(house, spawn, "door")
        local holder = opening and U().gridSquare(opening.x,
            opening.y, opening.z or 0)
        local objects = holder and select(1, U().call(holder, "getObjects"))
        local door = objects and SC.NativeList
            and SC.NativeList.get(objects, opening.objectIndex) or nil
        if not door or select(1, U().call(door, "IsOpen")) ~= false then
            return nil
        end
        site.rescueDoor = opening
        if definition.id == "garage_rescue_eli_rourke" then
            local room = select(1, U().call(
                U().gridSquare(spawn.x, spawn.y, spawn.z or 0), "getRoom"))
            local best, bestScore
            for _, position in ipairs(house.interior or {}) do
                local candidate = U().gridSquare(position.x, position.y,
                    position.z or 0)
                if room and candidate and candidateUnseen(candidate,
                    player, allowSeen)
                    and select(1, U().call(candidate, "getRoom")) == room then
                    local edgeCount = 0
                    for _, step in ipairs({ { 1, 0 }, { -1, 0 },
                        { 0, 1 }, { 0, -1 } }) do
                        local neighbor = U().gridSquare(position.x + step[1],
                            position.y + step[2], position.z or 0)
                        if neighbor and select(1, U().call(neighbor,
                            "getRoom")) ~= room then edgeCount = edgeCount + 1 end
                    end
                    local doorDistance = (position.x - opening.x) ^ 2
                        + (position.y - opening.y) ^ 2
                    if edgeCount > 0 and doorDistance >= 4 then
                        local score = edgeCount * 100
                            + math.min(doorDistance, 25)
                        if not bestScore or score > bestScore then
                            best, bestScore = point(candidate), score
                        end
                    end
                end
            end
            if not best then return nil end
            site.spawn = best
        end
    end
    if definition.id == "spiffo_dressup_ambush" then
        site.memberSpawns = livingRoomPackPositions(house, player,
            allowSeen, spawn)
        if not site.memberSpawns then return nil end
    end
    if definition.id == "pyromaniac_earl_kessler" then
        local bounds = house.bounds or {}
        if not bounds.x1 or not bounds.x2 or not bounds.y1 or not bounds.y2
            or (bounds.x2 - bounds.x1 + 1) * (bounds.y2 - bounds.y1 + 1) > 900 then
            return nil
        end
        local spawnSquare = U().gridSquare(spawn.x, spawn.y, spawn.z or 0)
        local spawnRoom = select(1, U().call(spawnSquare, "getRoom"))
        local candidates, seen = {}, {}
        for _, position in ipairs(house.interior or {}) do
            local option = U().gridSquare(position.x, position.y, position.z or 0)
            local room = option and select(1, U().call(option, "getRoom"))
            local dx, dy = position.x - spawn.x, position.y - spawn.y
            if option and spawnRoom and room == spawnRoom
                and (position.z or 0) == (spawn.z or 0)
                and dx * dx + dy * dy <= 25 and dx * dx + dy * dy > 0
                and U().isSquareFree(option) then
                local candidate = point(option)
                local key = candidate and tostring(candidate.x) .. ":"
                    .. tostring(candidate.y) or nil
                if key and not seen[key] then
                    seen[key] = true
                    candidates[#candidates + 1] = candidate
                end
            end
        end
        if #candidates < 2 then return nil end
        local hash = type(U().stableHash) == "function"
            and U().stableHash(tostring(house.id) .. ":pyro-fuel") or 0
        local wanted = math.min(#candidates, 2 + hash % 5)
        site.fuelPosts = {}
        local used = {}
        for _ = 1, wanted do
            local best, bestDistance, bestTie
            for _, candidate in ipairs(candidates) do
                local key = tostring(candidate.x) .. ":" .. tostring(candidate.y)
                if not used[key] then
                    local minSquared = #site.fuelPosts == 0
                        and (candidate.x - spawn.x) ^ 2
                            + (candidate.y - spawn.y) ^ 2
                        or math.huge
                    for _, existing in ipairs(site.fuelPosts) do
                        local dx, dy = candidate.x - existing.x,
                            candidate.y - existing.y
                        minSquared = math.min(minSquared, dx * dx + dy * dy)
                    end
                    if #site.fuelPosts == 0 or minSquared >= 4 then
                        local tie = type(U().stableHash) == "function"
                            and U().stableHash(tostring(house.id) .. ":pyro:"
                                .. key) or 0
                        if best == nil or minSquared > bestDistance
                            or minSquared == bestDistance and tie > bestTie then
                            best, bestDistance, bestTie = candidate,
                                minSquared, tie
                        end
                    end
                end
            end
            if not best then break end
            site.fuelPosts[#site.fuelPosts + 1] = best
            used[tostring(best.x) .. ":" .. tostring(best.y)] = true
        end
        if #site.fuelPosts < 2 then return nil end
    end
    if definition.captives == true then
        local count = 1
        local hash = type(U().stableHash) == "function"
            and U().stableHash(tostring(house.id) .. ":deputy-captives") or 0
        if #captiveSpawns >= 2 and hash % 2 == 0 then count = 2 end
        site.captiveSpawns = {}
        for index = 1, count do
            site.captiveSpawns[index] = captiveSpawns[index]
        end
    end
    if definition.id == "voice_actor_vera_quill" then
        local opening = partyOpening(house, spawn, "door")
        local holder = opening and U().gridSquare(opening.x,
            opening.y, opening.z or 0)
        local objects = holder and select(1, U().call(holder, "getObjects"))
        local door = objects and SC.NativeList
            and SC.NativeList.get(objects, opening.objectIndex) or nil
        if not door or select(1, U().call(door, "IsOpen")) ~= false then
            return nil
        end
        local bedroom = select(1, U().call(
            U().gridSquare(spawn.x, spawn.y, spawn.z or 0), "getRoom"))
        for _, windowPost in ipairs(house.openings or {}) do
            if windowPost.kind == "window" then
                local windowSquare = U().gridSquare(windowPost.x,
                    windowPost.y, windowPost.z or 0)
                local windowObjects = windowSquare and select(1,
                    U().call(windowSquare, "getObjects"))
                local window = windowObjects and SC.NativeList
                    and SC.NativeList.get(windowObjects,
                        windowPost.objectIndex) or nil
                local north = window and select(1,
                    U().call(window, "getNorth"))
                if type(north) == "boolean" then
                    local opposite = U().gridSquare(windowPost.x
                        - (north and 0 or 1), windowPost.y
                        - (north and 1 or 0), windowPost.z or 0)
                    local here = select(1, U().call(windowSquare, "getRoom"))
                    local there = select(1, U().call(opposite, "getRoom"))
                    if (here == bedroom or there == bedroom)
                        and (select(1, U().call(window, "IsOpen")) == true
                            or select(1, U().call(window,
                                "isSmashed")) == true) then
                        return nil
                    end
                end
            end
        end
        site.bedroomDoor = opening
    end
    if definition.id == "digger_merle_lusby" then
        local bounds = house.bounds or {}
        local floorIsNatural = function(option)
            local floor = option and select(1, U().call(option, "getFloor"))
            local texture = floor and select(1,
                U().call(floor, "getTextureName")) or ""
            texture = tostring(texture or "")
            return string.sub(texture, 1, 23) == "floors_exterior_natural"
                or string.sub(texture, 1, 17) == "blends_natural_01"
        end
        for _, side in ipairs({ -1, 1 }) do
            if site.grave then break end
            for gap = 2, 8 do
                if site.grave then break end
                local y = side < 0 and bounds.y1 - gap or bounds.y2 + gap
                for x = bounds.x1, bounds.x2 do
                    local target = U().gridSquare(x, y, 0)
                    local partner = U().gridSquare(x - 1, y, 0)
                    local post = U().gridSquare(x, y + side, 0)
                    if target and partner and post
                        and floorIsNatural(target)
                        and floorIsNatural(partner)
                        and roomName(target) == nil
                        and roomName(partner) == nil
                        and U().isSquareFree(target)
                        and U().isSquareFree(partner)
                        and candidateUnseen(post, player, allowSeen) then
                        site.grave = point(target)
                        site.spawn = point(post)
                        break
                    end
                end
            end
        end
        if not site.grave then return nil end
    else
        return false
    end
    return site
end

local function configureResidentCommunity(site, house, spawn, definition, name, player,
    allowSeen, building, captiveSpawns)
    if definition.id == "cult_brother_silas" then
        local desired = tonumber(definition.memberCountMin) or 3
        local hash = type(U().stableHash) == "function"
            and U().stableHash(tostring(house.id) .. ":cult-count") or 0
        if hash % 2 == 0 then desired = tonumber(definition.memberCountMax) or desired end
        site.memberSpawns = cultPositions(house, player, allowSeen, spawn, desired)
            or (desired > 3 and cultPositions(house, player, allowSeen, spawn, 3))
        if not site.memberSpawns then return nil end
        site.altar = altarIn(house, spawn)
    elseif definition.id == "wedding_lonnie_tackett" then
        site.altar = altarIn(house, spawn)
        site.vestry, site.vestryDoor = vestryIn(house, building)
        if not site.vestry or not site.vestryDoor then return nil end
    elseif definition.id == "postman_virgil_toombs" then
        site.mailTargets, site.homeTarget, site.homeZombie =
            mailTargetsNear(house, building, player)
        if not site.mailTargets or not site.homeTarget or not site.homeZombie then
            return nil
        end
    elseif definition.id == "duelist_clem_sutter" then
        site.duelGround = duelGroundNear(house, building)
        if not site.duelGround then return nil end
    elseif definition.id == "sniper_purdy_clan" then
        site.tradePost = spawn
        site.memberSpawns = purdyPerches(house, building, player, allowSeen)
        if not site.memberSpawns then return nil end
        site.spawn = site.memberSpawns[1]
    elseif definition.id == "christmas_kris_kimbrough" then
        for _, position in ipairs(house.interior or {}) do
            local candidate = U().gridSquare(position.x, position.y,
                position.z or 0)
            local candidateRoom = roomName(candidate)
            if (candidateRoom == "storage" or candidateRoom == "stockroom"
                or candidateRoom == "toystorage")
                and candidateUnseen(candidate, player, allowSeen)
                and (position.x - spawn.x) ^ 2
                    + (position.y - spawn.y) ^ 2 >= 9 then
                site.elvesRoom = point(candidate)
                break
            end
        end
        if not site.elvesRoom then return nil end
    elseif definition.id == "watcher_pettigrew_lusk" then
        site.neighbors = {}
        for _, other in ipairs(SC.Factions.list(false)) do
            local anchor = other.house and other.house.anchor
            local nearX, nearY = anchor and tonumber(anchor.x),
                anchor and tonumber(anchor.y)
            if other.oddball == nil and other.lifecycle ~= "destroyed"
                and nearX and nearY and other.house
                and other.house.id ~= house.id then
                local distance = (nearX - spawn.x) ^ 2
                    + (nearY - spawn.y) ^ 2
                if distance >= 25 and distance <= 80 * 80 then
                    site.neighbors[#site.neighbors + 1] = {
                        id = other.id, x = math.floor(nearX),
                        y = math.floor(nearY), z = tonumber(anchor.z) or 0,
                        name = other.name or "the next house" }
                    if #site.neighbors == 3 then break end
                end
            end
        end
        if #site.neighbors < 2 then return nil end
    elseif definition.id == "slot_lester_voss" then
        local door
        for _, opening in ipairs(house.openings or {}) do
            if opening.kind == "door" then door = opening break end
        end
        if not door then return nil end
        local holder = U().gridSquare(door.x, door.y, door.z or 0)
        local objects = holder and select(1, U().call(holder, "getObjects"))
        local doorObject = objects and SC.NativeList
            and SC.NativeList.get(objects, door.objectIndex) or nil
        local north = doorObject and select(1,
            U().call(doorObject, "getNorth"))
        if type(north) ~= "boolean" then return nil end
        local opposite = U().gridSquare(door.x - (north and 0 or 1),
            door.y - (north and 1 or 0), door.z or 0)
        local outside = roomName(holder) == nil and holder
            or opposite and roomName(opposite) == nil and opposite or nil
        if not outside then return nil end
        local wifePost
        for _, position in ipairs(house.interior or {}) do
            local option = U().gridSquare(position.x, position.y,
                position.z or 0)
            if option and candidateUnseen(option, player, allowSeen)
                and (position.x - spawn.x) ^ 2
                    + (position.y - spawn.y) ^ 2 >= 4 then
                local distance = (position.x - door.x) ^ 2
                    + (position.y - door.y) ^ 2
                if not wifePost or distance < wifePost.distance then
                    wifePost = { position = point(option), distance = distance }
                end
            end
        end
        if not wifePost then return nil end
        site.slotDoor = door
        site.slotOutside = point(outside)
        site.memberSpawns = { spawn, wifePost.position }
    elseif definition.id == "tupelo_boys" then
        site.memberSpawns = cultPositions(house, player, allowSeen,
            spawn, 4, "bar", 2) or cultPositions(house, player,
                allowSeen, spawn, 3, "bar", 2)
        if not site.memberSpawns then return nil end
    elseif definition.id == "rosewood_auxiliary" then
        local bounds = house.bounds or {}
        local area = ((tonumber(bounds.x2) or 0)
            - (tonumber(bounds.x1) or 0) + 1)
            * ((tonumber(bounds.y2) or 0)
                - (tonumber(bounds.y1) or 0) + 1)
        if area < 90 then return nil end
        site.memberSpawns = auxiliaryKitchenPositions(house, player,
            allowSeen, spawn)
        if not site.memberSpawns then return nil end
        site.spawn = site.memberSpawns[1]
    else
        return false
    end
    return site
end

local function configureResidentRural(site, house, spawn, definition, name, player,
    allowSeen, building, captiveSpawns)
    if definition.id == "bledsoe_brothers_still" then
        local bounds = house.bounds or {}
        local area = ((tonumber(bounds.x2) or 0)
            - (tonumber(bounds.x1) or 0) + 1)
            * ((tonumber(bounds.y2) or 0)
                - (tonumber(bounds.y1) or 0) + 1)
        if area > 90 then return nil end
        site.memberSpawns = cultPositions(house, player,
            allowSeen, spawn, 2, name, 2)
        if not site.memberSpawns then return nil end
        local waterNearby = false
        for radius = 4, 24, 4 do
            for angle = 0, 15 do
                local theta = angle * math.pi / 8
                local water = U().gridSquare(
                    math.floor(spawn.x + math.cos(theta) * radius),
                    math.floor(spawn.y + math.sin(theta) * radius), 0)
                if water and SC.Topology and type(SC.Topology.squareIsWater)
                    == "function" and SC.Topology.squareIsWater(water) then
                    waterNearby = true; break
                end
            end
            if waterNearby then break end
        end
        if not waterNearby then return nil end
    elseif definition.id == "crabtree_sheep_farm" then
        site.memberSpawns = cultPositions(house, player, allowSeen,
            spawn, 2, name, 2)
        site.animalSpawns = animalPostsIn(house, name, player,
            allowSeen, 6, site.memberSpawns)
        if not site.memberSpawns or not site.animalSpawns then return nil end
    elseif definition.id == "jedediah_cattle_drive" then
        site.animalSpawns = animalPostsIn(house, name, player,
            allowSeen, 4, spawn)
        if not site.animalSpawns then return nil end
        for radius = 6, 30, 3 do
            for angle = 0, 15 do
                local theta = angle * math.pi / 8
                local trail = U().gridSquare(
                    math.floor(spawn.x + math.cos(theta) * radius),
                    math.floor(spawn.y + math.sin(theta) * radius), 0)
                if trail and roadSquare(trail) then
                    site.trail = point(trail); break
                end
            end
            if site.trail then break end
        end
        if not site.trail then return nil end
    elseif definition.id == "gideon_mister_buttons" then
        local birdPost = animalPostsIn(house, name, player,
            allowSeen, 1, spawn)
        site.animalSpawns = birdPost
        site.kitchenDoor = partyOpening(house, spawn, "door")
        if not site.kitchenDoor or not site.animalSpawns then return nil end
    elseif definition.id == "renfro_rat_king" then
        if partyOpening(house, spawn, "window") then return nil end
        local room = select(1, U().call(U().gridSquare(spawn.x,
            spawn.y, spawn.z or 0), "getRoom"))
        site.animalSpawns = {}
        for _, position in ipairs(house.interior or {}) do
            local option = U().gridSquare(position.x, position.y,
                position.z or 0)
            if option and (position.x ~= spawn.x or position.y ~= spawn.y
                or position.z ~= spawn.z)
                and select(1, U().call(option, "getRoom")) == room
                and candidateUnseen(option, player, allowSeen) then
                site.animalSpawns[#site.animalSpawns + 1] = point(option)
                if #site.animalSpawns == 8 then break end
            end
        end
        if #site.animalSpawns < 8 then return nil end
    elseif definition.id == "trestle_goatman" then
        local woods
        for radius = 8, 24, 4 do
            for angle = 0, 15 do
                local theta = angle * math.pi / 8
                local candidate = U().gridSquare(
                    math.floor(spawn.x + math.cos(theta) * radius),
                    math.floor(spawn.y + math.sin(theta) * radius), 0)
                if candidate and roomName(candidate) == nil
                    and (candidateUnseen(candidate, player, allowSeen)
                        or select(1, U().call(candidate, "getTree"))) then
                    local floor = select(1, U().call(candidate, "getFloor"))
                    local sprite = floor and select(1,
                        U().call(floor, "getSprite"))
                    local texture = sprite and select(1,
                        U().call(sprite, "getName")) or ""
                    if candidateUnseen(candidate, player, allowSeen)
                        and type(texture) == "string"
                        and string.find(string.lower(texture), "rail", 1, true) then
                        site.haunt = point(candidate)
                        site.hauntKind = "rail"
                        break
                    end
                    if not woods and select(1,
                        U().call(candidate, "getTree")) then
                        for _, offset in ipairs({ { 1, 0 }, { -1, 0 },
                            { 0, 1 }, { 0, -1 } }) do
                            local adjacent = U().gridSquare(
                                math.floor(spawn.x + math.cos(theta) * radius)
                                    + offset[1],
                                math.floor(spawn.y + math.sin(theta) * radius)
                                    + offset[2], 0)
                            if adjacent and candidateUnseen(adjacent,
                                player, allowSeen) then
                                woods = point(adjacent); break
                            end
                        end
                    end
                end
            end
            if site.haunt then break end
        end
        site.haunt = site.haunt or woods
        site.hauntKind = site.hauntKind or "woods"
        if not site.haunt then return nil end
    elseif definition.id == "tolliver_farm_siege" then
        local bounds = house.bounds or {}
        local area = ((tonumber(bounds.x2) or 0)
            - (tonumber(bounds.x1) or 0) + 1)
            * ((tonumber(bounds.y2) or 0)
                - (tonumber(bounds.y1) or 0) + 1)
        if area < 100 then return nil end
        site.memberSpawns = cultPositions(house, player, allowSeen,
            spawn, 4, name, 2)
        if not site.memberSpawns then return nil end
    else
        return false
    end
    return site
end

local function configureResidentRooms(site, house, spawn, definition, name, player,
    allowSeen, building, captiveSpawns)
    if definition.id == "sleeping_it_off" then
        local bounds = house.bounds or {}
        local spawnTile = U().gridSquare(spawn.x, spawn.y, spawn.z or 0)
        local spawnRoom = select(1, U().call(spawnTile, "getRoom"))
        local building = select(1, U().call(spawnTile, "getBuilding"))
        if not spawnRoom or not bounds.x1 or not bounds.x2
            or not bounds.y1 or not bounds.y2 then return nil end
        -- The clear interior posts exclude occupied bed tiles. Inspect the
        -- room's actual squares while keeping the actor spawn on a clear post.
        for x = bounds.x1, bounds.x2 do
            for y = bounds.y1, bounds.y2 do
                local tile = U().gridSquare(x, y, spawn.z or 0)
                if tile and roomName(tile) == name
                    and select(1, U().call(tile, "getRoom")) == spawnRoom
                    and select(1, U().call(tile, "getBuilding")) == building
                    and not site.bed then
                    U().squareObjects(tile, function(object, index)
                        local label = select(1, U().call(object, "getName"))
                        local sprite = select(1, U().call(object, "getSprite"))
                        local spriteName = sprite and select(1,
                            U().call(sprite, "getName")) or ""
                        label = string.lower(tostring(label or ""))
                        spriteName = string.lower(tostring(spriteName or ""))
                        if (string.find(label, "bed", 1, true)
                            and not string.find(label, "bedside", 1, true))
                            or string.find(spriteName,
                                "furniture_bedding", 1, true) then
                            site.bed = { x = x, y = y,
                                z = spawn.z or 0, objectIndex = index }
                            return false
                        end
                    end, 64)
                end
                if site.bed then break end
            end
            if site.bed then break end
        end
        if not site.bed then return nil end
    elseif definition.id == "man_in_the_chair" then
        local frontDoor = house.primaryEntry
        if not frontDoor then return nil end
        for _, position in ipairs(house.interior or {}) do
            local tile = U().gridSquare(position.x, position.y,
                position.z or 0)
            if roomName(tile) == "livingroom" and not site.chair
                and (position.x - frontDoor.x) ^ 2
                    + (position.y - frontDoor.y) ^ 2 <= 12 * 12 then
                U().squareObjects(tile, function(object, index)
                    local label = select(1, U().call(object, "getName"))
                    local sprite = select(1, U().call(object, "getSprite"))
                    local spriteName = sprite and select(1,
                        U().call(sprite, "getName")) or ""
                    label = string.lower(tostring(label or ""))
                    spriteName = string.lower(tostring(spriteName or ""))
                    if string.find(label, "armchair", 1, true)
                        or string.find(spriteName,
                            "furniture_seating_indoor", 1, true) then
                        site.chair = { x = position.x, y = position.y,
                            z = position.z or 0, objectIndex = index }
                        return false
                    end
                end, 64)
            end
            if site.chair then break end
        end
        for _, position in ipairs(house.interior or {}) do
            local tile = U().gridSquare(position.x, position.y,
                position.z or 0)
            if roomName(tile) == "bedroom" and position.z == spawn.z
                and candidateUnseen(tile, player, allowSeen) then
                local door = partyOpening(house, point(tile), "door")
                if door then
                    site.bedroom = point(tile)
                    site.bedroomDoor = door
                    break
                end
            end
        end
        if not site.chair or not site.bedroomDoor then return nil end
    elseif definition.id == "tommy_two_lengths" then
        site.animalSpawns = animalPostsIn(house, name, player,
            allowSeen, 1, spawn)
        if not site.animalSpawns then return nil end
        for radius = 12, 60, 4 do
            for angle = 0, 15 do
                local theta = angle * math.pi / 8
                local road = U().gridSquare(
                    math.floor(spawn.x + math.cos(theta) * radius),
                    math.floor(spawn.y + math.sin(theta) * radius), 0)
                if road and roadSquare(road)
                    and candidateUnseen(road, player, allowSeen) then
                    site.racePost = point(road); break
                end
            end
            if site.racePost then break end
        end
        if not site.racePost then return nil end
    else
        return false
    end
    return site
end

local function configureResidentCellarAndStage(site, house, spawn, definition, name, player,
    allowSeen, building, captiveSpawns)
    if definition.id == "gordon_pettibone" then
        -- Household descriptors deliberately keep ground-floor interiors.
        -- Search the same building footprint at z=-1 for Gordon's bunker.
        local bounds = house.bounds or {}
        for x = bounds.x1, bounds.x2 do
            for y = bounds.y1, bounds.y2 do
                local tile = U().gridSquare(x, y, -1)
                local room = roomName(tile)
                if tile and (room == "basement" or room == "cellar"
                    or room == "storage" or room == "utility")
                    and candidateUnseen(tile, player, allowSeen) then
                    U().squareObjects(tile, function(object, index)
                        if site.bunkerDoor or not U().instanceOf(object,
                            "IsoDoor") then return end
                        local north = select(1, U().call(object, "getNorth"))
                        if type(north) ~= "boolean" then return end
                        local other = U().gridSquare(x - (north and 0 or 1),
                            y - (north and 1 or 0), -1)
                        if not other or roomName(other) == room
                            or not U().isSafeSpawnSquare(other) then return end
                        site.bunkerDoor = { x = x, y = y, z = -1,
                            objectIndex = index }
                        site.bunkerOutside = point(other)
                        site.spawn = point(tile)
                        return false
                    end, 64)
                end
                if site.bunkerDoor then break end
            end
            if site.bunkerDoor then break end
        end
        if not site.bunkerDoor then return nil end
    elseif definition.id == "morton_buster" then
        -- The stage changes only if Rusty already owns a theatre.
        local rustySeeded = state.seeded.ringmaster_rusty_pell ~= nil
        if rustySeeded and name ~= "bar"
            or not rustySeeded and name ~= "theatre"
                and name ~= "theater" then return nil end
        for _, position in ipairs(house.interior or {}) do
            local tile = U().gridSquare(position.x, position.y,
                position.z or 0)
            if roomName(tile) == name then
                U().squareObjects(tile, function(object, index)
                    local label = string.lower(tostring(select(1,
                        U().call(object, "getName")) or ""))
                    local sprite = select(1, U().call(object, "getSprite"))
                    local texture = string.lower(tostring(sprite and select(1,
                        U().call(sprite, "getName")) or ""))
                    if string.find(label, "chair", 1, true)
                        or string.find(texture, "seating", 1, true) then
                        site.chair = { x = position.x, y = position.y,
                            z = position.z or 0, objectIndex = index }
                        return false
                    end
                end, 64)
            end
            if site.chair then break end
        end
        if not site.chair then return nil end
    elseif definition.id == "werewolf_dalton_reese" then
        local bounds = house.bounds or {}
        for x = bounds.x1, bounds.x2 do
            for y = bounds.y1, bounds.y2 do
                local cellarSquare = U().gridSquare(x, y, -1)
                local cellarName = roomName(cellarSquare)
                if cellarSquare and candidateUnseen(cellarSquare,
                    player, allowSeen)
                    and (cellarName == "basement"
                        or cellarName == "cellar"
                        or cellarName == "storage") then
                    site.cellar = point(cellarSquare)
                    U().squareObjects(cellarSquare, function(object, index)
                        if not site.cellarDoor
                            and U().instanceOf(object, "IsoDoor") then
                            site.cellarDoor = { x = x, y = y, z = -1,
                                objectIndex = index, kind = "door" }
                        end
                    end, 64)
                end
                if site.cellar and site.cellarDoor then break end
            end
            if site.cellar and site.cellarDoor then break end
        end
        if not site.cellar or not site.cellarDoor then return nil end
        for radius = 15, 25, 5 do
            for angle = 0, 15 do
                local theta = angle * math.pi / 8
                local treeSquare = U().gridSquare(
                    math.floor(spawn.x + math.cos(theta) * radius),
                    math.floor(spawn.y + math.sin(theta) * radius), 0)
                local tree = treeSquare and select(1,
                    U().call(treeSquare, "getTree"))
                if tree then
                    local tx, ty = U().position(treeSquare)
                    for _, offset in ipairs({ { 1, 0 }, { -1, 0 },
                        { 0, 1 }, { 0, -1 } }) do
                        local target = U().gridSquare(
                            math.floor(tx + offset[1]),
                            math.floor(ty + offset[2]), 0)
                        if candidateUnseen(target, player, allowSeen) then
                            site.woods = point(target); break
                        end
                    end
                end
                if site.woods then break end
            end
            if site.woods then break end
        end
        if not site.woods then return nil end
    else
        return false
    end
    return site
end

-- A handler returns the site when it handled an encounter, nil when its
-- placement failed, and false when another handler should try the ID.
local residentSiteConfigurators = {
    configureResidentRescueAndGrave, configureResidentCommunity,
    configureResidentRural, configureResidentRooms,
    configureResidentCellarAndStage,
}

local function siteForResident(square, player, definition, name, allowSeen)
    if not isResidentRoom(definition.id, name) then return nil end
    local behavior
    if definition.residentSite == true then
        behavior = SC[definition.module]
        if type(behavior) ~= "table" or type(behavior.siteFor) ~= "function" then return nil end
        if type(behavior.available) == "function" then
            local called, available = pcall(behavior.available)
            if not called or available ~= true then return nil end
        end
    end
    local house = SC.Factions.oddballHouseAt(square, player, allowSeen)
    if not house then return nil end
    if behavior then return behavior.siteFor(house, player, allowSeen) end
    if definition.id == "bedridden_arthur_hale" then
        return bedriddenSite(house, player, allowSeen)
    end
    if definition.id == "window_smoker_mara_voss" then
        return smokerSite(house, player, allowSeen)
    end
    if definition.id == "survivalist_locked_horde" then
        return survivalistSite(house, square, player, allowSeen)
    end
    if definition.id == "seer_aunt_velma_crisp" and name == "bedroom" then
        local bounds = house.bounds or {}
        local width = (tonumber(bounds.x2) or 0) - (tonumber(bounds.x1) or 0) + 1
        local height = (tonumber(bounds.y2) or 0) - (tonumber(bounds.y1) or 0) + 1
        if width * height > 80 then return nil end
    end
    if definition.id == "preacher_reverend_amos"
        and not churchUnderSiege(square) then return nil end
    -- Hershel's whole story is a fatal bite. Where the sandbox makes bites
    -- harmless or instantly fatal, his request would be false; skip him.
    if definition.id == "bitten_hershel_combs" and not (SC.OddballBitten
        and type(SC.OddballBitten.bitesInfect) == "function"
        and SC.OddballBitten.bitesInfect()) then return nil end
    local building = select(1, U().call(square, "getBuilding"))
    local spawn
    local captiveSpawns, distinctCells = {}, {}
    for _, position in ipairs(house.interior or {}) do
        local option = U().gridSquare(position.x, position.y, position.z or 0)
        local optionRoom = roomName(option)
        local dutyRoom = not spawn and isResidentRoom(definition.id, optionRoom)
        local cellRoom = definition.captives == true and captiveCellRoom(optionRoom)
        if (dutyRoom or cellRoom)
            and candidateUnseen(option, player, allowSeen) then
            if dutyRoom then
                spawn = point(option)
            elseif cellRoom then
                local room = select(1, U().call(option, "getRoom"))
                local cellKey = room or optionRoom
                if not distinctCells[cellKey] then
                    distinctCells[cellKey] = true
                    captiveSpawns[#captiveSpawns + 1] = point(option)
                end
            end
        end
        if spawn and definition.captives ~= true then break end
    end
    if not spawn then return nil end
    if definition.captives == true and #captiveSpawns == 0 then return nil end
    local site = { kind = "resident", room = name, house = house,
        anchor = point(square) or house.anchor, spawn = spawn }
    for _, configure in ipairs(residentSiteConfigurators) do
        local configured = configure(site, house, spawn, definition, name,
            player, allowSeen, building, captiveSpawns)
        if configured == nil then return nil end
        if configured ~= false then break end
    end
    if definition.id == "shotgun_farmer_wendell"
        or definition.id == "duchess_hollis_burkett"
        or definition.id == "crabtree_sheep_farm"
        or definition.id == "jedediah_cattle_drive"
        or definition.id == "tommy_two_lengths" then
        site.coop = coopIn(house)
        if site.coop == nil then return nil end
        if definition.id == "shotgun_farmer_wendell" then
            site.truck = nearbyTruck(house)
        elseif site.spawn.x == site.coop.x and site.spawn.y == site.coop.y then
            site.spawn = otherRoomTile(house, site.spawn) or site.spawn
        end
    elseif definition.id == "party_room12_delbert" then
        site.partyDoor = partyOpening(house, spawn, "door")
        site.partyWindow = partyOpening(house, spawn, "window")
        site.coop = otherRoomTile(house, spawn)
        if not site.partyDoor or not site.partyWindow or not site.coop then
            return nil
        end
        site.coop.enclosed = true
    elseif definition.id == "ranger_june_whitlock" then
        site.animalSpawns = rabbitSpawns(house, spawn, player, allowSeen)
        if not site.animalSpawns then return nil end
    elseif definition.id == "gunshop_bob_kenley" then
        -- With sound front glass, the dead come through it. Most gun stores
        -- have none, or have it boarded: there Bob has locked himself in and
        -- the dead come at his street door.
        site.partyWindow = shopWindowToOutside(house, spawn)
        site.partyDoor = shopDoorToOutside(house, spawn)
        local glassPosts = streetPostsBeyond(site.partyWindow)
        if #glassPosts >= 4 then
            site.hordeSpawns = glassPosts
        else
            site.partyWindow = nil
            site.hordeSpawns = streetPostsBeyond(site.partyDoor)
        end
        if not site.partyDoor and not site.partyWindow or #site.hordeSpawns < 4 then
            return nil
        end
    elseif definition.id == "dad_joke_feud" then
        site.memberSpawns = feudPositions(house, player, allowSeen, spawn)
        if not site.memberSpawns then return nil end
    end
    if definition.id == "mien_ward" then
        -- He first appears inside a matching shop, then uses the normal
        -- roamer hibernation snapshot rather than occupying a household.
        site.kind = "roamer"
    end
    return site
end

Oddballs._siteForResidentForTests = siteForResident

local function siteForRivals(square, player, definition, allowSeen)
    local site = siteForResident(square, player, definition,
        roomName(square), allowSeen)
    if not site then return nil end
    local origin = site.house.anchor
    local visited = {}
    for radius = 12, 36, 4 do
        for angle = 0, 15 do
            local theta = angle * math.pi / 8
            local candidate = U().gridSquare(
                math.floor(origin.x + math.cos(theta) * radius),
                math.floor(origin.y + math.sin(theta) * radius), 0)
            local building = candidate and select(1,
                U().call(candidate, "getBuilding"))
            if building and not visited[building] then
                visited[building] = true
                local house = SC.Factions.oddballHouseAt(candidate,
                    player, allowSeen)
                if house and house.id ~= site.house.id then
                    for _, position in ipairs(house.interior or {}) do
                        local post = U().gridSquare(position.x, position.y,
                            position.z or 0)
                        if post and candidateUnseen(post, player,
                            allowSeen) then
                            site.rivalSite = { kind = "resident",
                                room = roomName(post), house = house,
                                anchor = point(post), spawn = point(post) }
                            return site
                        end
                    end
                end
            end
        end
    end
    return nil
end

local function siteForVisitors(square, player, allowSeen)
    local name = roomName(square)
    if name ~= "barn" and name ~= "farmstorage" then return nil end
    local house = SC.Factions.oddballHouseAt(square, player, allowSeen)
    if not house then return nil end
    local anchor = house.anchor
    local posts = {}
    for radius = 4, 9 do
        for dx = -radius, radius, 2 do
            for _, dy in ipairs({ -radius, radius }) do
                local candidate = U().gridSquare(anchor.x + dx,
                    anchor.y + dy, 0)
                if candidate and roomName(candidate) == nil
                    and candidateUnseen(candidate, player, allowSeen)
                    and not roadSquare(candidate)
                    and separated(posts, point(candidate), 2) then
                    posts[#posts + 1] = point(candidate)
                    if #posts == 4 then break end
                end
            end
            if #posts == 4 then break end
        end
        if #posts == 4 then break end
    end
    if #posts < 3 then return nil end
    local woods
    for radius = 13, 25, 3 do
        for angle = 0, 15 do
            local theta = angle * math.pi / 8
            local candidate = U().gridSquare(
                math.floor(anchor.x + math.cos(theta) * radius),
                math.floor(anchor.y + math.sin(theta) * radius), 0)
            local tree = candidate and select(1, U().call(candidate,
                "getTree"))
            if candidate and tree and roomName(candidate) == nil
                and candidateUnseen(candidate, player, allowSeen) then
                -- A nearby free square avoids asking navigation to stand in
                -- the tree while still making the walk visibly enter woods.
                local cx, cy = U().position(candidate)
                for _, delta in ipairs({ { 1, 0 }, { -1, 0 },
                    { 0, 1 }, { 0, -1 } }) do
                    local adjacent = U().gridSquare(
                        math.floor(cx + delta[1]),
                        math.floor(cy + delta[2]), 0)
                    if adjacent and candidateUnseen(adjacent, player,
                        allowSeen) then woods = point(adjacent); break end
                end
            end
            if woods then break end
        end
        if woods then break end
    end
    if not woods then return nil end
    local cache
    for _, position in ipairs(house.interior or {}) do
        local interior = U().gridSquare(position.x, position.y,
            position.z or 0)
        if interior and not cache then
            U().squareObjects(interior, function(object, index)
                if cache then return end
                local container = select(1, U().call(object,
                    "getContainer"))
                if container then
                    local kind = select(1, U().call(container, "getType"))
                    cache = { x = position.x, y = position.y,
                        z = position.z or 0, objectIndex = index,
                        containerType = kind }
                end
            end, 64)
        end
        if cache then break end
    end
    if not cache then return nil end
    return { kind = "resident", room = name, house = house,
        anchor = posts[1], spawn = posts[1],
        memberSpawns = { posts[1], posts[2], posts[3], posts[4] },
        woods = woods, cache = cache }
end

local function siteForRed(square, player, allowSeen)
    if not candidateUnseen(square, player, allowSeen) or not roadSquare(square)
        or nearbyZombies(square) < 4 then return nil end
    local house, room = shelterNear(square, player, allowSeen)
    if not house then return nil end
    local start = point(square)
    return { kind = "roamer", room = room, house = house,
        anchor = start, spawn = start }
end

local function siteForEbb(square, player, allowSeen, ignoreClock)
    local hour = worldClockHour()
    if not ignoreClock and (not hour or hour < 18 or hour >= 22) then
        return nil
    end
    if not candidateUnseen(square, player, allowSeen) or not roadSquare(square)
        or roomName(square) ~= nil then return nil end
    local house, room = shelterNear(square, player, allowSeen)
    if not house then return nil end
    local start = point(square)
    return { kind = "roamer", room = room, house = house,
        anchor = start, spawn = start }
end
Oddballs._siteForEbbForTests = siteForEbb

local function siteForBigChris(square, player, allowSeen)
    local name = roomName(square)
    if name ~= "grocery" and name ~= "gigamart"
        and name ~= "spiffos" and name ~= "clothingstore"
        and name ~= "bar" then return nil end
    local house = SC.Factions.oddballHouseAt(square, player, allowSeen)
    if not house then return nil end
    local anchor = house.anchor
    local bins, seen = {}, {}
    for radius = 3, 27, 3 do
        for angle = 0, 23 do
            local theta = angle * math.pi / 12
            local x = math.floor(anchor.x + math.cos(theta) * radius)
            local y = math.floor(anchor.y + math.sin(theta) * radius)
            local tile = U().gridSquare(x, y, 0)
            if tile and roomName(tile) == nil
                and objectTileUnseen(tile, player, allowSeen)
                and not seen[x .. ":" .. y] then
                seen[x .. ":" .. y] = true
                U().squareObjects(tile, function(object, index)
                    local container = select(1,
                        U().call(object, "getContainer"))
                    local kind = container and select(1,
                        U().call(container, "getType"))
                    kind = string.lower(tostring(kind or ""))
                    if kind == "bin" or kind == "dumpster" then
                        bins[#bins + 1] = { x = x, y = y, z = 0,
                            objectIndex = index, containerType = kind }
                        return false
                    end
                end, 32)
            end
            if #bins >= 6 then break end
        end
        if #bins >= 6 then break end
    end
    if #bins < 2 then return nil end
    local start
    for _, offset in ipairs({ { 1, 0 }, { -1, 0 },
        { 0, 1 }, { 0, -1 } }) do
        local tile = U().gridSquare(bins[1].x + offset[1],
            bins[1].y + offset[2], 0)
        if candidateUnseen(tile, player, allowSeen) then
            start = point(tile); break
        end
    end
    if not start then return nil end
    local rascalPost
    for _, offset in ipairs({ { 1, 0 }, { -1, 0 },
        { 0, 1 }, { 0, -1 } }) do
        local tile = U().gridSquare(bins[2].x + offset[1],
            bins[2].y + offset[2], 0)
        local tx, ty = U().position(tile)
        if candidateUnseen(tile, player, allowSeen)
            and (tx ~= start.x or ty ~= start.y) then
            rascalPost = point(tile); break
        end
    end
    if not rascalPost then return nil end
    return { kind = "roamer", room = name, house = house,
        anchor = start, spawn = start,
        bins = bins, animalSpawns = { rascalPost } }
end

local function siteForFan(square, player, allowSeen)
    if not candidateUnseen(square, player, allowSeen)
        or roomName(square) ~= nil then return nil end
    local house, room = shelterNear(square, player, allowSeen)
    if not house then return nil end
    local start = point(square)
    return { kind = "roamer", room = room, house = house,
        anchor = start, spawn = start }
end

local function siteForKnight(square, player, stage, allowSeen)
    if not candidateUnseen(square, player, allowSeen) then return nil end
    local name = roomName(square)
    local z = select(3, U().position(square))
    if stage == 1 and name ~= "office" then return nil end
    if stage == 2 and name ~= "bedroom" then return nil end
    if stage == 3 and (not z or z >= 0) then return nil end
    if stage == 3 and nearbyZombies(square) < 3 then return nil end
    if stage == 2 and nearbyZombies(square) < 2 then return nil end
    local house = SC.Factions.oddballHouseAt(square, player, allowSeen)
    if not house then return nil end
    if stage == 2 then
        local door = partyOpening(house, point(square), "door")
        if not door then return nil end
        local doorSquare = U().gridSquare(door.x, door.y, door.z or 0)
        local objects = select(1, U().call(doorSquare, "getObjects"))
        local object = objects and SC.NativeList
            and SC.NativeList.get(objects, door.objectIndex) or nil
        local open = select(1, U().call(object, "IsOpen"))
        if not object or open == true then return nil end
    end
    if stage == 1 then
        local station = false
        for _, position in ipairs(house.interior or {}) do
            local candidate = U().gridSquare(position.x, position.y,
                position.z or 0)
            local room = roomName(candidate)
            if room == "gasstation" or room == "gasstore"
                or room == "gasstationstore" then station = true; break end
        end
        if not station then return nil end
    end
    local start = point(square)
    return { kind = "roamer", room = name, house = house,
        anchor = start, spawn = start }
end

local function siteForRoyce(square, player, allowSeen)
    local site = siteForEbb(square, player, allowSeen, true)
    if not site or not site.house then return nil end
    site.stashSpawns = {}
    local interior = site.house.interior or {}
    for index = 1, #interior do
        local position = interior[index]
        local candidate = U().gridSquare(position.x, position.y,
            position.z or 0)
        if candidate and candidateUnseen(candidate, player, allowSeen)
            and (position.x - site.spawn.x) ^ 2
                + (position.y - site.spawn.y) ^ 2 >= 16 then
            site.stashSpawns[#site.stashSpawns + 1] = point(candidate)
            if #site.stashSpawns >= 5 then break end
        end
    end
    if #site.stashSpawns < 3 then return nil end
    site.stashEntry = site.house.primaryEntry
    return site
end

local function siteForMose(square, player, allowSeen)
    local name = roomName(square)
    if name ~= "porch" and name ~= "livingroom" then return nil end
    local house = SC.Factions.oddballHouseAt(square, player, allowSeen)
    if not house or not house.primaryEntry then return nil end
    local door = house.primaryEntry
    local porch
    for dx = -2, 2 do
        for dy = -2, 2 do
            local candidate = U().gridSquare(door.x + dx,
                door.y + dy, 0)
            if candidate and roomName(candidate) == nil
                and candidateUnseen(candidate, player, allowSeen) then
                porch = point(candidate)
                break
            end
        end
        if porch then break end
    end
    if not porch then return nil end
    local trees = 0
    for dx = -8, 8, 2 do
        for dy = -8, 8, 2 do
            local candidate = U().gridSquare(porch.x + dx,
                porch.y + dy, 0)
            local tree = select(1, U().call(candidate, "getTree"))
            if tree then trees = trees + 1 end
        end
    end
    if trees < 4 then return nil end
    return { kind = "resident", room = name, house = house,
        anchor = porch, spawn = porch }
end

function Oddballs.findKnightSite(player, stage, previous)
    if not player or (stage ~= 2 and stage ~= 3) then return nil end
    local px, py = U().position(player)
    if not px then return nil end
    scanSerial = scanSerial + 1
    for index = 1, SAMPLE_BUDGET do
        local angle = index * GOLDEN_ANGLE + scanSerial * 0.37
        local radius = 35 + ((index * 17 + scanSerial * 11) % 85)
        local x = math.floor(px + math.cos(angle) * radius)
        local y = math.floor(py + math.sin(angle) * radius)
        local square = U().gridSquare(x, y, stage == 3 and -1 or 0)
        local site = square and siteForKnight(square, player, stage, false)
        if site and (not previous or site.house.id ~= previous.id) then
            return site
        end
    end
    return nil
end

-- Called only for a zombie whose recorded killer is the local player. A fan
-- can enter at the scene of that real kill, never from a calendar-only scan.
function Oddballs.notePlayerKill(player, zombie)
    local definition = byId.fan_corey_biggs
    if not player or not zombie or not definition then
        return false, "kill_witness_unavailable"
    end
    local seeded = state.seeded[definition.id]
    if seeded then
        local group = SC.Factions and SC.Factions.group(seeded.groupId)
        local owner = SC.OddballCorey
        if group and owner and type(owner.noteKill) == "function" then
            return owner.noteKill(group, player, zombie)
        end
        return false, "fan_no_longer_present"
    end
    if state.pending or state.retired[definition.id]
        or state.disabled == true then return false, "fan_not_available" end
    if (type(isClient) == "function" and isClient() == true)
        or (type(isServer) == "function" and isServer() == true) then
        return false, "single_player_only"
    end
    if not SC.Actor or SC.Actor.checkBridge(false) ~= true then
        return false, "actor_provider_unavailable"
    end
    local px, py, pz = U().position(player)
    if not px or math.floor(pz or 0) ~= 0 then
        return false, "fan_ground_floor_required"
    end
    scanSerial = scanSerial + 1
    for index = 1, 18 do
        local angle = index * GOLDEN_ANGLE + scanSerial * 0.31
        local radius = 12 + (index % 7)
        local square = U().gridSquare(math.floor(px + math.cos(angle) * radius),
            math.floor(py + math.sin(angle) * radius), 0)
        local site = square and siteForFan(square, player, false)
        if site then
            local group, reason = SC.Factions.createOddballGroup(site, definition)
            if group then
                if type(group.oddball) == "table" and SC.OddballCorey
                    and type(SC.OddballCorey.describeKill) == "function" then
                    group.oddball.initialTale =
                        SC.OddballCorey.describeKill(player, zombie)
                end
                state.pending = { id = definition.id, groupId = group.id }
                return true, group.id
            end
            return false, reason or "fan_spawn_failed"
        end
    end
    return false, "no_safe_witness_post"
end

function Oddballs.findRoamerLandmark(player, previous, requireDusk, minSeparation)
    if not player then return nil end
    local px, py, pz = U().position(player)
    if not px or pz ~= 0 then return nil end
    minSeparation = tonumber(minSeparation) or 160
    scanSerial = scanSerial + 1
    for index = 1, SAMPLE_BUDGET do
        local angle = index * GOLDEN_ANGLE + scanSerial * 0.61
        local radius = 35 + ((index * 17 + scanSerial * 11) % 55)
        local x = math.floor(px + math.cos(angle) * radius)
        local y = math.floor(py + math.sin(angle) * radius)
        if not previous or (x - previous.x) ^ 2
            + (y - previous.y) ^ 2 >= minSeparation * minSeparation then
            local square = U().gridSquare(x, y, 0)
            local site = siteForEbb(square, player, false,
                requireDusk ~= true)
            if site then return site end
        end
    end
    return nil
end

function Oddballs.findEbbSite(player, previous)
    return Oddballs.findRoamerLandmark(player, previous, true, 160)
end

local function siteForDefenseLeague(square, player, allowSeen)
    if not candidateUnseen(square, player, allowSeen) or not roadSquare(square)
        or roomName(square) ~= nil then return nil end
    local center = point(square)
    if not center or center.z ~= 0 then return nil end
    local directions = { { 0, -1 }, { 1, 0 }, { 0, 1 }, { -1, 0 } }
    local roads, posts = 0, { center }
    for _, direction in ipairs(directions) do
        local adjacent = U().gridSquare(center.x + direction[1],
            center.y + direction[2], 0)
        if roadSquare(adjacent) then
            roads = roads + 1
            if #posts < 4 and candidateUnseen(adjacent, player, allowSeen) then
                posts[#posts + 1] = point(adjacent)
            end
        end
    end
    -- A three-way road junction gives the four patrol members distinct posts.
    if roads < 3 or #posts < 4 then return nil end
    local house = shelterNear(square, player, allowSeen)
    if not house then return nil end
    return { kind = "roamer", room = "road junction", house = house,
        anchor = center, spawn = center, memberSpawns = posts }
end

-- Strangers who set up outdoors never set up on the player's camp ground.
local function onCampGround(square)
    return square ~= nil and SC.BaseLife ~= nil
        and type(SC.BaseLife.isInside) == "function"
        and SC.BaseLife.isInside(square) == true
end

-- Dwayne's station van needs an unseen, clear stretch of road outdoors; he
-- waits on a clear tile beside it. The van is spawned once by his module.
local function siteForRadioVan(square, player, allowSeen)
    if not candidateUnseen(square, player, allowSeen) or not roadSquare(square)
        or roomName(square) ~= nil then return nil end
    local center = point(square)
    if not center or center.z ~= 0 then return nil end
    for dx = -1, 1 do
        for dy = -2, 2 do
            local tile = U().gridSquare(center.x + dx, center.y + dy, 0)
            if not tile or not U().isSafeSpawnSquare(tile)
                or not candidateUnseen(tile, player, allowSeen)
                or onCampGround(tile) then
                return nil
            end
        end
    end
    local spawn
    for _, offset in ipairs({ { 2, 0 }, { -2, 0 }, { 2, 1 }, { -2, 1 } }) do
        local tile = U().gridSquare(center.x + offset[1], center.y + offset[2], 0)
        if tile and candidateUnseen(tile, player, allowSeen)
            and roomName(tile) == nil and not onCampGround(tile)
            and U().isClearActorSpawnSquare(tile) == true then
            spawn = point(tile)
            break
        end
    end
    if not spawn then return nil end
    return { kind = "resident", room = "station van", anchor = spawn, spawn = spawn,
        van = center,
        house = { id = "station-van-" .. tostring(center.x) .. "-" .. tostring(center.y),
            anchor = spawn,
            bounds = { x1 = spawn.x - 1, y1 = spawn.y - 1,
                x2 = spawn.x + 1, y2 = spawn.y + 1 },
            interior = { spawn }, openings = {} } }
end
Oddballs._siteForRadioVanForTests = siteForRadioVan

-- Hatcher shares Walt Reed's forest-clearing test (real trees, natural
-- ground, unseen), but is saved as an ordinary resident: only Walt's own
-- story is restored with the forest_camp site kind.
local function siteForForestSoldier(square, player, allowSeen)
    local camp = SC.OddballCampStoryteller
    if not camp or type(camp.siteFor) ~= "function" then return nil end
    local site = camp.siteFor(square, player, allowSeen)
    if not site or onCampGround(square)
        or onCampGround(U().gridSquare(site.spawn.x, site.spawn.y, site.spawn.z or 0)) then
        return nil
    end
    site.kind = "resident"
    site.room = "woods"
    return site
end
Oddballs._siteForForestSoldierForTests = siteForForestSoldier

local function unresolvedCount()
    local count = 0
    local groups = SC.Factions and type(SC.Factions.list) == "function"
        and SC.Factions.list(false) or {}
    for _, group in ipairs(groups) do
        if type(group.oddball) == "table" and group.lifecycle ~= "destroyed"
            and state.retired[group.oddball.id] == nil then
            count = count + 1
        end
    end
    return count
end

local function configInteger(key, fallback, minimum, maximum)
    local value = tonumber(SC.Config and SC.Config.get(key)) or fallback
    return math.max(minimum, math.min(maximum, math.floor(value)))
end

local function reconcileGroups(candidate)
    local groups = SC.Factions and type(SC.Factions.list) == "function"
        and SC.Factions.list(false) or {}
    for _, group in ipairs(groups) do
        local story = type(group.oddball) == "table" and group.oddball or nil
        if story and byId[story.id] then
            if group.lifecycle == "destroyed" then
                candidate.retired[story.id] = candidate.retired[story.id] or "resolved"
            elseif story.spawned == true or (type(group.members) == "table"
                and group.members[1] and group.members[1].actorId ~= nil) then
                candidate.seeded[story.id] = candidate.seeded[story.id] or {
                    groupId = group.id, day = tonumber(group.createdDay) or 0 }
                candidate.lastSeedDay = math.max(tonumber(candidate.lastSeedDay)
                    or -math.huge, candidate.seeded[story.id].day)
                story.spawned = true
            else
                candidate.pending = { id = story.id, groupId = group.id }
            end
        end
    end
end

function Oddballs.definition(id)
    return byId[id]
end

-- The story rules an encounter's module publishes as `storyRules`, or nil
-- when the module is not loaded. The faction layer keeps what every
-- encounter shares; a module adds only what its own story needs:
--   siteKind    a site kind other than resident or roamer
--   siteFields  site fields its own site builder adds, in SITE_FIELDS form
--   acceptSite  function(site, definition, kit) -> true | false, reason,
--               the live placement check when the story is created
--   claims      site fields no other encounter's story may carry
--   validate    function(story, storyPath, kit) -> true | false, reason,
--               the check of a saved story on restore
--   upgrade     function(story, group, kit), run on an older saved story
--               before validate
-- and answers to faction questions, where a missing or failing hook means
-- the faction default:
--   memberDeparted   function(story, readOnly) -> true when the authored
--                    member has left for good
--   prepareFirstSpawn function(group, player, square) -> ready, pending or failed;
--                     commit sceneSecured before returning ready
--   ownsLifecycle    function(story) -> true while the scene manages its actors
--   recoverMember    function(group, record, player) -> true after recovery
--   keepsAfterDeath  function(story) -> true to keep the household settled
--   takingAllowed    function(story) -> true when taking is not theft
--   shoplifted       function(group, player, count) -> true when handled
function Oddballs.storyRules(id)
    local definition = byId[id]
    local module = definition and SC[definition.module] or nil
    local rules = type(module) == "table" and module.storyRules or nil
    return type(rules) == "table" and rules or nil
end

-- Every site field that a loaded encounter claims for its own story.
function Oddballs.claimedSiteFields()
    local result = {}
    for _, definition in ipairs(definitions) do
        local rules = Oddballs.storyRules(definition.id)
        if rules and type(rules.claims) == "table" then
            for field, claimed in pairs(rules.claims) do
                if claimed == true then result[field] = true end
            end
        end
    end
    return result
end

-- The encounter fields of the sites built in this file, and how much of each
-- a faction story may save: copy depth, entry budget, and whether a site
-- that has the field may not lose it to an exhausted budget. `value` fields
-- are saved as they are; `position` fields must be one position when a saved
-- story has them. Kind, room, anchor, spawn, house, captive cells and member
-- posts belong to the faction story itself.
local SITE_FIELDS = {
    -- Set by a story at run time, never by its site builder.
    { field = "wake", depth = 2, position = true },
    { field = "altar", depth = 2, position = true }, { field = "vestry", depth = 2, position = true },
    { field = "vestryDoor", depth = 2, position = true },
    { field = "mailTargets", depth = 4, count = 64 },
    { field = "homeTarget", depth = 2, position = true }, { field = "homeZombie", depth = 2, position = true },
    { field = "duelGround", depth = 2, position = true }, { field = "tradePost", depth = 2, position = true },
    { field = "coop", depth = 2, position = true }, { field = "truck", depth = 2, position = true },
    { field = "partyDoor", depth = 2, position = true }, { field = "partyWindow", depth = 2, position = true },
    { field = "elvesRoom", depth = 2 },
    { field = "neighbors", depth = 3, count = 24 },
    { field = "stashSpawns", depth = 3, count = 24 },
    { field = "stashEntry", depth = 2 },
    { field = "slotDoor", depth = 2 }, { field = "slotOutside", depth = 2 },
    { field = "woods", depth = 2 }, { field = "cache", depth = 2 },
    { field = "cellar", depth = 2 }, { field = "cellarDoor", depth = 2 },
    { field = "grave", depth = 2 }, { field = "trail", depth = 2 },
    { field = "kitchenDoor", depth = 2 }, { field = "haunt", depth = 2 },
    { field = "hauntKind", value = true },
    { field = "bed", depth = 2 }, { field = "floor", depth = 2 },
    { field = "chair", depth = 2 }, { field = "window", depth = 2 },
    { field = "lookOut", depth = 2 }, { field = "bedroom", depth = 2 },
    { field = "bedroomDoor", depth = 2 }, { field = "rescueDoor", depth = 2 },
    { field = "sealedRoom", depth = 2 }, { field = "roomDoor", depth = 2 },
    { field = "hordeSpawns", depth = 3, count = 128, required = true },
    { field = "vehicle", depth = 3 }, { field = "van", depth = 2 },
    { field = "fuelPosts", depth = 3, count = 32, required = true },
    { field = "bins", depth = 3, count = 40, required = true },
    { field = "racePost", depth = 2 },
    { field = "bunkerDoor", depth = 2 }, { field = "bunkerOutside", depth = 2 },
    { field = "animalSpawns", depth = 3, count = 64, required = true },
}

-- A named animal some story keeps (SCOddballAnimals), which the faction
-- layer must not treat as loose wildlife.
function Oddballs.isProtectedAnimal(animal)
    return SC.OddballAnimals ~= nil and type(SC.OddballAnimals.isProtected) == "function"
        and SC.OddballAnimals.isProtected(animal) == true
end

-- A loose animal was hurt by the player or a recruited companion. Each story
-- whose module listens (onWildAnimalHurt) decides whether it cares.
function Oddballs.wildAnimalHurt(animal, animalType, attacker, details)
    for _, group in ipairs(SC.Factions and SC.Factions.list(false) or {}) do
        local module = type(group.oddball) == "table" and moduleFor(group) or nil
        if type(module) == "table" and type(module.onWildAnimalHurt) == "function" then
            callModule(group, "onWildAnimalHurt", group, animal, animalType, attacker, details)
        end
    end
end

-- The encounter site fields a faction story saves: the ones above, then the
-- fields each loaded encounter module builds into its own site.
function Oddballs.siteFields()
    local result, seen = {}, {}
    local function add(entry)
        if type(entry) == "table" and type(entry.field) == "string" and not seen[entry.field] then
            seen[entry.field] = true
            result[#result + 1] = entry
        end
    end
    for _, entry in ipairs(SITE_FIELDS) do add(entry) end
    for _, definition in ipairs(definitions) do
        local rules = Oddballs.storyRules(definition.id)
        if rules and type(rules.siteFields) == "table" then
            for _, entry in ipairs(rules.siteFields) do add(entry) end
        end
    end
    return result
end
-- Read-only availability for the terminal's finite Recovery Log target. A
-- not-yet-created encounter still exists in the county's remaining cast.
function Oddballs.hasUnseededRecruitable()
    if state.disabled then return true end
    for _,definition in ipairs(definitions) do
        if definition.recruitment==true and not state.seeded[definition.id] and not state.retired[definition.id] then return true end
    end
    return false
end

function Oddballs.state(group)
    if type(group) ~= "table" or type(group.oddball) ~= "table" then return nil end
    return group.oddball
end

function Oddballs.groupForActor(actor)
    local affiliation = SC.Factions and SC.Factions.affiliation(actor) or nil
    local group = affiliation and affiliation.group or nil
    if group == nil then
        local actorId = U().idOf(actor)
        local origin = actorId and SC.FactionRecruitment
            and type(SC.FactionRecruitment.originForActor) == "function"
            and SC.FactionRecruitment.originForActor(actorId) or nil
        group = origin and origin.group or nil
    end
    return group and type(group.oddball) == "table" and group or nil
end

-- Build 42 forces IsoGameCharacter.setZombiesDontAttack off for any character
-- without a cheat capability, and a companion never has one: the call
-- "succeeds" and changes nothing. The native bridge owns a private, temporary
-- flag for scripted companions instead. Read it back, so a missing or stale
-- bridge is never mistaken for a working shelter.
function Oddballs.setZombieShelter(actor, enabled)
    if actor == nil then return false, "actor_missing" end
    enabled = enabled == true
    local bridge = type(_G) == "table" and rawget(_G, "SCBridge") or nil
    if bridge == nil or not SC.Call or type(SC.Call.static) ~= "function" then
        return false, "bridge_unavailable"
    end
    local called, accepted = SC.Call.static(bridge, "setStoryZombieIgnored",
        actor, enabled)
    if not called or accepted ~= true then return false, "bridge_refused" end
    local observed, observedOk = U().call(actor, "isZombiesDontAttack")
    if not observedOk or observed ~= enabled then return false, "shelter_not_applied" end
    return true
end

function Oddballs.isZombieIgnored(actor)
    local group = Oddballs.groupForActor(actor)
    if not group then return false end
    local ignored, reason = callModule(group, "zombiesIgnore", actor, group)
    return ignored == true, reason
end

function Oddballs.avoidsZombieCombat(actor, group)
    group = group or Oddballs.groupForActor(actor)
    if not group then return false end
    local module = moduleFor(group)
    if type(module) == "table" and type(module.avoidsZombieCombat) == "function" then
        local avoids = callModule(group, "avoidsZombieCombat", actor, group)
        return avoids == true
    end
    -- The gore-cloaked roamer keeps the established behavior: he has no
    -- reason to swing at a horde that does not perceive him.
    return Oddballs.isZombieIgnored(actor) == true
end

function Oddballs.canTalkFromVehicle(group, player)
    return callModule(group, "canTalkFromVehicle", group, player) == true
end

function Oddballs.intentFor(actor, player, snapshot, group)
    group = group or Oddballs.groupForActor(actor)
    if not group then return nil end
    local intent = callModule(group, "intentFor", actor, player, snapshot, group)
    if type(intent) ~= "table" then return nil end
    intent.kind = "faction"
    intent.factionId = group.id
    intent.priority = tonumber(intent.priority) or 28
    return intent
end

function Oddballs.update(actor, player, runtime, intent, group)
    group = group or Oddballs.groupForActor(actor)
    if not group then return false, "not_an_oddball" end
    if type(intent) ~= "table" or intent.mode == "oddball_idle"
        or intent.mode == "zombie_defense" then
        return false, "oddball_idle"
    end
    local handled, reason = callModule(group, "update", actor, player, runtime, intent, group)
    return handled == true, reason
end

function Oddballs.ownsCorpseDrag(actor)
    local group = Oddballs.groupForActor(actor)
    return group ~= nil and callModule(group, "ownsCorpseDrag", actor, group) == true
end

local function setupMember(group, actorId)
    for _, member in ipairs(group.members or {}) do
        if member.actorId == actorId then return member end
    end
end

local function setupStopped(member)
    return member and (member.oddballSetupStopped == true
        or (tonumber(member.oddballSetupFailures) or 0) >= MAX_SETUP_ATTEMPTS)
end

local function finishSetupAttempt(group, member, setup)
    local failed = setup.kit or setup.module
    local failures = failed and math.min(MAX_SETUP_ATTEMPTS,
        (tonumber(member and member.oddballSetupFailures or setup.failures) or 0) + 1) or 0
    setup.failures = failures
    local stopped = failed and failures >= MAX_SETUP_ATTEMPTS
    if member then
        member.oddballSetupFailures = failures > 0 and failures or nil
        member.oddballSetupStopped = stopped or nil
        if not failed or stopped then member.oddballSetupModuleReady = nil end
        member.oddballKitPending = not stopped and setup.kit or nil
        member.oddballScenePending = not stopped and (setup.module
            or member.oddballSetupModuleReady == true) or nil
        member.spawnFailure = failed and (setup.reason or member.spawnFailure
            or "oddball_setup_failed") or nil
    end
    if stopped then
        setup.kit, setup.module = false, false
        if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
            SC.Diagnostics.report("oddballs", group.id,
                "scene setup stopped after five failed attempts",
                tostring(setup.reason or "oddball_setup_failed"))
        end
    end
    return not failed, stopped
end

local function secureAuthoredScene(group, player)
    local story = Oddballs.state(group)
    local scene = story and byId[story.id] and byId[story.id].scene
    if type(scene) == "table" and story.sceneSecured ~= true then
        local _, _, prepared = Oddballs.secureScene(group, player, scene)
        if prepared ~= false then story.sceneSecured = true end
    end
end

function Oddballs.pulseGroup(group, player, current, remainingBudget)
    if type(group) ~= "table" or type(group.oddball) ~= "table"
        or group.lifecycle == "destroyed" then
        if type(group) == "table" then groupPulses[group] = nil end
        return false, "not_an_oddball", false
    end
    current = tonumber(current) or U().nowMs()
    local pulse = groupPulses[group]
    if not pulse or pulse.state ~= state or pulse.player ~= player
        or pulse.phase == "members" and pulse.members ~= group.members then
        pulse = { state = state, player = player, members = group.members,
            phase = "members", index = 1, setupIndex = 1, memberById = {} }
        groupPulses[group] = pulse
    end
    local setups = pendingSetups[group.id]
    while pulse.phase == "members" and pulse.index <= #(group.members or {}) do
        if not backgroundAvailable(remainingBudget) then return backgroundPending() end
        local member = group.members[pulse.index]
        if member.actorId then pulse.memberById[member.actorId] = member end
        if setupStopped(member) then
            member.oddballSetupStopped = true
            member.oddballKitPending, member.oddballScenePending = nil, nil
            member.oddballSetupModuleReady = nil
            if setups and member.actorId then setups[member.actorId] = nil end
        end
        if member.actorId and (member.oddballKitPending
            or member.oddballScenePending) then
            if not setups then
                setups = {}
                pendingSetups[group.id] = setups
            end
            if not setups[member.actorId] then
                setups[member.actorId] = {
                    kit = member.oddballKitPending == true,
                    module = member.oddballScenePending == true
                        and member.oddballSetupModuleReady ~= true,
                    nextAt = 0,
                }
            end
        end
        pulse.index = pulse.index + 1
        backgroundCount("oddball_background_member")
    end
    if pulse.phase == "members" then
        pulse.keys = {}
        for actorId in pairs(setups or {}) do pulse.keys[#pulse.keys + 1] = actorId end
        pulse.phase = "setups"
    end
    while pulse.phase == "setups" and pulse.setupIndex <= #pulse.keys do
        if not backgroundAvailable(remainingBudget) then return backgroundPending() end
        local actorId = pulse.keys[pulse.setupIndex]
        local setup = setups and setups[actorId]
        if setup and (pulse.setupPhase or current >= setup.nextAt) then
            local record = SC.Registry
                and type(SC.Registry.byId) == "function"
                and SC.Registry.byId(actorId)
            local actor = record and record.actor
            if actor and U().isValidActor(actor)
                and (not pulse.actor or pulse.actor == actor) then
                pulse.actor = actor
                pulse.setupPhase = pulse.setupPhase or "kit"
                if pulse.setupPhase == "kit" then
                    if setup.kit then
                        local ready, reason = seedPersonalKit(group, actor)
                        setup.kit = ready ~= true
                        if not ready then setup.reason = reason end
                        local member = pulse.memberById[actorId]
                        if member then member.oddballKitPending = setup.kit or nil end
                    end
                    pulse.setupPhase = "module"
                end
                if not backgroundAvailable(remainingBudget) then return backgroundPending() end
                if pulse.setupPhase == "module" then
                    if setup.module then
                        local ready, reason = callModule(group, "onSpawn", group, actor)
                        setup.module = ready ~= true
                        if not ready then setup.reason = reason end
                        local member = pulse.memberById[actorId]
                        if member then
                            member.oddballSetupModuleReady = ready == true or nil
                            -- Save the completed physical module step without
                            -- losing the quiet scene still waiting for budget.
                            member.oddballScenePending = true
                        end
                    end
                    pulse.setupPhase = "scene"
                end
                if not backgroundAvailable(remainingBudget) then return backgroundPending() end
                if pulse.setupPhase == "scene" then
                    if not setup.kit and not setup.module then
                        secureAuthoredScene(group, player)
                    end
                    pulse.setupPhase = "flags"
                end
                -- Finish the receipt before advancing this setup. A yield after
                -- kit/onSpawn must not replay either successful physical action.
                local member = pulse.memberById[actorId]
                finishSetupAttempt(group, member, setup)
                setup.nextAt = current + 30000
                if not setup.kit and not setup.module then
                    setups[actorId] = nil
                end
            end
        end
        pulse.setupIndex = pulse.setupIndex + 1
        pulse.setupPhase, pulse.actor = nil, nil
        backgroundCount("oddball_background_setup")
    end
    if pulse.phase == "setups" then pulse.phase = "guard" end
    if pulse.phase == "guard" then
        if not backgroundAvailable(remainingBudget) then return backgroundPending() end
        if usesRoomGuard(group.oddball) then roomGuard("pulse", group, player, current) end
        pulse.phase = "story"
    end
    if pulse.phase == "story" then
        if not backgroundAvailable(remainingBudget) then return backgroundPending() end
        pulse.handled, pulse.reason = callModule(group, "pulse", group, player, current)
        pulse.phase = "radio"
    end
    if not backgroundAvailable(remainingBudget) then return backgroundPending() end
    if SC.OddballDistressRadio and type(SC.OddballDistressRadio.pulse) == "function" then
        SC.OddballDistressRadio.pulse(group, player, current)
    end
    groupPulses[group] = nil
    backgroundCount("oddball_background_group_complete")
    return pulse.handled ~= false, pulse.reason, false
end

function Oddballs.onZombieDead(zombie, attacker, player)
    if zombie == nil then return false, "zombie_unavailable" end
    for _, group in ipairs(SC.Factions and SC.Factions.list(false) or {}) do
        if type(group.oddball) == "table" and group.lifecycle ~= "destroyed" then
            local module = moduleFor(group)
            if type(module) == "table" and type(module.onZombieDead) == "function" then
                callModule(group, "onZombieDead", group, zombie, attacker, player)
            end
        end
    end
    return true
end

function Oddballs.onCharacterDeath(actor)
    if actor and not U().instanceOf(actor, "IsoAnimal")
        and not U().instanceOf(actor, "IsoZombie") then
        -- A member's own death hook runs before the engine decides whether
        -- the body rises (OnCharacterDeath fires first in IsoPlayer.OnDeath).
        local own = Oddballs.groupForActor(actor)
        local ownModule = own and moduleFor(own)
        if type(ownModule) == "table" and type(ownModule.onMemberDeath) == "function" then
            callModule(own, "onMemberDeath", own, actor)
        end
        local arthurSeed = state.seeded.bedridden_arthur_hale
        local arthur = arthurSeed and SC.Factions
            and SC.Factions.group(arthurSeed.groupId) or nil
        if arthur and arthur.oddball
            and arthur.oddball.id == "bedridden_arthur_hale"
            and SC.OddballBedridden
            and type(SC.OddballBedridden.onKeeperDeath) == "function"
            and callModule(arthur, "onKeeperDeath", actor, arthur) == true then
            return true
        end
    end
    local seeded = state.seeded.milli_tea_and_trouble
    if not actor or not seeded or not SC.OddballMilli then return false end
    local group = SC.Factions and SC.Factions.group(seeded.groupId)
    if not group or not group.oddball
        or group.oddball.id ~= "milli_tea_and_trouble" then return false end
    if U().instanceOf(actor, "IsoAnimal") then
        local data = U().modData(actor)
        local slot = data and tonumber(data.lfOddballAnimalSlot)
        if data and data.lfOddballGroupId == group.id
            and (slot == 1 or slot == 2)
            and type(SC.OddballMilli.onAnimalDeath) == "function" then
            local attacker = select(1, U().call(actor, "getAttackedBy"))
            return callModule(group, "onAnimalDeath", actor, attacker) == true
        end
        return false
    end
    if not U().instanceOf(actor, "IsoZombie")
        and type(SC.OddballMilli.onKeeperDeath) == "function" then
        -- The native death callback may run after registry affiliation is
        -- cleared. Milli verifies the actor against her persistent member ID.
        return callModule(group, "onKeeperDeath", actor, group) == true
    end
    return false
end

function Oddballs.noteChallengeKill(actor, zombie)
    if not actor or not zombie then return false end
    local seeded = state.seeded.cameraman_skeeter_bowles
    local group = seeded and SC.Factions
        and SC.Factions.group(seeded.groupId) or nil
    if not group or group.lifecycle == "destroyed" or not SC.OddballSkeeter
        or type(SC.OddballSkeeter.noteKill) ~= "function" then
        return false
    end
    return SC.OddballSkeeter.noteKill(group, actor, zombie)
end

function Oddballs.storyAction(groupId, action, player, payload)
    local group = SC.Factions and SC.Factions.group(groupId) or nil
    if not group or type(group.oddball) ~= "table" then
        return false, "oddball_unavailable"
    end
    local accepted, reason = callModule(group, "action", group, action, player, payload)
    return accepted == true, reason
end

function Oddballs.sealedDoorGroup(object, player)
    local behavior = SC.OddballSurvivalist
    if not object or not player or type(behavior) ~= "table"
        or type(behavior.matchesDoor) ~= "function" then return nil end
    for _, group in ipairs(SC.Factions and SC.Factions.list(false) or {}) do
        if group.oddball and group.oddball.id == "survivalist_locked_horde" then
            local okay, matched = pcall(behavior.matchesDoor, group, object, player)
            if okay and matched == true then return group end
        end
    end
    return nil
end

function Oddballs.menuOptions(group, player, sourceActor)
    if type(group) ~= "table" or type(group.oddball) ~= "table" then return {} end
    local options = callModule(group, "menuOptions", group, player, sourceActor)
    return type(options) == "table" and options or {}
end

function Oddballs.canRecruit(group)
    if type(group) ~= "table" or type(group.oddball) ~= "table" then return false end
    local allowed = callModule(group, "canRecruit", group)
    return allowed == true
end

seedPersonalKit = function(group, actor)
    local story = group and group.oddball
    -- Milli's scene module chooses between horse and bottle variants and
    -- seeds exact quantities; the generic kit deduplicates repeated types.
    if story and story.id == "milli_tea_and_trouble" then
        return true, "milli_module_kit"
    end
    local definition = story and byId[story.id]
    local kit = definition and definition.kit
    if not kit or story.kitSeeded == true then return true, "kit_already_ready" end
    if type(group.members) == "table" and #group.members > 1 then
        local first = group.members[1]
        local actorId = actor and U().idOf(actor)
        if not first or actorId == nil or first.actorId ~= actorId then
            return true, "kit_reserved_for_first_member"
        end
    end
    local inventory = actor and U().inventory(actor)
    if not inventory then return false, "kit_inventory_unavailable" end
    local present = {}
    for _, item in ipairs(U().inventoryItemsDeep(inventory, 200, 8)) do
        local kind = U().itemType(item)
        if kind then present[kind] = present[kind] or item end
    end
    local function ensure(kind)
        if present[kind] then return present[kind] end
        local item = U().addItem(inventory, kind)
        if item then present[kind] = item end
        return item
    end
    local weapon = kit.weapon and ensure(kit.weapon) or nil
    if kit.weapon and not weapon then return false, "kit_weapon_unavailable" end
    if weapon and kit.equipWeapon ~= false then
        local accepted, called = U().call(actor, "setPrimaryHandItem", weapon)
        local equipped, read = U().call(actor, "getPrimaryHandItem")
        if not called or accepted == false or not read or equipped ~= weapon then
            return false, "kit_weapon_equip_failed"
        end
    end
    for _, kind in ipairs(kit.items or {}) do
        if not ensure(kind) then return false, "kit_item_unavailable:" .. kind end
    end
    story.kitSeeded = true
    return true, "kit_ready"
end
Oddballs._seedPersonalKitForTests = seedPersonalKit

local function difficultyBonus()
    local sandbox = type(SandboxVars) == "table" and SandboxVars or {}
    if sandbox.Zombies == 6 then return 0 end
    local population = type(sandbox.ZombieConfig) == "table" and sandbox.ZombieConfig or {}
    local density = tonumber(population.PopulationMultiplier) or 0.65
    local start = tonumber(population.PopulationStartMultiplier) or 1
    if density <= 0 or start <= 0 then return 0 end
    local lore = type(sandbox.ZombieLore) == "table" and sandbox.ZombieLore or {}
    local speed = tonumber(lore.Speed)
    local sprinters = speed == 1 or speed == 4 and (tonumber(lore.SprinterPercentage) or 0) > 0
    return (density * start > 1 and 2 or 0) + (sprinters and 2 or 0)
end

local function sceneViewers(player)
    local viewers = {}
    if player and not U().isDead(player) then viewers[1] = player end
    if type(getSpecificPlayer) == "function" then
        local count = type(getNumActivePlayers) == "function" and getNumActivePlayers() or 1
        for index = 0, math.min(4, count) - 1 do
            local other = getSpecificPlayer(index)
            if other and other ~= player and not U().isDead(other) then
                viewers[#viewers + 1] = other
            end
        end
    end
    return viewers
end

local function canClearSceneZombie(zombie, group, viewers, x, y, z)
    if not SC.SpawnSafety.canClear(zombie, viewers[1])
        or select(1, U().call(zombie, "isReanimatedPlayer")) == true
        or select(1, U().call(zombie, "getThumpTarget")) ~= nil
        or select(1, U().call(zombie, "getEatBodyTarget")) ~= nil then return false end
    for index = 2, #viewers do
        if not SC.SpawnSafety.canClear(zombie, viewers[index]) then return false end
    end
    if select(1, U().call(zombie, "hasModData")) ~= false then
        for key in pairs(U().modData(zombie) or {}) do
            if type(key) == "string" and (key:sub(1, 2) == "lf" or key:sub(1, 3) == "LF_") then
                return false
            end
        end
    end
    local factions = SC.Factions
    local owner = factions and factions.atPosition and factions.atPosition({
        x = math.floor(x), y = math.floor(y), z = math.floor(z),
    })
    return owner == nil or owner == group
end

-- One off-screen pass on the starting floor. A second center is used only
-- for the roadside boarding pad. The drive and crash routes stay live.
function Oddballs.secureScene(group, player, options)
    options = type(options) == "table" and options or {}
    local story = group and group.oddball
    local site = story and story.site
    local house = options.house
    if not house and not options.localOnly then house = group and group.house or site and site.house end
    local center = options.center or site and (site.spawn or site.anchor)
    local cx, cy, cz = U().position(center)
    local viewers = sceneViewers(player)
    local cell = type(getCell) == "function" and getCell() or nil
    local zombies = cell and select(1, U().call(cell, "getZombieList"))
    if not cx or #viewers == 0 or zombies == nil or not SC.SpawnSafety then return 0, 0, false end
    local baseRadius = tonumber(options.radius) or 0
    local radius = baseRadius > 0 and math.min(30, baseRadius + difficultyBonus()) or 0
    local floor = math.floor(cz or 0)
    local bounds = house and house.bounds
    local px, py, pz = U().position(options.vehiclePad)
    local function distanceInScene(x, y, z)
        if x == nil or math.floor(z or 0) ~= floor then return nil end
        local distance = (x - cx) ^ 2 + (y - cy) ^ 2
        if px and math.floor(pz or 0) == floor then
            distance = math.min(distance, (x - px) ^ 2 + (y - py) ^ 2)
        end
        if distance <= radius * radius and radius > 0
            or bounds and x >= bounds.x1 - 1 and x <= bounds.x2 + 1
                and y >= bounds.y1 - 1 and y <= bounds.y2 + 1 then
            return distance
        end
        return nil
    end
    local doomed = {}
    local scanned = SC.NativeList.each(zombies, function(zombie)
        local x, y, z = U().position(zombie)
        local distance = distanceInScene(x, y, z)
        if distance and U().squareOf(zombie) and canClearSceneZombie(zombie, group, viewers, x, y, z) then
            doomed[#doomed + 1] = { zombie = zombie, distance = distance }
        end
    end)
    if not scanned then return 0, 0, false end
    local limit = math.min(#doomed, 80)
    if #doomed > limit then
        table.sort(doomed, function(left, right) return left.distance < right.distance end)
    end
    local removed = 0
    for index = 1, limit do
        local zombie = doomed[index].zombie
        local x, y, z = U().position(zombie)
        if distanceInScene(x, y, z) and U().squareOf(zombie)
            and canClearSceneZombie(zombie, group, viewers, x, y, z) then
            local _, removedWorld = U().call(zombie, "removeFromWorld")
            local _, removedSquare = U().call(zombie, "removeFromSquare")
            if removedWorld and removedSquare then removed = removed + 1 end
        end
    end
    local closed = 0
    if options.closeDoors == true and house then
        for _, opening in ipairs(house.openings or {}) do
            if opening.kind == "door" then
                local square = U().gridSquare(opening.x, opening.y, opening.z or 0)
                local objects = square and select(1, U().call(square, "getObjects"))
                local door = objects and SC.NativeList.get(objects, opening.objectIndex) or nil
                if door and select(1, U().call(door, "IsOpen")) == true then
                    U().call(door, "ToggleDoorSilent")
                    if select(1, U().call(door, "IsOpen")) ~= true then closed = closed + 1 end
                end
            end
        end
    end
    return removed, closed, true
end

local function prepareApproach(group, player, square)
    local story = group.oddball
    if story.sceneSecured == true then return "ready" end
    local definition, site = byId[story.id], story.site
    local scene = definition.scene or {}
    local _, _, prepared = Oddballs.secureScene(group, player, {
        center = square,
        radius = scene.radius or approachRadii[story.id],
        localOnly = definition.scene == nil,
        closeDoors = scene.closeDoors,
        vehiclePad = definition.roadsideOutcome and site and site.roadside and site.roadside.start,
    })
    if not prepared then return "pending", "oddball_approach_unavailable" end
    story.sceneSecured = true
    return "ready"
end

function Oddballs.approachPreparation(id)
    local definition = byId[id]
    if definition and (definition.scene or approachRadii[id]) then return prepareApproach end
    return nil
end

local function localPlayer()
    if type(getSpecificPlayer) ~= "function" then return nil end
    local okay, player = pcall(getSpecificPlayer, 0)
    return okay and player or nil
end

function Oddballs.spawned(group, actor)
    local story = Oddballs.state(group)
    if not story or not byId[story.id] then return false, "unknown_oddball" end
    local day = worldDay()
    if state.seeded[story.id] == nil then
        state.seeded[story.id] = { day = day, groupId = group.id }
        state.lastSeedDay = day
    end
    if state.pending and state.pending.groupId == group.id then state.pending = nil end
    story.spawned = true
    if usesRoomGuard(story) then roomGuard("register", group, nil, U().nowMs()) end
    if actor == nil then return true, story.id end
    local actorId = U().idOf(actor)
    local member = setupMember(group, actorId)
    if setupStopped(member) then
        member.oddballSetupStopped = true
        member.oddballKitPending, member.oddballScenePending = nil, nil
        member.oddballSetupModuleReady = nil
        if pendingSetups[group.id] then pendingSetups[group.id][actorId] = nil end
        return false, "oddball_setup_attempts_exhausted"
    end
    local equipped, kitReason = seedPersonalKit(group, actor)
    local sceneReady, sceneReason = true, nil
    if not member or member.oddballSetupModuleReady ~= true then
        sceneReady, sceneReason = callModule(group, "onSpawn", group, actor)
    end
    if member then member.oddballSetupModuleReady = sceneReady == true or nil end
    local kitFailed, sceneFailed = equipped ~= true, sceneReady ~= true
    local setup = { kit = kitFailed, module = sceneFailed,
        reason = kitFailed and kitReason or sceneReason,
        nextAt = U().nowMs() + 30000 }
    local _, stopped = finishSetupAttempt(group, member, setup)
    if kitFailed or sceneFailed then
        if not stopped then
            pendingSetups[group.id] = pendingSetups[group.id] or {}
            pendingSetups[group.id][actorId] = setup
        end
        local reason = kitFailed and kitReason or sceneReason
        if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
            SC.Diagnostics.report("oddballs", group.id,
                kitFailed and "personal kit unavailable" or "scene setup unavailable",
                tostring(reason))
        end
        return false, reason
    end
    if pendingSetups[group.id] then
        pendingSetups[group.id][U().idOf(actor)] = nil
    end
    secureAuthoredScene(group, localPlayer())
    return true, story.id
end

function Oddballs.spawnFailed(group, reason)
    local story = Oddballs.state(group)
    if not story then return false end
    if usesRoomGuard(story) then roomGuard("abort", group.id) end
    callModule(group, "onSpawnFailed", group, reason)
    if state.pending and state.pending.groupId == group.id then state.pending = nil end
    if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
        SC.Diagnostics.report("oddballs", group.id,
            "encounter spawn failed without consuming unique seed", tostring(reason))
    end
    return true
end

function Oddballs.retire(group, reason)
    local story = Oddballs.state(group)
    if not story then return false, "not_an_oddball" end
    if usesRoomGuard(story) then roomGuard("release", group.id) end
    callModule(group, "onRetire", group, reason)
    pendingSetups[group.id] = nil
    state.retired[story.id] = tostring(reason or "resolved")
    if state.pending and state.pending.groupId == group.id then state.pending = nil end
    if story.id == "milli_tea_and_trouble" and story.keeperDead == true then
        story.stage = "orphaned"
    else
        story.stage = tostring(reason or "resolved")
    end
    return true
end

local function createAuthoredGroup(site, definition, debugCreated)
    if definition.id == "sleeping_it_off" then
        local hash = U().stableHash and U().stableHash(
            tostring(site.house and site.house.id or site.spawn.x)
                .. ":sleeping-dancer") or 0
        local variant = U().copyShallow(definition)
        variant.identity = hash % 2 == 0 and {
            forename = "Darla Jo", surname = "Simms", gender = "female",
            outfit = "StripperPink", visualSeed = 3100212,
        } or {
            forename = "Kenny", surname = "Hoskins", gender = "male",
            outfit = "FiremanStripper", visualSeed = 3100213,
        }
        definition = variant
    end
    local group, reason = SC.Factions.createOddballGroup(
        site, definition, debugCreated)
    if not group then return nil, reason end
    if definition.kind == "rival_pair" then
        local rivalDefinition = byId.bluegrass_bolt
        local rival, rivalReason
        if site.rivalSite and rivalDefinition then
            rival, rivalReason = SC.Factions.createOddballGroup(
                site.rivalSite, rivalDefinition, debugCreated)
        else
            rivalReason = "rival_site_unavailable"
        end
        if rival then
            group.oddball.rivalGroupId = rival.id
            rival.oddball.rivalGroupId = group.id
        else
            group.oddball.rivalSpawnProblem = rivalReason
            if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
                SC.Diagnostics.report("oddballs", definition.id,
                    "paired rival spawn deferred", tostring(rivalReason))
            end
        end
    end
    return group
end

local function ambientEligible(definition, currentDay, firstDay, freeSlots)
    return state.seeded[definition.id] == nil
        and state.retired[definition.id] == nil
        and (definition.kind ~= "rival_pair" or freeSlots >= 2)
        and currentDay >= firstDay + (definition.firstEligibleOffsetDays or 0)
end

local function ambientCooldown(currentDay)
    local days = tonumber(SC.Config and SC.Config.get("oddballEncounterDays")) or 3
    return state.lastSeedDay ~= nil and currentDay - state.lastSeedDay < days
end

local function outdoorSiteFor(definition, square, player, allowSeen)
    local behavior = SC[definition.module]
    if type(behavior) ~= "table" or type(behavior.siteFor) ~= "function" then return nil end
    return behavior.siteFor(square, player, allowSeen, definition)
end

local function ambientSiteFor(square, player, definition, name, building, visitedBuildings)
    if definition.kind == "family_pyre" and SC.OddballCaleb
        and type(SC.OddballCaleb.siteFor) == "function" then
        return SC.OddballCaleb.siteFor(square, player, false)
    elseif definition.kind == "patrol" then
        return siteForDefenseLeague(square, player)
    elseif definition.kind == "radio_van" then
        return siteForRadioVan(square, player, false)
    elseif definition.kind == "forest_soldier" then
        return siteForForestSoldier(square, player, false)
    elseif definition.kind == "knight" then
        return siteForKnight(square, player, 1, false)
    elseif definition.kind == "trickster" then
        return siteForRoyce(square, player, false)
    elseif definition.kind == "mose" then
        return siteForMose(square, player, false)
    elseif definition.kind == "visitors" then
        return siteForVisitors(square, player, false)
    elseif definition.kind == "rival_pair" then
        return siteForRivals(square, player, definition, false)
    elseif definition.kind == "challenge" then
        return siteForEbb(square, player, false, true)
    elseif definition.kind == "trash_runner" then
        return siteForBigChris(square, player, false)
    elseif definition.outdoorSite == true then
        return outdoorSiteFor(definition, square, player, false)
    elseif definition.kind == "roamer" then
        if definition.id == "peddler_mister_ebb"
            or definition.id == "hitchhiker_ruth_ann" then
            -- Both keep to the roadside at dusk.
            return siteForEbb(square, player)
        elseif definition.id == "dewey_prentice_hollowell"
            or definition.id == "firecracker_bernice_hupp" then
            return siteForEbb(square, player, false, true)
        end
        return siteForRed(square, player)
    elseif isResidentRoom(definition.id, name) and building then
        if visitedBuildings then
            if visitedBuildings[definition.id] and visitedBuildings[definition.id][building] then
                return nil
            end
            visitedBuildings[definition.id] = visitedBuildings[definition.id] or {}
            visitedBuildings[definition.id][building] = true
        end
        return siteForResident(square, player, definition, name)
    end
end

local function rememberAmbientCandidate(pulse, definition, square, carSqlId)
    if pulse.found[definition.id] then return end
    pulse.found[definition.id] = true
    -- Keep only a type and coordinates/identity across budget slices. A live
    -- square, car or scene snapshot can go stale before the random choice.
    pulse.candidates[#pulse.candidates + 1] = { id = definition.id,
        square = square and { x = square.x, y = square.y, z = square.z } or nil,
        carSqlId = carSqlId }
end

function Oddballs.pulse(player, current, remainingBudget)
    current = tonumber(current) or U().nowMs()
    local pulse = backgroundPulse
    if not pulse or pulse.state ~= state or pulse.player ~= player then
        pulse = { state = state, player = player, phase = "recruited", groupIndex = 1,
            groups = current >= nextRecruitedPulseAt
                and (SC.Factions and SC.Factions.list(false) or {}) or {} }
        backgroundPulse = pulse
    end
    local function finish(result, reason)
        backgroundPulse = nil
        backgroundCount("oddball_background_complete")
        return result, reason, false
    end
    if pulse.px then
        local x, y, z = U().position(player)
        -- A search snapshot must not finish at an old place after a teleport
        -- or floor change. Ordinary movement permits the short continuation.
        if not x or math.floor(z or 0) ~= math.floor(pulse.pz or 0)
            or (x - pulse.px) ^ 2 + (y - pulse.py) ^ 2 > 64 then
            return finish(false, "oddball_search_moved")
        end
        if state.disabled or SC.Config and SC.Config.get("oddballsEnabled") == false then
            return finish(false, "oddballs_disabled")
        end
        if state.pending then return finish(false, "oddball_spawn_pending") end
        if ambientCooldown(worldDay()) then return finish(false, "oddball_cooldown") end
        if not SC.Actor or type(SC.Actor.checkBridge) ~= "function"
            or SC.Actor.checkBridge(false) ~= true then
            return finish(false, "actor_provider_unavailable")
        end
        pulse.freeSlots = configInteger("oddballMaxActive", MAX_UNRESOLVED, 0,
            MAX_UNRESOLVED) - unresolvedCount()
        if pulse.freeSlots <= 0 then return finish(false, "oddball_cap_reached") end
    end
    while pulse.phase == "recruited" and pulse.groupIndex <= #pulse.groups do
        if not backgroundAvailable(remainingBudget) then return backgroundPending() end
        local group = pulse.groups[pulse.groupIndex]
        if group.oddball and SC.FolkIdentity then SC.FolkIdentity.observeRecruited(group, current) end
        if group.lifecycle ~= "destroyed" then
            local story = type(group.oddball) == "table" and group.oddball or nil
            local joinedId = story
                and type(group.recruitment) == "table"
                and group.recruitment.joinedActorId or nil
            -- Milli's verified death can hand her existing native babies to a
            -- recruited friend. Never keep the dead joined actor active.
            if story and story.id == "milli_tea_and_trouble"
                and story.keeperDead == true then
                joinedId = story.caregiverActorId
            end
            local record = joinedId and SC.Registry and SC.Registry.byId(joinedId) or nil
            if record and record.actor and record.recruited == true then
                callModule(group, "pulseRecruited", group, record.actor, player, current)
            end
        end
        pulse.groupIndex = pulse.groupIndex + 1
        backgroundCount("oddball_background_recruited")
    end
    if pulse.phase == "recruited" then
        if #pulse.groups > 0 then nextRecruitedPulseAt = current + 1000 end
        pulse.phase = "admit"
    end
    if pulse.phase == "admit" then
        if not backgroundAvailable(remainingBudget) then return backgroundPending() end
        if current < nextScanAt then return finish(false, "oddball_scan_throttled") end
        nextScanAt = current + configInteger("oddballScanIntervalMs",
            SCAN_INTERVAL_MS, 1000, 300000)
        if state.disabled then return finish(false, "oddball_state_quarantined") end
        if SC.Config and SC.Config.get("oddballsEnabled") == false then
            return finish(false, "oddballs_disabled")
        end
        if (type(isClient) == "function" and isClient() == true)
            or (type(isServer) == "function" and isServer() == true) then
            return finish(false, "single_player_only")
        end
        if player == nil or not SC.Actor or type(SC.Actor.checkBridge) ~= "function" then
            return finish(false, "actor_provider_unavailable")
        end
        local ready = SC.Actor.checkBridge(false)
        if ready ~= true then return finish(false, "actor_provider_unavailable") end
        local currentDay = worldDay()
        local firstDay = configInteger("oddballFirstEligibleDay", 1, 0, 365)
        if currentDay < firstDay then
            return finish(false, "first_day_not_reached")
        end
        if state.pending ~= nil then
            local group = SC.Factions and SC.Factions.group(state.pending.groupId) or nil
            local member = group and group.members and group.members[1] or nil
            local record = member and member.actorId and SC.Registry
                and SC.Registry.byId(member.actorId) or nil
            if group and type(group.oddball) == "table"
                and (group.oddball.spawned == true or record and record.actor) then
                Oddballs.spawned(group, record and record.actor or nil)
            elseif group == nil then
                state.pending = nil
            else
                return finish(false, "oddball_spawn_pending")
            end
        end
        local freeSlots = configInteger("oddballMaxActive",
            MAX_UNRESOLVED, 0, MAX_UNRESOLVED) - unresolvedCount()
        if freeSlots <= 0 then
            return finish(false, "oddball_cap_reached")
        end
        if ambientCooldown(currentDay) then
            return finish(false, "oddball_cooldown")
        end
        local px, py, pz = U().position(player)
        if px == nil then return finish(false, "player_position_unavailable") end
        local minimum = configInteger("factionSpawnMinDistance", MIN_DISTANCE, 1, 1000)
        local maximum = configInteger("factionSpawnMaxDistance", MAX_DISTANCE,
            minimum, 1000)
        scanSerial = scanSerial + 1
        pulse.px, pulse.py, pulse.pz = px, py, pz
        pulse.minimum, pulse.maximum = minimum, maximum
        pulse.freeSlots, pulse.currentDay, pulse.firstDay = freeSlots, currentDay, firstDay
        pulse.samples = configInteger("oddballScanSampleBudget", SAMPLE_BUDGET, 1, SAMPLE_BUDGET)
        pulse.visitedBuildings, pulse.serial = {}, scanSerial
        pulse.candidates, pulse.found = {}, {}
        pulse.index, pulse.definitionIndex, pulse.phase = 1, 1, "vehicle"
    end
    local px, py, pz = pulse.px, pulse.py, pulse.pz
    local minimum, maximum = pulse.minimum, pulse.maximum
    local freeSlots, currentDay, firstDay = pulse.freeSlots, pulse.currentDay, pulse.firstDay
    local visitedBuildings = pulse.visitedBuildings
    local activeSquare
    if pulse.phase == "vehicle" then
        if not backgroundAvailable(remainingBudget) then return backgroundPending() end
        -- A car encounter has no room tile for the building sampler to discover.
        -- Include its bounded vehicle search in the same random type pool;
        -- finding a car must not give it priority over every other encounter.
        local carDefinition = byId.loretta_ten_and_two
        if carDefinition and ambientEligible(carDefinition, currentDay, firstDay, freeSlots)
            and SC.OddballLoretta
            and type(SC.OddballLoretta.siteFor) == "function" then
            local site = SC.OddballLoretta.siteFor(player, false, minimum, maximum)
            if site and tonumber(site.carSqlId) then
                rememberAmbientCandidate(pulse, carDefinition, site.spawn, tonumber(site.carSqlId))
            end
        end
        pulse.phase = "roadside"
        pulse.roadsideIndex, pulse.roadsideDefinitionIndex = 0, 1
        pulse.roadsideDefinitions = {}
        local roadside = SC.OddballRoadside
        if roadside and type(roadside.siteFor) == "function" then
            for _, definition in ipairs(definitions) do
                if definition.roadsideOutcome
                    and ambientEligible(definition, currentDay, firstDay, freeSlots) then
                    pulse.roadsideDefinitions[#pulse.roadsideDefinitions + 1] = definition
                end
            end
        end
    end
    if pulse.phase == "roadside" then
        -- Roadside approaches need to line up with the player on a street.
        -- Inspect a narrow band along each cardinal road axis, one candidate
        -- per time-budget check, and keep the same random pool as other sites.
        local lanes = #ROAD_DIRECTIONS * #ROADSIDE_OFFSETS
        local rings = math.floor(math.min(20, maximum - minimum) / 4) + 1
        while math.floor(pz or 0) == 0 and #pulse.roadsideDefinitions > 0
            and pulse.roadsideIndex < lanes * rings do
            if not backgroundAvailable(remainingBudget) then return backgroundPending() end
            local index = pulse.roadsideIndex
            local radius = minimum + math.floor(index / lanes) * 4
            local side = ROADSIDE_OFFSETS[math.floor(index / #ROAD_DIRECTIONS) % #ROADSIDE_OFFSETS + 1]
            local direction = ROAD_DIRECTIONS[index % #ROAD_DIRECTIONS + 1]
            local x = math.floor(px + direction[1] * radius - direction[2] * side)
            local y = math.floor(py + direction[2] * radius + direction[1] * side)
            local square = U().gridSquare(x, y, 0)
            local definition = pulse.roadsideDefinitions[pulse.roadsideDefinitionIndex]
            if square and outdoorSiteFor(definition, square, player, false) then
                rememberAmbientCandidate(pulse, definition, { x = x, y = y, z = 0 })
                table.remove(pulse.roadsideDefinitions, pulse.roadsideDefinitionIndex)
            else
                pulse.roadsideDefinitionIndex = pulse.roadsideDefinitionIndex + 1
            end
            if not square or pulse.roadsideDefinitionIndex > #pulse.roadsideDefinitions then
                pulse.roadsideIndex = pulse.roadsideIndex + 1
                pulse.roadsideDefinitionIndex = 1
            end
            backgroundCount("oddball_background_roadside")
        end
        pulse.phase = "samples"
    end
    while pulse.index <= pulse.samples do
        if not backgroundAvailable(remainingBudget) then return backgroundPending() end
        local index = pulse.index
        if not pulse.sampleReady then
            local angle = index * GOLDEN_ANGLE + pulse.serial * 0.61
            local distance = minimum + ((index * 17 + pulse.serial * 11)
                % (maximum - minimum + 1))
            local x = math.floor(px + math.cos(angle) * distance)
            local y = math.floor(py + math.sin(angle) * distance)
            -- One rotated neighborhood point per ring anchor keeps discovery
            -- at 96 anchors while covering nearby landmarks
            -- across successive pulses.
            local offset = SEARCH_OFFSETS[((index + pulse.serial * 3 - 1)
                % #SEARCH_OFFSETS) + 1]
            local cx, cy = x + offset[1], y + offset[2]
            local dx, dy = cx - px, cy - py
            local rangeSq = dx * dx + dy * dy
            if rangeSq >= minimum * minimum and rangeSq <= maximum * maximum then
                local square = U().gridSquare(cx, cy, math.floor(pz or 0))
                if square and not U().canSee(player, square) then
                    -- Retain coordinates, never a native square across frames:
                    -- streaming can replace it while the archetype loop yields.
                    pulse.square = { x = cx, y = cy, z = math.floor(pz or 0) }
                    activeSquare = square
                end
            end
            pulse.sampleReady = true
            backgroundCount("oddball_background_sample")
        end
        if pulse.square then
            local square = activeSquare or U().gridSquare(pulse.square.x,
                pulse.square.y, pulse.square.z)
            if square and not U().canSee(player, square) then
                local name = roomName(square)
                local building = name and select(1, U().call(square, "getBuilding"))
                while pulse.definitionIndex <= #definitions do
                    if not backgroundAvailable(remainingBudget) then return backgroundPending() end
                    local definition = definitions[pulse.definitionIndex]
                    if not definition.roadsideOutcome and not pulse.found[definition.id]
                        and ambientEligible(definition, currentDay, firstDay, freeSlots) then
                        local site = ambientSiteFor(square, player, definition,
                            name, building, visitedBuildings)
                        if site then
                            rememberAmbientCandidate(pulse, definition, pulse.square)
                        end
                    end
                    pulse.definitionIndex = pulse.definitionIndex + 1
                    backgroundCount("oddball_background_archetype")
                end
            end
        end
        pulse.index, pulse.definitionIndex = pulse.index + 1, 1
        pulse.square, pulse.sampleReady, activeSquare = nil, nil, nil
    end
    while #pulse.candidates > 0 do
        if not backgroundAvailable(remainingBudget) then return backgroundPending() end
        -- Each discovered type has one ticket regardless of how many matching
        -- rooms it owns. Yielding preserves this pool without rerolling it.
        local index = type(ZombRand) == "function" and ZombRand(#pulse.candidates) + 1
            or math.random(#pulse.candidates)
        local choice = table.remove(pulse.candidates, index)
        local definition, site = byId[choice.id], nil
        if definition and ambientEligible(definition, worldDay(), firstDay, freeSlots) then
            if choice.carSqlId and SC.OddballLoretta
                and type(SC.OddballLoretta.siteFor) == "function" then
                local fresh = SC.OddballLoretta.siteFor(player, false, minimum, maximum,
                    { carSqlId = choice.carSqlId, spawn = choice.square })
                if fresh and tonumber(fresh.carSqlId) == choice.carSqlId then site = fresh end
            elseif choice.square then
                local square = U().gridSquare(choice.square.x, choice.square.y, choice.square.z)
                if square and (definition.roadsideOutcome or not U().canSee(player, square)) then
                    local name = roomName(square)
                    local building = name and select(1, U().call(square, "getBuilding"))
                    site = ambientSiteFor(square, player, definition, name, building)
                end
            end
        end
        if site then
            local group, reason = createAuthoredGroup(site, definition)
            if group then
                state.pending = { id = definition.id, groupId = group.id }
                return finish(true, group.id)
            end
            if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
                SC.Diagnostics.report("oddballs", definition.id,
                    "candidate site deferred", tostring(reason))
            end
        end
        backgroundCount("oddball_background_choice")
    end
    return finish(false, "no_eligible_loaded_site")
end

-- A private playtest control: skip the calendar and encounter cap, but still
-- place an unused character at a real, safe landmark. It never clears the
-- unique ledger, so clicking repeatedly cannot duplicate a character.
function Oddballs.debugSpawnRandom(player)
    if not SC.Config or SC.Config.get("debugSpawnEnabled") ~= true then
        return false, "debug_tools_disabled"
    end
    if state.disabled then return false, "oddball_state_quarantined" end
    if (type(isClient) == "function" and isClient() == true)
        or (type(isServer) == "function" and isServer() == true) then
        return false, "single_player_only"
    end
    if not player or not SC.Actor or type(SC.Actor.checkBridge) ~= "function" then
        return false, "actor_provider_unavailable"
    end
    local ready, providerReason = SC.Actor.checkBridge(false)
    if ready ~= true then
        return false, providerReason or "actor_provider_unavailable"
    end
    if state.pending ~= nil then return false, "oddball_spawn_pending" end
    local available = 0
    for _, definition in ipairs(definitions) do
        if state.seeded[definition.id] == nil
            and state.retired[definition.id] == nil then
            available = available + 1
        end
    end
    if available == 0 then return false, "all_strange_folk_used" end
    local px, py, pz = U().position(player)
    if px == nil then return false, "player_position_unavailable" end

    local candidates, found, visitedBuildings = {}, {}, {}
    local minimum, maximum, budget = 8, 55, 160
    scanSerial = scanSerial + 1
    local carDefinition = byId.loretta_ten_and_two
    if carDefinition and state.seeded[carDefinition.id] == nil
        and state.retired[carDefinition.id] == nil and SC.OddballLoretta
        and type(SC.OddballLoretta.siteFor) == "function" then
        local site = SC.OddballLoretta.siteFor(player, true, minimum, maximum)
        if site then
            found[carDefinition.id] = true
            candidates[#candidates + 1] = {
                definition = carDefinition, site = site }
        end
    end
    for index = 1, budget do
        local angle = index * GOLDEN_ANGLE + scanSerial * 0.61
        local distance = minimum + ((index * 17 + scanSerial * 11)
            % (maximum - minimum + 1))
        local offset = SEARCH_OFFSETS[((index + scanSerial * 3 - 1)
            % #SEARCH_OFFSETS) + 1]
        local x = math.floor(px + math.cos(angle) * distance) + offset[1]
        local y = math.floor(py + math.sin(angle) * distance) + offset[2]
        local dx, dy = x - px, y - py
        local rangeSq = dx * dx + dy * dy
        if rangeSq >= minimum * minimum and rangeSq <= maximum * maximum then
            local square = U().gridSquare(x, y, math.floor(pz or 0))
            if square then
                local name = roomName(square)
                local building = name and select(1, U().call(square, "getBuilding"))
                for _, definition in ipairs(definitions) do
                    if not found[definition.id]
                        and state.seeded[definition.id] == nil
                        and state.retired[definition.id] == nil then
                        local site
                        if definition.kind == "family_pyre" and SC.OddballCaleb
                            and type(SC.OddballCaleb.siteFor) == "function" then
                            site = SC.OddballCaleb.siteFor(square, player, true)
                        elseif definition.kind == "patrol" then
                            site = siteForDefenseLeague(square, player, true)
                        elseif definition.kind == "radio_van" then
                            site = siteForRadioVan(square, player, true)
                        elseif definition.kind == "forest_soldier" then
                            site = siteForForestSoldier(square, player, true)
                        elseif definition.kind == "knight" then
                            site = siteForKnight(square, player, 1, true)
                        elseif definition.kind == "trickster" then
                            site = siteForRoyce(square, player, true)
                        elseif definition.kind == "mose" then
                            site = siteForMose(square, player, true)
                        elseif definition.kind == "visitors" then
                            site = siteForVisitors(square, player, true)
                        elseif definition.kind == "rival_pair" then
                            site = siteForRivals(square, player,
                                definition, true)
                        elseif definition.kind == "challenge" then
                            site = siteForEbb(square, player, true, true)
                        elseif definition.kind == "trash_runner" then
                            site = siteForBigChris(square, player, true)
                        elseif definition.outdoorSite == true then
                            site = outdoorSiteFor(definition, square, player, true)
                        elseif definition.kind == "witness" then
                            site = siteForFan(square, player, true)
                        elseif definition.kind == "roamer" then
                            if definition.id == "peddler_mister_ebb"
                                or definition.id == "dewey_prentice_hollowell"
                                or definition.id == "firecracker_bernice_hupp"
                                or definition.id == "hitchhiker_ruth_ann" then
                                site = siteForEbb(square, player, true, true)
                            else
                                site = siteForRed(square, player, true)
                            end
                        elseif isResidentRoom(definition.id, name) and building then
                            visitedBuildings[definition.id] =
                                visitedBuildings[definition.id] or {}
                            if not visitedBuildings[definition.id][building] then
                                visitedBuildings[definition.id][building] = true
                                site = siteForResident(square, player,
                                    definition, name, true)
                            end
                        end
                        if site then
                            found[definition.id] = true
                            candidates[#candidates + 1] = {
                                definition = definition, site = site }
                        end
                    end
                end
                if #candidates >= available then break end
            end
        end
    end
    if #candidates == 0 then return false, "no_eligible_loaded_site" end
    local randomIndex = type(ZombRand) == "function"
        and ZombRand(#candidates) + 1 or math.random(#candidates)
    local choice = candidates[randomIndex]
    local group, reason = createAuthoredGroup(
        choice.site, choice.definition, true)
    if not group then return false, reason or "oddball_spawn_failed" end
    state.pending = { id = choice.definition.id, groupId = group.id }
    return true, group.id
end

function Oddballs.export()
    local copy, reason = SC.StableValue.copyStrict(state, {
        maxDepth = 6, maxEntries = 1024, path = "$.oddballs" })
    if copy == nil then return nil, reason end
    copy.disabled = nil
    return copy
end

function Oddballs.restore(document)
    local candidate = freshState()
    if document ~= nil then
        if type(document) ~= "table" or document.version ~= VERSION
            or type(document.seeded) ~= "table"
            or type(document.retired) ~= "table" then
            state.disabled = true
            return false, "invalid_oddball_state"
        end
        local copy, reason = SC.StableValue.copyStrict(document, {
            maxDepth = 6, maxEntries = 1024, path = "$.oddballs" })
        if copy == nil then
            state.disabled = true
            return false, reason
        end
        if copy.lastSeedDay ~= nil and (type(copy.lastSeedDay) ~= "number"
            or copy.lastSeedDay ~= copy.lastSeedDay
            or copy.lastSeedDay == math.huge or copy.lastSeedDay == -math.huge) then
            state.disabled = true
            return false, "invalid_oddball_last_seed_day"
        end
        local seededCount, retiredCount = 0, 0
        for id, entry in pairs(copy.seeded) do
            seededCount = seededCount + 1
            if not byId[id] or type(entry) ~= "table"
                or type(entry.groupId) ~= "string"
                or type(entry.day) ~= "number" then
                state.disabled = true
                return false, "invalid_oddball_seeded_record"
            end
        end
        for id, reasonText in pairs(copy.retired) do
            retiredCount = retiredCount + 1
            if not byId[id] or type(reasonText) ~= "string" then
                state.disabled = true
                return false, "invalid_oddball_retired_record"
            end
        end
        if seededCount > #definitions or retiredCount > #definitions then
            state.disabled = true
            return false, "oddball_state_exceeds_character_count"
        end
        if copy.pending ~= nil and (type(copy.pending) ~= "table"
            or not byId[copy.pending.id]
            or type(copy.pending.groupId) ~= "string") then
            state.disabled = true
            return false, "invalid_oddball_pending_record"
        end
        candidate = copy
    end
    reconcileGroups(candidate)
    roomGuard("reset")
    candidate.disabled = nil
    state = candidate
    pendingSetups = {}
    backgroundPulse, groupPulses = nil, setmetatable({}, { __mode = "k" })
    nextScanAt, nextRecruitedPulseAt, scanSerial = 0, 0, 0
    return true
end

function Oddballs.reset()
    roomGuard("reset")
    if SC.OddballPreacher and type(SC.OddballPreacher.reset) == "function" then
        SC.OddballPreacher.reset()
    end
    if SC.OddballSurvivalist
        and type(SC.OddballSurvivalist.remove) == "function" then
        SC.OddballSurvivalist.remove()
    end
    state = freshState()
    pendingSetups = {}
    backgroundPulse, groupPulses = nil, setmetatable({}, { __mode = "k" })
    nextScanAt, nextRecruitedPulseAt, scanSerial = 0, 0, 0
    return true
end

if SC.SaveSections then SC.SaveSections.publish("Oddballs", Oddballs) end

return Oddballs
