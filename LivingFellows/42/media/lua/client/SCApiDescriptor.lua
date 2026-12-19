-- SPDX-License-Identifier: MIT
-- Plain declarations shared by the reference, the kit and the surface check.

LivingFellows = LivingFellows or {}

local Descriptor = {
    properties = {
        ["API.version"] = { added = "1.0", type = "string", value = "1.0" },
        ["API.deprecated"] = { added = "1.0", type = "table" },
    },
    functions = {
        ["API.addon"] = {
            added = "1.0",
            arguments = { "definition:AddonDefinition" },
            returns = { "lf:AddonHandle|nil", "reason?:string" },
            reasons = {
                "api_sealed", "addon_definition_invalid", "addon_id_invalid", "addon_id_taken",
                "addon_name_invalid", "addon_version_invalid", "addon_api_invalid",
                "needs API <requested>; this Living Fellows provides <current>",
            },
        },
        ["API.supports"] = {
            added = "1.0", arguments = { "requested:string" }, returns = { "supported:boolean" },
        },
        ["API.addons"] = {
            added = "1.0", arguments = {}, returns = { "addons:AddonSummary[]" },
        },
        ["lf.isActive"] = {
            added = "1.0", arguments = {}, returns = { "active:boolean" },
        },
    },
    records = {
        AddonDefinition = {
            added = "1.0",
            fields = {
                id = "string, 3–48 bytes using lowercase letters, digits, dots or dashes",
                name = "string, 1–96 bytes",
                version = "string, 1–32 bytes",
                api = "required API major.minor version string",
            },
        },
        AddonHandle = {
            added = "1.0", fields = { isActive = "function" },
        },
        AddonSummary = {
            added = "1.0", fields = { id = "string", name = "string", version = "string" },
        },
    },
    topics = {},
    events = {},
    snapshot = {},
    deprecated = {},
}

LivingFellows.ApiDescriptor = Descriptor
return Descriptor
