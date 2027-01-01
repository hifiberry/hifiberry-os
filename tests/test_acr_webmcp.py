import io
import json
from types import SimpleNamespace

import pytest


@pytest.fixture
def server(load):
    server = load("acr-webmcp/src/acr-webmcp").MCPServer()
    server.requests = []

    def request(method, path, body=None, query=None):
        server.requests.append((method, path, body))
        return {"ok": True, "status": 200, "data": {"answer": 1}}

    server.acr.request = request
    return server


def call(server, name, **arguments):
    return server.process_message({
        "jsonrpc": "2.0", "id": 7, "method": "tools/call",
        "params": {"name": name, "arguments": arguments}})["result"]


def test_introduces_itself(server):
    answer = server.process_message({"id": 1, "method": "initialize"})
    assert answer["id"] == 1
    assert answer["result"]["serverInfo"]["name"] == "acr-webmcp"
    assert server.process_message({"method": "notifications/initialized"}) is None
    assert server.process_message({"id": 2, "method": "x"})["error"]["code"] == -32601


def test_every_listed_tool_exists(server):
    tools = server.process_message({"id": 1, "method": "tools/list"})["result"]["tools"]
    assert len({tool["name"] for tool in tools}) == len(tools) > 20
    example = {"integer": 3, "object": {}, "boolean": True}
    for tool in tools:
        schema = tool["inputSchema"]
        arguments = {
            name: schema["properties"][name].get(
                "enum", [example.get(schema["properties"][name]["type"], "x")])[0]
            for name in schema.get("required", [])}
        count = len(server.requests)
        assert not call(server, tool["name"], **arguments)["isError"], tool["name"]
        assert len(server.requests) == count + 1, tool["name"]
        for name in arguments:
            incomplete = {k: v for k, v in arguments.items() if k != name}
            if name in ("player", "album_id", "track_uri", "command"):
                assert call(server, tool["name"], **incomplete)["isError"], tool["name"]
    assert call(server, "no_such_tool")["isError"]


@pytest.mark.parametrize("name, arguments, request_", [
    ("playback_command", {"player": "active", "command": "pause"},
     ("POST", "player/active/command/pause", None)),
    ("queue_play_index", {"player": "mpd", "index": 2},
     ("POST", "player/mpd/command/play_queue_index%3A2", None)),
    ("queue_add_track", {"player": "mpd", "uri": "a/b.flac"},
     ("POST", "player/mpd/command/add_track", {"uri": "a/b.flac"})),
    ("library_albums_by_artist", {"player": "mpd", "artist_name": "AC/DC", "fuzzy": True},
     ("GET", "library/mpd/albums/by-artist/AC%2FDC?fuzzy=true", None)),
    ("library_delete_track", {"player": "mpd", "track_uri": "../x y.flac"},
     ("DELETE", "library/mpd/track/..%2Fx%20y.flac", None)),
])
def test_sends_the_right_request(server, name, arguments, request_):
    assert json.loads(call(server, name, **arguments)["content"][0]["text"]) == {"answer": 1}
    assert server.requests == [request_]


def test_refuses_an_unknown_playback_command(server):
    assert call(server, "playback_command", player="mpd", command="kill")["isError"]
    assert server.requests == []


def test_reports_an_error_of_the_player(server):
    server.acr.request = lambda *_, **__: {"ok": False, "status": 500, "error": "HTTP 500"}
    answer = call(server, "now_playing")
    assert answer["isError"] and "HTTP 500" in answer["content"][0]["text"]


def test_talks_over_standard_input(server, monkeypatch):
    body = json.dumps({"id": "ü", "method": "initialize"}).encode()
    message = b"Content-Length: %d\r\n\r\n%s" % (len(body), body)
    output = io.BytesIO()
    monkeypatch.setattr("sys.stdin", SimpleNamespace(buffer=io.BytesIO(message * 2)))
    monkeypatch.setattr("sys.stdout", SimpleNamespace(buffer=output))
    server.run()
    header, _, rest = output.getvalue().partition(b"\r\n\r\n")
    length = int(header.split(b":")[1])
    assert json.loads(rest[:length])["id"] == "ü"
    assert rest[length:].startswith(b"Content-Length:")
