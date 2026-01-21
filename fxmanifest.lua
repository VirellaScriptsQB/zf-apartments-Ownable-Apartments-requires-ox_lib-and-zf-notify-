fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'zf-apartments'
author 'Virella.Scripts'
version '1.0.2'
description 'Ownable apartments for qbx_core + ox_target + ox_inventory + bob74_ipl'

shared_scripts {
    '@ox_lib/init.lua', -- ok to keep for cache.*
    'config.lua',
}

client_scripts {
    'client.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server.lua',
}

dependencies {
    'oxmysql',
    'qbx_core',
    'ox_target',
    'ox_inventory',
    'ox_lib',
    'bob74_ipl',
}
