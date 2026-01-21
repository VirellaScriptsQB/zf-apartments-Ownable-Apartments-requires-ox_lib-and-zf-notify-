zf-apartments (qbx_core + ox_target + ox_inventory + ox_lib + oxmysql + bob74_ipl)
================================================================================

What this resource does
-----------------------
- Lets players buy apartment "templates" (Alta / Integrity / Del Perro, etc).
- Each player can buy the same apartment template (no global single-owner).
- Entering an apartment puts you into a PRIVATE instance (routing bucket) so you
  do not see other owners inside the same template.
- Owners can:
  - Invite nearby players into THEIR instance (guests share owner bucket)
  - Sell the apartment back for a refund (configurable)
- Uses ox_target for interaction, ox_lib context menus + input dialogs for UI
  (invite list / invite by server ID).
- Uses ox_inventory stash per (citizenid + apartment_id).
- Uses bob74_ipl (or native RequestIpl fallback) to load interiors.

Requirements
------------
- oxmysql
- qbx_core
- ox_target
- ox_inventory
- ox_lib
- bob74_ipl

Install
-------
1) Put the resource in your server resources folder:
   resources/[housing]/zf-apartments

2) Ensure dependencies start BEFORE zf-apartments in server.cfg:
   ensure oxmysql
   ensure ox_lib
   ensure ox_inventory
   ensure ox_target
   ensure qbx_core
   ensure bob74_ipl
   ensure zf-apartments

3) Import / update database (see "Database" section below).

4) Configure apartments and interiors in config.lua:
   - entrance coords
   - interior preset / spawn / exit / stash
   - prices
   - management settings

Database
--------
This script needs ownership PER PLAYER PER TEMPLATE:
- citizenid + apartment_id must be unique
- apartment_id must NOT be globally unique

If you are installing fresh, run this:

