ReportsSystem = ReportsSystem or {}

-- Estado en memoria para acciones administrativas y sobre jugadores
ReportsSystem.SavedPositions = ReportsSystem.SavedPositions or {}
ReportsSystem.FrozenPlayers = ReportsSystem.FrozenPlayers or {}
ReportsSystem.Spectating = ReportsSystem.Spectating or {}
ReportsSystem.VoiceCalls = ReportsSystem.VoiceCalls or {}

--- Ejecuta una acción de staff sobre un jugador o administrativa (validado 100% en servidor).
---@param src number
---@param data table { action: string, targetId?: number, reportId?: number }
---@param cb function(ok: boolean, msg: string, extra?: table)
function ReportsSystem.ExecuteAction(src, data, cb)
    if not ReportsSystem.IsStaff(src) then
        return cb(false, Config.Textos.sinPermisos)
    end

    data = type(data) == 'table' and data or {}
    local action = tostring(data.action or '')
    local reportId = tonumber(data.reportId)
    local staff = ReportsSystem.GetPlayerData(src)
    if not staff then
        return cb(false, Config.Textos.sinPermisos)
    end

    local function logAction(desc)
        if reportId then
            ReportsSystem.AddLog(reportId, 'mensaje', desc, staff.fivemName)
        end
    end

    local function auditAction(tId, tName, details)
        if ReportsSystem.RecordStaffActionAudit then
            local tPlayer = tId and ESX.GetPlayerFromId(tId) or nil
            local tIdentifier = tPlayer and tPlayer.getIdentifier() or nil
            ReportsSystem.RecordStaffActionAudit(staff, action, tIdentifier, tName, reportId, details)
        end
    end

    -- ========================================================================
    -- ACCIONES ADMINISTRATIVAS (NO REQUIEREN TARGET)
    -- ========================================================================
    if action == 'guardarPos' then
        local ped = GetPlayerPed(src)
        if not ped or ped == 0 then
            return cb(false, 'No se pudo obtener tu posición actual.')
        end
        local coords = GetEntityCoords(ped)
        local heading = GetEntityHeading(ped)
        ReportsSystem.SavedPositions[src] = {
            x = coords.x,
            y = coords.y,
            z = coords.z,
            heading = heading
        }
        auditAction(nil, nil, string.format('%.2f, %.2f, %.2f', coords.x, coords.y, coords.z))
        return cb(true, 'Posición guardada correctamente.')
    end

    if action == 'volverPos' then
        local saved = ReportsSystem.SavedPositions[src]
        if not saved then
            return cb(false, 'No tienes ninguna posición guardada.')
        end
        TriggerClientEvent('reports:clientAction', src, {
            action = 'teleport',
            coords = saved
        })
        auditAction(nil, nil, string.format('%.2f, %.2f, %.2f', saved.x, saved.y, saved.z))
        return cb(true, 'Volviendo a tu posición guardada.')
    end

    if action == 'tpMarcador' then
        TriggerClientEvent('reports:clientAction', src, {
            action = 'tpWaypoint'
        })
        auditAction(nil, nil, 'Teleport al marcador')
        return cb(true, 'Teletransportando al marcador...')
    end

    -- ========================================================================
    -- ACCIONES SOBRE JUGADOR (REQUIEREN TARGET ONLINE)
    -- ========================================================================
    local targetId = tonumber(data.targetId)
    if not targetId or not ESX.GetPlayerFromId(targetId) then
        return cb(false, Config.Textos.jugadorNoOnline)
    end

    local targetName = GetPlayerName(targetId) or ('ID ' .. tostring(targetId))

    if targetId ~= src then
        local actorRank = ReportsSystem.GetStaffRank(src)
        local targetRank = ReportsSystem.GetStaffRank(targetId)
        if actorRank and targetRank and (targetRank.nivel or 1) >= (actorRank.nivel or 1) then
            return cb(false, 'No podés usar esta acción sobre un staff de rango igual o superior.')
        end
    end

    if action == 'ir' then
        local targetPed = GetPlayerPed(targetId)
        if not targetPed or targetPed == 0 then
            return cb(false, Config.Textos.jugadorNoOnline)
        end
        local coords = GetEntityCoords(targetPed)
        TriggerClientEvent('reports:clientAction', src, {
            action = 'teleport',
            coords = { x = coords.x, y = coords.y, z = coords.z }
        })
        auditAction(targetId, targetName, 'Teleport hacia jugador')
        return cb(true, string.format('Teletransportado hacia %s.', targetName))
    end

    if action == 'traer' then
        local staffPed = GetPlayerPed(src)
        if not staffPed or staffPed == 0 then
            return cb(false, 'No se pudo obtener tu posición.')
        end
        local coords = GetEntityCoords(staffPed)
        TriggerClientEvent('reports:clientAction', targetId, {
            action = 'teleport',
            coords = { x = coords.x, y = coords.y, z = coords.z }
        })
        ReportsSystem.NotifyPlayer(targetId, string.format('Un miembro del staff (%s) te trajo hacia su posición.', staff.fivemName), 'inform')
        logAction(string.format('%s trajo a %s (ID %d).', staff.fivemName, targetName, targetId))
        auditAction(targetId, targetName, 'Traer jugador')
        return cb(true, string.format('Trajiste a %s hacia tu posición.', targetName))
    end

    if action == 'congelar' then
        local newState = not (ReportsSystem.FrozenPlayers[targetId] == true)
        ReportsSystem.FrozenPlayers[targetId] = newState
        TriggerClientEvent('reports:clientAction', targetId, {
            action = 'freeze',
            state = newState
        })
        ReportsSystem.NotifyPlayer(
            targetId,
            newState and 'Fuiste congelado por un miembro del staff.' or 'Fuiste descongelado por un miembro del staff.',
            newState and 'warning' or 'success'
        )
        logAction(string.format('%s %s a %s (ID %d).', staff.fivemName, newState and 'congeló' or 'descongeló', targetName, targetId))
        auditAction(targetId, targetName, newState and 'Congelar' or 'Descongelar')
        return cb(true, newState and string.format('%s congelado.', targetName) or string.format('%s descongelado.', targetName), { frozen = newState })
    end

    if action == 'curar' then
        TriggerClientEvent('reports:clientAction', targetId, {
            action = 'heal'
        })
        ReportsSystem.NotifyPlayer(targetId, 'Fuiste curado por un miembro del staff.', 'success')
        logAction(string.format('%s curó a %s (ID %d).', staff.fivemName, targetName, targetId))
        auditAction(targetId, targetName, 'Curar jugador')
        return cb(true, string.format('%s ha sido curado.', targetName))
    end

    if action == 'revivir' then
        local reviveEvent = Config.Integraciones and Config.Integraciones.ambulanceReviveEvent
        if reviveEvent and reviveEvent ~= '' then
            TriggerClientEvent(reviveEvent, targetId)
        end
        -- Respaldo nativo en cliente por si el framework de ambulancia no aplica
        TriggerClientEvent('reports:clientAction', targetId, {
            action = 'revive'
        })
        ReportsSystem.NotifyPlayer(targetId, 'Fuiste revivido por un miembro del staff.', 'success')
        logAction(string.format('%s revivió a %s (ID %d).', staff.fivemName, targetName, targetId))
        auditAction(targetId, targetName, 'Revivir jugador')
        return cb(true, string.format('%s ha sido revivido.', targetName))
    end

    if action == 'spectear' then
        if targetId == src then
            return cb(false, 'No puedes spectearte a ti mismo.')
        end

        local currentlySpectating = ReportsSystem.Spectating[src]
        if currentlySpectating == targetId then
            ReportsSystem.Spectating[src] = nil
            TriggerClientEvent('reports:clientAction', src, {
                action = 'spectate',
                state = false
            })
            logAction(string.format('%s dejó de spectear a %s (ID %d).', staff.fivemName, targetName, targetId))
            auditAction(targetId, targetName, 'Fin spectate')
            return cb(true, string.format('Dejaste de spectear a %s.', targetName), { spectating = false })
        else
            local targetPed = GetPlayerPed(targetId)
            if not targetPed or targetPed == 0 then
                return cb(false, Config.Textos.jugadorNoOnline)
            end
            local coords = GetEntityCoords(targetPed)
            ReportsSystem.Spectating[src] = targetId
            TriggerClientEvent('reports:clientAction', src, {
                action = 'spectate',
                state = true,
                targetId = targetId,
                coords = { x = coords.x, y = coords.y, z = coords.z }
            })
            logAction(string.format('%s comenzó a spectear a %s (ID %d).', staff.fivemName, targetName, targetId))
            auditAction(targetId, targetName, 'Inicio spectate')
            return cb(true, string.format('Specteando a %s.', targetName), { spectating = true })
        end
    end

    if action == 'chatVoz' then
        if Config.Integraciones and Config.Integraciones.pmaVoice and GetResourceState('pma-voice') == 'started' then
            local callKey = string.format('%d_%d', src, targetId)
            if ReportsSystem.VoiceCalls[callKey] then
                exports['pma-voice']:setPlayerCall(src, 0)
                exports['pma-voice']:setPlayerCall(targetId, 0)
                ReportsSystem.VoiceCalls[callKey] = nil
                logAction(string.format('%s finalizó el canal de voz con %s.', staff.fivemName, targetName))
                auditAction(targetId, targetName, 'Fin canal de voz')
                return cb(true, string.format('Canal de voz con %s finalizado.', targetName), { voiceActive = false })
            else
                ReportsSystem.NextVoiceChannel = (ReportsSystem.NextVoiceChannel or 9000) + 1
                if ReportsSystem.NextVoiceChannel > 99999 then
                    ReportsSystem.NextVoiceChannel = 9001
                end
                local channel = ReportsSystem.NextVoiceChannel
                exports['pma-voice']:setPlayerCall(src, channel)
                exports['pma-voice']:setPlayerCall(targetId, channel)
                ReportsSystem.VoiceCalls[callKey] = {
                    channel = channel,
                    staffSrc = src,
                    targetSrc = targetId
                }
                ReportsSystem.NotifyPlayer(targetId, string.format('Canal de voz de soporte activado con %s.', staff.fivemName), 'inform')
                logAction(string.format('%s abrió canal de voz (#%d) con %s.', staff.fivemName, channel, targetName))
                auditAction(targetId, targetName, string.format('Inicio canal de voz #%d', channel))
                return cb(true, string.format('Canal de voz activo con %s.', targetName), { voiceActive = true })
            end
        end

        return cb(false, 'pma-voice no está activo (función de chat de voz en modo placeholder).')
    end

    if action == 'enviarGC' then
        TriggerClientEvent('reports:clientAction', targetId, {
            action = 'sendGC'
        })
        ReportsSystem.NotifyPlayer(targetId, string.format('Un miembro del staff (%s) te envió a GC.', staff.fivemName), 'warning')
        logAction(string.format('%s envió a GC (/gc) a %s (ID %d).', staff.fivemName, targetName, targetId))
        auditAction(targetId, targetName, 'Enviar a GC')
        return cb(true, string.format('%s fue enviado a GC (/gc).', targetName))
    end

    if action == 'mandarBarridas' then
        local cantidad = math.floor(tonumber(data.cantidad) or 0)
        local motivo = ReportsSystem.SanitizeText(data.motivo, 150)
        if cantidad < 1 or cantidad > 500 then
            return cb(false, 'La cantidad de barridas debe estar entre 1 y 500.')
        end
        if #motivo < 2 then
            return cb(false, 'Debes indicar un motivo válido.')
        end

        local csEvent = (Config.Integraciones and Config.Integraciones.communityServiceEvent) or 'esx_communityservice:sendToCommunityService'
        TriggerEvent(csEvent, targetId, cantidad, motivo)

        ReportsSystem.NotifyPlayer(
            targetId,
            string.format('Un miembro del staff (%s) te envió %d barridas. Motivo: %s', staff.fivemName, cantidad, motivo),
            'warning'
        )
        logAction(string.format('%s mandó a %s (ID %d) a %d barridas. Motivo: %s', staff.fivemName, targetName, targetId, cantidad, motivo))
        auditAction(targetId, targetName, string.format('%d barridas | Motivo: %s', cantidad, motivo))
        return cb(true, string.format('%s (ID %d) enviado a %d barridas.', targetName, targetId, cantidad))
    end

    return cb(false, 'Acción no reconocida.')
