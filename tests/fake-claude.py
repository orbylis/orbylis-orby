#!/usr/bin/env python3
# A stand-in Claude Code: starts the MCP server it is given, turns the volume up with it, and answers.
import json
import os
import subprocess
import sys
import time

if sys.argv[1:3] == ["auth", "status"]:
    sys.exit(0)
work = os.environ["AGENT_WORK"]
with open(os.path.join(work, "args"), "w") as f:
    f.write("\n".join(sys.argv[1:]) + "\n")
prompt = sys.stdin.read()
if prompt == "hang":
    time.sleep(60)
server = json.loads(sys.argv[sys.argv.index("--mcp-config") + 1])["mcpServers"]["orby"]
mcp = subprocess.Popen([server["command"]] + server["args"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)


def ask(number, method, params):
    mcp.stdin.write(json.dumps({"jsonrpc": "2.0", "id": number, "method": method, "params": params}) + "\n")
    mcp.stdin.flush()
    return json.loads(mcp.stdout.readline())


ask(1, "initialize", {"protocolVersion": "2025-06-18"})
mcp.stdin.write(json.dumps({"jsonrpc": "2.0", "method": "notifications/initialized"}) + "\n")
tools = [t["name"] for t in ask(2, "tools/list", {})["result"]["tools"]]
result = ask(3, "tools/call", {"name": "volume__set", "arguments": {"level": 60}})
with open(os.path.join(work, "mcp.log"), "w") as f:
    f.write(" ".join(tools) + "\n" + json.dumps(result) + "\n")
mcp.stdin.close()
mcp.wait()


def emit(event):
    print(json.dumps(event), flush=True)


emit({"type": "system", "subtype": "init", "session_id": "sess-1"})
if prompt == "offline":
    emit({"type": "system", "subtype": "api_retry", "attempt": 3})
emit({"type": "stream_event", "event": {"type": "content_block_delta", "delta": {"type": "text_delta", "text": "Turned up."}}})
emit({"type": "result", "subtype": "success", "result": "Turned up."})
