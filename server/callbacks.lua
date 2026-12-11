ReportsSystem = ReportsSystem or {}

--- Convierte una función async con callback(ok, data, extra) en resultado síncrono para lib.callback.
---@param fn function
---@param ... any
---@return table
local function awaitResult(fn, ...)
    local args = table.pack(...)
    local p = promise.new()
    local settled = false

    SetTimeout(10000, function()
        if not settled then
            settled = true
            p:resolve({ ok = false, data = 'Tiempo de espera agotado con la base de datos.' })
        end
    end)

    args[args.n + 1] = function(ok, data, extra)
        if not settled then
            settled = true
            p:resolve({ ok = ok, data = data, extra = extra })
        end
    end
    fn(table.unpack(args, 1, args.n + 1))
    return Citizen.Await(p)
end

-- ============================================================================
-- CALLBACKS NUI / CLIENTE (ox_lib)
-- ============================================================================

lib.callback.register('reports-system:getInitData', function(src)
    local player = ReportsSystem.GetPlayerData(src)
    if not player then
        return { ok = false, data = 'Jugador no encontrado.' }
    end

    local staffChatHistory = {}
    if player.isStaff then
        local p = promise.new()
        local settled = false
        SetTimeout(10000, function()
            if not settled then
                settled = true
                p:resolve({})
            end
        end)
        MySQL.Async.fetchAll(
            [[
                SELECT autor_name, rank_label AS rankLabel, rank_color AS rankColor, mensaje,
                       DATE_FORMAT(fecha, '%H:%i:%s') AS fecha
                FROM (
                    SELECT id, autor_name, rank_label, rank_color, mensaje, fecha
                    FROM staff_chat_messages
                    ORDER BY id DESC
                    LIMIT 100
                ) sub
                ORDER BY id ASC
            ]],
            {},
            function(rows)
                if not settled then
                    settled = true
                    p:resolve(rows or {})
                end
            end
        )
        staffChatHistory = Citizen.Await(p)
    end

    local scheduleCfg = nil
    if player.isHighStaff then
        local rawSched = ReportsSystem.GetScheduleConfig()
        scheduleCfg = {
            habilitado = rawSched.habilitado,
            dia = rawSched.dia,
            hora = rawSched.hora,
            reiniciarDespues = rawSched.reiniciarDespues,
            webhook = player.canReset and (rawSched.webhook or '') or nil
        }
    end

    return {
        ok = true,
        data = {
            player = player,
            config = {
                etiquetas = ReportsSystem.Etiquetas or Config.Etiquetas,
                botonesRapidos = Config.BotonesRapidos,
                limites = Config.Limites,
                rangos = Config.Rangos
            },
            moderacionActiva = ReportsSystem.ModeracionActiva,
            onlineStaff = player.isStaff and ReportsSystem.GetOnlineStaff() or {},
            scheduleConfig = scheduleCfg,
            staffChatHistory = staffChatHistory
        }
    }
end)

lib.callback.register('reports-system:getReports', function(src, filters)
    return awaitResult(ReportsSystem.ListReports, src, filters)
end)

lib.callback.register('reports-system:getReportDetail', function(src, reportId)
    return awaitResult(ReportsSystem.GetReportDetail, src, reportId)
end)

lib.callback.register('reports-system:createReport', function(src, data)
    return awaitResult(ReportsSystem.CreateReport, src, data)
end)

lib.callback.register('reports-system:sendMessage', function(src, data)
    data = type(data) == 'table' and data or {}
    return awaitResult(ReportsSystem.AddMessage, src, data.reportId, data.mensaje, data.imagenUrl)
end)

lib.callback.register('reports-system:assignReport', function(src, reportId)
    return awaitResult(ReportsSystem.AssignReport, src, reportId)
end)

lib.callback.register('reports-system:addTag', function(src, data)
    data = type(data) == 'table' and data or {}
    return awaitResult(ReportsSystem.SetTag, src, data.reportId, data.etiqueta)
end)

lib.callback.register('reports-system:createTag', function(src, data)
    local tagName = type(data) == 'table' and data.etiqueta or data
    return awaitResult(ReportsSystem.CreateTag, src, tagName)
end)

lib.callback.register('reports-system:deleteTag', function(src, data)
    local tagName = type(data) == 'table' and data.etiqueta or data
    return awaitResult(ReportsSystem.DeleteTag, src, tagName)
end)

