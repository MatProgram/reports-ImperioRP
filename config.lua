Config = {}

-- ============================================================================
-- RANGOS DE STAFF (matcheados en servidor contra xPlayer.getGroup() de ESX)
-- ============================================================================
-- Clave de la tabla: identificador interno del rango.
--   label       : texto visible en badges/lista de staff online
--   color       : color hexadecimal para el NUI
--   grupoESX    : nombre exacto del grupo en es_extended (txAdmin / esx_identity / etc.)
--   nivel       : jerarquía numérica (mayor = más privilegios)
--   esAdminAlto : true si puede acceder a la pestaña ADMINISTRACION
Config.Rangos = {
    ['mod'] = {
        label = 'MOD',
        color = '#3b82f6',
        grupoESX = 'mod',
        nivel = 1,
        esAdminAlto = false,
        puedeReiniciar = false
    },
    ['adm'] = {
        label = 'ADM',
        color = '#f59e0b',
        grupoESX = 'admin',
        nivel = 2,
        esAdminAlto = true,
        puedeReiniciar = false
    },
    ['adm++'] = {
        label = 'ADM++',
        color = '#ef4444',
        grupoESX = 'superadmin',
        nivel = 3,
        esAdminAlto = true,
        puedeReiniciar = true
    }
}

-- ============================================================================
-- ETIQUETAS DISPONIBLES PARA TICKETS
-- ============================================================================
Config.Etiquetas = {
    'Duda general',
    'Bug / Error',
    'Cheater',
    'Antirol / FailRP',
    'RDM / VDM',
    'Metagaming',
    'Powergaming',
    'Toxicidad',
    'Devolución',
    'Apelación',
    'Urgente'
}

-- ============================================================================
-- COMANDOS Y TECLA DE ACCESO
-- ============================================================================
Config.Comandos = {
    principal = 'report',  -- Comando principal para abrir el menú (jugador / staff)
    alias = 'soporte',     -- Comando alternativo
    tecla = 'F9'             -- Tecla opcional para RegisterKeyMapping (ej: 'F9'). Vacío = desactivado
}

-- ============================================================================
-- BOTONES RÁPIDOS DEL LADO DEL JUGADOR
-- ============================================================================
Config.BotonesRapidos = {
    reportarJugador = {
        label = 'Reportar jugador',
        tipo = 'incumplimiento',
        tituloPorDefecto = 'Reporte a jugador'
    },
    necesitoAyuda = {
        label = 'Necesito ayuda',
        tipo = 'ayuda',
        tituloPorDefecto = 'Solicitud de ayuda'
    }
}

-- ============================================================================
-- LÍMITES Y SEGURIDAD
-- ============================================================================
Config.Limites = {
    maxReportesAbiertos = 1,       -- Máximo de reportes abiertos/atendiendo simultáneos por jugador
    maxLongitudTitulo = 100,       -- Máximo de caracteres en el título del reporte
    maxLongitudMensaje = 500,      -- Máximo de caracteres por mensaje en el chat
    historialPorPagina = 20,       -- Cantidad de registros por página en HISTORIAL ("Load more")
    distanciaJugadoresCercanos = 50.0, -- Radio en metros para listar jugadores cercanos en el picker
    cooldownCrearReporteMs = 10000, -- Cooldown mínimo entre creaciones de reportes por jugador (ms)
    maxReportesGlobalesPorMinuto = 30, -- Tope global anti-flood de creación de reportes/minuto (no aplica a staff)
    allowedImageHosts = {
        'cdn.discordapp.com',
        'media.discordapp.net',
        'i.imgur.com',
        'imgur.com',
        'i.ibb.co',
        'gyazo.com',
        'i.gyazo.com',
        'kappa.lol',
        'files.catbox.moe',
        'r2.fivemanage.com',
        'fivemanage.com'
    }
}

