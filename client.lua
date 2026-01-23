---@diagnostic disable: undefined-global
local ox_target = exports.ox_target
local ox_inventory = exports.ox_inventory

local entranceZones = {}
local interiorZones = {}
local blips = {}
local currentApartmentId = nil
local currentInterior = nil -- resolved interior data cached while inside

-- If we buy and AutoEnterOnPurchase is enabled, we'll enter after the server refresh shows we own it.
local pendingAutoEnterId = nil
local pendingAutoEnterUntil = 0

-- zf-notify wrapper (safe + fallback)
local function notify(msg, nType)
    nType = nType or 'info'

    if GetResourceState('zf-notify') == 'started' then
        local ok = pcall(function()
            exports['zf-notify']:Notify(msg, nType)
        end)
        if ok then return end
    end

    TriggerEvent('chat:addMessage', { args = { '^2Apartments', msg } })
end

RegisterNetEvent('zf-apartments:notify', function(msg, nType)
    notify(msg, nType)
end)

local function hasOxLib()
    return type(lib) == 'table'
        and type(lib.registerContext) == 'function'
        and type(lib.showContext) == 'function'
        and type(lib.inputDialog) == 'function'
end

local function clearBlips()
    for i = 1, #blips do
        if DoesBlipExist(blips[i]) then
            RemoveBlip(blips[i])
        end
    end
    blips = {}
end

local function clearZones(list)
    for i = 1, #list do
        exports.ox_target:removeZone(list[i])
    end
    for i = #list, 1, -1 do
        list[i] = nil
    end
end

