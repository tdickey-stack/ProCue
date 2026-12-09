#!/usr/bin/env python3
"""Local API fixture. Never connects to, launches, or controls real ProPresenter."""
import argparse
import json
import time
import socketserver
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

IDENTITY = {"uuid": "773A1322-AF64-4A04-B471-71DA0D553489", "name": "Christmas", "index": 0}
PRESENTATION = {"id": IDENTITY, "groups": [{"name": "Verse", "slides": [
    {"text": title, "label": "", "enabled": True} for title in ["One", "Two", "Three"]
]}]}
current = 0


class RawTCPHandler(socketserver.BaseRequestHandler):
    def handle(self):
        self.request.settimeout(3)
        self.request.recv(4096)
        # Matches the raw TCP/IP API response when it is mistakenly sent HTTP.
        self.request.sendall(b'{"error":"400 Bad Request","url":""}\r\n')


def status(index):
    return {"presentation_index": {"index": index, "presentation_id": IDENTITY}}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def send_json(self, value, code=200):
        body = json.dumps(value).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        global current
        if self.path == "/version":
            self.send_json({"host_description": "ProPresenter mock", "api_version": "v1"})
        elif self.path == "/v1/presentation/focused":
            self.send_json(IDENTITY)
        elif self.path == f"/v1/presentation/{IDENTITY['uuid']}":
            # Observed ProPresenter 22 response: the presentation object is wrapped.
            self.send_json({"presentation": PRESENTATION})
        elif self.path.endswith("/trigger"):
            expected_prefix = f"/v1/presentation/{IDENTITY['uuid']}/"
            if not self.path.startswith(expected_prefix):
                self.send_json({}, 404)
                return
            current = int(self.path.split("/")[-2])
            self.send_response(204)
            self.send_header("Content-Length", "0")
            self.end_headers()
        elif self.path == "/v1/presentation/slide_index":
            self.send_json(status(current))
        elif self.path == "/v1/presentation/slide_index?chunked=true":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            for index in range(3):
                payload = (json.dumps(status(index), indent=2) + "\r\n\r\n").encode()
                for offset in range(0, len(payload), 17):
                    part = payload[offset:offset + 17]
                    self.wfile.write(f"{len(part):X}\r\n".encode() + part + b"\r\n")
                    self.wfile.flush()
                time.sleep(0.04)
            self.wfile.write(b"0\r\n\r\n")
            self.wfile.flush()
        elif self.path == "/redirect":
            self.send_response(302)
            self.send_header("Location", "/version")
            self.send_header("Content-Length", "0")
            self.end_headers()
        else:
            self.send_json({}, 404)


class MissingPresentationHandler(Handler):
    def do_GET(self):
        if self.path == f"/v1/presentation/{IDENTITY['uuid']}":
            self.send_json({}, 404)
        else:
            super().do_GET()


ARRANGEMENT_ID = "11111111-1111-4111-8111-111111111111"
PLAYLIST_ID = "22222222-2222-4222-8222-222222222222"
ITEM_ID = "33333333-3333-4333-8333-333333333333"
ARRANGED = {"id": IDENTITY, "current_arrangement": IDENTITY["uuid"], "groups": [
    {"uuid": "A", "name": "Verse", "slides": [
        {"text": "One", "label": "", "enabled": True}, {"text": "Disabled", "label": "", "enabled": False}]},
    {"uuid": "B", "name": "Chorus", "slides": [{"text": "Three", "label": "", "enabled": True}]}],
    "arrangements": [{"id": IDENTITY, "groups": ["A", "B"]},
                     {"id": {"uuid": ARRANGEMENT_ID, "name": "Selected rehearsal"}, "groups": ["A", "B", "A"]}]}


class ArrangementHandler(Handler):
    item_index = 1
    changed_arrangement = False
    missing_item = False
    legacy = False
    triggers = []

    def item(self):
        return {"id": {"uuid": ITEM_ID, "name": "Christmas", "index": self.item_index},
                "presentation_info": {"presentation_uuid": IDENTITY["uuid"],
                                      "arrangement_uuid": IDENTITY["uuid"] if self.changed_arrangement else ARRANGEMENT_ID},
                "destination": "presentation"}

    def selection(self):
        value = {"playlist": {"uuid": PLAYLIST_ID, "name": "Show"}, "item": self.item()["id"]}
        if not self.legacy:
            value["playlist_item"] = self.item()
        return value

    def do_GET(self):
        cls = type(self)
        if self.path == "/fixture/reset":
            cls.item_index = 1; cls.changed_arrangement = False; cls.missing_item = False; cls.legacy = False; cls.triggers = []
            self.send_json({})
        elif self.path == "/fixture/reorder":
            cls.item_index = 6; self.send_json({})
        elif self.path == "/fixture/change-arrangement":
            cls.changed_arrangement = True; self.send_json({})
        elif self.path == "/fixture/remove":
            cls.missing_item = True; self.send_json({})
        elif self.path == "/fixture/legacy":
            cls.legacy = True; self.send_json({})
        elif self.path == "/fixture/triggers": self.send_json(cls.triggers)
        elif self.path == "/v1/playlist/focused": self.send_json(self.selection())
        elif self.path == "/v1/playlist/active": self.send_json({"presentation": self.selection()})
        elif self.path == f"/v1/playlist/{PLAYLIST_ID}":
            self.send_json({"id": {"uuid": PLAYLIST_ID, "name": "Show"}, "items": [] if self.missing_item else [self.item()]})
        elif self.path == f"/v1/presentation/{IDENTITY['uuid']}": self.send_json({"presentation": ARRANGED})
        elif self.path == "/v1/presentation/active":
            self.send_json({"presentation": {**ARRANGED, "current_arrangement": ARRANGEMENT_ID}})
        elif self.path.endswith("/trigger"):
            # A wrong route is recorded too, so tests cannot silently pass after a fallback.
            cls.triggers.append(self.path)
            self.send_json({})
        else: super().do_GET()


