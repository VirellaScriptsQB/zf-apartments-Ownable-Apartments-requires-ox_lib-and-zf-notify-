---@diagnostic disable: undefined-global
local ox_inventory = exports.ox_inventory

--[[

DB NOTE (IMPORTANT)
-------------------
To allow "everyone can buy the same apartment template", you MUST change your DB uniqueness.

Recommended schema:

CREATE TABLE IF NOT EXISTS `zf_apartments` (
  `id` INT NOT NULL AUTO_INCREMENT,
  `citizenid` VARCHAR(50) NOT NULL,
  `license`   VARCHAR(80) NOT NULL,
  `apartment_id` INT NOT NULL,
  `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uniq_owner_apt` (`citizenid`, `apartment_id`),
  KEY `idx_apt` (`apartment_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

If you already have the table:
- Remove any UNIQUE on apartment_id (if you made one)
- Add UNIQUE (citizenid, apartment_id)

]]

-- citizenid -> { [apartmentId] = { license = string } }
local ownedByCitizen = {}

-- session tracking for buckets / guests
-- src -> { apartmentId = number, bucket = number, ownerSrc = number (if guest) }
local sessionBySrc = {}

-- bucket -> { ownerSrc = number, apartmentId = number, guests = { [src]=true }, guestCount = number }
local bucketState = {}

-- targetSrc -> { ownerSrc = number, apartmentId = number, expiresAt = number }
local inviteByTarget = {}

local function dprint(...)
    if not Config or not Config.Debug then return end
    local out = {}
    for i = 1, select('#', ...) do out[#out + 1] = tostring(select(i, ...)) end
    print(('[zf-apartments] %s'):format(table.concat(out, ' ')))
end

local function notify(src, msg, nType)
    TriggerClientEvent('zf-apartments:notify', src, msg, nType or 'info')
end

local function ensureMySQL()
    if not MySQL or not MySQL.query or not MySQL.insert then
        print('[zf-apartments] ERROR: oxmysql not loaded. Ensure:')
        print("  - fxmanifest server_scripts includes: '@oxmysql/lib/MySQL.lua'")
        print("  - server.cfg has: ensure oxmysql (before zf-apartments)")
        return false
    end
    return true
end

local function getApartment(apartmentId)
    if not Config or not Config.Apartments then return nil end
    for i = 1, #Config.Apartments do
        local apt = Config.Apartments[i]
        if apt.id == apartmentId then return apt end
    end
    return nil
end

local function getPlayer(src)
    return exports.qbx_core:GetPlayer(src)
end

local function getIds(src)
    local Player = getPlayer(src)
    if not Player or not Player.PlayerData then return nil, nil end
    return Player.PlayerData.citizenid, Player.PlayerData.license
end

local function playerOwns(citizenid, apartmentId)
    if not citizenid or not apartmentId then return false end
    return ownedByCitizen[citizenid] and ownedByCitizen[citizenid][apartmentId] ~= nil or false
end

local function getOwnerLicense(citizenid, apartmentId)
    if not citizenid then return nil end
    local t = ownedByCitizen[citizenid]
    return t and t[apartmentId] and t[apartmentId].license or nil
end

local function loadOwnershipAll()
    if not ensureMySQL() then return end
    MySQL.query('SELECT citizenid, license, apartment_id FROM zf_apartments', {}, function(result)
        ownedByCitizen = {}
        if type(result) == 'table' then
            for i = 1, #result do
                local row = result[i]
                local cid = row.citizenid
                local aptId = tonumber(row.apartment_id)
                if cid and aptId then
                    ownedByCitizen[cid] = ownedByCitizen[cid] or {}
                    ownedByCitizen[cid][aptId] = { license = row.license }
                end
            end
        end
        dprint('Loaded ownership rows:', type(result) == 'table' and #result or 0)
    end)
end

AddEventHandler('onResourceStart', function(res)
    if res ~= GetCurrentResourceName() then return end
    loadOwnershipAll()
end)

-- ------------------------------------------------------------
-- Buckets / instances
-- ------------------------------------------------------------
local function instancesEnabled()
    return Config and Config.Instances and Config.Instances.enabled
end

local function getOwnerBucket(src, apartmentId)
    if instancesEnabled() and Config.Instances.bucketMode == 'per_player' then
        return (Config.Instances.bucketBase or 700000) + src
    end
    -- fallback / legacy-ish
    return apartmentId * 1000 + src
end

local function setBucket(src, bucket)
    exports.qbx_core:SetPlayerBucket(src, bucket)
end

local function cleanupSession(src)
    local sess = sessionBySrc[src]
    if not sess then return end

    -- remove from bucket state
    local b = sess.bucket
    local bState = b and bucketState[b] or nil
    if bState then
        if bState.ownerSrc == src then
            -- owner leaving: clear guest sessions (don't force teleport; client can handle if they trigger leave)
            bucketState[b] = nil
        else
            if bState.guests and bState.guests[src] then
                bState.guests[src] = nil
                bState.guestCount = math.max(0, (bState.guestCount or 0) - 1)
            end
        end
    end

    sessionBySrc[src] = nil
end

AddEventHandler('playerDropped', function()
    local src = source
    inviteByTarget[src] = nil
    cleanupSession(src)
end)

-- ------------------------------------------------------------
-- Client payload
-- ------------------------------------------------------------
local function buildClientData(src)
    local citizenid = select(1, getIds(src))
    local payload = {}

    for i = 1, #Config.Apartments do
        local apt = Config.Apartments[i]
        local ownedByMe = citizenid and playerOwns(citizenid, apt.id) or false

        payload[#payload + 1] = {
            id = apt.id,
            label = apt.label,
            price = apt.price,
            entrance = apt.entrance,

            -- In template mode "owned" should mean "owned by ME" for UI purposes.
            owned = ownedByMe,
            ownedByMe = ownedByMe,
        }
    end

    return payload
end

RegisterNetEvent('zf-apartments:requestData', function()
    local src = source
    TriggerClientEvent('zf-apartments:setData', src, buildClientData(src))
end)

-- ------------------------------------------------------------
-- Buy (per-player ownership)
-- ------------------------------------------------------------
RegisterNetEvent('zf-apartments:buy', function(apartmentId)
    local src = source
    apartmentId = tonumber(apartmentId)
    if not apartmentId then return end

    local apt = getApartment(apartmentId)
    if not apt then
        notify(src, 'Invalid apartment.', 'error')
        return
    end

    local Player = getPlayer(src)
    if not Player then
        notify(src, 'Player not found.', 'error')
        return
    end

    local citizenid, license = getIds(src)
    if not citizenid or not license then
        notify(src, 'Missing player identifiers.', 'error')
        return
    end

    if playerOwns(citizenid, apartmentId) then
        notify(src, 'You already own this apartment.', 'error')
        return
    end

    local price = tonumber(apt.price) or 0
    if price <= 0 then
        notify(src, 'Invalid apartment price.', 'error')
        return
    end

    local paid = Player.Functions.RemoveMoney(Config.PayAccount, price, 'apartment-purchase')
    dprint('BUY src=', src, 'apt=', apartmentId, 'paid=', paid)

    if not paid then
        notify(src, ('Not enough %s.'):format(Config.PayAccount), 'error')
        return
    end

    if not ensureMySQL() then
        Player.Functions.AddMoney(Config.PayAccount, price, 'apartment-refund')
        notify(src, 'Database not available. Refunded.', 'error')
        return
    end

    -- Unique key should be (citizenid, apartment_id)
    MySQL.insert('INSERT INTO zf_apartments (citizenid, license, apartment_id) VALUES (?, ?, ?)', {
        citizenid, license, apartmentId
    }, function(insertId)
        if not insertId or insertId == 0 then
            Player.Functions.AddMoney(Config.PayAccount, price, 'apartment-refund')
            notify(src, 'Purchase failed (DB). Refunded.', 'error')
            loadOwnershipAll()
            TriggerClientEvent('zf-apartments:refresh', src)
            return
        end

        ownedByCitizen[citizenid] = ownedByCitizen[citizenid] or {}
        ownedByCitizen[citizenid][apartmentId] = { license = license }

        notify(src, 'Apartment purchased!', 'success')
        TriggerClientEvent('zf-apartments:refresh', src)
    end)
end)

-- ------------------------------------------------------------
-- Enter (owner or invited guest)
-- ------------------------------------------------------------
local function canUseInvite(src, apartmentId)
    local inv = inviteByTarget[src]
    if not inv then return false end
    if inv.apartmentId ~= apartmentId then return false end
    if inv.expiresAt and os.time() > inv.expiresAt then
        inviteByTarget[src] = nil
        return false
    end
    if not inv.ownerSrc or GetPlayerPing(inv.ownerSrc) == 0 then
        -- owner offline
        inviteByTarget[src] = nil
        return false
    end
    return true
end

RegisterNetEvent('zf-apartments:enter', function(apartmentId)
    local src = source
    apartmentId = tonumber(apartmentId)
    if not apartmentId then return end

    local apt = getApartment(apartmentId)
    if not apt then return end

    local citizenid = select(1, getIds(src))
    local isOwner = citizenid and playerOwns(citizenid, apartmentId) or false

    -- invited guest path
    if not isOwner then
        if not canUseInvite(src, apartmentId) then
            notify(src, 'You do not own this apartment.', 'error')
            return
        end

        local inv = inviteByTarget[src]
        local ownerSrc = inv.ownerSrc
        local ownerBucket = getOwnerBucket(ownerSrc, apartmentId)

        -- enforce guest limit
        local maxGuests = (Config.Management and Config.Management.maxGuestsInside) or 3
        bucketState[ownerBucket] = bucketState[ownerBucket] or { ownerSrc = ownerSrc, apartmentId = apartmentId, guests = {}, guestCount = 0 }

        if bucketState[ownerBucket].guestCount >= maxGuests then
            notify(src, 'This apartment already has too many guests.', 'error')
            return
        end

        -- put guest into owner's bucket and spawn them in
        cleanupSession(src)

        setBucket(src, ownerBucket)
        sessionBySrc[src] = { apartmentId = apartmentId, bucket = ownerBucket, ownerSrc = ownerSrc }

        bucketState[ownerBucket].guests[src] = true
        bucketState[ownerBucket].guestCount = bucketState[ownerBucket].guestCount + 1

        TriggerClientEvent('zf-apartments:entered', src, apartmentId, apt.interior, ownerBucket)
        notify(src, 'You entered as a guest.', 'success')
        return
    end

    -- owner path (private instance)
    cleanupSession(src)

    local bucket = getOwnerBucket(src, apartmentId)
    setBucket(src, bucket)

    bucketState[bucket] = bucketState[bucket] or { ownerSrc = src, apartmentId = apartmentId, guests = {}, guestCount = 0 }
    bucketState[bucket].ownerSrc = src
    bucketState[bucket].apartmentId = apartmentId

    sessionBySrc[src] = { apartmentId = apartmentId, bucket = bucket, ownerSrc = src }

    TriggerClientEvent('zf-apartments:entered', src, apartmentId, apt.interior, bucket)
end)

-- ------------------------------------------------------------
-- Leave
-- ------------------------------------------------------------
RegisterNetEvent('zf-apartments:leave', function(apartmentId)
    local src = source
    apartmentId = tonumber(apartmentId)
    if not apartmentId then return end

    local apt = getApartment(apartmentId)
    if not apt then return end

    cleanupSession(src)
    setBucket(src, 0)
    TriggerClientEvent('zf-apartments:left', src, apartmentId, apt.entrance)
end)

-- ------------------------------------------------------------
-- Stash (owner-only by default)
-- ------------------------------------------------------------
RegisterNetEvent('zf-apartments:openStash', function(apartmentId)
    local src = source
    apartmentId = tonumber(apartmentId)
    if not apartmentId then return end

    local apt = getApartment(apartmentId)
    if not apt then return end

    local citizenid, _license = getIds(src)
    if not citizenid or not playerOwns(citizenid, apartmentId) then
        notify(src, 'Only the owner can use this stash.', 'error')
        return
    end

    local ownerLicense = getOwnerLicense(citizenid, apartmentId)
    if not ownerLicense then
        notify(src, 'Ownership not found.', 'error')
        return
    end

    local stashId = ('apt_%s_%d'):format(citizenid, apartmentId)
    local label = ('%s Stash'):format(apt.label)

    ox_inventory:RegisterStash(stashId, label, Config.Stash.slots, Config.Stash.weight, ownerLicense)
    TriggerClientEvent('zf-apartments:openStash', src, stashId, ownerLicense)
end)

-- ------------------------------------------------------------
-- Management: Invite
-- ------------------------------------------------------------
RegisterNetEvent('zf-apartments:invite', function(apartmentId, targetId)
    local src = source
    apartmentId = tonumber(apartmentId)
    targetId = tonumber(targetId)
    if not apartmentId or not targetId then return end

    if not (Config.Management and Config.Management.enabled and Config.Management.allowInvite) then
        notify(src, 'Invites are disabled.', 'error')
        return
    end

    if src == targetId then
        notify(src, 'You cannot invite yourself.', 'error')
        return
    end

    local apt = getApartment(apartmentId)
    if not apt then
        notify(src, 'Invalid apartment.', 'error')
        return
    end

    local citizenid = select(1, getIds(src))
    if not citizenid or not playerOwns(citizenid, apartmentId) then
        notify(src, 'You do not own this apartment.', 'error')
        return
    end

    if GetPlayerPing(targetId) == 0 then
        notify(src, 'Player not online.', 'error')
        return
    end

    -- guest limit check (based on owner bucket)
    local ownerBucket = getOwnerBucket(src, apartmentId)
    local maxGuests = (Config.Management and Config.Management.maxGuestsInside) or 3
    bucketState[ownerBucket] = bucketState[ownerBucket] or { ownerSrc = src, apartmentId = apartmentId, guests = {}, guestCount = 0 }

    if bucketState[ownerBucket].guestCount >= maxGuests then
        notify(src, 'You already have the maximum guests inside.', 'error')
        return
    end

    local duration = (Config.Management and Config.Management.inviteDurationSeconds) or 120
    inviteByTarget[targetId] = {
        ownerSrc = src,
        apartmentId = apartmentId,
        expiresAt = os.time() + duration
    }

    notify(src, 'Invite sent.', 'success')
    notify(targetId, ('You were invited to %s. Enter it to join (expires in %ds).'):format(apt.label, duration), 'info')

    -- OPTIONAL convenience: instantly bring them in (most servers want this).
    -- If you prefer "they must click enter", comment this out.
    TriggerEvent('zf-apartments:_forceGuestEnter', targetId, apartmentId)
end)

-- internal helper event to move guest in immediately
RegisterNetEvent('zf-apartments:_forceGuestEnter', function(targetId, apartmentId)
    -- This runs server-side only; not exposed to clients unless they know the name.
    -- We still guard it with invite validation below.
    local src = tonumber(targetId)
    apartmentId = tonumber(apartmentId)
    if not src or not apartmentId then return end
    if GetPlayerPing(src) == 0 then return end
    if not canUseInvite(src, apartmentId) then return end

    local apt = getApartment(apartmentId)
    if not apt then return end

    local inv = inviteByTarget[src]
    local ownerSrc = inv.ownerSrc
    local ownerBucket = getOwnerBucket(ownerSrc, apartmentId)

    local maxGuests = (Config.Management and Config.Management.maxGuestsInside) or 3
    bucketState[ownerBucket] = bucketState[ownerBucket] or { ownerSrc = ownerSrc, apartmentId = apartmentId, guests = {}, guestCount = 0 }
    if bucketState[ownerBucket].guestCount >= maxGuests then return end

    cleanupSession(src)

    setBucket(src, ownerBucket)
    sessionBySrc[src] = { apartmentId = apartmentId, bucket = ownerBucket, ownerSrc = ownerSrc }

    bucketState[ownerBucket].guests[src] = true
    bucketState[ownerBucket].guestCount = bucketState[ownerBucket].guestCount + 1

    TriggerClientEvent('zf-apartments:entered', src, apartmentId, apt.interior, ownerBucket)
end)

-- ------------------------------------------------------------
-- Management: Sell
-- ------------------------------------------------------------
RegisterNetEvent('zf-apartments:sell', function(apartmentId)
    local src = source
    apartmentId = tonumber(apartmentId)
    if not apartmentId then return end

    if not (Config.Management and Config.Management.enabled and Config.Management.allowSell) then
        notify(src, 'Selling is disabled.', 'error')
        return
    end

    local apt = getApartment(apartmentId)
    if not apt then
        notify(src, 'Invalid apartment.', 'error')
        return
    end

    local Player = getPlayer(src)
    if not Player then
        notify(src, 'Player not found.', 'error')
        return
    end

    local citizenid = select(1, getIds(src))
    if not citizenid or not playerOwns(citizenid, apartmentId) then
        notify(src, 'You do not own this apartment.', 'error')
        return
    end

    if not ensureMySQL() then
        notify(src, 'Database not available.', 'error')
        return
    end

    MySQL.update('DELETE FROM zf_apartments WHERE citizenid = ? AND apartment_id = ? LIMIT 1', {
        citizenid, apartmentId
    }, function(affected)
        if not affected or affected < 1 then
            notify(src, 'Sell failed (DB).', 'error')
            loadOwnershipAll()
            TriggerClientEvent('zf-apartments:refresh', src)
            return
        end

        -- update cache
        if ownedByCitizen[citizenid] then
            ownedByCitizen[citizenid][apartmentId] = nil
        end

        -- refund
        local price = tonumber(apt.price) or 0
        local refund = 0
        if Config.Management.refundMode == 'fixed' then
            refund = tonumber(Config.Management.refundFixed) or 0
        else
            local pct = tonumber(Config.Management.refundPercent) or 0
            refund = math.floor(price * (pct / 100))
        end

        if refund > 0 then
            Player.Functions.AddMoney(Config.PayAccount, refund, 'apartment-sell')
        end

        notify(src, ('Apartment sold. Refunded $%d'):format(refund), 'success')

        -- if inside, kick them out safely
        local sess = sessionBySrc[src]
        if sess and sess.apartmentId == apartmentId then
            cleanupSession(src)
            setBucket(src, 0)
            TriggerClientEvent('zf-apartments:left', src, apartmentId, apt.entrance)
        end

        TriggerClientEvent('zf-apartments:refresh', src)
    end)
end)
