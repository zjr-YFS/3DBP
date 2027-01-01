"""NeoBPSys (AwAUI 版 neo-bpsys-wpf) → 3DBP 舞台的选人桥。

新版宿主是 Native AOT，不再加载旧 WPF 插件（无 PluginBase/manifest.yml/动态程序集加载），
但它自带 Web Renderer：`http://127.0.0.1:<port>/ws`，`page.attach {fullWindowType: BpWindow}`
之后会推 `snapshot`，其中 `payload.Values` 里就有 BP 当前状态：

    CurrentGame.HunPlayer.Character.BigImage            → .../hunBig/厂长.png
    CurrentGame.SurPlayerList[0..3].Character.BigImage  → .../surBig/园丁.png

角色名就在图片路径的 basename 上。本脚本把它们转成舞台的 IPC 指令：

    {"cmd":"picks","hunter":"厂长","survivors":["园丁","医生","律师","慈善家"]}

用法：
    python neobp_bridge.py --ws 19527                 # 实时（先在新宿主里点「前台管理 → Web 推流 → 启动」）
    python neobp_bridge.py --file snap.jsonl          # 回放导出的快照（自测/离线）
    python neobp_bridge.py --ws 19527 --stage 45700 --dry-run
"""
import argparse
import base64
import hashlib
import json
import os
import socket
import struct
import sys
import time
import urllib.parse

SUR_KEYS = ["CurrentGame.SurPlayerList[%d].Character.BigImage" % i for i in range(4)]
HUN_KEY = "CurrentGame.HunPlayer.Character.BigImage"


# ---------------------------------------------------------------- 极简 WS 客户端
class WS:
    def __init__(self, port: int, timeout: float = 10.0):
        self.s = socket.create_connection(("127.0.0.1", port), timeout=timeout)
        self.buf = b""
        key = base64.b64encode(os.urandom(16)).decode()
        req = ("GET /ws HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nUpgrade: websocket\r\n"
               "Connection: Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n"
               "Origin: http://127.0.0.1:%d\r\n\r\n" % (port, key, port))
        self.s.sendall(req.encode())
        while b"\r\n\r\n" not in self.buf:
            d = self.s.recv(4096)
            if not d:
                raise RuntimeError("handshake closed")
            self.buf += d
        head, self.buf = self.buf.split(b"\r\n\r\n", 1)
        if b"101" not in head.split(b"\r\n")[0]:
            raise RuntimeError("no upgrade: %s" % head.split(b"\r\n")[0])

    def send_text(self, obj):
        payload = json.dumps(obj).encode()
        mask = os.urandom(4)
        n = len(payload)
        hdr = bytearray([0x81])
        if n < 126:
            hdr.append(0x80 | n)
        elif n < 65536:
            hdr.append(0x80 | 126)
            hdr += struct.pack(">H", n)
        else:
            hdr.append(0x80 | 127)
            hdr += struct.pack(">Q", n)
        hdr += mask
        self.s.sendall(bytes(hdr) + bytes(b ^ mask[i % 4] for i, b in enumerate(payload)))

    def read(self, timeout: float = 2.0):
        self.s.settimeout(timeout)
        try:
            if len(self.buf) < 2:
                d = self.s.recv(1 << 20)
                if not d:
                    return None
                self.buf += d
            b0, b1 = self.buf[0], self.buf[1]
            op = b0 & 0x0F
            masked = b1 & 0x80
            ln = b1 & 0x7F
            idx = 2
            while True:
                if ln == 126:
                    while len(self.buf) < 4:
                        self.buf += self.s.recv(1 << 20)
                    ln = struct.unpack(">H", self.buf[2:4])[0]
                    idx = 4
                elif ln == 127:
                    while len(self.buf) < 10:
                        self.buf += self.s.recv(1 << 20)
                    ln = struct.unpack(">Q", self.buf[2:10])[0]
                    idx = 10
                break
            mask = b""
            if masked:
                while len(self.buf) < idx + 4:
                    self.buf += self.s.recv(1 << 20)
                mask = self.buf[idx:idx + 4]
                idx += 4
            while len(self.buf) < idx + ln:
                d = self.s.recv(1 << 20)
                if not d:
                    return None
                self.buf += d
            payload = self.buf[idx:idx + ln]
            self.buf = self.buf[idx + ln:]
            if masked:
                payload = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
            return op, payload
        except socket.timeout:
            return "timeout"