-- ============================================================================
-- RETENCIÓN Y PURGA AUTOMÁTICA DE DATOS (PRODUCCIÓN)
-- ============================================================================
Config.Retencion = {
    diasChatStaff = 30,        -- Purga mensajes de staff_chat_messages mayores a X días (0 = desactivado)
    diasReportesCerrados = 90, -- Purga tickets cerrados/resueltos mayores a X días (0 = desactivado)
    diasAuditoriaStaff = 0     -- 0 = sin purga automática, purga manual para preservar auditoría de staff
}

-- ============================================================================
-- WEBHOOK DE DISCORD (opcional)
-- ============================================================================
Config.Discord = {
    webhook = '', -- Pega aquí la URL de tu webhook de Discord. Vacío = desactivado
    botName = 'Sistema de Soporte',
    avatarUrl = '',
    colorNuevo = 16760576,  -- Amarillo/Naranja
    colorCerrado = 5025616  -- Verde
}

-- ============================================================================
-- INFORME PROGRAMADO DE ESTADÍSTICAS (WEBHOOK)
-- ============================================================================
-- Puedes editarlo aquí o ajustarlo IC desde la pestaña ADMINISTRACION (rangos altos).
-- Días válidos: 'domingo', 'lunes', 'martes', 'miercoles', 'jueves', 'viernes', 'sabado'
Config.InformeProgramado = {
    habilitado = false,
    dia = 'domingo',          -- Día de la semana en que se envía el informe
    hora = '23:59',           -- Hora en formato 24h 'HH:MM' (hora del servidor)
    webhook = '',             -- Si se deja vacío, usa Config.Discord.webhook
    reiniciarDespues = false  -- Si es true, reinicia las estadísticas luego de enviar el informe
}

-- ============================================================================
-- INTEGRACIONES OPCIONALES
-- ============================================================================
Config.Integraciones = {
    pmaVoice = true, -- Usa pma-voice si está iniciado para la acción CHAT VOZ
    ambulanceReviveEvent = 'esx_ambulancejob:revive', -- Evento de revivir de tu framework de ambulancia
    communityServiceEvent = 'esx_communityservice:sendToCommunityService' -- Evento de barridas / servicio comunitario (ESX)
}

-- Coordenadas de Garaje Central para el comando /gc (San Andreas Avenue)
Config.GarajeCentral = vector4(216.29, -808.96, 30.73, 250.0)

-- Estado inicial del toggle global "Moderación On/Off"
-- Si está en false, los jugadores sin rango de staff no pueden crear reportes nuevos.
Config.ModeracionActivaInicial = true

-- ============================================================================
-- TEXTOS Y NOTIFICACIONES
-- ============================================================================
Config.Textos = {
    moderacionDesactivada = 'El sistema de soporte está desactivado temporalmente por el staff.',
    limiteAlcanzado = 'Ya tienes un reporte abierto. Espera a que sea cerrado para crear otro.',
    tituloInvalido = 'El título debe tener entre 3 y %d caracteres.',
    mensajeInvalido = 'El mensaje no puede estar vacío ni superar %d caracteres.',
    sinPermisos = 'No tienes permisos para realizar esta acción.',
    reporteCreado = 'Tu reporte #%d fue enviado al staff.',
    nuevoReporteStaff = 'Nuevo reporte #%d de %s: %s',
    reporteNoEncontrado = 'El reporte especificado no existe.',
    reporteYaCerrado = 'Este reporte ya se encuentra cerrado.',
    reporteAsignado = 'Un Staff está atendiendo tu reporte #%d.',
    reporteCerrado = 'El reporte #%d ha sido cerrado.',
    reporteResuelto = 'El reporte #%d ha sido marcado como resuelto.',
    etiquetaActualizada = 'Etiqueta actualizada a "%s".',
    jugadorNoOnline = 'El jugador seleccionado ya no está conectado.',
    jugadorInvitado = '%s fue invitado al reporte #%d.'
}
