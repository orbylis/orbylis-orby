/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

// Typing for the person: asked in any words, Orby gets out of the way and dictation takes over
class Orby.TypingPack : Marble.ToolPack {
    public override string id { get { return "dictation"; } }

    public delegate void Start ();
    private Start start;

    public TypingPack (owned Start start) {
        this.start = (owned) start;
    }

    private class Act : Marble.Tool {
        // The registry keeps its tools, not the pack, so the tool keeps the pack
        public TypingPack pack;

        public Act (TypingPack pack) {
            Object (name: "dictation.start",
                    description: "Start dictation: what the person says next is typed into the field they were in.",
                    schema: "{\"type\":\"object\",\"properties\":{}}", tier: Marble.ToolTier.ACT,
                    permissions: new string[] { "session.write" }, immediate: true);
            this.pack = pack;
        }

        public override async Marble.ToolResult execute (Marble.ToolContext ctx, Json.Object args) throws Error {
            pack.start ();
            return new Marble.ToolResult (_("Dictation starts now. Say nothing more."));
        }

        public override string describe (Json.Object args) {
            return _("Start dictation");
        }
    }

    public override void register_tools (Marble.ToolRegistry registry) throws Marble.ToolError {
        registry.add (new Act (this));
    }
}
