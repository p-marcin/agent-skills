#!/usr/bin/env python3
"""A fake MCP server over HTTP for idea-http.test.sh.

Usage: fake-mcp-server.py STATE_FOLDER

Listens on a free local port and writes it to STATE_FOLDER/port. Writes the id of each
session a client closes to STATE_FOLDER/closed-sessions. The path /no-session answers
every request without a session, like a server that does not speak MCP. The path /paged
lists the tools as the first of several pages, the path /no-list refuses to list them,
the path /less lists only the first tool, the path /router-alone lists only the router,
like a server whose other tools are all behind it, and the path /with-router lists the
router after the tools, like a server with no tool behind it. The path /no-projects has
no open project, the path /unnamed-projects refuses a project path without the list of
the open ones, and the path /pathless-projects lists the last of them without its path.
The path
/no-server-info starts a session without the server's name and version, and the path
/pretty-start starts one with JSON over several lines. The path /silent
never answers, the path /silent-list never answers a request for the tool list, and the
path /no-tools answers that request without the tools.

Like a real server, it refuses a client that does not accept both JSON and an event
stream, a request whose body is not sent as JSON, and a request that comes before the
client's "initialized" notification.

Its tools: echo answers with its arguments as JSON, fail answers with a tool error,
picture answers with an image, two-parts answers with two texts, stream answers with an
event stream, pretty answers with JSON over several lines, slow answers after a pause that
is longer than the tests' curl waits where the script sets a limit, refuse makes the
server refuse the request, refuse-silently makes it refuse without a message,
refuse-blankly with an empty one, no-reply makes it answer with a page that is no reply,
structured answers with structured content alone, and hang-up makes it close the
connection without an answer.
The router, execute_tool, refuses a projectPath that no open project has, like a real
server, and names the open projects on the last line of the refusal. Given a command, it
says that it ran it, so a client that asks for the projects must send none.
The two listed tools differ in what a reader of their definitions has to cope with: echo has
a first sentence that is wrapped over two lines and holds an abbreviation, and a parameter
description with a line break; fail has no description and no required parameters.
"""
import json
import sys
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

SESSION_ID = "fake-session"
# Header names are read whatever their case, and servers differ in how they write this one.
SESSION_HEADER = "Mcp-Session-Id"
ACCEPTED_TYPES = ("application/json", "text/event-stream")
REQUEST_TYPE = "application/json"
SLOW_ANSWER_SECONDS = 2
ECHO_PARAMETERS = {
    "q": {"type": "string", "description": "The words\n    to echo"},
    "projectPath": {"type": "string"},
}
LISTED_TOOLS = [
    {
        "name": "echo",
        "description": "\n    Answers with its\n    arguments (e.g. all). A second sentence.\n\n    A second paragraph.",
        "inputSchema": {"type": "object", "properties": ECHO_PARAMETERS, "required": ["q"]},
    },
    {"name": "fail", "inputSchema": {"type": "object", "properties": {"detail": {}, "codes": {"type": "array"}}}},
]
ROUTER_TOOL = {"name": "execute_tool"}
OPEN_PROJECTS = ["/work/first project", "/work/second"]
SERVER_INFO = {"name": "Fake MCP Server", "version": "1.2.3"}
IMAGE = {"type": "image", "data": "AAAA", "mimeType": "image/png"}


def text_result(text, is_error=False):
    return {"content": [{"type": "text", "text": text}], "isError": is_error}


def call_tool(name, arguments):
    if name == "echo":
        return text_result(json.dumps(arguments, sort_keys=True))
    if name == "fail":
        return text_result("it broke", is_error=True)
    if name == "picture":
        return {"content": [IMAGE], "isError": False}
    if name == "stream":
        return text_result("streamed")
    if name == "structured":
        return {"structuredContent": {"modules": ["core"]}, "isError": False}
    if name == "pretty":
        return text_result("over several lines")
    if name == "two-parts":
        return {"content": [{"type": "text", "text": "first"}, {"type": "text", "text": "second"}], "isError": False}
    if name == "slow":
        time.sleep(SLOW_ANSWER_SECONDS)
        return text_result("answered late")
    return text_result(f"Tool {name} not found", is_error=True)


def call_router(server_path, arguments):
    if arguments.get("command"):
        return text_result("ran " + arguments["command"])
    project_path = arguments.get("projectPath")
    open_projects = [] if server_path == "/no-projects" else OPEN_PROJECTS
    if project_path in open_projects:
        return text_result("ran")
    refusal = f"`projectPath`=`{project_path}` doesn't correspond to any open project."
    if server_path != "/unnamed-projects":
        projects = {"projects": [{"path": path} for path in open_projects]}
        if server_path == "/pathless-projects":
            projects["projects"][-1] = {"basePath": open_projects[-1]}
        refusal += "\n You may pass it as `projectPath`.\n Currently open projects: " + json.dumps(
            projects, separators=(",", ":")
        )
    return text_result(refusal, is_error=True)