end

AddEventHandler('playerDropped', function()
    local src = source
    ReportsSystem.SavedPositions[src] = nil
    ReportsSystem.FrozenPlayers[src] = nil
    ReportsSystem.Spectating[src] = nil

    for staffSrc, targetId in pairs(ReportsSystem.Spectating) do
        if targetId == src then
            ReportsSystem.Spectating[staffSrc] = nil
            TriggerClientEvent('reports:clientAction', staffSrc, { action = 'spectate', state = false })
        end
    end

    local pmaActive = Config.Integraciones and Config.Integraciones.pmaVoice and GetResourceState('pma-voice') == 'started'
    for key, call in pairs(ReportsSystem.VoiceCalls) do
        if type(call) == 'table' and (call.staffSrc == src or call.targetSrc == src) then
            local other = (call.staffSrc == src) and call.targetSrc or call.staffSrc
            if pmaActive and other and GetPlayerPing(other) > 0 then
                exports['pma-voice']:setPlayerCall(other, 0)
            end
            ReportsSystem.VoiceCalls[key] = nil
        end
    end
end)

AddEventHandler('onResourceStop', function(resourceName)
    if resourceName ~= GetCurrentResourceName() then return end

    for targetId, isFrozen in pairs(ReportsSystem.FrozenPlayers) do
        if isFrozen and GetPlayerPing(targetId) > 0 then
            TriggerClientEvent('reports:clientAction', targetId, { action = 'freeze', state = false })
        end
    end
    ReportsSystem.FrozenPlayers = {}

    for staffSrc, _ in pairs(ReportsSystem.Spectating) do
        if GetPlayerPing(staffSrc) > 0 then
            TriggerClientEvent('reports:clientAction', staffSrc, { action = 'spectate', state = false })
        end
    end
    ReportsSystem.Spectating = {}

    if Config.Integraciones and Config.Integraciones.pmaVoice and GetResourceState('pma-voice') == 'started' then
        for _, call in pairs(ReportsSystem.VoiceCalls) do
            if type(call) == 'table' then
                if call.staffSrc and GetPlayerPing(call.staffSrc) > 0 then
                    exports['pma-voice']:setPlayerCall(call.staffSrc, 0)
                end
                if call.targetSrc and GetPlayerPing(call.targetSrc) > 0 then
                    exports['pma-voice']:setPlayerCall(call.targetSrc, 0)
                end
            end
        end
    end
    ReportsSystem.VoiceCalls = {}
end)