CREATE TABLE IF NOT EXISTS `zf_apartments` (
  `id` INT NOT NULL AUTO_INCREMENT,
  `citizenid` VARCHAR(50) NOT NULL,
  `license` VARCHAR(80) NOT NULL,
  `apartment_id` INT NOT NULL,
  `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uniq_owner_apt` (`citizenid`, `apartment_id`),
  KEY `idx_apt` (`apartment_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

If you ALREADY have zf_apartments from the old version (single-owner per apt),
you must migrate it.

Migration (from old table)
--------------------------
Old version stored "one owner per apartment_id". New version stores
"one row per owner + apartment_id".

A) If your old table already has columns:
   citizenid, license, apartment_id
   you can usually just add the new UNIQUE key (citizenid, apartment_id)
   and ensure there is NOT a UNIQUE key on apartment_id.

1) Remove any unique constraint on apartment_id (examples):
   SHOW INDEX FROM zf_apartments;

   If you see a UNIQUE index on apartment_id, drop it:
   ALTER TABLE zf_apartments DROP INDEX `apartment_id`;
   -- (index name may differ; use the name shown in SHOW INDEX)

2) Add the new UNIQUE key:
   ALTER TABLE zf_apartments
     ADD UNIQUE KEY `uniq_owner_apt` (`citizenid`, `apartment_id`);

3) Ensure there is a primary key id. If not, add it:
   ALTER TABLE zf_apartments
     ADD COLUMN `id` INT NOT NULL AUTO_INCREMENT PRIMARY KEY FIRST;

4) Optional indexes:
   ALTER TABLE zf_apartments
     ADD KEY `idx_apt` (`apartment_id`);

If you want to keep your table exactly as-is (no id column), it will still work
in most oxmysql setups, but having an id primary key is recommended.

How ownership works now
-----------------------
- A player can own apartmentId 1, 2, 3 simultaneously.
- Another player can also own apartmentId 1, 2, 3.
- When the player enters:
  - they are placed into a bucket derived from their server id (private)
  - guests are moved into the owner's bucket so they can visit

Stashes
-------
Stash IDs are generated like:
  apt_<citizenid>_<apartmentId>

Example:
  apt_ABC123_1

Only the OWNER can open the stash (default behavior).

Management (Sell / Invite)
--------------------------
Management is available:
- At the entrance (if you own that apartment)
- Inside the apartment on the EXIT coords (Apartment Management)

Invite:
- Uses ox_lib context menu to show nearby players + distance
- Includes "Invite by Server ID" via ox_lib input dialog
- Server stores an invite for a limited time (Config.Management.inviteDurationSeconds)
- Optional behavior: server can auto-teleport the invited player in immediately
  (enabled in the provided server.lua via _forceGuestEnter helper)

Sell:
- Removes ownership row from DB
- Refunds configured amount:
  - percent of original price OR fixed amount

Config options you should review
--------------------------------
Config.Instances
- enabled = true
- bucketMode = 'per_player' (recommended for private instances)
- bucketBase = 700000
- allowInvites = true

Config.Management
- enabled = true
- allowSell = true
- refundMode = 'percent' or 'fixed'
- refundPercent = 70
- allowInvite = true
- inviteDistance = 3.0
- inviteDurationSeconds = 120
- maxGuestsInside = 3

Interior loading (bob74_ipl)
----------------------------
- config.lua defines Config.DefaultInteriorPreset and Config.InteriorPresets
- client loads required IPLs before teleport
- if bob74_ipl is not running, the client falls back to RequestIpl()

Troubleshooting
---------------
1) "No management option showing"
- Ensure Config.Management.enabled = true
- Ensure you OWN the apartment (management at entrance is owner-only)
- Inside, management is placed on EXIT coords; make sure your exit coords are correct

2) "Invite menu doesn't show"
- Ensure ox_lib is started BEFORE zf-apartments
- Ensure fxmanifest includes:
    shared_scripts { '@ox_lib/init.lua', 'config.lua' }

3) "Players see each other inside"
- Ensure Config.Instances.enabled = true and bucketMode = 'per_player'
- Ensure server.lua is the updated version using per-player buckets

4) "Buying fails / refunds"
- Ensure oxmysql is started before zf-apartments
- Ensure database table exists and has UNIQUE(citizenid, apartment_id)

Events used (server-side)
-------------------------
Client -> Server:
- zf-apartments:requestData
- zf-apartments:buy
- zf-apartments:enter
- zf-apartments:leave
- zf-apartments:openStash
- zf-apartments:invite
- zf-apartments:sell

Server -> Client:
- zf-apartments:setData
- zf-apartments:refresh
- zf-apartments:entered
- zf-apartments:left
- zf-apartments:openStash
- zf-apartments:notify

------------------------------------------------
PLEASE REMEMBER TO PUT THIS DATABASE IN!!!
--------------------------------------------------
-- zf-apartments updated database
-- Fresh install
CREATE TABLE IF NOT EXISTS `zf_apartments` (
  `id` INT NOT NULL AUTO_INCREMENT,
  `citizenid` VARCHAR(50) NOT NULL,
  `license` VARCHAR(80) NOT NULL,
  `apartment_id` INT NOT NULL,
  `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uniq_owner_apt` (`citizenid`, `apartment_id`),
  KEY `idx_apt` (`apartment_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- If upgrading from older versions:
-- 1) Drop UNIQUE index on apartment_id if you have it (index name may differ)
-- SHOW INDEX FROM zf_apartments;
-- ALTER TABLE zf_apartments DROP INDEX `apartment_id`;

-- 2) Ensure there is an id primary key (if missing)
-- ALTER TABLE zf_apartments
--   ADD COLUMN `id` INT NOT NULL AUTO_INCREMENT PRIMARY KEY FIRST;

-- 3) Add per-owner unique key
-- ALTER TABLE zf_apartments
--   ADD UNIQUE KEY `uniq_owner_apt` (`citizenid`, `apartment_id`);

-- 4) Optional: add index for faster lookups
-- ALTER TABLE zf_apartments
--   ADD KEY `idx_apt` (`apartment_id`);