class FakeMcpHandler(BaseHTTPRequestHandler):
    state_folder = None
    is_client_initialized = False

    def do_POST(self):
        length = int(self.headers.get("Content-Length", 0))
        message = json.loads(self.rfile.read(length))
        method = message.get("method")
        params = message.get("params", {})

        if self.path == "/no-session":
            self.send_json(200, {"hello": "world"})
        elif self.path == "/silent" or (self.path == "/silent-list" and method == "tools/list"):
            self.wait_until_client_gives_up()
        elif self.headers.get("Content-Type") != REQUEST_TYPE:
            self.send_json(415, self.refusal(message, "Unsupported Media Type"))
        elif not all(accepted in self.headers.get("Accept", "") for accepted in ACCEPTED_TYPES):
            self.send_json(406, self.refusal(message, "Not Acceptable"))
        elif method == "initialize":
            FakeMcpHandler.is_client_initialized = False
            result = {"protocolVersion": params["protocolVersion"]}
            if self.path != "/no-server-info":
                result["serverInfo"] = SERVER_INFO
            if self.path == "/pretty-start":
                answer = json.dumps(self.reply(message, result), indent=2)
                self.send_body(200, "application/json", answer.encode(), session=True)
            else:
                self.send_json(200, self.reply(message, result), session=True)
        elif self.headers.get(SESSION_HEADER) != SESSION_ID:
            self.send_json(400, self.refusal(message, "Bad Request: Server not initialized"))
        elif method == "notifications/initialized":
            FakeMcpHandler.is_client_initialized = True
            self.send_body(202, "application/json", b"")
        elif not self.is_client_initialized:
            self.send_json(400, self.refusal(message, "Bad Request: Client not initialized"))
        elif method == "tools/list" and self.path == "/no-list":
            self.send_json(200, self.refusal(message, "no list today"))
        elif method == "tools/list" and self.path == "/less":
            self.send_json(200, self.reply(message, {"tools": LISTED_TOOLS[:1]}))
        elif method == "tools/list" and self.path == "/router-alone":
            self.send_json(200, self.reply(message, {"tools": [ROUTER_TOOL]}))
        elif method == "tools/list" and self.path == "/with-router":
            self.send_json(200, self.reply(message, {"tools": LISTED_TOOLS + [ROUTER_TOOL]}))
        elif method == "tools/list" and self.path == "/no-tools":
            self.send_json(200, self.reply(message, {}))
        elif method == "tools/list" and self.path == "/paged":
            self.send_json(200, self.reply(message, {"tools": LISTED_TOOLS[:1], "nextCursor": "page-2"}))
        elif method == "tools/list":
            self.send_json(200, self.reply(message, {"tools": LISTED_TOOLS}))
        elif method == "tools/call" and params["name"] == "hang-up":
            self.close_connection = True
        elif method == "tools/call" and params["name"] == "refuse":
            self.send_json(200, self.refusal(message, "refused on purpose"))
        elif method == "tools/call" and params["name"] == ROUTER_TOOL["name"]:
            self.send_json(200, self.reply(message, call_router(self.path, params["arguments"])))
        elif method == "tools/call" and params["name"] == "refuse-silently":
            self.send_json(200, {"jsonrpc": "2.0", "id": message["id"], "error": {"code": -32601}})
        elif method == "tools/call" and params["name"] == "refuse-blankly":
            self.send_json(200, self.refusal(message, ""))
        elif method == "tools/call" and params["name"] == "no-reply":
            self.send_body(500, "text/html", b"<html>oops</html>")
        elif method == "tools/call" and params["name"] == "pretty":
            answer = json.dumps(self.reply(message, call_tool("pretty", {})), indent=2)
            self.send_body(200, "application/json", answer.encode())
        elif method == "tools/call" and params["name"] == "stream":
            self.send_event_stream(self.reply(message, call_tool("stream", {})))
        elif method == "tools/call":
            self.send_json(200, self.reply(message, call_tool(params["name"], params["arguments"])))
        else:
            self.send_json(200, self.refusal(message, f"Method not found: {method}"))

    def do_DELETE(self):
        with open(self.state_folder / "closed-sessions", "a", encoding="utf-8") as closed_sessions:
            closed_sessions.write(self.headers.get(SESSION_HEADER, "") + "\n")
        self.send_body(200, "application/json", b"")

    def wait_until_client_gives_up(self):
        self.rfile.read(1)
        self.close_connection = True

    @staticmethod
    def reply(message, result):
        return {"jsonrpc": "2.0", "id": message["id"], "result": result}

    @staticmethod
    def refusal(message, text):
        return {"jsonrpc": "2.0", "id": message.get("id"), "error": {"code": -32000, "message": text}}

    def send_json(self, status, payload, session=False):
        self.send_body(status, "application/json", json.dumps(payload).encode(), session)

    def send_event_stream(self, payload):
        """Sends the reply after the other lines a stream may hold, the last event without a space after "data:"."""
        notification = {"jsonrpc": "2.0", "method": "notifications/progress", "params": {}}
        server_request = {"jsonrpc": "2.0", "id": payload["id"], "method": "ping"}
        events = (
            ": keepalive\r\n\r\n"
            f"event: message\r\nid: 7\r\nretry: 1000\r\ndata: {json.dumps(notification)}\r\n\r\n"
            f"event: message\r\ndata: {json.dumps(server_request)}\r\n\r\n"
            f"event: message\r\ndata:{json.dumps(payload)}\r\n\r\n"
        )
        self.send_body(200, "text/event-stream", events.encode())

    def send_body(self, status, content_type, body, session=False):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        if session:
            self.send_header(SESSION_HEADER, SESSION_ID)
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, format, *args):
        pass


def main():
    FakeMcpHandler.state_folder = Path(sys.argv[1])
    server = HTTPServer(("127.0.0.1", 0), FakeMcpHandler)
    (FakeMcpHandler.state_folder / "port").write_text(str(server.server_port), encoding="utf-8")
    server.serve_forever()


if __name__ == "__main__":
    main()
