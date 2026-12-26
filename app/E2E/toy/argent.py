"""Stands in for Argent's tool-server: a device in `folder`/state.json, its
screen from the .jpg files there, and what it is told in told.jsonl."""

import base64, hashlib, json, os, sys, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

folder = Path(sys.argv[1])
TOKEN = "toy"
ID = "A1A1A1A1-0000-4000-8000-000000000001"


class Argent(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_): pass

    def say(self, value, status=200):
        body = json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        path = self.path.split("?")[0]
        if path == "/stream.mjpeg": return self.stream()
        if path == "/ws": return self.socket()
        if self.headers["Authorization"] != f"Bearer {TOKEN}": return self.say({}, 401)
        device = json.loads((folder / "state.json").read_text())
        ago = device["last"] if not device["busy"] else 0
        here = f"127.0.0.1:{server.server_port}"
        path_id = path.rsplit("/", 1)[-1]
        self.say({
            "/device-usage": {"devices": [{
                "id": ID, "platform": "ios", "lastUsedAt": (time.time() - ago) * 1000, "busy": device["busy"]}]},
            "/registry/snapshot": {"services": {f"{s}:{ID}": {"state": "RUNNING"} for s in ("SimulatorServer", "AXService")}},
            "/preview/simulators": {"simulators": [{"udid": ID, "name": "Toy Phone"}]},
            f"/preview/simulator-server/{path_id}": {
                "udid": ID, "streamUrl": f"http://{here}/stream.mjpeg", "wsUrl": f"ws://{here}/ws"},
            f"/preview/describe/{path_id}": {"uiOrientation": device.get("turned", "portrait")},
        }.get(path, {}))

    def stream(self):
        self.send_response(200)
        self.send_header("Content-Type", "multipart/x-mixed-replace;boundary=NextFrame")
        self.send_header("Transfer-Encoding", "chunked")
        self.end_headers()
        chunk = lambda b: self.wfile.write(b"%x\r\n%s\r\n" % (len(b), b))
        chunk(b"--NextFrame\r\n")
        pictures = [p.read_bytes() for p in sorted(folder.glob("*.jpg"))]
        try:
            for i in range(10**9):
                chunk(b"Content-Type:image/jpeg\r\n\r\n" + pictures[i % len(pictures)] + b"\r\n--NextFrame\r\n")
                time.sleep(0.1)
        except OSError:
            self.close_connection = True

    def socket(self):
        key = self.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        self.send_response(101)
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", base64.b64encode(hashlib.sha1(key.encode()).digest()).decode())
        self.end_headers()
        self.close_connection = True
        while head := self.rfile.read(2):
            size = head[1] & 127
            if size == 126: size = int.from_bytes(self.rfile.read(2), "big")
            mask = self.rfile.read(4)
            text = bytes(b ^ mask[i % 4] for i, b in enumerate(self.rfile.read(size)))
            if head[0] & 15 != 1: return
            with open(folder / "told.jsonl", "ab") as told: told.write(text + b"\n")


server = ThreadingHTTPServer(("127.0.0.1", 0), Argent)
part = folder / "part"
part.write_text(json.dumps({"port": server.server_port, "pid": os.getpid(), "host": "127.0.0.1", "token": TOKEN}))
part.rename(folder / "tool-server-toy.json")
server.serve_forever()