# ---------------------------------------------------------------- 状态提取
def char_from_image(v):
    if not isinstance(v, str) or not v:
        return ""
    name = urllib.parse.unquote(v.split("?")[0].rstrip("/").split("/")[-1])
    for ext in (".png", ".jpg", ".jpeg", ".webp", ".svg", ".bmp"):
        if name.lower().endswith(ext):
            name = name[: -len(ext)]
            break
    return name.strip()


def picks_from_values(values: dict):
    def val(k):
        node = values.get(k)
        if isinstance(node, dict):
            return node.get("Value")
        return node

    hunter = char_from_image(val(HUN_KEY))
    survivors = [char_from_image(val(k)) for k in SUR_KEYS]
    while len(survivors) < 4:
        survivors.append("")
    return hunter, survivors[:4]


def picks_from_json(obj):
    """兼容 snapshot / bootstrap.replace 两种消息。"""
    t = obj.get("type")
    payload = obj.get("payload") or {}
    if t == "snapshot":
        return picks_from_values(payload.get("Values") or {})
    return None


# ---------------------------------------------------------------- 舞台 IPC
class Stage:
    def __init__(self, port: int):
        self.s = socket.create_connection(("127.0.0.1", port), timeout=5)
        self.s.settimeout(0.2)
        self.last = None

    def send_picks(self, hunter, survivors, force=False):
        sig = hunter + "|" + "|".join(survivors)
        if sig == self.last and not force:
            return False
        self.last = sig
        msg = {"cmd": "picks", "hunter": hunter, "survivors": survivors}
        self.s.sendall((json.dumps(msg, ensure_ascii=False) + "\n").encode("utf-8"))
        return True


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ws", type=int, default=0, help="Web Renderer 端口（新宿主前台管理 → Web 推流）")
    ap.add_argument("--file", default="", help="回放 snapshot jsonl")
    ap.add_argument("--stage", type=int, default=45700, help="3DBP 舞台 IPC 端口")
    ap.add_argument("--dry-run", action="store_true", help="只打印，不推给舞台")
    args = ap.parse_args()

    stage = None if args.dry_run else Stage(args.stage)
    print("[bridge] stage=%s dry_run=%s" % (args.stage, args.dry_run), flush=True)

    if args.file:
        n = 0
        for line in open(args.file, encoding="utf-8"):
            line = line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
            except Exception:
                continue
            got = picks_from_json(obj)
            if not got:
                continue
            hunter, survivors = got
            n += 1
            print("[bridge] %s  hunter=%r survivors=%r" % (obj.get("type"), hunter, survivors), flush=True)
            if stage:
                stage.send_picks(hunter, survivors)
        print("[bridge] replay done, %d 条状态" % n, flush=True)
        return

    if not args.ws:
        print("需要 --ws <port> 或 --file <jsonl>", file=sys.stderr)
        sys.exit(2)

    ws = WS(args.ws)
    ws.send_text({"type": "page.attach", "fullWindowType": "BpWindow"})
    print("[bridge] attached BpWindow on :%d" % args.ws, flush=True)
    t0 = time.time()
    while True:
        fr = ws.read(2.0)
        if fr is None:
            print("[bridge] ws closed, reconnecting…", flush=True)
            time.sleep(1.0)
            try:
                ws = WS(args.ws)
                ws.send_text({"type": "page.attach", "fullWindowType": "BpWindow"})
            except Exception as e:
                print("[bridge] reconnect failed: %s" % e, flush=True)
                time.sleep(2.0)
            continue
        if fr == "timeout":
            continue
        op, payload = fr
        if op == 0x8:
            print("[bridge] close frame", flush=True)
            break
        if op != 0x1:
            continue
        try:
            obj = json.loads(payload.decode("utf-8", "ignore"))
        except Exception:
            continue
        got = picks_from_json(obj)
        if not got:
            continue
        hunter, survivors = got
        pushed = stage.send_picks(hunter, survivors) if stage else False
        if pushed:
            print("[%6.1fs] picks hunter=%s survivors=%s -> 舞台" % (time.time() - t0, hunter or "-", [s or "-" for s in survivors]), flush=True)


if __name__ == "__main__":
    main()
