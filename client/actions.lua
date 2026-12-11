local isSpectating = false
local savedSpectateCoords = nil
local isFrozen = false

-- ============================================================================
-- HELPERS DE ACCIONES EN CLIENTE
-- ============================================================================

local function teleportEntitySafe(x, y, z, heading)
    local ped = PlayerPedId()
    local entity = IsPedInAnyVehicle(ped, false) and GetVehiclePedIsIn(ped, false) or ped

    RequestCollisionAtCoord(x, y, z)
    SetEntityCoordsNoOffset(entity, x + 0.0, y + 0.0, z + 0.0, false, false, false)

    local timeout = 0
    while not HasCollisionLoadedAroundEntity(entity) and timeout < 25 do
        Wait(20)
        timeout = timeout + 1
    end

    if heading then
        SetEntityHeading(entity, heading + 0.0)
    end
end

local function stopSpectating()
    if not isSpectating then return end
    isSpectating = false

    local ped = PlayerPedId()
    NetworkSetInSpectatorMode(false, ped)
    SetEntityVisible(ped, true, false)
    SetEntityInvincible(ped, false)
    FreezeEntityPosition(ped, false)

    if savedSpectateCoords then
        teleportEntitySafe(savedSpectateCoords.x, savedSpectateCoords.y, savedSpectateCoords.z, savedSpectateCoords.heading)
        savedSpectateCoords = nil
    end
end

local function startSpectating(targetServerId, targetCoords)
    local ped = PlayerPedId()
    if not isSpectating then
        local cur = GetEntityCoords(ped)
        savedSpectateCoords = {
            x = cur.x,
            y = cur.y,
            z = cur.z,
            heading = GetEntityHeading(ped)
        }
    end

    isSpectating = true
    SetEntityVisible(ped, false, false)
    SetEntityInvincible(ped, true)
    FreezeEntityPosition(ped, true)

    if targetCoords then
        SetEntityCoordsNoOffset(ped, targetCoords.x + 0.0, targetCoords.y + 0.0, targetCoords.z - 5.0, false, false, false)
    end

    CreateThread(function()
        local attempts = 0
        local targetPed = 0
        while isSpectating and attempts < 40 do
            local playerIdx = GetPlayerFromServerId(targetServerId)
            if playerIdx ~= -1 then
                targetPed = GetPlayerPed(playerIdx)
                if targetPed and targetPed ~= 0 and DoesEntityExist(targetPed) then
                    break
                end
            end
            attempts = attempts + 1
            Wait(50)
        end

        if not isSpectating or not targetPed or targetPed == 0 then
            stopSpectating()
            lib.notify({
                title = 'Espectador',
                description = 'No se pudo localizar al jugador para spectear.',
                type = 'error'
            })
            return
        end

        NetworkSetInSpectatorMode(true, targetPed)
        lib.notify({
            title = 'Espectador',
            description = 'Pulsa BACKSPACE o vuelve a pulsar SPECTEAR para salir.',
            type = 'inform'
        })

        while isSpectating do
            Wait(0)
            -- BACKSPACE (177) para salir rápido del modo espectador
            if IsControlJustPressed(0, 177) then
                stopSpectating()
                break
            end
        end
    end)
end

local function teleportToWaypoint()
    local blip = GetFirstBlipInfoId(8) -- 8 = Waypoint blip
    if not DoesBlipExist(blip) then
        lib.notify({
            title = 'Soporte',
            description = 'No tienes ningún marcador activo en el mapa.',
            type = 'warning'
        })
        return
    end

    local coords = GetBlipInfoIdCoord(blip)
    local foundGround = false
    local groundZ = coords.z

    for height = 1.0, 950.0, 25.0 do
        local ped = PlayerPedId()
        SetEntityCoordsNoOffset(ped, coords.x, coords.y, height, false, false, false)
        Wait(25)
        local ok, z = GetGroundZFor_3dCoord(coords.x, coords.y, height, false)
        if ok then
            foundGround = true
            groundZ = z + 1.0
            break
        end
    end

    teleportEntitySafe(coords.x, coords.y, foundGround and groundZ or (coords.z + 1.0))
    lib.notify({
        title = 'Soporte',
        description = 'Teletransportado al marcador.',
        type = 'success'
    })
end

-- ============================================================================
-- RECEPTOR DE ACCIONES DESDE EL SERVIDOR
-- ============================================================================

local function teleportToGarajeCentral()
    local coords = Config.GarajeCentral or vector4(216.29, -808.96, 30.73, 250.0)
    local ped = PlayerPedId()
    local entity = ped
    if IsPedInAnyVehicle(ped, false) then
        local veh = GetVehiclePedIsIn(ped, false)
        if GetPedInVehicleSeat(veh, -1) == ped then
            entity = veh
        end
    end
    SetEntityCoords(entity, coords.x, coords.y, coords.z, false, false, false, true)
    if coords.w then
        SetEntityHeading(entity, coords.w)
    end
end

RegisterNetEvent('reports:clientAction', function(data)
    if type(data) ~= 'table' then return end
    local action = data.action

    if action == 'teleport' and type(data.coords) == 'table' then
        teleportEntitySafe(data.coords.x, data.coords.y, data.coords.z, data.coords.heading)
        return
    end

    if action == 'freeze' then
        local ped = PlayerPedId()
        local freeze = data.state == true
        isFrozen = freeze
        FreezeEntityPosition(ped, freeze)
        if IsPedInAnyVehicle(ped, false) then
            FreezeEntityPosition(GetVehiclePedIsIn(ped, false), freeze)
        end
        return
    end

    if action == 'heal' then
        local ped = PlayerPedId()
        SetEntityHealth(ped, GetEntityMaxHealth(ped))
        ClearPedBloodDamage(ped)
        ResetPlayerStamina(PlayerId())
        return
    end

    if action == 'revive' then
        local ped = PlayerPedId()
        if IsEntityDead(ped) or IsPedDeadOrDying(ped, true) then
            local coords = GetEntityCoords(ped)
            local heading = GetEntityHeading(ped)
            NetworkResurrectLocalPlayer(coords.x, coords.y, coords.z, heading, true, false)
            ClearPedTasksImmediately(ped)
        end
        SetEntityHealth(PlayerPedId(), GetEntityMaxHealth(PlayerPedId()))
        ClearPedBloodDamage(PlayerPedId())
        return
    end

    if action == 'spectate' then
        if data.state then
            startSpectating(data.targetId, data.coords)
        else
            stopSpectating()
        end
        return
    end

    if action == 'tpWaypoint' then
        CreateThread(teleportToWaypoint)
        return
    end

    if action == 'sendGC' then
        teleportToGarajeCentral()
        return
    end
end)

AddEventHandler('onResourceStop', function(resourceName)
    if resourceName ~= GetCurrentResourceName() then return end
    stopSpectating()
    if isFrozen then
        isFrozen = false
        local ped = PlayerPedId()
        FreezeEntityPosition(ped, false)
        if IsPedInAnyVehicle(ped, false) then
            FreezeEntityPosition(GetVehiclePedIsIn(ped, false), false)
        end
    end
end)
