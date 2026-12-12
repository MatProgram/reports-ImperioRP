ReportsSystem = ReportsSystem or {}

-- Estado en memoria del resource
ReportsSystem.ModeracionActiva = Config.ModeracionActivaInicial
-- Staff Mode personal desactivado: ReportsSystem.StaffModeOff[identifier] = true
ReportsSystem.StaffModeOff = {}
-- Cooldown anti-spam en chat: ReportsSystem.ChatCooldowns[src] = GetGameTimer()
ReportsSystem.ChatCooldowns = {}
-- Invitados activos por ticket: ReportsSystem.Invitados[reportId][identifier] = { identifier, name }
ReportsSystem.Invitados = {}
-- Lock anti-race-condition para CreateReport (identifier -> GetGameTimer())
ReportsSystem.CreatingReportLock = {}
ReportsSystem.CreateReportCooldowns = {}
ReportsSystem.GlobalReportTimestamps = {}
-- Etiquetas dinámicas (cargadas desde DB o Config.Etiquetas)
ReportsSystem.Etiquetas = {}
for _, t in ipairs(Config.Etiquetas or {}) do
    ReportsSystem.Etiquetas[#ReportsSystem.Etiquetas + 1] = t
end

local function closeAllOpenTickets(reason)
    local desc = reason or 'Ticket cerrado automáticamente al cerrar el servidor.'
    MySQL.Async.execute([[
        INSERT INTO reports_logs (report_id, tipo_evento, descripcion, autor_name, fecha)
        SELECT id, 'cerrar', @desc, 'Sistema', NOW()
        FROM reports
        WHERE estado IN ('abierto', 'atendiendo')
    ]], { ['@desc'] = desc }, function()
        MySQL.Async.execute([[
            UPDATE reports
            SET estado = 'cerrado', fecha_cierre = NOW()
            WHERE estado IN ('abierto', 'atendiendo')
        ]])
    end)
    ReportsSystem.Invitados = {}
end

local function runRetentionPurge()
    local ret = Config.Retencion or {}
    local daysChat = tonumber(ret.diasChatStaff) or 30
    local daysReports = tonumber(ret.diasReportesCerrados) or 90
    local daysAudit = tonumber(ret.diasAuditoriaStaff) or 0

    if daysChat > 0 then
        MySQL.Async.execute('DELETE FROM staff_chat_messages WHERE fecha < DATE_SUB(NOW(), INTERVAL @days DAY)', { ['@days'] = daysChat })
    end
    if daysReports > 0 then
        MySQL.Async.execute(
            'DELETE FROM reports WHERE estado IN ("cerrado", "resuelto") AND fecha_cierre IS NOT NULL AND fecha_cierre < DATE_SUB(NOW(), INTERVAL @days DAY)',
            { ['@days'] = daysReports }
        )
    end
    if daysAudit > 0 then
        MySQL.Async.execute('DELETE FROM staff_actions_log WHERE fecha < DATE_SUB(NOW(), INTERVAL @days DAY)', { ['@days'] = daysAudit })
    end
end

MySQL.ready(function()
    closeAllOpenTickets('Ticket cerrado automáticamente al reiniciar/cerrar el servidor.')

    MySQL.Async.execute([[
        CREATE TABLE IF NOT EXISTS `staff_actions_log` (
            `id` INT UNSIGNED NOT NULL AUTO_INCREMENT,
            `staff_identifier` VARCHAR(64) NOT NULL,
            `staff_name` VARCHAR(100) NOT NULL,
            `action` VARCHAR(40) NOT NULL,
            `target_identifier` VARCHAR(64) NULL DEFAULT NULL,
            `target_name` VARCHAR(100) NULL DEFAULT NULL,
            `report_id` INT UNSIGNED NULL DEFAULT NULL,
            `details` TEXT NULL DEFAULT NULL,
            `fecha` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
            PRIMARY KEY (`id`),
            INDEX `idx_staff_actions_fecha` (`fecha`),
            INDEX `idx_staff_actions_staff` (`staff_identifier`, `fecha`),
            INDEX `idx_staff_actions_report` (`report_id`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    ]], {}, function()
        runRetentionPurge()
    end)

    CreateThread(function()
        while true do
            Wait(24 * 60 * 60 * 1000)
            runRetentionPurge()
        end
    end)

    MySQL.Async.execute([[
        CREATE TABLE IF NOT EXISTS `reports_tags` (
            `id` INT UNSIGNED NOT NULL AUTO_INCREMENT,
            `nombre` VARCHAR(64) NOT NULL,
            PRIMARY KEY (`id`),
            UNIQUE KEY `uk_reports_tags_nombre` (`nombre`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    ]], {}, function()
        MySQL.Async.fetchAll('SELECT nombre FROM reports_tags ORDER BY id ASC', {}, function(rows)
            if rows and #rows > 0 then
                local list = {}
                for _, r in ipairs(rows) do
                    list[#list + 1] = r.nombre
                end
                ReportsSystem.Etiquetas = list
            else
                for _, tagName in ipairs(Config.Etiquetas or {}) do
                    MySQL.Async.execute('INSERT IGNORE INTO reports_tags (nombre) VALUES (@nombre)', { ['@nombre'] = tagName })
                end
            end
        end)
    end)

    MySQL.Async.fetchAll(
        'SELECT ri.report_id, ri.identifier, ri.name FROM reports_invited ri INNER JOIN reports r ON r.id = ri.report_id WHERE r.estado IN ("abierto", "atendiendo")',
        {},
        function(rows)
            for _, row in ipairs(rows or {}) do
                ReportsSystem.Invitados[row.report_id] = ReportsSystem.Invitados[row.report_id] or {}
                ReportsSystem.Invitados[row.report_id][row.identifier] = {
                    identifier = row.identifier,
                    name = row.name,
                    source = ReportsSystem.GetPlayerSourceByIdentifier(row.identifier)
                }
            end
        end
    )
end)

-- ============================================================================
-- HELPERS DE PERMISOS, JUGADORES Y SANITIZACIÓN (100% SERVER-SIDE)
-- ============================================================================

--- Obtiene la configuración de rango del jugador validando su grupo real en ESX.
---@param src number
---@return table|nil rankInfo, string|nil rankKey
function ReportsSystem.GetStaffRank(src)
    if not src or src <= 0 then return nil, nil end
    local xPlayer = ESX.GetPlayerFromId(src)
    if not xPlayer then return nil, nil end

    local esxGroup = xPlayer.getGroup()
    if not esxGroup then return nil, nil end

    for rankKey, rankData in pairs(Config.Rangos) do
        if rankData.grupoESX == esxGroup then
            return rankData, rankKey
        end
    end

    return nil, nil
end

---@param src number
---@return boolean
function ReportsSystem.IsStaff(src)
    local rank = ReportsSystem.GetStaffRank(src)
    return rank ~= nil
end

---@param src number
---@return boolean
function ReportsSystem.IsHighStaff(src)
    local rank = ReportsSystem.GetStaffRank(src)
    return rank ~= nil and rank.esAdminAlto == true
end

---@param src number
---@return boolean
function ReportsSystem.CanResetData(src)
    local rank = ReportsSystem.GetStaffRank(src)
    return rank ~= nil and rank.puedeReiniciar == true
end

---@param src number
---@return boolean
function ReportsSystem.CheckChatCooldown(src)
    local xPlayer = ESX.GetPlayerFromId(src)
    local key = (xPlayer and xPlayer.getIdentifier()) or tostring(src)
    local now = GetGameTimer()
    local last = ReportsSystem.ChatCooldowns[key] or 0
    if (now - last) < 1000 then
        return false
    end
    ReportsSystem.ChatCooldowns[key] = now
    return true
end

---@param src number
---@return boolean
function ReportsSystem.IsStaffModeActive(src)
    local xPlayer = ESX.GetPlayerFromId(src)
    if not xPlayer then return false end
    return ReportsSystem.IsStaff(src) and not ReportsSystem.StaffModeOff[xPlayer.getIdentifier()]
end

--- Devuelve datos básicos del jugador conectado.
---@param src number
---@return table|nil
function ReportsSystem.GetPlayerData(src)
    local xPlayer = ESX.GetPlayerFromId(src)
    if not xPlayer then return nil end

    local rank, rankKey = ReportsSystem.GetStaffRank(src)
    local identifier = xPlayer.getIdentifier()
    return {
        source = src,
        identifier = identifier,
        name = xPlayer.getName() or GetPlayerName(src) or ('ID ' .. tostring(src)),
        fivemName = GetPlayerName(src) or xPlayer.getName() or ('ID ' .. tostring(src)),
        group = xPlayer.getGroup(),
        isStaff = rank ~= nil,
        isHighStaff = rank ~= nil and rank.esAdminAlto == true,
        canReset = rank ~= nil and rank.puedeReiniciar == true,
        staffMode = rank ~= nil and not ReportsSystem.StaffModeOff[identifier],
        rankKey = rankKey,
        rankLabel = rank and rank.label or nil,
        rankColor = rank and rank.color or nil
    }
end

--- Lista de staff conectado actualmente con su rango.
---@return table
function ReportsSystem.GetOnlineStaff()
    local list = {}
    local players = ESX.GetExtendedPlayers()
    for _, xPlayer in ipairs(players) do
        local src = xPlayer.source
        local rank, rankKey = ReportsSystem.GetStaffRank(src)
        if rank then
            local id = xPlayer.getIdentifier()
            list[#list + 1] = {
                source = src,
                identifier = id,
                name = GetPlayerName(src) or xPlayer.getName(),
                rankKey = rankKey,
                label = rank.label,
                color = rank.color,
                nivel = rank.nivel or 1,
                esAdminAlto = rank.esAdminAlto == true,
                staffMode = not ReportsSystem.StaffModeOff[id]
            }
        end
    end
    table.sort(list, function(a, b)
        if a.nivel == b.nivel then
            return a.name < b.name
        end
        return a.nivel > b.nivel
    end)
    return list
end

--- Busca el source online de un jugador a partir de su identifier.
---@param identifier string
---@return number|nil
function ReportsSystem.GetPlayerSourceByIdentifier(identifier)
    if not identifier or identifier == '' then return nil end
    local xPlayer = ESX.GetPlayerFromIdentifier(identifier)
    if xPlayer then
        return xPlayer.source
    end
    return nil
end

--- Limpia espacios, caracteres de control y recorta a maxLen caracteres.
---@param text any
---@param maxLen number
---@return string
function ReportsSystem.SanitizeText(text, maxLen)
    if type(text) ~= 'string' then return '' end
    -- Eliminar caracteres de control (\0 explícito: en Lua 5.4 '%z' no existe y eliminaría la letra 'z')
    local cleaned = text:gsub('[\0-\8\11\12\14-\31\127]', '')
    cleaned = cleaned:match('^%s*(.-)%s*$') or ''
    if maxLen and #cleaned > maxLen then
        cleaned = cleaned:sub(1, maxLen)
    end
    return cleaned
end

--- Envía una alerta estética (NUI) a un jugador, visible aunque el menú esté cerrado.
---@param target number
---@param title string
---@param message string
---@param variant? 'info'|'warning'
function ReportsSystem.SendAlert(target, title, message, variant)
    if not target or target <= 0 then return end
    TriggerClientEvent('reports:showAlert', target, {
        title = title,
        message = message,
        variant = variant or 'info'
    })
end

--- Envía una notificación al jugador usando ox_lib.
---@param src number
---@param msg string
---@param nType? 'inform'|'success'|'error'|'warning'
function ReportsSystem.NotifyPlayer(src, msg, nType)
    if not src or src <= 0 then return end
    TriggerClientEvent('ox_lib:notify', src, {
        title = 'Soporte',
        description = msg,
        type = nType or 'inform'
    })
end

--- Emite un evento a todo el staff online.
---@param eventName string
---@param ... any
function ReportsSystem.NotifyOnlineStaff(eventName, ...)
    local staffList = ReportsSystem.GetOnlineStaff()
    for _, staff in ipairs(staffList) do
        TriggerClientEvent(eventName, staff.source, ...)
    end
end

--- Envía un embed al webhook de Discord si está configurado.
---@param title string
---@param description string
---@param color number
---@param fields? table
function ReportsSystem.SendDiscordWebhook(title, description, color, fields)
    local webhook = Config.Discord and Config.Discord.webhook
    if not webhook or webhook == '' then return end

    local payload = {
        username = Config.Discord.botName or 'Sistema de Soporte',
        avatar_url = (Config.Discord.avatarUrl and Config.Discord.avatarUrl ~= '') and Config.Discord.avatarUrl or nil,
        embeds = {
            {
                title = title,
                description = description,
                color = color or 3447003,
                fields = fields or {},
                timestamp = os.date('!%Y-%m-%dT%H:%M:%SZ')
            }
        }
    }

    PerformHttpRequest(webhook, function() end, 'POST', json.encode(payload), {
        ['Content-Type'] = 'application/json'
    })
end

function ReportsSystem.RecordStaffActionAudit(staff, action, targetIdentifier, targetName, reportId, details)
    if not staff or not staff.identifier then return end
    MySQL.Async.insert(
        [[
            INSERT INTO staff_actions_log (
                staff_identifier, staff_name, action, target_identifier, target_name, report_id, details, fecha
            ) VALUES (
                @staff_id, @staff_name, @action, @target_id, @target_name, @report_id, @details, NOW()
            )
        ]],
        {
            ['@staff_id'] = staff.identifier,
            ['@staff_name'] = staff.fivemName or staff.name or 'Staff',
            ['@action'] = tostring(action or 'unknown'):sub(1, 40),
            ['@target_id'] = targetIdentifier,
            ['@target_name'] = targetName and tostring(targetName):sub(1, 100) or nil,
            ['@report_id'] = tonumber(reportId),
            ['@details'] = details and tostring(details):sub(1, 500) or nil
        }
    )
end

--- Inserta una entrada en reports_logs de forma parametrizada.
---@param reportId number
---@param tipoEvento string
---@param descripcion string
---@param autorName string
---@param cb? function
function ReportsSystem.AddLog(reportId, tipoEvento, descripcion, autorName, cb)
    MySQL.Async.insert(
        'INSERT INTO reports_logs (report_id, tipo_evento, descripcion, autor_name, fecha) VALUES (@report_id, @tipo_evento, @descripcion, @autor_name, NOW())',
        {
            ['@report_id'] = reportId,
            ['@tipo_evento'] = tipoEvento,
            ['@descripcion'] = descripcion,
            ['@autor_name'] = autorName
        },
        function(insertId)
            local logObj = {
                id = insertId,
                report_id = reportId,
                tipo_evento = tipoEvento,
                descripcion = descripcion,
                autor_name = autorName,
                fecha = os.date('%Y-%m-%d %H:%M:%S')
            }
            MySQL.Async.fetchAll(
                'SELECT id, autor_identifier, admin_asignado_identifier FROM reports WHERE id = @id LIMIT 1',
                { ['@id'] = reportId },
                function(rows)
                    local rep = rows and rows[1]
                    if rep then
                        ReportsSystem.NotifyReportParticipants(rep, 'reports:newLog', logObj)
                    end
                end
            )
            if cb then cb(insertId) end
        end
    )
end

--- Comprueba si un jugador tiene acceso a un reporte (staff, autor o invitado).
---@param src number
---@param report table
---@return boolean
function ReportsSystem.CanAccessReport(src, report)
    if not report then return false end
    if ReportsSystem.IsStaff(src) then return true end

    local player = ReportsSystem.GetPlayerData(src)
    if not player then return false end

    if report.autor_identifier == player.identifier then
        return true
    end

    local invitados = ReportsSystem.Invitados[report.id]
    if invitados and invitados[player.identifier] then
        return true
    end

    return false
end

--- Notifica a todos los involucrados de un ticket (staff online + autor + invitados).
---@param report table
---@param eventName string
---@param payload any
function ReportsSystem.NotifyReportParticipants(report, eventName, payload)
    local notified = {}

    for _, staff in ipairs(ReportsSystem.GetOnlineStaff()) do
        notified[staff.source] = true
        TriggerClientEvent(eventName, staff.source, payload)
    end

    local authorSrc = ReportsSystem.GetPlayerSourceByIdentifier(report.autor_identifier)
    if authorSrc and not notified[authorSrc] then
        notified[authorSrc] = true
        TriggerClientEvent(eventName, authorSrc, payload)
    end

    local invitados = ReportsSystem.Invitados[report.id]
    if invitados then
        for identifier, _ in pairs(invitados) do
            local invSrc = ReportsSystem.GetPlayerSourceByIdentifier(identifier)
            if invSrc and not notified[invSrc] then
                notified[invSrc] = true
                TriggerClientEvent(eventName, invSrc, payload)
            end
        end
    end
end

-- ============================================================================
-- CRUD BASE DE REPORTES
-- ============================================================================

local function validateAndCleanImageUrl(imagenUrl)
    if type(imagenUrl) ~= 'string' or imagenUrl == '' then
        return nil, nil
    end
    local trimmedImg = imagenUrl:match('^%s*(.-)%s*$')
    if trimmedImg:match('^https?://%S+$') then
        local host = trimmedImg:match('^https?://([^/:?#]+)')
        host = host and host:lower() or ''
        local allowed = false
        for _, allowedHost in ipairs((Config.Limites and Config.Limites.allowedImageHosts) or {}) do
            if host == allowedHost:lower() then
                allowed = true
                break
            end
        end
        if not allowed then
            return nil, 'Dominio de imagen no permitido. Usá captura, archivo local, Imgur o Discord.'
        end
        return trimmedImg:sub(1, 500), nil
    elseif trimmedImg:match('^data:image/[%w%+%-]+;base64,[A-Za-z0-9+/=]+$') and #trimmedImg <= 450000 then
        return trimmedImg, nil
    end
    return nil, 'Formato de imagen inválido.'
end

--- Crea un nuevo reporte validando moderación global, longitudes y rate limit.
---@param src number
---@param data table { titulo, mensaje?, tipo?, targetId?, coords? }
---@param cb function(ok: boolean, result: table|string)
function ReportsSystem.CreateReport(src, data, cb)
    local player = ReportsSystem.GetPlayerData(src)
    if not player then
        return cb(false, 'Jugador no encontrado.')
    end

    -- Si la moderación global está desactivada, rechazar a jugadores sin rango de staff
    if not ReportsSystem.ModeracionActiva and not player.isStaff then
        return cb(false, Config.Textos.moderacionDesactivada)
    end

    data = type(data) == 'table' and data or {}
    local titulo = ReportsSystem.SanitizeText(data.titulo, Config.Limites.maxLongitudTitulo)
    if #titulo < 3 then
        return cb(false, string.format(Config.Textos.tituloInvalido, Config.Limites.maxLongitudTitulo))
    end

    local mensajeInicial = ReportsSystem.SanitizeText(data.mensaje or '', Config.Limites.maxLongitudMensaje)
    if data.mensaje ~= nil and data.mensaje ~= '' and #mensajeInicial == 0 then
        return cb(false, string.format(Config.Textos.mensajeInvalido, Config.Limites.maxLongitudMensaje))
    end

    local cleanImgInicial, imgErr = validateAndCleanImageUrl(data.imagenUrl)
    if imgErr then
        return cb(false, imgErr)
    end

    local tipo = data.tipo == 'incumplimiento' and 'incumplimiento' or 'ayuda'
    local reportadoIdentifier = nil
    local reportadoName = nil

    if tipo == 'incumplimiento' and data.targetId then
        local targetSrc = tonumber(data.targetId)
        if targetSrc then
            local targetData = ReportsSystem.GetPlayerData(targetSrc)
            if targetData then
                reportadoIdentifier = targetData.identifier
                reportadoName = targetData.name
            end
        end
    end

    -- Rate limit: cooldown por identifier, tope global/minuto y lock atómico con TTL 10s
    local now = GetGameTimer()
    if not player.isStaff then
        local createCd = tonumber(Config.Limites.cooldownCrearReporteMs) or 10000
        local lastCreate = ReportsSystem.CreateReportCooldowns[player.identifier] or 0
        if (now - lastCreate) < createCd then
            return cb(false, 'Esperá unos segundos antes de crear otro reporte.')
        end

        local globalLimit = tonumber(Config.Limites.maxReportesGlobalesPorMinuto) or 30
        local fresh = {}
        for _, ts in ipairs(ReportsSystem.GlobalReportTimestamps) do
            if (now - ts) < 60000 then
                fresh[#fresh + 1] = ts
            end
        end
        ReportsSystem.GlobalReportTimestamps = fresh
        if #fresh >= globalLimit then
            return cb(false, 'El sistema está recibiendo muchos reportes. Intentá de nuevo en un momento.')
        end
    end

    local lockTs = ReportsSystem.CreatingReportLock[player.identifier]
    if lockTs and (now - lockTs) < 10000 then
        return cb(false, 'Ya se está procesando tu reporte, esperá un momento.')
    end
    ReportsSystem.CreatingReportLock[player.identifier] = now

    local maxAbiertos = Config.Limites.maxReportesAbiertos or 1
    MySQL.Async.fetchScalar(
        'SELECT COUNT(*) FROM reports WHERE autor_identifier = @identifier AND estado IN ("abierto", "atendiendo")',
        { ['@identifier'] = player.identifier },
        function(openCount)
            openCount = tonumber(openCount) or 0
            if not player.isStaff and openCount >= maxAbiertos then
                ReportsSystem.CreatingReportLock[player.identifier] = nil
                return cb(false, Config.Textos.limiteAlcanzado)
            end

            -- Coordenadas del autor (usa las enviadas por el cliente o fallback al ped en servidor)
            local cx, cy, cz = 0.0, 0.0, 0.0
            if type(data.coords) == 'table' and tonumber(data.coords.x) and tonumber(data.coords.y) and tonumber(data.coords.z) then
                cx = tonumber(data.coords.x)
                cy = tonumber(data.coords.y)
                cz = tonumber(data.coords.z)
            else
                local ped = GetPlayerPed(src)
                if ped and ped ~= 0 then
                    local pedCoords = GetEntityCoords(ped)
                    cx, cy, cz = pedCoords.x, pedCoords.y, pedCoords.z
                end
            end

            MySQL.Async.insert(
                [[
                    INSERT INTO reports (
                        titulo, tipo, autor_identifier, autor_name,
                        reportado_identifier, reportado_name, estado,
                        fecha_creacion, coords_autor_x, coords_autor_y, coords_autor_z
                    ) VALUES (
                        @titulo, @tipo, @autor_identifier, @autor_name,
                        @reportado_identifier, @reportado_name, 'abierto',
                        NOW(), @cx, @cy, @cz
                    )
                ]],
                {
                    ['@titulo'] = titulo,
                    ['@tipo'] = tipo,
                    ['@autor_identifier'] = player.identifier,
                    ['@autor_name'] = player.name,
                    ['@reportado_identifier'] = reportadoIdentifier,
                    ['@reportado_name'] = reportadoName,
                    ['@cx'] = cx,
                    ['@cy'] = cy,
                    ['@cz'] = cz
                },
                function(reportId)
                    ReportsSystem.CreatingReportLock[player.identifier] = nil
                    if not reportId or reportId <= 0 then
                        return cb(false, 'Error al guardar el reporte en la base de datos.')
                    end
                    if not player.isStaff then
                        ReportsSystem.CreateReportCooldowns[player.identifier] = GetGameTimer()
                        ReportsSystem.GlobalReportTimestamps[#ReportsSystem.GlobalReportTimestamps + 1] = GetGameTimer()
                    end

                    ReportsSystem.AddLog(
                        reportId,
                        'crear',
                        string.format('Reporte creado (%s): %s', tipo, titulo),
                        player.name
                    )

                    local function finalizeCreation()
                        local newReport = {
                            id = reportId,
                            titulo = titulo,
                            tipo = tipo,
                            autor_identifier = player.identifier,
                            autor_name = player.name,
                            reportado_identifier = reportadoIdentifier,
                            reportado_name = reportadoName,
                            estado = 'abierto',
                            coords_autor_x = cx,
                            coords_autor_y = cy,
                            coords_autor_z = cz
                        }

                        ReportsSystem.NotifyPlayer(src, string.format(Config.Textos.reporteCreado, reportId), 'success')
                        ReportsSystem.NotifyOnlineStaff('reports:updateList', { reason = 'created', reportId = reportId })
                        TriggerClientEvent('reports:updateList', src, { reason = 'created', reportId = reportId })

                        -- Alerta estética al staff conectado con Staff Mode activo (excepto a quien lo creó)
                        for _, staff in ipairs(ReportsSystem.GetOnlineStaff()) do
                            if staff.source ~= src and staff.staffMode then
                                ReportsSystem.SendAlert(
                                    staff.source,
                                    string.format('NUEVO REPORTE #%d', reportId),
                                    string.format('%s: %s', player.name, titulo),
                                    tipo == 'incumplimiento' and 'warning' or 'info'
                                )
                            end
                        end

                        -- Webhook Discord opcional
                        ReportsSystem.SendDiscordWebhook(
                            string.format('Nuevo Reporte #%d', reportId),
                            string.format('**Título:** %s\n**Tipo:** %s', titulo, tipo),
                            Config.Discord.colorNuevo,
                            {
                                { name = 'Autor', value = string.format('%s (`%s`)', player.name, player.identifier), inline = true },
                                { name = 'Reportado', value = reportadoName or 'N/A', inline = true }
                            }
                        )

                        cb(true, newReport)
                    end

                    if #mensajeInicial > 0 or cleanImgInicial ~= nil then
                        MySQL.Async.insert(
                            'INSERT INTO reports_messages (report_id, autor_identifier, autor_name, es_staff, mensaje, imagen_url, fecha) VALUES (@report_id, @autor_identifier, @autor_name, @es_staff, @mensaje, @imagen_url, NOW())',
                            {
                                ['@report_id'] = reportId,
                                ['@autor_identifier'] = player.identifier,
                                ['@autor_name'] = player.name,
                                ['@es_staff'] = player.isStaff and 1 or 0,
                                ['@mensaje'] = mensajeInicial,
                                ['@imagen_url'] = cleanImgInicial
                            },
                            function()
                                finalizeCreation()
                            end
                        )
                    else
                        finalizeCreation()
                    end
                end
            )
        end
    )
end

--- Lista reportes activos: todos para staff, o solo los propios/invitados para jugadores.
---@param src number
---@param filters? table { search?: string }
---@param cb function(ok: boolean, rows: table|string)
function ReportsSystem.ListReports(src, filters, cb)
    local player = ReportsSystem.GetPlayerData(src)
    if not player then
        return cb(false, 'Jugador no encontrado.')
    end

    filters = type(filters) == 'table' and filters or {}
    local search = ReportsSystem.SanitizeText(filters.search or '', 64)

    if player.isStaff and player.staffMode then
        local query = [[
            SELECT id, titulo, tipo, autor_identifier, autor_name,
                   reportado_identifier, reportado_name, estado, etiqueta,
                   admin_asignado_identifier, admin_asignado_name,
                   DATE_FORMAT(fecha_creacion, '%Y-%m-%d %H:%i:%s') AS fecha_creacion,
                   coords_autor_x, coords_autor_y, coords_autor_z
            FROM reports
            WHERE estado IN ('abierto', 'atendiendo')
        ]]
        local params = {}

        if search ~= '' then
            query = query .. ' AND (titulo LIKE @search OR autor_name LIKE @search OR IFNULL(etiqueta, "") LIKE @search)'
            params['@search'] = '%' .. search .. '%'
        end

        query = query .. ' ORDER BY FIELD(estado, "abierto", "atendiendo"), id DESC LIMIT 100'

        MySQL.Async.fetchAll(query, params, function(rows)
            rows = rows or {}
            for _, r in ipairs(rows) do
                r.autor_online_id = ReportsSystem.GetPlayerSourceByIdentifier(r.autor_identifier)
            end
            cb(true, rows)
        end)
    else
        MySQL.Async.fetchAll(
            [[
                SELECT id, titulo, tipo, autor_identifier, autor_name,
                       reportado_identifier, reportado_name, estado, etiqueta,
                       admin_asignado_identifier, admin_asignado_name,
                       DATE_FORMAT(fecha_creacion, '%Y-%m-%d %H:%i:%s') AS fecha_creacion,
                       DATE_FORMAT(fecha_cierre, '%Y-%m-%d %H:%i:%s') AS fecha_cierre
                FROM reports
                WHERE autor_identifier = @identifier AND estado IN ('abierto', 'atendiendo')
                ORDER BY id DESC
                LIMIT 25
            ]],
            { ['@identifier'] = player.identifier },
            function(rows)
                rows = rows or {}
                for _, r in ipairs(rows) do
                    r.autor_online_id = ReportsSystem.GetPlayerSourceByIdentifier(r.autor_identifier)
                end
                cb(true, rows)
            end
        )
    end
end

--- Obtiene el detalle completo de un ticket (datos, mensajes, y logs si es staff).
---@param src number
---@param reportId number
---@param cb function(ok: boolean, detail: table|string)
function ReportsSystem.GetReportDetail(src, reportId, cb)
    reportId = tonumber(reportId)
    if not reportId then
        return cb(false, Config.Textos.reporteNoEncontrado)
    end

    MySQL.Async.fetchAll(
        [[
            SELECT id, titulo, tipo, autor_identifier, autor_name,
                   reportado_identifier, reportado_name, estado, etiqueta,
                   admin_asignado_identifier, admin_asignado_name,
                   DATE_FORMAT(fecha_creacion, '%Y-%m-%d %H:%i:%s') AS fecha_creacion,
                   DATE_FORMAT(fecha_cierre, '%Y-%m-%d %H:%i:%s') AS fecha_cierre,
                   coords_autor_x, coords_autor_y, coords_autor_z
            FROM reports
            WHERE id = @id
            LIMIT 1
        ]],
        { ['@id'] = reportId },
        function(rows)
            local report = rows and rows[1]
            if not report then
                return cb(false, Config.Textos.reporteNoEncontrado)
            end
            if not ReportsSystem.IsStaff(src) and (report.estado == 'cerrado' or report.estado == 'resuelto') then
                return cb(false, Config.Textos.reporteYaCerrado)
            end

            if not ReportsSystem.CanAccessReport(src, report) then
                return cb(false, Config.Textos.sinPermisos)
            end

            local isStaff = ReportsSystem.IsStaff(src)
            report.autor_online_id = ReportsSystem.GetPlayerSourceByIdentifier(report.autor_identifier)
            report.reportado_online_id = report.reportado_identifier and ReportsSystem.GetPlayerSourceByIdentifier(report.reportado_identifier) or nil
            report.admin_online_id = report.admin_asignado_identifier and ReportsSystem.GetPlayerSourceByIdentifier(report.admin_asignado_identifier) or nil

            -- Lista de invitados actuales en memoria (refrescando source online)
            local invitadosList = {}
            if ReportsSystem.Invitados[reportId] then
                for _, inv in pairs(ReportsSystem.Invitados[reportId]) do
                    inv.source = ReportsSystem.GetPlayerSourceByIdentifier(inv.identifier)
                    invitadosList[#invitadosList + 1] = inv
                end
            end

            MySQL.Async.fetchAll(
                [[
                    SELECT id, report_id, autor_identifier, autor_name, es_staff, mensaje, imagen_url, fecha
                    FROM (
                        SELECT id, report_id, autor_identifier, autor_name, es_staff, mensaje, imagen_url,
                               DATE_FORMAT(fecha, '%Y-%m-%d %H:%i:%s') AS fecha
                        FROM reports_messages
                        WHERE report_id = @report_id
                        ORDER BY id DESC
                        LIMIT 150
                    ) sub
                    ORDER BY id ASC
                ]],
                { ['@report_id'] = reportId },
                function(messages)
                    if not isStaff then
                        return cb(true, {
                            report = report,
                            messages = messages or {},
                            logs = {},
                            invitados = invitadosList
                        })
                    end

                    MySQL.Async.fetchAll(
                        [[
                            SELECT id, report_id, tipo_evento, descripcion, autor_name, fecha
                            FROM (
                                SELECT id, report_id, tipo_evento, descripcion, autor_name,
                                       DATE_FORMAT(fecha, '%Y-%m-%d %H:%i:%s') AS fecha
                                FROM reports_logs
                                WHERE report_id = @report_id
                                ORDER BY id DESC
                                LIMIT 150
                            ) sub
                            ORDER BY id ASC
                        ]],
                        { ['@report_id'] = reportId },
                        function(logs)
                            cb(true, {
                                report = report,
                                messages = messages or {},
                                logs = logs or {},
                                invitados = invitadosList
                            })
                        end
                    )
                end
            )
        end
    )
end

--- Agrega un mensaje al chat de un ticket y lo retransmite a los participantes.
---@param src number
---@param reportId number
---@param mensaje string
---@param imagenUrl? string
---@param cb function(ok: boolean, data: table|string)
function ReportsSystem.AddMessage(src, reportId, mensaje, imagenUrl, cb)
    reportId = tonumber(reportId)
    local player = ReportsSystem.GetPlayerData(src)
    if not player or not reportId then
        return cb(false, Config.Textos.reporteNoEncontrado)
    end

    if not ReportsSystem.CheckChatCooldown(src) then
        return cb(false, 'Espera un momento antes de enviar otro mensaje.')
    end

    local cleanImg, imgErr = validateAndCleanImageUrl(imagenUrl)
    if imgErr then
        return cb(false, imgErr)
    end

    local cleanMsg = ReportsSystem.SanitizeText(mensaje, Config.Limites.maxLongitudMensaje)
    if #cleanMsg == 0 and not cleanImg then
        return cb(false, string.format(Config.Textos.mensajeInvalido, Config.Limites.maxLongitudMensaje))
    end

    MySQL.Async.fetchAll(
        'SELECT id, autor_identifier, admin_asignado_identifier, estado FROM reports WHERE id = @id LIMIT 1',
        { ['@id'] = reportId },
        function(rows)
            local report = rows and rows[1]
            if not report then
                return cb(false, Config.Textos.reporteNoEncontrado)
            end
            if report.estado == 'cerrado' or report.estado == 'resuelto' then
                return cb(false, Config.Textos.reporteYaCerrado)
            end
            if not ReportsSystem.CanAccessReport(src, report) then
                return cb(false, Config.Textos.sinPermisos)
            end

            local senderName = player.isStaff and player.fivemName or player.name
            MySQL.Async.insert(
                'INSERT INTO reports_messages (report_id, autor_identifier, autor_name, es_staff, mensaje, imagen_url, fecha) VALUES (@report_id, @autor_identifier, @autor_name, @es_staff, @mensaje, @imagen_url, NOW())',
                {
                    ['@report_id'] = reportId,
                    ['@autor_identifier'] = player.identifier,
                    ['@autor_name'] = senderName,
                    ['@es_staff'] = player.isStaff and 1 or 0,
                    ['@mensaje'] = cleanMsg,
                    ['@imagen_url'] = cleanImg
                },
                function(msgId)
                    local msgObj = {
                        id = msgId,
                        report_id = reportId,
                        autor_server_id = src,
                        autor_identifier = player.identifier,
                        autor_name = senderName,
                        es_staff = player.isStaff and 1 or 0,
                        mensaje = cleanMsg,
                        imagen_url = cleanImg,
                        fecha = os.date('%Y-%m-%d %H:%M:%S')
                    }

                    ReportsSystem.AddLog(
                        reportId,
                        'mensaje',
                        string.format('%s envió un mensaje.', senderName),
                        senderName
                    )

                    ReportsSystem.NotifyReportParticipants(report, 'reports:newMessage', msgObj)

                    -- Alertas dirigidas: staff responde -> autor e invitados; jugador responde -> admin asignado (o todo el staff)
                    local alertTitle = string.format('RESPUESTA EN TICKET #%d', reportId)
                    local alertMsg = string.format('%s: %s', senderName, cleanMsg)
                    if player.isStaff and player.staffMode then
                        local authorSrc = ReportsSystem.GetPlayerSourceByIdentifier(report.autor_identifier)
                        if authorSrc and authorSrc ~= src then
                            ReportsSystem.SendAlert(authorSrc, alertTitle, alertMsg, 'info')
                        end
                        for identifier, _ in pairs(ReportsSystem.Invitados[reportId] or {}) do
                            local invSrc = ReportsSystem.GetPlayerSourceByIdentifier(identifier)
                            if invSrc and invSrc ~= src then
                                ReportsSystem.SendAlert(invSrc, alertTitle, alertMsg, 'info')
                            end
                        end
                    else
                        local adminSrc = report.admin_asignado_identifier and ReportsSystem.GetPlayerSourceByIdentifier(report.admin_asignado_identifier) or nil
                        if adminSrc and adminSrc ~= src then
                            ReportsSystem.SendAlert(adminSrc, alertTitle, alertMsg, 'warning')
                        elseif not adminSrc then
                            for _, staff in ipairs(ReportsSystem.GetOnlineStaff()) do
                                if staff.source ~= src then
                                    ReportsSystem.SendAlert(staff.source, alertTitle, alertMsg, 'warning')
                                end
                            end
                        end
                    end

                    cb(true, msgObj)
                end
            )
        end
    )
end

--- Asigna un ticket al staff que ejecuta la acción y cambia estado a 'atendiendo'.
---@param src number
---@param reportId number
---@param cb function(ok: boolean, msg: string)
function ReportsSystem.AssignReport(src, reportId, cb)
    if not ReportsSystem.IsStaff(src) then
        return cb(false, Config.Textos.sinPermisos)
    end

    local staff = ReportsSystem.GetPlayerData(src)
    reportId = tonumber(reportId)
    if not staff or not reportId then
        return cb(false, Config.Textos.reporteNoEncontrado)
    end

    MySQL.Async.fetchAll(
        'SELECT id, autor_identifier, estado FROM reports WHERE id = @id LIMIT 1',
        { ['@id'] = reportId },
        function(rows)
            local report = rows and rows[1]
            if not report then
                return cb(false, Config.Textos.reporteNoEncontrado)
            end
            if report.estado == 'cerrado' or report.estado == 'resuelto' then
                return cb(false, Config.Textos.reporteYaCerrado)
            end
            if report.estado ~= 'abierto' then
                return cb(false, 'Este reporte ya está siendo atendido por otro staff.')
            end

            MySQL.Async.execute(
                'UPDATE reports SET estado = "atendiendo", admin_asignado_identifier = @admin_id, admin_asignado_name = @admin_name WHERE id = @id AND estado = "abierto"',
                {
                    ['@admin_id'] = staff.identifier,
                    ['@admin_name'] = staff.fivemName,
                    ['@id'] = reportId
                },
                function(affectedRows)
                    if not affectedRows or affectedRows == 0 then
                        TriggerClientEvent('reports:updateList', src, { reason = 'sync', reportId = reportId })
                        return cb(false, 'Este reporte ya fue tomado por otro staff o está cerrado.')
                    end
                    ReportsSystem.AddLog(
                        reportId,
                        'asignar',
                        string.format('Asignado a %s.', staff.fivemName),
                        staff.fivemName
                    )

                    -- Insertar mensaje divisor en el chat: "X staff está tomando tu reporte"
                    local staffDisplay = staff.fivemName
                    local dividerText = string.format('__SYSTEM_ATTEND__:%s está tomando tu reporte', staffDisplay)
                    MySQL.Async.insert(
                        'INSERT INTO reports_messages (report_id, autor_identifier, autor_name, es_staff, mensaje, fecha) VALUES (@report_id, @autor_identifier, @autor_name, 1, @mensaje, NOW())',
                        {
                            ['@report_id'] = reportId,
                            ['@autor_identifier'] = staff.identifier,
                            ['@autor_name'] = staff.fivemName,
                            ['@mensaje'] = dividerText
                        },
                        function(msgId)
                            ReportsSystem.NotifyReportParticipants(report, 'reports:newMessage', {
                                id = msgId,
                                report_id = reportId,
                                autor_identifier = staff.identifier,
                                autor_name = staff.fivemName,
                                es_staff = 1,
                                mensaje = dividerText,
                                fecha = os.date('%Y-%m-%d %H:%M:%S')
                            })
                        end
                    )

                    local authorSrc = ReportsSystem.GetPlayerSourceByIdentifier(report.autor_identifier)
                    if authorSrc and authorSrc ~= src then
                        ReportsSystem.SendAlert(
                            authorSrc,
                            string.format('TICKET #%d', reportId),
                            string.format('Un Staff lo está atendiendo (%s).', staff.fivemName),
                            'warning'
                        )
                    end

                    ReportsSystem.NotifyReportParticipants(report, 'reports:ticketUpdated', { reportId = reportId, estado = 'atendiendo', admin_asignado_name = staff.fivemName })
                    ReportsSystem.NotifyOnlineStaff('reports:updateList', { reason = 'assigned', reportId = reportId })
                    if authorSrc then
                        TriggerClientEvent('reports:updateList', authorSrc, { reason = 'assigned', reportId = reportId })
                    end

                    cb(true, 'Reporte asignado.')
                end
            )
        end
    )
end

--- Cambia la etiqueta de un ticket (solo staff).
---@param src number
---@param reportId number
---@param etiqueta string
---@param cb function(ok: boolean, msg: string)
function ReportsSystem.SetTag(src, reportId, etiqueta, cb)
    if not ReportsSystem.IsStaff(src) then
        return cb(false, Config.Textos.sinPermisos)
    end

    local staff = ReportsSystem.GetPlayerData(src)
    reportId = tonumber(reportId)
    local cleanTag = ReportsSystem.SanitizeText(etiqueta, 64)
    if not staff or not reportId or cleanTag == '' then
        return cb(false, Config.Textos.reporteNoEncontrado)
    end

    MySQL.Async.fetchAll(
        'SELECT id, autor_identifier, estado FROM reports WHERE id = @id LIMIT 1',
        { ['@id'] = reportId },
        function(rows)
            local report = rows and rows[1]
            if not report then
                return cb(false, Config.Textos.reporteNoEncontrado)
            end
            if report.estado == 'cerrado' or report.estado == 'resuelto' then
                return cb(false, Config.Textos.reporteYaCerrado)
            end

            MySQL.Async.execute(
                'UPDATE reports SET etiqueta = @etiqueta WHERE id = @id AND estado IN ("abierto", "atendiendo")',
                { ['@etiqueta'] = cleanTag, ['@id'] = reportId },
                function(affectedRows)
                    if not affectedRows or affectedRows == 0 then
                        TriggerClientEvent('reports:updateList', src, { reason = 'sync', reportId = reportId })
                        return cb(false, Config.Textos.reporteYaCerrado)
                    end
                    ReportsSystem.AddLog(
                        reportId,
                        'etiqueta',
                        string.format('Etiqueta cambiada a "%s".', cleanTag),
                        staff.fivemName
                    )

                    ReportsSystem.NotifyReportParticipants(report, 'reports:ticketUpdated', { reportId = reportId, etiqueta = cleanTag })
                    ReportsSystem.NotifyOnlineStaff('reports:updateList', { reason = 'tag', reportId = reportId })
                    cb(true, string.format(Config.Textos.etiquetaActualizada, cleanTag))
                end
            )
        end
    )
end

--- Crea una nueva etiqueta disponible (solo staff).
---@param src number
---@param tagName string
---@param cb function(ok: boolean, data: any)
function ReportsSystem.CreateTag(src, tagName, cb)
    if not ReportsSystem.IsStaff(src) then
        return cb(false, Config.Textos.sinPermisos)
    end

    local clean = ReportsSystem.SanitizeText(tagName, 40)
    if #clean < 2 then
        return cb(false, 'La etiqueta debe tener al menos 2 caracteres.')
    end

    local lowerNew = clean:lower()
    for _, existing in ipairs(ReportsSystem.Etiquetas) do
        if existing:lower() == lowerNew then
            return cb(false, 'Esa etiqueta ya existe.')
        end
    end

    MySQL.Async.execute('INSERT INTO reports_tags (nombre) VALUES (@nombre)', { ['@nombre'] = clean }, function()
        ReportsSystem.Etiquetas[#ReportsSystem.Etiquetas + 1] = clean
        TriggerClientEvent('reports:tagsUpdated', -1, ReportsSystem.Etiquetas)
        cb(true, ReportsSystem.Etiquetas)
    end)
end

--- Elimina una etiqueta de la lista disponible (solo staff).
---@param src number
---@param tagName string
---@param cb function(ok: boolean, data: any)
function ReportsSystem.DeleteTag(src, tagName, cb)
    if not ReportsSystem.IsStaff(src) then
        return cb(false, Config.Textos.sinPermisos)
    end

    local clean = ReportsSystem.SanitizeText(tagName, 40)
    if #clean == 0 then
        return cb(false, 'Etiqueta inválida.')
    end

    MySQL.Async.execute('DELETE FROM reports_tags WHERE nombre = @nombre', { ['@nombre'] = clean }, function()
        local updated = {}
        for _, existing in ipairs(ReportsSystem.Etiquetas) do
            if existing ~= clean then
                updated[#updated + 1] = existing
            end
        end
        ReportsSystem.Etiquetas = updated
        TriggerClientEvent('reports:tagsUpdated', -1, ReportsSystem.Etiquetas)
        cb(true, ReportsSystem.Etiquetas)
    end)
end

--- Invita a un jugador online a participar en el chat de un ticket (solo staff).
---@param src number
---@param reportId number
---@param targetSrc number
---@param cb function(ok: boolean, msg: string)
function ReportsSystem.InvitePlayer(src, reportId, targetSrc, cb)
    if not ReportsSystem.IsStaff(src) then
        return cb(false, Config.Textos.sinPermisos)
    end

    local staff = ReportsSystem.GetPlayerData(src)
    reportId = tonumber(reportId)
    targetSrc = tonumber(targetSrc)
    local target = targetSrc and ReportsSystem.GetPlayerData(targetSrc) or nil

    if not target then
        return cb(false, Config.Textos.jugadorNoOnline)
    end

    MySQL.Async.fetchAll(
        'SELECT id, autor_identifier, estado FROM reports WHERE id = @id LIMIT 1',
        { ['@id'] = reportId },
        function(rows)
            local report = rows and rows[1]
            if not report then
                return cb(false, Config.Textos.reporteNoEncontrado)
            end
            if report.estado == 'cerrado' or report.estado == 'resuelto' then
                return cb(false, Config.Textos.reporteYaCerrado)
            end

            ReportsSystem.Invitados[reportId] = ReportsSystem.Invitados[reportId] or {}
            ReportsSystem.Invitados[reportId][target.identifier] = {
                identifier = target.identifier,
                name = target.name,
                source = target.source
            }

            MySQL.Async.execute(
                'INSERT INTO reports_invited (report_id, identifier, name) VALUES (@report_id, @identifier, @name) ON DUPLICATE KEY UPDATE name = @name',
                {
                    ['@report_id'] = reportId,
                    ['@identifier'] = target.identifier,
                    ['@name'] = target.name
                }
            )

            ReportsSystem.AddLog(
                reportId,
                'mensaje',
                string.format('%s invitó a %s al ticket.', staff.fivemName, target.name),
                staff.fivemName
            )

            ReportsSystem.NotifyPlayer(target.source, string.format('Fuiste invitado al reporte #%d.', reportId), 'inform')
            ReportsSystem.NotifyReportParticipants(report, 'reports:ticketUpdated', { reportId = reportId, invitado = target.name })
            cb(true, string.format(Config.Textos.jugadorInvitado, target.name, reportId))
        end
    )
end

--- Cambia el nombre/título de un reporte (solo staff).
---@param src number
---@param reportId number
---@param newTitle string
---@param cb function(ok: boolean, msg: string)
function ReportsSystem.RenameReport(src, reportId, newTitle, cb)
    if not ReportsSystem.IsStaff(src) then
        return cb(false, Config.Textos.sinPermisos)
    end

    local staff = ReportsSystem.GetPlayerData(src)
    reportId = tonumber(reportId)
    local cleanTitle = ReportsSystem.SanitizeText(newTitle, Config.Limites.maxLongitudTitulo)
    if not staff or not reportId then
        return cb(false, Config.Textos.reporteNoEncontrado)
    end
    if #cleanTitle < 3 then
        return cb(false, string.format(Config.Textos.tituloInvalido, Config.Limites.maxLongitudTitulo))
    end

    MySQL.Async.fetchAll(
        'SELECT id, autor_identifier, titulo, estado FROM reports WHERE id = @id LIMIT 1',
        { ['@id'] = reportId },
        function(rows)
            local report = rows and rows[1]
            if not report then
                return cb(false, Config.Textos.reporteNoEncontrado)
            end
            if report.estado == 'cerrado' or report.estado == 'resuelto' then
                return cb(false, Config.Textos.reporteYaCerrado)
            end

            MySQL.Async.execute(
                'UPDATE reports SET titulo = @titulo WHERE id = @id AND estado IN ("abierto", "atendiendo")',
                { ['@titulo'] = cleanTitle, ['@id'] = reportId },
                function(affectedRows)
                    if not affectedRows or affectedRows == 0 then
                        TriggerClientEvent('reports:updateList', src, { reason = 'sync', reportId = reportId })
                        return cb(false, Config.Textos.reporteYaCerrado)
                    end
                    ReportsSystem.AddLog(
                        reportId,
                        'etiqueta',
                        string.format('%s cambió el título a "%s".', staff.fivemName, cleanTitle),
                        staff.fivemName
                    )
                    ReportsSystem.NotifyReportParticipants(report, 'reports:ticketUpdated', { reportId = reportId, titulo = cleanTitle })
                    ReportsSystem.NotifyOnlineStaff('reports:updateList', { reason = 'rename', reportId = reportId })
                    cb(true, 'Título del reporte actualizado.')
                end
            )
        end
    )
end

--- Cierra o marca como resuelto un ticket (cualquier staff, o el propio autor para cerrar).
---@param src number
---@param reportId number
---@param resolved boolean true = 'resuelto', false = 'cerrado'
---@param cb function(ok: boolean, msg: string)
function ReportsSystem.CloseReport(src, reportId, resolved, cb)
    local actor = ReportsSystem.GetPlayerData(src)
    reportId = tonumber(reportId)
    if not actor or not reportId then
        return cb(false, Config.Textos.reporteNoEncontrado)
    end

    if resolved and not actor.isStaff then
        return cb(false, Config.Textos.sinPermisos)
    end

    local nuevoEstado = resolved and 'resuelto' or 'cerrado'
    local tipoEvento = resolved and 'resolver' or 'cerrar'

    MySQL.Async.fetchAll(
        [[
            SELECT id, titulo, autor_identifier, autor_name, estado,
                   admin_asignado_identifier, admin_asignado_name,
                   TIMESTAMPDIFF(SECOND, fecha_creacion, NOW()) AS duracion_segundos
            FROM reports
            WHERE id = @id
            LIMIT 1
        ]],
        { ['@id'] = reportId },
        function(rows)
            local report = rows and rows[1]
            if not report then
                return cb(false, Config.Textos.reporteNoEncontrado)
            end
            if report.estado == 'cerrado' or report.estado == 'resuelto' then
                return cb(false, Config.Textos.reporteYaCerrado)
            end
            if not actor.isStaff and report.autor_identifier ~= actor.identifier then
                return cb(false, Config.Textos.sinPermisos)
            end

            local adminId = actor.isStaff and actor.identifier or report.admin_asignado_identifier
            local actorDisplay = actor.isStaff and actor.fivemName or actor.name
            local adminName = actor.isStaff and actor.fivemName or report.admin_asignado_name

            MySQL.Async.execute(
                [[
                    UPDATE reports
                    SET estado = @estado,
                        fecha_cierre = NOW(),
                        admin_asignado_identifier = COALESCE(admin_asignado_identifier, @admin_id),
                        admin_asignado_name = COALESCE(admin_asignado_name, @admin_name)
                    WHERE id = @id AND estado IN ("abierto", "atendiendo")
                ]],
                {
                    ['@estado'] = nuevoEstado,
                    ['@admin_id'] = adminId,
                    ['@admin_name'] = adminName,
                    ['@id'] = reportId
                },
                function(affectedRows)
                    if not affectedRows or affectedRows == 0 then
                        TriggerClientEvent('reports:updateList', src, { reason = 'sync', reportId = reportId })
                        return cb(false, Config.Textos.reporteYaCerrado)
                    end
                    ReportsSystem.AddLog(
                        reportId,
                        tipoEvento,
                        string.format('Ticket marcado como %s por %s.', nuevoEstado, actorDisplay),
                        actorDisplay
                    )

                    -- Hook para server/stats.lua:
                    -- Resueltos: el staff atendió y cerró el ticket
                    -- Cerrados: el staff cerró un ticket atendido por otro
                    -- Inacabados: al staff asignado se lo cerró otra persona
                    if ReportsSystem.RecordStaffCloseStat then
                        local duracion = tonumber(report.duracion_segundos) or 0
                        local assignedId = report.admin_asignado_identifier
                        local assignedName = report.admin_asignado_name

                        if actor.isStaff then
                            if not assignedId or assignedId == actor.identifier then
                                ReportsSystem.RecordStaffCloseStat(actor.identifier, actor.fivemName, 'resuelto', duracion)
                            else
                                ReportsSystem.RecordStaffCloseStat(actor.identifier, actor.fivemName, 'cerrado', duracion)
                                ReportsSystem.RecordStaffCloseStat(assignedId, assignedName or 'Staff', 'inacabado', 0)
                            end
                        elseif assignedId then
                            ReportsSystem.RecordStaffCloseStat(assignedId, assignedName or 'Staff', 'inacabado', 0)
                        end
                    end

                    local authorSrc = ReportsSystem.GetPlayerSourceByIdentifier(report.autor_identifier)
                    if authorSrc then
                        local msg = resolved
                            and string.format(Config.Textos.reporteResuelto, reportId)
                            or string.format(Config.Textos.reporteCerrado, reportId)
                        ReportsSystem.NotifyPlayer(authorSrc, msg, 'success')
                        TriggerClientEvent('reports:updateList', authorSrc, { reason = nuevoEstado, reportId = reportId })
                    end

                    ReportsSystem.NotifyReportParticipants(report, 'reports:ticketUpdated', { reportId = reportId, estado = nuevoEstado })
                    ReportsSystem.NotifyOnlineStaff('reports:updateList', { reason = nuevoEstado, reportId = reportId })

                    -- Limpiar invitados en memoria y BD al cerrar
                    ReportsSystem.Invitados[reportId] = nil
                    MySQL.Async.execute('DELETE FROM reports_invited WHERE report_id = @id', { ['@id'] = reportId })

                    ReportsSystem.SendDiscordWebhook(
                        string.format('Reporte #%d %s', reportId, nuevoEstado:upper()),
                        string.format('**Título:** %s\n**Cerrado por:** %s', report.titulo, actor.name),
                        Config.Discord.colorCerrado
                    )

                    cb(true, resolved and string.format(Config.Textos.reporteResuelto, reportId) or string.format(Config.Textos.reporteCerrado, reportId))
                end
            )
        end
    )
end

AddEventHandler('playerDropped', function()
    local src = source
    local xPlayer = ESX.GetPlayerFromId(src)
    if xPlayer then
        ReportsSystem.CreatingReportLock[xPlayer.getIdentifier()] = nil
    end
end)

AddEventHandler('txAdmin:events:serverShuttingDown', function()
    closeAllOpenTickets('Ticket cerrado automáticamente por cierre del servidor.')
end)

AddEventHandler('onResourceStop', function(resourceName)
    if resourceName ~= GetCurrentResourceName() then return end
    closeAllOpenTickets('Ticket cerrado automáticamente al detener el servidor.')
end)
