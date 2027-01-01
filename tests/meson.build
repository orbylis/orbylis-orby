orby_test = executable(
    'orby-test',
    tool_sources + files('OrbyTest.vala', 'FakeApp.vala'),
    dependencies: deps
)
test('orby', find_program('orby-test.sh'), args: [orby_test, meson.current_source_dir()], timeout: 120)

# A picture of the window, taken off-screen: -Dscreenshot=true
if get_option('screenshot')
    executable('overlay-shot', tool_sources + files('OverlayShot.vala'), dependencies: deps)
    executable('window-shot', tool_sources + window_sources + files('WindowShot.vala'), dependencies: deps)
endif

# Orby with an example app whose Ask panel is open; needs a headless display
panel_test = executable(
    'orby-panel-test',
    tool_sources + files('PanelTest.vala', 'FakeApp.vala'),
    dependencies: deps
)
test('panel', find_program('panel-test.sh'), args: [panel_test, meson.current_source_dir(), meson.project_source_root() / 'data'],
     timeout: 120)

# Voice with stand-ins for the microphone, speakers and dictation; needs a headless display
voice_test = executable(
    'orby-voice-test',
    tool_sources + window_sources + listen_sources + files('VoiceTest.vala'),
    dependencies: deps
)
test('voice', find_program('voice-test.sh'),
     args: [voice_test, orby_listen, meson.current_source_dir(), meson.project_source_root() / 'data'], timeout: 180)

# An agent answering, through orbylis-agent with a stand-in Claude Code
agent_test = executable(
    'orby-agent-test',
    tool_sources + files('AgentTest.vala'),
    dependencies: deps
)
test('agent', find_program('agent-test.sh'),
     args: [agent_test, meson.current_source_dir(), meson.project_source_root() / 'data'], timeout: 120)

# Finding files through a file index held in memory, and timers told by the notifying service
files_test = executable(
    'orby-files-test',
    tool_sources + files('FilesTest.vala'),
    dependencies: deps
)
test('files', find_program('files-test.sh'), args: [files_test, orby_timers, meson.project_source_root() / 'data'],
     timeout: 90)
