Name:           orbylis-orby
Version:        27.0
Release:        %autorelease -b 1
Summary:        The assistant of Orbylis Desktop
License:        GPL-3.0-or-later
URL:            https://github.com/orbylis/orbylis-orby
# This spec lives in the source repository; the archive is "git archive" of the released commit
Source0:        %{name}-%{version}.tar.gz

BuildRequires:  meson
BuildRequires:  gcc
BuildRequires:  vala
BuildRequires:  gettext
BuildRequires:  desktop-file-utils
BuildRequires:  pkgconfig(glib-2.0)
BuildRequires:  pkgconfig(gobject-2.0)
BuildRequires:  pkgconfig(gio-2.0)
BuildRequires:  pkgconfig(gio-unix-2.0)
BuildRequires:  pkgconfig(json-glib-1.0)
BuildRequires:  pkgconfig(libsoup-3.0)
BuildRequires:  pkgconfig(gtk4)
BuildRequires:  pkgconfig(granite-9)
BuildRequires:  pkgconfig(marble-core-1)
BuildRequires:  pkgconfig(marble-9)
BuildRequires:  pkgconfig(libecal-2.0)
BuildRequires:  pkgconfig(libedataserver-1.2)
BuildRequires:  pkgconfig(tinysparql-3.0)
BuildRequires:  pkgconfig(gstreamer-1.0)
BuildRequires:  pkgconfig(gstreamer-app-1.0)
BuildRequires:  pkgconfig(gtk4-layer-shell-0)
BuildRequires:  sherpa-onnx-devel
BuildRequires:  systemd-rpm-macros
# The headless test
BuildRequires:  bash
BuildRequires:  python3
BuildRequires:  dbus-daemon
BuildRequires:  /usr/bin/glib-compile-schemas
BuildRequires:  gstreamer1-plugins-base
BuildRequires:  gstreamer1-plugins-good
Requires:       orbylis-models
# wpctl, for the volume
Requires:       wireplumber
# The weather, the same as the panel shows
Requires:       orbylis-weather
# The file index it searches
Requires:       localsearch
# The calendars and task lists it reads and adds to
Requires:       evolution-data-server
# Voice: recording and playing, turning words into sounds, the system voice, and dictation
Requires:       pipewire-gstreamer
Requires:       gstreamer1-plugins-base
Requires:       gstreamer1-plugins-good
Requires:       espeak-ng
Requires:       speech-dispatcher-utils
Requires:       myna
Requires:       myna-server
Requires:       tar
Requires:       bzip2
# A coding agent can answer in place of a model
Requires:       orbylis-agent
Requires:       hicolor-icon-theme

%description
Orby is the assistant of Orbylis Desktop. It answers questions with a model on
this computer, a paired computer or a cloud provider, searches the web, tells
the weather, and can change the volume, control music, open apps, lock the
screen and change settings. It can be talked to, by holding a shortcut or by
saying "Hey Orby", and can dictate into other apps. It does not run when AI is
turned off.

%prep
%autosetup

%build
%meson
%meson_build

%check
%meson_test

%install
%meson_install
desktop-file-validate %{buildroot}%{_datadir}/applications/org.orbylis.orby.desktop

%files
%license LICENSE
%doc README.md
%{_bindir}/orbylis-orby
%{_datadir}/applications/org.orbylis.orby.desktop
%{_datadir}/dbus-1/services/org.orbylis.orby.service
%{_datadir}/glib-2.0/schemas/org.orbylis.orby.gschema.xml
%{_datadir}/icons/hicolor/*/apps/org.orbylis.orby*.svg
%{_libexecdir}/orbylis-orby-listen
%{_userunitdir}/orbylis-orby-listen.service
%{_libexecdir}/orbylis-orby-timers
%{_userunitdir}/orbylis-orby-timers.service

%changelog
%autochangelog
