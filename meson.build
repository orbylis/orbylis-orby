project('orbylis-orby', 'vala', 'c', version: '27.0', license: 'GPL-3.0-or-later', meson_version: '>= 1.1')

i18n = import('i18n')

add_project_arguments('-DGETTEXT_PACKAGE="orbylis-orby"', '-DG_LOG_DOMAIN="orbylis-orby"', language: 'c')

subdir('data')
subdir('src')
subdir('tests')

import('gnome').post_install(glib_compile_schemas: true)
