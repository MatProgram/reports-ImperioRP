local uiOpen = false

-- ============================================================================
-- APERTURA Y CIERRE DEL NUI
-- ============================================================================

local function openUI()
    if uiOpen then return end

    local res = lib.callback.await('reports-system:getInitData', false)
    if not res or not res.ok then
        lib.notify({
            title = 'Soporte',
            description = (res and res.data) or 'No se pudo abrir el sistema de soporte.',
            type = 'error'
        })
        return
    end

    uiOpen = true
    SetNuiFocus(true, true)
    SendNUIMessage({
        action = 'openUI',
        payload = res.data
    })
end

local function closeUI()
    if not uiOpen then return end
    uiOpen = false
    SetNuiFocus(false, false)
    SendNUIMessage({
        action = 'closeUI'
    })
end

-- ============================================================================
-- COMANDOS Y TECLA CONFIGURABLES
-- ============================================================================

local function registerOpenCommands()
    local cmdPrincipal = (Config.Comandos and Config.Comandos.principal) or 'soporte'
    RegisterCommand(cmdPrincipal, function()
        if uiOpen then
            closeUI()
        else
            openUI()
        end
    end, false)

    local cmdAlias = Config.Comandos and Config.Comandos.alias
    if cmdAlias and cmdAlias ~= '' and cmdAlias ~= cmdPrincipal then
        RegisterCommand(cmdAlias, function()
            if uiOpen then
                closeUI()
            else
                openUI()
            end
        end, false)
    end

    local tecla = Config.Comandos and Config.Comandos.tecla
    if tecla and tecla ~= '' then
        RegisterKeyMapping(cmdPrincipal, 'Abrir sistema de soporte / reportes', 'keyboard', tecla)
    end
end

registerOpenCommands()

-- ============================================================================
-- EVENTOS SERVER -> CLIENT
-- ============================================================================

RegisterNetEvent('reports:openUI', function()
    openUI()
end)

RegisterNetEvent('reports:updateList', function(data)
    if not uiOpen then return end
    SendNUIMessage({
        action = 'updateList',
        payload = data or {}
    })
end)

-- Alertas estéticas dirigidas desde el servidor (visibles con el menú cerrado)
RegisterNetEvent('reports:showAlert', function(data)
    if type(data) ~= 'table' then return end
    SendNUIMessage({
        action = 'showAlert',
        payload = {
            title = tostring(data.title or 'SOPORTE'),
            message = tostring(data.message or ''),
            variant = data.variant == 'warning' and 'warning' or 'info'
        }
    })
    PlaySoundFrontend(-1, 'SELECT', 'HUD_FRONTEND_DEFAULT_SOUNDSET', false)
end)

RegisterNetEvent('reports:newMessage', function(msgObj)
    if not uiOpen then return end
    SendNUIMessage({
        action = 'newMessage',
        payload = msgObj or {}
    })
end)

RegisterNetEvent('reports:newLog', function(logObj)
    if not uiOpen then return end
    SendNUIMessage({
        action = 'newLog',
        payload = logObj or {}
    })
end)

RegisterNetEvent('reports:ticketUpdated', function(data)
    if not uiOpen then return end
    SendNUIMessage({
        action = 'ticketUpdated',
        payload = data or {}
    })
end)

RegisterNetEvent('reports:staffChatMessage', function(msgObj)
    if not uiOpen then return end
    SendNUIMessage({
        action = 'staffChatMessage',
        payload = msgObj or {}
    })
end)

RegisterNetEvent('reports:staffChatCleared', function()
    if not uiOpen then return end
    SendNUIMessage({
        action = 'staffChatCleared'
    })
end)

RegisterNetEvent('reports:onlineStaffUpdated', function(staffList)
    if not uiOpen then return end
    SendNUIMessage({
        action = 'onlineStaffUpdated',
        payload = staffList or {}
    })
end)

RegisterNetEvent('reports:tagsUpdated', function(tagsList)
    if not uiOpen then return end
    SendNUIMessage({
        action = 'tagsUpdated',
        payload = tagsList or {}
    })
end)

-- ============================================================================
-- NUI CALLBACKS (CLIENT -> SERVER)
-- ============================================================================

RegisterNUICallback('closeUI', function(_, cb)
    closeUI()
    cb({ ok = true })
end)

RegisterNUICallback('getReports', function(data, cb)
    local res = lib.callback.await('reports-system:getReports', false, data)
    cb(res or { ok = false, data = 'Sin respuesta del servidor.' })
end)

RegisterNUICallback('getReportDetail', function(data, cb)
    local reportId = type(data) == 'table' and data.reportId or data
    local res = lib.callback.await('reports-system:getReportDetail', false, reportId)
    cb(res or { ok = false, data = 'Sin respuesta del servidor.' })
end)

RegisterNUICallback('createReport', function(data, cb)
    data = type(data) == 'table' and data or {}
    local ped = PlayerPedId()
    local coords = GetEntityCoords(ped)
    data.coords = {
        x = coords.x,
        y = coords.y,
        z = coords.z
    }

    local res = lib.callback.await('reports-system:createReport', false, data)
    cb(res or { ok = false, data = 'Sin respuesta del servidor.' })
end)

RegisterNUICallback('sendMessage', function(data, cb)
    local res = lib.callback.await('reports-system:sendMessage', false, data)
    cb(res or { ok = false, data = 'Sin respuesta del servidor.' })
end)

RegisterNUICallback('assignReport', function(data, cb)
    local reportId = type(data) == 'table' and data.reportId or data
    local res = lib.callback.await('reports-system:assignReport', false, reportId)
    cb(res or { ok = false, data = 'Sin respuesta del servidor.' })
end)