lib.callback.register('reports-system:renameReport', function(src, data)
    data = type(data) == 'table' and data or {}
    return awaitResult(ReportsSystem.RenameReport, src, data.reportId, data.titulo)
end)

lib.callback.register('reports-system:inviteJugador', function(src, data)
    data = type(data) == 'table' and data or {}
    return awaitResult(ReportsSystem.InvitePlayer, src, data.reportId, data.targetId)
end)

lib.callback.register('reports-system:closeReport', function(src, reportId)
    return awaitResult(ReportsSystem.CloseReport, src, reportId, false)
end)

lib.callback.register('reports-system:resolveReport', function(src, reportId)
    return awaitResult(ReportsSystem.CloseReport, src, reportId, true)
end)

lib.callback.register('reports-system:getStats', function(src)
    return awaitResult(ReportsSystem.GetStats, src)
end)

lib.callback.register('reports-system:playerAction', function(src, data)
    return awaitResult(ReportsSystem.ExecuteAction, src, data)
end)

lib.callback.register('reports-system:getHistorial', function(src, filters)
    if not ReportsSystem.IsStaff(src) then
        return { ok = false, data = Config.Textos.sinPermisos }
    end

    filters = type(filters) == 'table' and filters or {}
    local limit = tonumber(Config.Limites.historialPorPagina) or 20
    local offset = math.max(0, tonumber(filters.offset) or 0)
    local search = ReportsSystem.SanitizeText(filters.search or '', 64)

    local query = [[
        SELECT id, titulo, tipo, autor_identifier, autor_name,
               reportado_identifier, reportado_name, estado, etiqueta,
               admin_asignado_identifier, admin_asignado_name,
               DATE_FORMAT(fecha_creacion, '%Y-%m-%d %H:%i:%s') AS fecha_creacion,
               DATE_FORMAT(fecha_cierre, '%Y-%m-%d %H:%i:%s') AS fecha_cierre
        FROM reports
        WHERE estado IN ('resuelto', 'cerrado')
    ]]
    local params = {
        ['@limit'] = limit,
        ['@offset'] = offset
    }

    if search ~= '' then
        query = query .. ' AND (titulo LIKE @search OR autor_name LIKE @search OR IFNULL(etiqueta, "") LIKE @search OR IFNULL(admin_asignado_name, "") LIKE @search)'
        params['@search'] = '%' .. search .. '%'
    end

    query = query .. ' ORDER BY id DESC LIMIT @limit OFFSET @offset'

    local p = promise.new()
    local settled = false
    SetTimeout(10000, function()
        if not settled then
            settled = true
            p:resolve({ ok = false, data = 'Tiempo de espera agotado al cargar historial.' })
        end
    end)
    MySQL.Async.fetchAll(query, params, function(rows)
        if not settled then
            settled = true
            rows = rows or {}
            p:resolve({
                ok = true,
                data = {
                    items = rows,
                    hasMore = (#rows == limit)
                }
            })
        end
    end)
    return Citizen.Await(p)
end)

lib.callback.register('reports-system:toggleModeracion', function(src)
    local staff = ReportsSystem.GetPlayerData(src)
    if not staff or not staff.isStaff then
        return { ok = false, data = Config.Textos.sinPermisos }
    end

    local currentlyOff = ReportsSystem.StaffModeOff[staff.identifier] == true
    if currentlyOff then
        ReportsSystem.StaffModeOff[staff.identifier] = nil
    else
        ReportsSystem.StaffModeOff[staff.identifier] = true
    end

    local newStaffMode = not ReportsSystem.StaffModeOff[staff.identifier]
    ReportsSystem.NotifyOnlineStaff('reports:onlineStaffUpdated', ReportsSystem.GetOnlineStaff())

    return {
        ok = true,
        data = {
            staffMode = newStaffMode
        }
    }
end)

lib.callback.register('reports-system:resetReports', function(src, resetStats)
    return awaitResult(ReportsSystem.ResetAllReports, src, resetStats == true)
end)

lib.callback.register('reports-system:saveScheduleConfig', function(src, data)
    return awaitResult(ReportsSystem.SaveScheduleConfig, src, data)
end)

lib.callback.register('reports-system:sendReportWebhookNow', function(src)
    if not ReportsSystem.IsHighStaff(src) then
        return { ok = false, data = Config.Textos.sinPermisos }
    end
    return awaitResult(ReportsSystem.SendStatsWebhook)
end)

lib.callback.register('reports-system:resetStaffChat', function(src)
    return awaitResult(ReportsSystem.ResetStaffChat, src)
end)

lib.callback.register('reports-system:sendStaffChat', function(src, mensaje)
    if not ReportsSystem.IsStaff(src) then
        return { ok = false, data = Config.Textos.sinPermisos }
    end

    if not ReportsSystem.CheckChatCooldown(src) then
        return { ok = false, data = 'Espera un momento antes de enviar otro mensaje.' }
    end

    local staff = ReportsSystem.GetPlayerData(src)
    local cleanMsg = ReportsSystem.SanitizeText(mensaje, Config.Limites.maxLongitudMensaje)
    if not staff or #cleanMsg == 0 then
        return { ok = false, data = string.format(Config.Textos.mensajeInvalido, Config.Limites.maxLongitudMensaje) }
    end

    local rankLabel = staff.rankLabel or 'STAFF'
    local rankColor = staff.rankColor or '#60a5fa'

    MySQL.Async.insert(
        'INSERT INTO staff_chat_messages (autor_identifier, autor_name, rank_label, rank_color, mensaje, fecha) VALUES (@autor_identifier, @autor_name, @rank_label, @rank_color, @mensaje, NOW())',
        {
            ['@autor_identifier'] = staff.identifier,
            ['@autor_name'] = staff.fivemName,
            ['@rank_label'] = rankLabel,
            ['@rank_color'] = rankColor,
            ['@mensaje'] = cleanMsg
        }
    )

    local payload = {
        autor_name = staff.fivemName,
        rankLabel = rankLabel,
        rankColor = rankColor,
        mensaje = cleanMsg,
        fecha = os.date('%H:%M:%S')
    }

    ReportsSystem.NotifyOnlineStaff('reports:staffChatMessage', payload)
    return { ok = true, data = payload }
end)

lib.callback.register('reports-system:getOnlinePlayers', function(src, dataOrFlag)
    if not ReportsSystem.IsStaff(src) then
        return { ok = false, data = Config.Textos.sinPermisos }
    end

    local search = ''
    if type(dataOrFlag) == 'table' and type(dataOrFlag.search) == 'string' then
        search = ReportsSystem.SanitizeText(dataOrFlag.search, 40):lower()
    end

    local reqPed = GetPlayerPed(src)
    local reqCoords = (reqPed and reqPed ~= 0) and GetEntityCoords(reqPed) or vector3(0.0, 0.0, 0.0)

    local playersList = {}
    for _, xPlayer in ipairs(ESX.GetExtendedPlayers()) do
        local pSrc = xPlayer.source
        if pSrc ~= src then
            local pName = xPlayer.getName() or GetPlayerName(pSrc) or ('ID ' .. tostring(pSrc))
            local matches = (search == '') or pName:lower():find(search, 1, true) or tostring(pSrc):find(search, 1, true)
            if matches then
                local pPed = GetPlayerPed(pSrc)
                local dist = -1
                if pPed and pPed ~= 0 and reqPed and reqPed ~= 0 then
                    dist = #(reqCoords - GetEntityCoords(pPed))
                end
                playersList[#playersList + 1] = {
                    id = pSrc,
                    name = pName,
                    distance = dist >= 0 and math.floor(dist) or nil
                }
                if #playersList >= 60 then
                    break
                end
            end
        end
    end

    table.sort(playersList, function(a, b)
        return a.id < b.id
    end)

    return { ok = true, data = playersList }
end)

-- ============================================================================
-- ACTUALIZACIÓN EN VIVO DE STAFF ONLINE
-- ============================================================================

AddEventHandler('esx:playerLoaded', function(playerId)
    if ReportsSystem.IsStaff(playerId) then
        ReportsSystem.NotifyOnlineStaff('reports:onlineStaffUpdated', ReportsSystem.GetOnlineStaff())
    end
end)

AddEventHandler('playerDropped', function()
    SetTimeout(500, function()
        ReportsSystem.NotifyOnlineStaff('reports:onlineStaffUpdated', ReportsSystem.GetOnlineStaff())
    end)
end)