class RecordingHandler(Handler):
    """A persistent event stream, including echoes of ProCue's HTTP commands."""
    position = 0
    revision = 0
    triggers = []
    second_focused = False
    second = {"id": {"uuid": "44444444-4444-4444-8444-444444444444", "name": "Next song"},
              "current_arrangement": ARRANGEMENT_ID,
              "groups": [{"uuid": "Intro", "name": "Intro", "slides": [
                  {"text": "Disabled", "label": "", "enabled": False},
                  {"text": "Opening", "label": "", "enabled": True}]}],
              "arrangements": [{"id": {"uuid": ARRANGEMENT_ID, "name": "CPXmas"}, "groups": ["Intro", "Intro"]}]}
    condition = threading.Condition()

    def do_GET(self):
        cls = type(self)
        if self.path == "/fixture/reset":
            with cls.condition:
                cls.position = 0
                cls.triggers.clear()
                cls.second_focused = False
                cls.revision += 1
                cls.condition.notify_all()
            self.send_json({})
        elif self.path == "/fixture/triggers": self.send_json(cls.triggers)
        elif self.path in ["/fixture/focus-second", "/fixture/focus-first"]:
            cls.second_focused = self.path.endswith("second")
            self.send_json({})
        elif self.path == "/v1/presentation/focused": self.send_json(cls.second["id"] if cls.second_focused else IDENTITY)
        elif self.path == f"/v1/presentation/{cls.second['id']['uuid']}": self.send_json({"presentation": cls.second})
        elif self.path == "/v1/presentation/active": self.send_json({"presentation": PRESENTATION})
        elif self.path == "/v1/playlist/active": self.send_json({"presentation": None})
        elif self.path == "/v1/presentation/slide_index": self.send_json(status(cls.position))
        elif self.path.endswith("/trigger"):
            with cls.condition:
                cls.position = int(self.path.split("/")[-2])
                cls.triggers.append(cls.position)
                cls.revision += 1
                cls.condition.notify_all()
            self.send_json({})
        elif self.path == "/v1/presentation/slide_index?chunked=true":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            seen = -1
            try:
                while True:
                    with cls.condition:
                        cls.condition.wait_for(lambda: cls.revision != seen, timeout=0.1)
                        if seen == cls.revision: continue
                        seen = cls.revision
                        value = status(cls.position)
                    payload = (json.dumps(value) + "\r\n\r\n").encode()
                    self.wfile.write(f"{len(payload):X}\r\n".encode() + payload + b"\r\n")
                    self.wfile.flush()
            except (BrokenPipeError, ConnectionResetError): pass
        else: super().do_GET()


class ManualPlaylistHandler(ArrangementHandler):
    triggers = []
    second_removed = False
    second_changed = False
    reverse_order = False
    playlist_unavailable = False
    second_item_id = "55555555-5555-4555-8555-555555555555"

    def do_GET(self):
        cls = type(self)
        if self.path == "/fixture/reset":
            cls.second_removed = False; cls.second_changed = False; cls.reverse_order = False; cls.playlist_unavailable = False
        elif self.path == "/fixture/reverse-playlist":
            cls.reverse_order = True; self.send_json({}); return
        elif self.path == "/fixture/playlist-unavailable":
            cls.playlist_unavailable = True; self.send_json({}); return
        elif self.path == "/fixture/remove-second":
            cls.second_removed = True; self.send_json({}); return
        elif self.path == "/fixture/change-second-arrangement":
            cls.second_changed = True; self.send_json({}); return
        if self.path == f"/v1/presentation/{RecordingHandler.second['id']['uuid']}":
            self.send_json({"presentation": RecordingHandler.second}); return
        if self.path == f"/v1/playlist/{PLAYLIST_ID}":
            if cls.playlist_unavailable: self.send_json({}, 503); return
            def item(uuid, name, index, kind, info=None, destination="presentation"):
                return {"id": {"uuid": uuid, "name": name, "index": index}, "type": kind,
                        "presentation_info": info, "destination": destination}
            second_info = {"presentation_uuid": RecordingHandler.second["id"]["uuid"],
                           "arrangement_uuid": RecordingHandler.second["id"]["uuid"] if cls.second_changed else ARRANGEMENT_ID,
                           "arrangement_name": "CPXmas"}
            items = [item("header", "Songs", 0, "header"), self.item()]
            if not cls.second_removed: items.append(item(cls.second_item_id, "Unrecorded song", 2, "presentation", second_info))
            items += [item("66666666-6666-4666-8666-666666666666", "Christmas reprise", 3, "presentation",
                           {"presentation_uuid": IDENTITY['uuid'], "arrangement_uuid": IDENTITY['uuid'], "arrangement_name": "Master"}),
                      item("placeholder", "Not linked", 4, "placeholder"),
                      item("77777777-7777-4777-8777-777777777777", "Announcements", 5, "presentation", second_info, "announcements"),
                      item("media", "Video", 6, "media")]
            if cls.reverse_order: items.reverse()
            self.send_json({"id": {"uuid": PLAYLIST_ID, "name": "Rehearsal playlist"}, "items": items}); return
        super().do_GET()