local function createBlip(apt)
    local b = AddBlipForCoord(apt.entrance.x, apt.entrance.y, apt.entrance.z)
    SetBlipSprite(b, Config.Blips.sprite)
    SetBlipScale(b, Config.Blips.scale)
    SetBlipColour(b, apt.ownedByMe and Config.Blips.colorOwned or Config.Blips.colorForSale)
    SetBlipAsShortRange(b, true)

    BeginTextCommandSetBlipName('STRING')
    AddTextComponentString(apt.ownedByMe and (apt.label .. ' (Owned)') or apt.label)
    EndTextCommandSetBlipName(b)

    blips[#blips + 1] = b
end

-- ------------------------------------------------------------
-- bob74_ipl / IPL loading helpers
-- ------------------------------------------------------------
local function asIplList(v)
    if not v then return {} end
    if type(v) == 'string' then return { v } end
    if type(v) == 'table' then return v end
    return {}
end

local function tryBob74Load(ipl)
    if GetResourceState('bob74_ipl') ~= 'started' then return false end

    local ok = pcall(function()
        if exports['bob74_ipl'] and exports['bob74_ipl'].LoadIpl then
            exports['bob74_ipl']:LoadIpl(ipl)
            return
        end
        if exports['bob74_ipl'] and exports['bob74_ipl'].EnableIpl then
            exports['bob74_ipl']:EnableIpl(ipl, true)
            return
        end
        error('no export')
    end)

    return ok
end

local function ensureIplsLoaded(ipls)
    ipls = asIplList(ipls)
    if #ipls == 0 then return end

    for i = 1, #ipls do
        local ipl = ipls[i]
        if type(ipl) == 'string' and ipl ~= '' then
            if not tryBob74Load(ipl) then
                RequestIpl(ipl)
            end
        end
    end

    Wait(0)
end

local function resolveInterior(interior)
    interior = interior or {}

    local presetName = interior.preset or Config.DefaultInteriorPreset
    local preset = (Config.InteriorPresets and presetName and Config.InteriorPresets[presetName]) or nil

    return {
        spawn  = interior.spawn  or (preset and preset.spawn)  or nil,
        exit   = interior.exit   or (preset and preset.exit)   or nil,
        stash  = interior.stash  or (preset and preset.stash)  or nil,
        ipls   = interior.ipls   or (preset and preset.ipls)   or nil,
        preset = presetName,
    }
end

-- ------------------------------------------------------------
-- Nearby players (for invite)
-- ------------------------------------------------------------
local function getNearbyPlayers(maxDistance)
    maxDistance = maxDistance or 3.0
    local myPed = cache.ped
    local myCoords = GetEntityCoords(myPed)

    local players = {}
    for _, player in ipairs(GetActivePlayers()) do
        local ped = GetPlayerPed(player)
        if ped ~= myPed then
            local dist = #(GetEntityCoords(ped) - myCoords)
            if dist <= maxDistance then
                local sid = GetPlayerServerId(player)
                players[#players + 1] = {
                    playerId = sid,
                    name = (GetPlayerName(player) or ('ID %d'):format(sid)),
                    dist = dist
                }
            end
        end
    end

    table.sort(players, function(a, b) return a.dist < b.dist end)
    return players
end

-- ------------------------------------------------------------
-- Invite flow
-- ------------------------------------------------------------
local function showInvitePicker(apartmentId)
    if not (Config.Management and Config.Management.allowInvite) then
        notify('Invites are disabled.', 'error')
        return
    end
    if not apartmentId then return end

    local maxDist = (Config.Management and Config.Management.inviteDistance) or 3.0
    local nearby = getNearbyPlayers(maxDist)

    if not hasOxLib() then
        if #nearby == 0 then
            notify('No players nearby to invite.', 'error')
            return
        end
        TriggerServerEvent('zf-apartments:invite', apartmentId, nearby[1].playerId)
        notify(('Invited %s'):format(nearby[1].name), 'success')
        return
    end

    local options = {}

    if #nearby > 0 then
        for i = 1, #nearby do
            local p = nearby[i]
            options[#options + 1] = {
                title = p.name,
                description = ('ID %d • %.1fm away'):format(p.playerId, p.dist),
                icon = 'user-plus',
                onSelect = function()
                    TriggerServerEvent('zf-apartments:invite', apartmentId, p.playerId)
                end
            }
        end
    else
        options[#options + 1] = {
            title = 'No nearby players',
            description = ('Stand within %.1fm of someone to invite them.'):format(maxDist),
            icon = 'circle-info',
            disabled = true
        }
    end

    options[#options + 1] = {
        title = 'Invite by Server ID',
        description = 'Type an ID manually (useful if name list is empty)',
        icon = 'keyboard',
        onSelect = function()
            local input = lib.inputDialog('Invite by Server ID', {
                { type = 'number', label = 'Server ID', description = 'Enter the player server id', required = true, min = 1 }
            })

            if not input or not input[1] then return end
            local targetId = tonumber(input[1])
            if not targetId then return end

            TriggerServerEvent('zf-apartments:invite', apartmentId, targetId)
        end
    }

    lib.registerContext({
        id = 'zf_apartments_invite_picker',
        title = 'Invite Player',
        options = options
    })
    lib.showContext('zf_apartments_invite_picker')
end

-- ------------------------------------------------------------
-- Management menu
-- ------------------------------------------------------------
local function openManagementMenu(apartmentId)
    if not (Config.Management and Config.Management.enabled) then
        notify('Management is disabled.', 'error')
        return
    end

    apartmentId = apartmentId or currentApartmentId
    if not apartmentId then
        notify('No apartment selected.', 'error')
        return
    end

    if not hasOxLib() then
        notify('ox_lib not available.', 'error')
        return
    end

    local opts = {}

    if Config.Management.allowInvite then
        opts[#opts + 1] = {
            title = 'Invite Player',
            description = 'Invite someone nearby into your instance',
            icon = 'user-plus',
            onSelect = function()
                showInvitePicker(apartmentId)
            end
        }
    end

    if Config.Management.allowSell then
        opts[#opts + 1] = {
            title = 'Sell Apartment',
            description = 'Sell this apartment back',
            icon = 'hand-holding-dollar',
            onSelect = function()
                TriggerServerEvent('zf-apartments:sell', apartmentId)
            end
        }
    end

    lib.registerContext({
        id = 'zf_apartments_manage',
        title = 'Apartment Management',
        options = opts
    })
    lib.showContext('zf_apartments_manage')
end

-- ------------------------------------------------------------
-- Targets
-- ------------------------------------------------------------
local function buildEntranceTargets(apartments)
    clearZones(entranceZones)

    for i = 1, #apartments do
        local apt = apartments[i]
        local price = tonumber(apt.price) or 0

        local options = {}

        options[#options + 1] = {
            label = apt.ownedByMe and 'Enter Apartment' or ('Buy Apartment ($%d)'):format(price),
            icon = 'fa-solid fa-house',
            distance = 2.0,
            onSelect = function()
                if apt.ownedByMe then
                    TriggerServerEvent('zf-apartments:enter', apt.id)
                    return
                end

                if Config.AutoEnterOnPurchase then
                    pendingAutoEnterId = apt.id
                    pendingAutoEnterUntil = GetGameTimer() + 15000
                end

                TriggerServerEvent('zf-apartments:buy', apt.id)
            end
        }

        if Config.Management and Config.Management.enabled and apt.ownedByMe then
            options[#options + 1] = {
                label = 'Manage Apartment',
                icon = 'fa-solid fa-gear',
                distance = 2.0,
                onSelect = function()
                    openManagementMenu(apt.id)
                end
            }
        end

        local zone = ox_target:addBoxZone({
            coords = vec3(apt.entrance.x, apt.entrance.y, apt.entrance.z),
            size = vec3(1.2, 1.2, 2.0),
            rotation = apt.entrance.w,
            debug = Config.Debug,
            options = options
        })

        entranceZones[#entranceZones + 1] = zone
    end
end

RegisterNetEvent('zf-apartments:setData', function(apartments)
    if type(apartments) ~= 'table' then
        notify('Failed to load apartments data.', 'error')
        return
    end

    clearBlips()
    for i = 1, #apartments do
        createBlip(apartments[i])
    end

    buildEntranceTargets(apartments)

    if pendingAutoEnterId and GetGameTimer() <= pendingAutoEnterUntil then
        for i = 1, #apartments do
            local apt = apartments[i]
            if apt.id == pendingAutoEnterId and apt.ownedByMe then
                local id = pendingAutoEnterId
                pendingAutoEnterId = nil
                pendingAutoEnterUntil = 0
                TriggerServerEvent('zf-apartments:enter', id)
                break
            end
        end
    elseif pendingAutoEnterId and GetGameTimer() > pendingAutoEnterUntil then
        pendingAutoEnterId = nil
        pendingAutoEnterUntil = 0
    end
end)

local function requestData()
    TriggerServerEvent('zf-apartments:requestData')
end

RegisterNetEvent('zf-apartments:refresh', function()
    requestData()
end)

-- ------------------------------------------------------------
-- Enter / Leave
-- ------------------------------------------------------------
RegisterNetEvent('zf-apartments:entered', function(apartmentId, interior, _bucket)
    currentApartmentId = apartmentId
    currentInterior = resolveInterior(interior)

    if not currentInterior.spawn or not currentInterior.exit or not currentInterior.stash then
        notify('Apartment interior is not configured correctly.', 'error')
        return
    end

    ensureIplsLoaded(currentInterior.ipls)

    DoScreenFadeOut(250)
    while not IsScreenFadedOut() do Wait(0) end

    SetEntityCoords(cache.ped, currentInterior.spawn.x, currentInterior.spawn.y, currentInterior.spawn.z, false, false, false, true)
    SetEntityHeading(cache.ped, currentInterior.spawn.w or 0.0)

    Wait(200)
    DoScreenFadeIn(250)

    clearZones(interiorZones)

    interiorZones[#interiorZones + 1] = ox_target:addBoxZone({
        coords = currentInterior.exit,
        size = vec3(1.4, 1.4, 2.0),
        rotation = 0.0,
        debug = Config.Debug,
        options = {
            {
                label = 'Exit Apartment',
                icon = 'fa-solid fa-door-open',
                distance = 2.0,
                onSelect = function()
                    TriggerServerEvent('zf-apartments:leave', currentApartmentId)
                end
            }
        }
    })

    if Config.Management and Config.Management.enabled then
        interiorZones[#interiorZones + 1] = ox_target:addBoxZone({
            coords = currentInterior.exit,
            size = vec3(1.4, 1.4, 2.0),
            rotation = 0.0,
            debug = Config.Debug,
            options = {
                {
                    label = 'Apartment Management',
                    icon = 'fa-solid fa-gear',
                    distance = 2.0,
                    onSelect = function()
                        openManagementMenu(currentApartmentId)
                    end
                }
            }
        })
    end

    interiorZones[#interiorZones + 1] = ox_target:addBoxZone({
        coords = currentInterior.stash,
        size = vec3(1.4, 1.4, 2.0),
        rotation = 0.0,
        debug = Config.Debug,
        options = {
            {
                label = 'Open Stash',
                icon = 'fa-solid fa-box',
                distance = 2.0,
                onSelect = function()
                    TriggerServerEvent('zf-apartments:openStash', currentApartmentId)
                end
            }
        }
    })
end)

RegisterNetEvent('zf-apartments:left', function(_apartmentId, entrance)
    currentApartmentId = nil
    currentInterior = nil
    clearZones(interiorZones)

    DoScreenFadeOut(250)
    while not IsScreenFadedOut() do Wait(0) end

    SetEntityCoords(cache.ped, entrance.x, entrance.y, entrance.z, false, false, false, true)
    SetEntityHeading(cache.ped, entrance.w or 0.0)

    Wait(200)
    DoScreenFadeIn(250)
end)

RegisterNetEvent('zf-apartments:openStash', function(stashId, owner)
    ox_inventory:openInventory('stash', { id = stashId, owner = owner })
end)

-- initial request
CreateThread(function()
    Wait(1500)
    requestData()
end)

-- EXTRA SAFETY: if client resource restarts, re-request
AddEventHandler('onClientResourceStart', function(res)
    if res ~= GetCurrentResourceName() then return end
    CreateThread(function()
        Wait(1500)
        requestData()
    end)
end)

-- EXTRA SAFETY: after spawn
AddEventHandler('playerSpawned', function()
    CreateThread(function()
        Wait(1500)
        requestData()
    end)
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    clearZones(entranceZones)
    clearZones(interiorZones)
    clearBlips()
end)