RegisterNUICallback('addTag', function(data, cb)
    local res = lib.callback.await('reports-system:addTag', false, data)
    cb(res or { ok = false, data = 'Sin respuesta del servidor.' })
end)

RegisterNUICallback('createTag', function(data, cb)
    local res = lib.callback.await('reports-system:createTag', false, data)
    cb(res or { ok = false, data = 'Sin respuesta del servidor.' })
end)

RegisterNUICallback('deleteTag', function(data, cb)
    local res = lib.callback.await('reports-system:deleteTag', false, data)
    cb(res or { ok = false, data = 'Sin respuesta del servidor.' })
end)

RegisterNUICallback('renameReport', function(data, cb)
    local res = lib.callback.await('reports-system:renameReport', false, data)
    cb(res or { ok = false, data = 'Sin respuesta del servidor.' })
end)

RegisterNUICallback('inviteJugador', function(data, cb)
    local res = lib.callback.await('reports-system:inviteJugador', false, data)
    cb(res or { ok = false, data = 'Sin respuesta del servidor.' })
end)

RegisterNUICallback('closeReport', function(data, cb)
    local reportId = type(data) == 'table' and data.reportId or data
    local res = lib.callback.await('reports-system:closeReport', false, reportId)
    cb(res or { ok = false, data = 'Sin respuesta del servidor.' })
end)

RegisterNUICallback('resolveReport', function(data, cb)
    local reportId = type(data) == 'table' and data.reportId or data
    local res = lib.callback.await('reports-system:resolveReport', false, reportId)
    cb(res or { ok = false, data = 'Sin respuesta del servidor.' })
end)

RegisterNUICallback('getHistorial', function(data, cb)
    local res = lib.callback.await('reports-system:getHistorial', false, data)
    cb(res or { ok = false, data = 'Sin respuesta del servidor.' })
end)

RegisterNUICallback('getStats', function(_, cb)
    local res = lib.callback.await('reports-system:getStats', false)
    cb(res or { ok = false, data = 'Sin respuesta del servidor.' })
end)

RegisterNUICallback('toggleModeracion', function(_, cb)
    local res = lib.callback.await('reports-system:toggleModeracion', false)
    cb(res or { ok = false, data = 'Sin respuesta del servidor.' })
end)

RegisterNUICallback('playerAction', function(data, cb)
    local res = lib.callback.await('reports-system:playerAction', false, data)
    if res and res.data and type(res.data) == 'string' then
        lib.notify({
            title = 'Acción Staff',
            description = res.data,
            type = res.ok and 'success' or 'error'
        })
    end
    cb(res or { ok = false, data = 'Sin respuesta del servidor.' })
end)

RegisterNUICallback('sendStaffChat', function(data, cb)
    local mensaje = type(data) == 'table' and data.mensaje or data
    local res = lib.callback.await('reports-system:sendStaffChat', false, mensaje)
    cb(res or { ok = false, data = 'Sin respuesta del servidor.' })
end)

RegisterNUICallback('getOnlinePlayers', function(data, cb)
    local onlyNearby = type(data) == 'table' and data.onlyNearby == true
    local res = lib.callback.await('reports-system:getOnlinePlayers', false, onlyNearby)
    cb(res or { ok = false, data = {} })
end)

RegisterNUICallback('resetReports', function(data, cb)
    local resetStats = type(data) == 'table' and data.resetStats == true
    local res = lib.callback.await('reports-system:resetReports', false, resetStats)
    cb(res or { ok = false, data = 'Sin respuesta del servidor.' })
end)

RegisterNUICallback('resetStaffChat', function(_, cb)
    local res = lib.callback.await('reports-system:resetStaffChat', false)
    cb(res or { ok = false, data = 'Sin respuesta del servidor.' })
end)

RegisterNUICallback('saveScheduleConfig', function(data, cb)
    local res = lib.callback.await('reports-system:saveScheduleConfig', false, data)
    cb(res or { ok = false, data = 'Sin respuesta del servidor.' })
end)

RegisterNUICallback('sendReportWebhookNow', function(_, cb)
    local res = lib.callback.await('reports-system:sendReportWebhookNow', false)
    cb(res or { ok = false, data = 'Sin respuesta del servidor.' })
end)

RegisterNUICallback('takeScreenshot', function(_, cb)
    if GetResourceState('screenshot-basic') ~= 'started' then
        return cb({
            ok = false,
            data = 'screenshot-basic no está instalado. Podés subir una imagen, pegar una URL o usar Win+Shift+S y Ctrl+V.'
        })
    end

    SendNUIMessage({ action = 'setScreenshotMode', payload = true })
    CreateThread(function()
        Wait(150)
        local okCall, err = pcall(function()
            exports['screenshot-basic']:requestScreenshot({ encoding = 'webp', quality = 0.75 }, function(dataUrl)
                SendNUIMessage({ action = 'setScreenshotMode', payload = false })
                if type(dataUrl) == 'string' and dataUrl ~= '' then
                    cb({ ok = true, data = dataUrl })
                else
                    cb({ ok = false, data = 'No se pudo capturar la pantalla.' })
                end
            end)
        end)
        if not okCall then
            SendNUIMessage({ action = 'setScreenshotMode', payload = false })
            cb({ ok = false, data = 'Error al capturar pantalla: ' .. tostring(err) })
        end
    end)
end)

-- ============================================================================
-- LIMPIEZA AL REINICIAR / DETENER RESOURCE
-- ============================================================================

AddEventHandler('onResourceStop', function(resourceName)
    if resourceName ~= GetCurrentResourceName() then return end
    if uiOpen then
        SetNuiFocus(false, false)
        uiOpen = false
    end
end)
