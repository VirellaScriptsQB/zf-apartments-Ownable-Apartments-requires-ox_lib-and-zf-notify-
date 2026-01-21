Config = {}

Config.Debug = false

-- purchase settings
-- Valid: 'cash' | 'bank' | 'crypto'
Config.PayAccount = 'bank'

-- ✅ Auto enter the apartment immediately after a successful purchase
Config.AutoEnterOnPurchase = true

-- ------------------------------------------------------------
-- Instance / routing bucket behavior
-- ------------------------------------------------------------
-- If true: apartments are treated as "templates".
-- Each player gets their OWN private instance when entering (no seeing others).
-- This also enables "same apartment can be purchased by multiple people"
-- because ownership is per-player-per-template, not a single global owner.
Config.Instances = {
    enabled = true,

    -- Bucket strategy:
    -- 'per_player' = always private to the player (recommended)
    -- 'per_apt_type' = shared by everyone who enters the same template (NOT private)
    bucketMode = 'per_player',

    -- Bucket number base (just to keep away from other scripts)
    bucketBase = 700000,

    -- If true, invitees will be put into the inviter's bucket so they can visit.
    allowInvites = true,
}

-- ------------------------------------------------------------
-- Management (sell / invite / access)
-- ------------------------------------------------------------
Config.Management = {
    enabled = true,

    -- Selling
    allowSell = true,
    -- Sell price handling:
    -- 'percent' = refundPercent of original price
    -- 'fixed'   = refundFixed amount
    refundMode = 'percent',
    refundPercent = 70,  -- 70% of purchase price
    refundFixed = 0,     -- used if refundMode = 'fixed'

    -- Invites / guests
    allowInvite = true,
    inviteDistance = 3.0,        -- must be near entrance or inside to invite
    inviteDurationSeconds = 120, -- how long an invite stays valid
    maxGuestsInside = 3,         -- guests allowed at the same time

    -- Optional: allow giving permanent access keys (requires code support)
    allowPermanentAccess = false,
}

-- stash defaults (used if apartment doesn't override)
Config.Stash = {
    slots = 50,
    weight = 200000, -- 200kg
    label = 'Apartment Stash',
}

-- blip settings
Config.Blips = {
    sprite = 40,          -- house
    scale = 0.7,
    colorForSale = 3,     -- light blue
    colorOwned = 2,       -- green
}

-- ------------------------------------------------------------
-- bob74_ipl support
-- ------------------------------------------------------------
-- Default interior preset used by apartments unless they override.
Config.DefaultInteriorPreset = 'high_end'

-- Interior presets (pick one as default, or set per apartment via interior.preset)
Config.InteriorPresets = {
    high_end = {
        label = 'High End Apartment',
        ipls = {
            'apa_v_mp_h_01_a',
        },

        -- Default points inside the interior (can be overridden per apartment)
        spawn = vec4(-786.30, 315.20, 217.64, 0.0),
        exit  = vec3(-786.30, 315.20, 217.64),
        stash = vec3(-795.0185, 326.3837, 217.0382),

        -- Optional: add a "management" marker inside (for sell/invite menu)
        manage = vector3(-796.7131, 328.3535, 217.0382),
    },
}

-- ------------------------------------------------------------
-- Apartments (TEMPLATES)
-- ------------------------------------------------------------
-- With Config.Instances.enabled = true:
--  - These are templates you can reuse forever (everyone can buy the same template)
--  - People will not see each other unless invited (invite puts them in same bucket)
Config.Apartments = {
    {
        id = 1,
        label = 'Alta Street Apartment',
        price = 2500,
        entrance = vec4(-268.8283, -962.3221, 31.2231, 91.6310),

        interior = {
            preset = 'high_end',
            spawn = vec4(-787.2855, 315.6429, 217.6383, 267.2780),
            exit  = vec3(-787.1547, 315.6618, 217.6383),
            stash = vec3(-788.9717, 320.6083, 217.0382),

            -- Optional: management marker inside THIS apartment template
            manage = vec3(-790.70, 318.40, 217.64),
        },
    },

    {
        id = 2,
        label = 'Integrity Way Apartment',
        price = 3500,
        entrance = vec4(269.45, -640.86, 42.02, 70.0),

        interior = {
            preset = 'high_end',
            spawn = vec4(-786.30, 315.20, 217.64, 90.0),
            exit  = vec3(-786.30, 315.20, 217.64),
            stash = vec3(-795.20, 326.40, 217.64),
            manage = vec3(-790.70, 318.40, 217.64),
        },
    },

    {
        id = 3,
        label = 'Del Perro Apartment',
        price = 4500,
        entrance = vec4(-1447.35, -537.84, 34.74, 35.0),

        interior = {
            preset = 'high_end',
            spawn = vec4(-786.30, 315.20, 217.64, 0.0),
            exit  = vec3(-786.30, 315.20, 217.64),
            stash = vec3(-795.20, 326.40, 217.64),
            manage = vec3(-790.70, 318.40, 217.64),
        },
    },
}
