config = configuration_data()
config.set_quoted('GETTEXT_PACKAGE', meson.project_name())
config.set_quoted('LOCALEDIR', get_option('prefix') / get_option('localedir'))
config_file = configure_file(input: 'Config.vala.in', output: 'Config.vala', configuration: config)

deps = [
    # Before GTK: it has to be linked ahead of the Wayland client library
    dependency('gtk4-layer-shell-0'),
    dependency('gstreamer-1.0'),
    dependency('gstreamer-app-1.0'),
    dependency('glib-2.0'),
    dependency('gobject-2.0'),
    dependency('gio-2.0'),
    dependency('gio-unix-2.0'),
    dependency('gtk4', version: '>= 4.14'),
    dependency('granite-9'),
    dependency('json-glib-1.0'),
    dependency('libsoup-3.0'),
    dependency('marble-core-1'),
    dependency('marble-9'),
    dependency('libecal-2.0'),
    dependency('libedataserver-1.2'),
    dependency('tinysparql-3.0'),
    meson.get_compiler('vala').find_library('posix'),
    meson.get_compiler('c').find_library('m'),
]

# sherpa-onnx has no pkg-config file
sherpa_includes = include_directories(get_option('sherpa_includedir') == '' ? [] : [get_option('sherpa_includedir')])
sherpa = meson.get_compiler('c').find_library('sherpa-onnx-c-api', has_headers: ['sherpa-onnx/c-api/c-api.h'],
                                               dirs: get_option('sherpa_libdir') == '' ? [] : [get_option('sherpa_libdir')],
                                               header_include_directories: sherpa_includes)
voice_api = [
    meson.get_compiler('vala').find_library('orby-voice', dirs: meson.current_source_dir() / 'voice'),
    declare_dependency(include_directories: [include_directories('voice'), sherpa_includes], dependencies: sherpa),
]
deps += voice_api

voice_sources = files(
    'voice/voice.c',
    'voice/Audio.vala',
    'voice/Dictation.vala',
    'voice/Hearing.vala',
    'voice/Models.vala',
    'voice/Overlay.vala',
    'voice/Service.vala',
    'voice/Speaker.vala',
)

tool_sources = voice_sources + files(
    'agent/Agent.vala',
    'agent/ToolServer.vala',
    'AskApp.vala',
    'Assistant.vala',
    'providers/Calendar.vala',
    'providers/Files.vala',
    'providers/Mail.vala',
    'timers/Store.vala',
    'tools/Apps.vala',
    'tools/Desktop.vala',
    'tools/Media.vala',
    'tools/Session.vala',
    'tools/Sound.vala',
    'tools/Timers.vala',
    'tools/Typing.vala',
    'tools/Weather.vala',
)
window_sources = files('Window.vala', 'voice/Voice.vala')

executable(
    'orbylis-orby',
    tool_sources + window_sources + files('Application.vala') + [config_file],
    dependencies: deps,
    install: true,
)

orby_timers = executable(
    'orbylis-orby-timers',
    files('timers/Store.vala', 'timers/Main.vala') + [config_file],
    dependencies: deps,
    install: true,
    install_dir: get_option('libexecdir'),
)

listen_sources = files('listen/Listen.vala')

orby_listen = executable(
    'orbylis-orby-listen',
    listen_sources + files('listen/Main.vala', 'voice/voice.c', 'voice/Audio.vala', 'voice/Models.vala', 'voice/Dictation.vala') + [config_file],
    dependencies: deps,
    install: true,
    install_dir: get_option('libexecdir'),
)
