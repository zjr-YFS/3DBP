"""小屋舞台实拍驱动：连 IPC 45700，按真实 BP 节奏增量推 picks 并抓帧，最后打印 debug。

用法: python cottage_drive.py [port] [outdir]
"""
import json
import os
import socket
import sys
import time

port = int(sys.argv[1]) if len(sys.argv) > 1 else 45700
outdir = sys.argv[2] if len(sys.argv) > 2 else r"C:\Users\win\WorkBuddy\2026-12-13-20-01-43\3dbp\capture\live"
os.makedirs(outdir, exist_ok=True)

s = socket.create_connection(("127.0.0.1", port), timeout=10)
s.settimeout(0.2)
buf = b""


def send(obj):
    s.sendall((json.dumps(obj, ensure_ascii=False) + "\n").encode("utf-8"))


def pump(t=0.3):
    global buf
    end = time.time() + t
    while time.time() < end:
        try:
            d = s.recv(65536)
            if not d:
                break
            buf += d
        except socket.timeout:
            pass


def shot(tag):
    p = os.path.join(outdir, tag + ".png")
    send({"cmd": "screenshot", "path": p})
    pump(0.6)
    print("shot", tag)
    return p


print("connected")
pump(1.0)
shot("00_idle_a")
time.sleep(3.0)
shot("01_idle_b")

send({"cmd": "picks", "hunter": "", "survivors": ["园丁"]})
pump(1.0)
time.sleep(2.0)
shot("02_pick1_closeup")
time.sleep(2.5)
shot("03_pick1_after")

send({"cmd": "picks", "hunter": "", "survivors": ["园丁", "医生"]})
pump(1.0)
time.sleep(2.2)
shot("04_pick2_closeup")
time.sleep(3.0)
shot("05_pick2_group")

send({"cmd": "picks", "hunter": "厂长", "survivors": ["园丁", "医生", "律师", "慈善家"]})
pump(1.0)
for i, tag in enumerate(["06_pick5_cu_s0", "07_pick5_cu_s1", "08_pick5_group", "09_pick5_cu_s2", "10_pick5_group2"]):
    time.sleep(4.6)
    shot(tag)

send({"cmd": "debug"})
pump(1.2)
for line in buf.decode("utf-8", "ignore").splitlines():
    if '"evt":"debug"' in line.replace(" ", "") or "debug" in line:
        print("DEBUG:", line[:400])
print("done")