class FollowHandler(RecordingHandler):
    """Isolated live-output fixture with deterministic stalls; no real output."""
    triggers = []
    condition = threading.Condition()
    preparation_delay = 0
    response_delay = 0
    fail_trigger = False

    def do_GET(self):
        cls = type(self)
        if self.path == "/fixture/reset":
            cls.preparation_delay = 0; cls.response_delay = 0; cls.fail_trigger = False
        elif self.path == "/fixture/slow-preparation":
            cls.preparation_delay = 0.25; self.send_json({}); return
        elif self.path == "/fixture/normal-preparation":
            cls.preparation_delay = 0; self.send_json({}); return
        elif self.path == "/fixture/long-preparation":
            cls.preparation_delay = 0.6; self.send_json({}); return
        elif self.path == "/fixture/fail-trigger":
            cls.fail_trigger = True; self.send_json({}); return
        elif self.path == "/fixture/slow-response":
            cls.response_delay = 0.65; self.send_json({}); return
        if self.path == f"/v1/presentation/{IDENTITY['uuid']}":
            time.sleep(cls.preparation_delay)
            self.send_json({"presentation": {**PRESENTATION, "current_arrangement": IDENTITY["uuid"]}})
            return
        if self.path.endswith("/trigger") and cls.fail_trigger:
            cls.triggers.append(int(self.path.split("/")[-2]))
            self.send_json({}, 503); return
        if self.path.endswith("/trigger") and cls.response_delay:
            delay = cls.response_delay; cls.response_delay = 0
            # The command was received, but its response is delayed.
            with cls.condition:
                cls.position = int(self.path.split("/")[-2])
                cls.triggers.append(cls.position); cls.revision += 1; cls.condition.notify_all()
            time.sleep(delay)
            try: self.send_json({})
            except (BrokenPipeError, ConnectionResetError): pass
            return
        super().do_GET()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--port-file", type=Path, required=True)
    parser.add_argument("--tcp-port-file", type=Path)
    parser.add_argument("--recording-port-file", type=Path)
    parser.add_argument("--follow-port-file", type=Path)
    parser.add_argument("--manual-playlist-port-file", type=Path)
    parser.add_argument("--arrangement-port-file", type=Path)
    parser.add_argument("--missing-presentation-port-file", type=Path)
    args = parser.parse_args()
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    args.port_file.write_text(str(server.server_port))
    if args.manual_playlist_port_file:
        manual_server = ThreadingHTTPServer(("127.0.0.1", 0), ManualPlaylistHandler)
        args.manual_playlist_port_file.write_text(str(manual_server.server_port))
        threading.Thread(target=manual_server.serve_forever, daemon=True).start()
    if args.follow_port_file:
        follow_server = ThreadingHTTPServer(("127.0.0.1", 0), FollowHandler)
        args.follow_port_file.write_text(str(follow_server.server_port))
        threading.Thread(target=follow_server.serve_forever, daemon=True).start()
    if args.recording_port_file:
        recording_server = ThreadingHTTPServer(("127.0.0.1", 0), RecordingHandler)
        args.recording_port_file.write_text(str(recording_server.server_port))
        threading.Thread(target=recording_server.serve_forever, daemon=True).start()
    if args.arrangement_port_file:
        arrangement_server = ThreadingHTTPServer(("127.0.0.1", 0), ArrangementHandler)
        args.arrangement_port_file.write_text(str(arrangement_server.server_port))
        threading.Thread(target=arrangement_server.serve_forever, daemon=True).start()
    if args.missing_presentation_port_file:
        missing_server = ThreadingHTTPServer(("127.0.0.1", 0), MissingPresentationHandler)
        args.missing_presentation_port_file.write_text(str(missing_server.server_port))
        threading.Thread(target=missing_server.serve_forever, daemon=True).start()
    if args.tcp_port_file:
        tcp_server = socketserver.ThreadingTCPServer(("127.0.0.1", 0), RawTCPHandler)
        tcp_server.daemon_threads = True
        args.tcp_port_file.write_text(str(tcp_server.server_address[1]))
        threading.Thread(target=tcp_server.serve_forever, daemon=True).start()
    server.serve_forever()
