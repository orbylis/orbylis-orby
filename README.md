# orbylis-orby

Orby, the assistant of Orbylis Desktop: a chat window opened with Super+Space, answered by a model on this computer, a
paired computer or a cloud provider. See ADR 0061.

It can search the web, tell the weather (from `orbylis-weather`, as the panel does), change the volume, control the music, open apps, lock or suspend the computer
and change a few settings. Installed apps offer it more: Calendar and Tasks let it read and add to them, and Mail lets it
search and read your mail and draft replies for you to send.

You can also talk to it: hold Super+Alt+V, use its microphone button, or turn on "Hey Orby" in AI Settings. It answers
out loud, and "Hey Orby, take dictation" types what you say into the app you were in. Speech is recognised and spoken on
this computer. Changes that cannot be undone, or that follow text from outside, ask first. It is absent when
AI is turned off, and web search is off for supervised accounts.

## Tools from apps

Any app can offer Orby tools over D-Bus with `org.orbylis.AssistantTools1`, without using any Orbylis library; the guide
for app developers is `assistant-tools.md` in the docs repository. Orby asks you the first time an app's tool is used, in
words the app chose, and you can take the permission back on the Orby page of AI Settings. Tools that send, pay, run
commands or delete for good are asked about every time.

When the window you were in has its Ask panel open, Orby shows "Working with ..." and can use what the panel shows
and suggest changes there; you accept them in that app.

Settings are on the Orby page of AI Settings (`orbylis-settings-ai`). The shortcut is in `orbylis-gala` and can be
changed in Keyboard settings.

    meson setup build
    meson test -C build

`-Dscreenshot=true` also builds `tests/window-shot`, which pictures the window off-screen.

## Files

Orby finds files through the desktop's file index (localsearch), and reads and opens them, only in the folders chosen in
AI Settings: by default Documents, Downloads, Music, Pictures and Videos. It changes none of them. A PDF or office file
is read from the text the index took out of it. Cloud models get nothing from them unless sharing is on.

## Timers and reminders

`orbylis-orby-timers` is a user service that tells them as notifications, with Orby closed too. Orby enables it when the
first one is set; it starts at login only while something waits, and tells then what came due meanwhile. They are kept in
`~/.local/state/orby/timers.json`.

## Agents

A model answers by default. In AI Settings a coding agent (Claude Code or Codex) can answer instead; it gets Orby's
tools and none of its own.

## Building

Orby needs `sherpa-onnx-devel` (from `packages/specs/orbylis-sherpa-onnx`); where it is not installed, point the
`sherpa_includedir` and `sherpa_libdir` options at it. The voice test also speaks and listens for the wake word when
`ORBY_VOICE_DIR` holds the two speech models.
