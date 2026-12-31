install_data('org.orbylis.orby.gschema.xml', install_dir: get_option('datadir') / 'glib-2.0' / 'schemas')

i18n_desktop = 'org.orbylis.orby.desktop'
install_data('org.orbylis.orby.desktop.in', rename: i18n_desktop, install_dir: get_option('datadir') / 'applications')

service = configuration_data()
service.set('bindir', get_option('prefix') / get_option('bindir'))
configure_file(input: 'org.orbylis.orby.service.in', output: 'org.orbylis.orby.service', configuration: service,
               install_dir: get_option('datadir') / 'dbus-1' / 'services')

unit = configuration_data()
unit.set('libexecdir', get_option('prefix') / get_option('libexecdir'))
configure_file(input: 'orbylis-orby-listen.service.in', output: 'orbylis-orby-listen.service', configuration: unit,
               install_dir: get_option('prefix') / 'lib' / 'systemd' / 'user')
configure_file(input: 'orbylis-orby-timers.service.in', output: 'orbylis-orby-timers.service', configuration: unit,
               install_dir: get_option('prefix') / 'lib' / 'systemd' / 'user')

foreach size : ['16', '24', '32', '48', '64', '128']
    install_data('icons' / size + '.svg', rename: 'org.orbylis.orby.svg',
                 install_dir: get_option('datadir') / 'icons' / 'hicolor' / '@0@x@0@'.format(size) / 'apps')
endforeach
install_data('icons' / 'symbolic.svg', rename: 'org.orbylis.orby-symbolic.svg',
             install_dir: get_option('datadir') / 'icons' / 'hicolor' / 'symbolic' / 'apps')
