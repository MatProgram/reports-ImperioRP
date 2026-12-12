ReportsSystem = ReportsSystem or {}

MySQL.ready(function()
    MySQL.Async.execute([[
        CREATE TABLE IF NOT EXISTS `staff_stars` (
            `id` INT UNSIGNED NOT NULL AUTO_INCREMENT,
            `identifier` VARCHAR(64) NOT NULL,
            `staff_name` VARCHAR(100) NOT NULL,
            `week_label` VARCHAR(64) NOT NULL,
            `total_closed` INT UNSIGNED NOT NULL DEFAULT 0,
            `awarded_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
            PRIMARY KEY (`id`),
            INDEX `idx_staff_stars_id` (`identifier`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    ]])
end)

local function awardWeeklyTopStar(cb)
    MySQL.Async.fetchAll(
        [[
            SELECT identifier, name, (reportes_resueltos + reportes_cerrados) AS total_done
            FROM staff_stats
            ORDER BY total_done DESC, tiempo_total_resolucion_segundos ASC
            LIMIT 1
        ]],
        {},
        function(rows)
            local top = rows and rows[1]
            if not top or (tonumber(top.total_done) or 0) <= 0 then
                if cb then cb(false) end
                return
            end
            MySQL.Async.insert(
                'INSERT INTO staff_stars (identifier, staff_name, week_label, total_closed, awarded_at) VALUES (@id, @name, @week, @total, NOW())',
                {
                    ['@id'] = top.identifier,
                    ['@name'] = top.name or 'Staff',
                    ['@week'] = os.date('%d/%m/%Y'),
                    ['@total'] = tonumber(top.total_done) or 0
                },
                function()
                    if cb then cb(true, top) end
                end
            )
        end
    )
end

--- Registra o actualiza las estadísticas de un admin al cerrar/resolver un ticket.
---@param identifier string
---@param name string
---@param statType 'resuelto'|'cerrado'|'inacabado'
---@param duracionSegundos number
function ReportsSystem.RecordStaffCloseStat(identifier, name, statType, duracionSegundos)
    if not identifier or identifier == '' then return end

    local duracion = math.max(0, math.floor(tonumber(duracionSegundos) or 0))
    local incResuelto = statType == 'resuelto' and 1 or 0
    local incCerrado = statType == 'cerrado' and 1 or 0
    local incInacabado = statType == 'inacabado' and 1 or 0
    local addDuracion = (statType == 'inacabado') and 0 or duracion
    local adminName = ReportsSystem.SanitizeText(name or 'Staff', 100)

    MySQL.Async.execute(
        [[
            INSERT INTO staff_stats (
                identifier,
                name,
                reportes_resueltos,
                reportes_cerrados,
                reportes_inacabados,
                tiempo_total_resolucion_segundos,
                tiempo_mas_corto_segundos,
                tiempo_mas_largo_segundos
            ) VALUES (
                @identifier,
                @name,
                @inc_resuelto,
                @inc_cerrado,
                @inc_inacabado,
                @add_duracion,
                @min_duracion,
                @max_duracion
            )
            ON DUPLICATE KEY UPDATE
                name = @name,
                reportes_resueltos = reportes_resueltos + @inc_resuelto,
                reportes_cerrados = reportes_cerrados + @inc_cerrado,
                reportes_inacabados = reportes_inacabados + @inc_inacabado,
                tiempo_total_resolucion_segundos = tiempo_total_resolucion_segundos + @add_duracion,
                tiempo_mas_corto_segundos = CASE
                    WHEN @min_duracion IS NULL THEN tiempo_mas_corto_segundos
                    WHEN tiempo_mas_corto_segundos IS NULL THEN @min_duracion
                    ELSE LEAST(tiempo_mas_corto_segundos, @min_duracion)
                END,
                tiempo_mas_largo_segundos = CASE
                    WHEN @max_duracion IS NULL THEN tiempo_mas_largo_segundos
                    WHEN tiempo_mas_largo_segundos IS NULL THEN @max_duracion
                    ELSE GREATEST(tiempo_mas_largo_segundos, @max_duracion)
                END
        ]],
        {
            ['@identifier'] = identifier,
            ['@name'] = adminName,
            ['@inc_resuelto'] = incResuelto,
            ['@inc_cerrado'] = incCerrado,
            ['@inc_inacabado'] = incInacabado,
            ['@add_duracion'] = addDuracion,
            ['@min_duracion'] = (statType == 'inacabado') and nil or duracion,
            ['@max_duracion'] = (statType == 'inacabado') and nil or duracion
        }
    )
end

--- Obtiene los datos agregados y por admin desde la BD (uso interno).
---@param cb function(ok: boolean, data: table)
local function computeStatsData(cb)
    MySQL.Async.fetchAll(
        [[
            SELECT identifier,
                   name,
                   reportes_resueltos,
                   reportes_cerrados,
                   reportes_inacabados,
                   tiempo_total_resolucion_segundos,
                   tiempo_mas_corto_segundos,
                   tiempo_mas_largo_segundos
            FROM staff_stats
            ORDER BY (reportes_resueltos + reportes_cerrados) DESC, name ASC
        ]],
        {},
        function(statRows)
            MySQL.Async.fetchAll(
                [[
                    SELECT admin_asignado_identifier AS identifier,
                           MAX(admin_asignado_name) AS name,
                           COUNT(*) AS inacabados
                    FROM reports
                    WHERE estado = 'atendiendo' AND admin_asignado_identifier IS NOT NULL
                    GROUP BY admin_asignado_identifier
                ]],
                {},
                function(openRows)
                    local inacabadosMap = {}
                    local extraAdmins = {}

                    for _, row in ipairs(openRows or {}) do
                        inacabadosMap[row.identifier] = {
                            count = tonumber(row.inacabados) or 0,
                            name = row.name or 'Staff'
                        }
                    end

                    local admins = {}
                    local seenIdentifiers = {}

                    local totalResueltos = 0
                    local totalCerrados = 0
                    local totalInacabados = 0
                    local totalSegundos = 0
                    local totalFinalizados = 0
                    local minGlobal = nil
                    local maxGlobal = nil

                    local function pushAdmin(entry)
                        local resueltos = tonumber(entry.reportes_resueltos) or 0
                        local cerrados = tonumber(entry.reportes_cerrados) or 0
                        local inacabados = tonumber(entry.reportes_inacabados) or 0
                        local sumaSegundos = tonumber(entry.tiempo_total_resolucion_segundos) or 0
                        local finalizados = resueltos + cerrados
                        local promedio = finalizados > 0 and math.floor(sumaSegundos / finalizados) or 0
                        local minSec = entry.tiempo_mas_corto_segundos and tonumber(entry.tiempo_mas_corto_segundos) or nil
                        local maxSec = entry.tiempo_mas_largo_segundos and tonumber(entry.tiempo_mas_largo_segundos) or nil

                        admins[#admins + 1] = {
                            identifier = entry.identifier,
                            name = entry.name,
                            reportes_resueltos = resueltos,
                            reportes_cerrados = cerrados,
                            reportes_inacabados = inacabados,
                            tiempo_mas_corto_segundos = minSec or 0,
                            tiempo_promedio_segundos = promedio,
                            tiempo_mas_largo_segundos = maxSec or 0
                        }

                        totalResueltos = totalResueltos + resueltos
                        totalCerrados = totalCerrados + cerrados
                        totalInacabados = totalInacabados + inacabados
                        totalSegundos = totalSegundos + sumaSegundos
                        totalFinalizados = totalFinalizados + finalizados

                        if minSec ~= nil and (minGlobal == nil or minSec < minGlobal) then
                            minGlobal = minSec
                        end
                        if maxSec ~= nil and (maxGlobal == nil or maxSec > maxGlobal) then
                            maxGlobal = maxSec
                        end
                    end

                    for _, row in ipairs(statRows or {}) do
                        seenIdentifiers[row.identifier] = true
                        row.reportes_inacabados = tonumber(row.reportes_inacabados) or 0
                        pushAdmin(row)
                    end

                    for identifier, info in pairs(inacabadosMap) do
                        if not seenIdentifiers[identifier] then
                            extraAdmins[#extraAdmins + 1] = {
                                identifier = identifier,
                                name = info.name,
                                reportes_resueltos = 0,
                                reportes_cerrados = 0,
                                reportes_inacabados = info.count,
                                tiempo_total_resolucion_segundos = 0,
                                tiempo_mas_corto_segundos = nil,
                                tiempo_mas_largo_segundos = nil
                            }
                        end
                    end

                    for _, extra in ipairs(extraAdmins) do
                        pushAdmin(extra)
                    end

                    local globalStats = {
                        name = 'Todos los administradores',
                        reportes_resueltos = totalResueltos,
                        reportes_cerrados = totalCerrados,
                        reportes_inacabados = totalInacabados,
                        tiempo_mas_corto_segundos = minGlobal or 0,
                        tiempo_promedio_segundos = totalFinalizados > 0 and math.floor(totalSegundos / totalFinalizados) or 0,
                        tiempo_mas_largo_segundos = maxGlobal or 0
                    }

                    MySQL.Async.fetchAll(
                        [[
                            SELECT identifier,
                                   MAX(staff_name) AS name,
                                   COUNT(*) AS stars,
                                   GROUP_CONCAT(CONCAT(DATE_FORMAT(awarded_at, '%d/%m/%Y'), ' (', total_closed, ')') ORDER BY awarded_at DESC SEPARATOR '|') AS dates
                            FROM staff_stars
                            GROUP BY identifier
                            ORDER BY stars DESC, name ASC
                        ]],
                        {},
                        function(starRows)
                            local totalStars = 0
                            local starsList = {}
                            for _, sr in ipairs(starRows or {}) do
                                local stCount = tonumber(sr.stars) or 0
                                totalStars = totalStars + stCount
                                local dateItems = {}
                                if type(sr.dates) == 'string' and sr.dates ~= '' then
                                    for part in sr.dates:gmatch('[^|]+') do
                                        dateItems[#dateItems + 1] = part
                                    end
                                end
                                starsList[#starsList + 1] = {
                                    identifier = sr.identifier,
                                    name = sr.name or 'Staff',
                                    stars = stCount,
                                    dates = dateItems
                                }
                            end

                            cb(true, {
                                global = globalStats,
                                admins = admins,
                                stars = {
                                    totalStars = totalStars,
                                    staffAwarded = #starsList,
                                    list = starsList
                                }
                            })
                        end
                    )
                end
            )
        end
    )
end

--- Obtiene estadísticas por administrador y agregado global (solo staff).
---@param src number
---@param cb function(ok: boolean, data: table|string)
function ReportsSystem.GetStats(src, cb)
    if not ReportsSystem.IsStaff(src) then
        return cb(false, Config.Textos.sinPermisos)
    end
    computeStatsData(cb)
end

-- ============================================================================
-- REINICIO DE REPORTES IC (SOLO RANGOS ALTOS)
-- ============================================================================

local function executeResetDatabase(resetStats, cb)
    MySQL.Async.execute('DELETE FROM reports', {}, function()
        MySQL.Async.execute('ALTER TABLE reports AUTO_INCREMENT = 1', {}, function()
            ReportsSystem.Invitados = {}
            if resetStats then
                awardWeeklyTopStar(function()
                    MySQL.Async.execute('DELETE FROM staff_stats', {}, function()
                        TriggerClientEvent('reports:updateList', -1, { reason = 'reset' })
                        if cb then cb(true) end
                    end)
                end)
            else
                TriggerClientEvent('reports:updateList', -1, { reason = 'reset' })
                if cb then cb(true) end
            end
        end)
    end)
end

--- Reinicia todos los reportes (y opcionalmente las estadísticas) desde el juego.
---@param src number
---@param resetStats boolean
---@param cb function(ok: boolean, msg: string)
function ReportsSystem.ResetAllReports(src, resetStats, cb)
    if not ReportsSystem.CanResetData(src) then
        return cb(false, Config.Textos.sinPermisos)
    end

    local staff = ReportsSystem.GetPlayerData(src)
    executeResetDatabase(resetStats == true, function()
        ReportsSystem.NotifyOnlineStaff('ox_lib:notify', {
            title = 'Administración',
            description = string.format(
                '%s reinició los reportes%s.',
                staff and staff.fivemName or 'Staff',
                resetStats and ' y las estadísticas' or ''
            ),
            type = 'warning'
        })
        cb(true, resetStats and 'Reportes y estadísticas reiniciados.' or 'Reportes reiniciados correctamente.')
    end)
end

--- Reinicia todo el historial del chat interno de staff (solo rangos con puedeReiniciar).
---@param src number
---@param cb function(ok: boolean, msg: string)
function ReportsSystem.ResetStaffChat(src, cb)
    if not ReportsSystem.CanResetData(src) then
        return cb(false, Config.Textos.sinPermisos)
    end

    local staff = ReportsSystem.GetPlayerData(src)
    MySQL.Async.execute('DELETE FROM staff_chat_messages', {}, function()
        MySQL.Async.execute('ALTER TABLE staff_chat_messages AUTO_INCREMENT = 1', {}, function()
            ReportsSystem.NotifyOnlineStaff('reports:staffChatCleared', {})
            ReportsSystem.NotifyOnlineStaff('ox_lib:notify', {
                title = 'Administración',
                description = string.format('%s reinició el chat interno de staff.', staff and staff.fivemName or 'Staff'),
                type = 'warning'
            })
            cb(true, 'Chat interno de staff reiniciado.')
        end)
    end)
end

-- ============================================================================
-- INFORME PROGRAMADO POR WEBHOOK
-- ============================================================================

local SCHEDULE_FILE = 'schedule.json'
local DAY_NAME_TO_WDAY = {
    domingo = 1,
    lunes = 2,
    martes = 3,
    miercoles = 4,
    ['miércoles'] = 4,
    jueves = 5,
    viernes = 6,
    sabado = 7,
    ['sábado'] = 7
}

local function formatSecondsShort(sec)
    sec = math.max(0, math.floor(tonumber(sec) or 0))
    if sec < 60 then return string.format('%ds', sec) end
    local mins = math.floor(sec / 60)
    local rem = sec % 60
    if mins < 60 then return string.format('%dm %ds', mins, rem) end
    return string.format('%dh %dm', math.floor(mins / 60), mins % 60)
end

function ReportsSystem.GetScheduleConfig()
    local defaults = Config.InformeProgramado or {}
    local cfg = {
        habilitado = defaults.habilitado == true,
        dia = tostring(defaults.dia or 'domingo'):lower(),
        hora = tostring(defaults.hora or '23:59'),
        webhook = tostring(defaults.webhook or ''),
        reiniciarDespues = defaults.reiniciarDespues == true
    }

    local raw = LoadResourceFile(GetCurrentResourceName(), SCHEDULE_FILE)
    if raw and raw ~= '' then
        local ok, decoded = pcall(json.decode, raw)
        if ok and type(decoded) == 'table' then
            if type(decoded.habilitado) == 'boolean' then cfg.habilitado = decoded.habilitado end
            if type(decoded.dia) == 'string' and DAY_NAME_TO_WDAY[decoded.dia:lower()] then
                cfg.dia = decoded.dia:lower()
            end
            if type(decoded.hora) == 'string' and decoded.hora:match('^%d%d:%d%d$') then
                cfg.hora = decoded.hora
            end
            if type(decoded.webhook) == 'string' then cfg.webhook = decoded.webhook end
            if type(decoded.reiniciarDespues) == 'boolean' then cfg.reiniciarDespues = decoded.reiniciarDespues end
        end
    end

    return cfg
end

function ReportsSystem.SaveScheduleConfig(src, data, cb)
    if not ReportsSystem.CanResetData(src) then
        return cb(false, Config.Textos.sinPermisos)
    end

    data = type(data) == 'table' and data or {}
    local current = ReportsSystem.GetScheduleConfig()

    local dia = tostring(data.dia or current.dia):lower()
    if not DAY_NAME_TO_WDAY[dia] then
        return cb(false, 'Día inválido.')
    end

    local hora = tostring(data.hora or current.hora)
    local hh, mm = hora:match('^(%d%d):(%d%d)$')
    if not hh or tonumber(hh) > 23 or tonumber(mm) > 59 then
        return cb(false, 'Formato de hora inválido (usa HH:MM, ej: 23:59).')
    end

    local canEditWebhook = ReportsSystem.CanResetData(src)
    local nextWebhook = current.webhook or ''
    if canEditWebhook and data.webhook ~= nil then
        nextWebhook = ReportsSystem.SanitizeText(data.webhook, 300)
    end

    local updated = {
        habilitado = data.habilitado == true,
        dia = dia,
        hora = hora,
        webhook = nextWebhook,
        reiniciarDespues = data.reiniciarDespues == true
    }

    SaveResourceFile(GetCurrentResourceName(), SCHEDULE_FILE, json.encode(updated), -1)
    cb(true, updated)
end

--- Envía el informe de reportes atendidos por cada staff al webhook configurado.
---@param cb? function(ok: boolean, msg: string)
function ReportsSystem.SendStatsWebhook(cb)
    local sched = ReportsSystem.GetScheduleConfig()
    local targetWebhook = (sched.webhook and sched.webhook ~= '') and sched.webhook or (Config.Discord and Config.Discord.webhook)

    if not targetWebhook or targetWebhook == '' then
        if cb then cb(false, 'No hay ningún webhook configurado en Config.Discord o InformeProgramado.') end
        return
    end

    computeStatsData(function(ok, stats)
        if not ok or not stats then
            if cb then cb(false, 'Error al consultar las estadísticas.') end
            return
        end

        local g = stats.global
        local lines = {}
        for _, a in ipairs(stats.admins or {}) do
            local totalAtendidos = (a.reportes_resueltos or 0) + (a.reportes_cerrados or 0)
            lines[#lines + 1] = string.format(
                '• **%s** — Atendidos: **%d** (Resueltos: %d | Cerrados: %d | En curso: %d) | Prom: `%s`',
                a.name,
                totalAtendidos,
                a.reportes_resueltos,
                a.reportes_cerrados,
                a.reportes_inacabados,
                formatSecondsShort(a.tiempo_promedio_segundos)
            )
        end

        local adminText = #lines > 0 and table.concat(lines, '\n') or 'Sin actividad registrada.'
        if #adminText > 1000 then
            adminText = adminText:sub(1, 990) .. '\n...'
        end

        local payload = {
            username = (Config.Discord and Config.Discord.botName) or 'Sistema de Soporte',
            avatar_url = (Config.Discord and Config.Discord.avatarUrl ~= '') and Config.Discord.avatarUrl or nil,
            embeds = {
                {
                    title = 'Informe de Reportes Atendidos',
                    description = string.format(
                        '**Resumen Global:**\nResueltos: **%d** | Cerrados: **%d** | Inacabados: **%d**\nPromedio: `%s` | Más corto: `%s` | Más largo: `%s`',
                        g.reportes_resueltos,
                        g.reportes_cerrados,
                        g.reportes_inacabados,
                        formatSecondsShort(g.tiempo_promedio_segundos),
                        formatSecondsShort(g.tiempo_mas_corto_segundos),
                        formatSecondsShort(g.tiempo_mas_largo_segundos)
                    ),
                    color = 3447003,
                    fields = {
                        {
                            name = 'Detalle por Administrador',
                            value = adminText,
                            inline = false
                        }
                    },
                    timestamp = os.date('!%Y-%m-%dT%H:%M:%SZ')
                }
            }
        }

        PerformHttpRequest(targetWebhook, function(statusCode)
            local success = statusCode >= 200 and statusCode < 300
            if success and sched.reiniciarDespues then
                executeResetDatabase(true)
            end
            if cb then
                cb(success, success and 'Informe enviado al webhook correctamente.' or ('Error HTTP al enviar webhook: ' .. tostring(statusCode)))
            end
        end, 'POST', json.encode(payload), {
            ['Content-Type'] = 'application/json'
        })
    end)
end

-- Hilo programador que verifica cada 30s si corresponde enviar el informe semanal
CreateThread(function()
    local lastSentMinuteKey = nil
    while true do
        Wait(30000)
        local sched = ReportsSystem.GetScheduleConfig()
        if sched.habilitado then
            local now = os.date('*t')
            local targetWday = DAY_NAME_TO_WDAY[sched.dia]
            local currentHHMM = string.format('%02d:%02d', now.hour, now.min)
            local minuteKey = string.format('%04d-%02d-%02d %s', now.year, now.month, now.day, currentHHMM)

            if targetWday and now.wday == targetWday and currentHHMM == sched.hora and lastSentMinuteKey ~= minuteKey then
                lastSentMinuteKey = minuteKey
                ReportsSystem.SendStatsWebhook(function(ok, msg)
                    print(('[reports-system] Informe programado: %s (%s)'):format(tostring(ok), tostring(msg)))
                end)
            end
        end
    end
end)
