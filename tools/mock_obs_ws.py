"""假的 OBS WebSocket v5 服务端：用来验证「电视机显示 OBS 画面」这条链路。

真实 OBS 用的是同一套协议（Hello / Identify / GetCurrentProgramScene / GetSourceScreenshot），
只要在 OBS 里开「工具 → WebSocket 服务器设置 → 启用」（本机 config 已是 enabled + 密码）。

用法: python mock_obs_ws.py [port] [seconds]
"""
import base64
import hashlib
import io
import json
import os
import socket
import struct
import sys
import time

from PIL import Image, ImageDraw

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 4455
SECS = float(sys.argv[2]) if len(sys.argv) > 2 else 120.0


def b64(b):
    return base64.b64encode(b).decode()


def make_frame(t, port):
    img = Image.new("RGB", (640, 360), (12, 16, 24))
    d = ImageDraw.Draw(img)
    for y in range(0, 360, 2):
        k = y / 360.0
        d.line([(0, y), (640, y)], fill=(int(18 + 30 * k), int(38 + 80 * k), int(66 + 120 * k)))
    x = int((t * 110) % 640)
    d.rectangle([x - 70, 140, x + 70, 215], fill=(255, 205, 80))
    d.text((18, 18), "MOCK OBS PROGRAM OUTPUT", fill=(255, 255, 255))
    d.text((18, 40), "t=%.1fs 640x360 ws://127.0.0.1:%d" % (t, port), fill=(205, 225, 255))
    buf = io.BytesIO()
    img.save(buf, format="JPEG", quality=72)
    return buf.getvalue()


class Conn:
    def __init__(self, sock):
        self.s = sock
        self.buf = b""

    def handshake(self):
        while b"\r\n\r\n" not in self.buf:
            d = self.s.recv(4096)
            if not d:
                raise RuntimeError("closed during handshake")
            self.buf += d
        head, self.buf = self.buf.split(b"\r\n\r\n", 1)
        print("REQ: " + head.decode("latin1").replace("\r\n", " | ")[:300], flush=True)
        key = ""
        for line in head.decode("latin1").split("\r\n"):
            if line.lower().startswith("sec-websocket-key:"):
                key = line.split(":", 1)[1].strip()
        acc = b64(hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest())
        self.s.sendall((
            "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n"
            "Connection: Upgrade\r\nSec-WebSocket-Accept: %s\r\n\r\n" % acc).encode())

    def send_text(self, obj):
        payload = json.dumps(obj).encode()
        n = len(payload)
        hdr = bytearray([0x81])
        if n < 126:
            hdr.append(n)
        elif n < 65536:
            hdr.append(126)
            hdr += struct.pack(">H", n)
        else:
            hdr.append(127)
            hdr += struct.pack(">Q", n)
        self.s.sendall(bytes(hdr) + payload)

    def read_text(self, timeout=0.5):
        self.s.settimeout(timeout)
        while True:
            if len(self.buf) >= 2:
                b1 = self.buf[1]
                masked = b1 & 0x80
                ln = b1 & 0x7F
                idx = 2
                if ln == 126:
                    if len(self.buf) >= 4:
                        ln = struct.unpack(">H", self.buf[2:4])[0]
                        idx = 4
                    else:
                        ln = -1
                elif ln == 127:
                    if len(self.buf) >= 10:
                        ln = struct.unpack(">Q", self.buf[2:10])[0]
                        idx = 10
                    else:
                        ln = -1
                if ln >= 0:
                    need = idx + (4 if masked else 0) + ln
                    if len(self.buf) >= need:
                        mstart = idx
                        pstart = idx + (4 if masked else 0)
                        payload = self.buf[pstart:pstart + ln]
                        if masked:
                            mask = self.buf[mstart:mstart + 4]
                            payload = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
                        print('FRAME len=%d masked=%d body=%r' % (ln, 1 if masked else 0, payload[:80]), flush=True)
                        self.buf = self.buf[need:]
                        return payload.decode("utf-8", "ignore")
            d = self.s.recv(65536)
            if not d:
                return None
            self.buf += d


def main():
    srv = socket.socket()
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("127.0.0.1", PORT))
    srv.listen(4)
    srv.settimeout(1.0)
    print("mock obs ws listening on %d" % PORT, flush=True)

    end = time.time() + SECS
    while time.time() < end:
        try:
            sock, _ = srv.accept()
        except socket.timeout:
            continue
        print("client connected", flush=True)
        try:
            c = Conn(sock)
            c.handshake()
            salt = b64(os.urandom(16))
            challenge = b64(os.urandom(16))
            c.send_text({"op": 0, "d": {"obsWebSocketVersion": "5.5.0", "rpcVersion": 1,
                                        "authentication": {"challenge": challenge, "salt": salt}}})
            ident = None
            t0 = time.time()
            while ident is None and time.time() - t0 < 10:
                try:
                    ident = c.read_text(0.5)
                except socket.timeout:
                    continue
            print("identify:", (ident or "")[:200], flush=True)
            c.send_text({"op": 2, "d": {"negotiatedRpcVersion": 1}})

            frames = 0
            while time.time() - t0 < SECS:
                try:
                    raw = c.read_text(0.5)
                except socket.timeout:
                    continue
                if raw is None:
                    break
                try:
                    msg = json.loads(raw)
                except Exception:
                    continue
                if msg.get("op") != 6:
                    continue
                d = msg.get("d", {})
                rid = d.get("requestId", "1")
                rt = d.get("requestType", "")
                if rt == "GetCurrentProgramScene":
                    c.send_text({"op": 7, "d": {"requestType": rt, "requestId": rid,
                                                "requestStatus": {"result": True, "code": 100},
                                                "responseData": {"sceneName": "3DBP 舞台"}}})
                elif rt == "GetSourceScreenshot":
                    jpg = make_frame(time.time() - t0, PORT)
                    frames += 1
                    c.send_text({"op": 7, "d": {"requestType": rt, "requestId": rid,
                                                "requestStatus": {"result": True, "code": 100},
                                                "responseData": {"imageData":
                                                                 "data:image/jpeg;base64," + b64(jpg)}}})
                    if frames % 20 == 0:
                        print("frames sent:", frames, flush=True)
        except Exception as e:
            print("conn error:", repr(e), flush=True)
        finally:
            try:
                sock.close()
            except Exception:
                pass
        print("client gone", flush=True)

    srv.close()
    print("mock server exit", flush=True)


main()
