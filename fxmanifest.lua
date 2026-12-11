fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'reports-system'
description 'Sistema completo de reportes y tickets de soporte para staff (ESX Legacy + oxmysql + ox_lib)'
author 'reports-system'
version '1.0.0'

shared_scripts {
    '@es_extended/imports.lua',
    '@ox_lib/init.lua',
    'config.lua'
}

-- Nota: server/stats.lua, server/actions.lua, server/callbacks.lua,
-- client/* y html/* se entregarán en las siguientes partes.
server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/main.lua',
    'server/stats.lua',
    'server/actions.lua',
    'server/callbacks.lua'
}

client_scripts {
    'client/main.lua',
    'client/actions.lua'
}

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/style.css',
    'html/app.js',
    'html/logo.webp'
}

dependencies {
    'es_extended',
    'oxmysql',
    'ox_lib'
}
