"""打包完整绿色包：BP 软件（NeoBPSys.AwAUI）+ 3DBP 舞台 + 87 角色模型 + 启动脚本。

目录全用 ASCII 名（program / stage / models），bat 里连反斜杠都不用（统一正斜杠）——
cmd 在 UTF-8/GBK 混排、以及多层转义下都很容易把路径写错，这一版从根上避开。

用法: python build_full_pkg.py [out.zip]
"""
import os
import sys
import time
import zipfile

BP = r"C:\Users\win\Downloads\NeoBPSys.AwAUI-win-x64-AOT-82276bb"
STAGE = r"C:\Users\win\WorkBuddy\2026-12-13-20-01-43\3dbp\dist_neobp\stage"
LIB = os.path.join(os.environ["APPDATA"], "neo-bpsys-wpf", "Plugins", "3DViewerIDV")
OUT = sys.argv[1] if len(sys.argv) > 1 else r"C:\Users\win\Downloads\3DBP-中世纪小屋-NeoBP-v22.zip"
ROOT = "3DBP-NeoBP-v22/"

INSTALL = """@echo off
chcp 437 >nul
title 3DBP cottage stage - NeoBPSys package
setlocal EnableExtensions
set "ROOT=%~dp0"
if "%ROOT:~-1%"=="/" set "ROOT=%ROOT:~0,-1%"
if "%ROOT:~-1%"=="\\" set "ROOT=%ROOT:~0,-1%"
set "DST=%APPDATA%/neo-bpsys-wpf"

echo ============================================================
echo   3DBP cottage stage  -  NeoBPSys (AwAUI) package
echo   [1] install 87 character models   ~0.9 GB  (1-3 min first run)
echo   [2] start BP software
echo   [3] start 3DBP stage
echo ============================================================
echo.

if exist "%DST%/Plugins/3DViewerIDV/wwwroot/survivors" goto lib_ok
echo [1/3] installing character models ...
robocopy "%ROOT%/models" "%DST%/Plugins/3DViewerIDV" /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP >nul
goto bp_start
:lib_ok
echo [1/3] models already installed - skip

:bp_start
echo [2/3] starting BP software ...
if not exist "%ROOT%/program/NeoBPSys.AwAUI.exe" goto no_bp
pushd "%ROOT%/program"
start "" "NeoBPSys.AwAUI.exe"
popd
goto wait_bp
:no_bp
echo   [ERROR] program/NeoBPSys.AwAUI.exe not found - archive not fully extracted?
pause
exit /b 1

:wait_bp
ping -n 9 127.0.0.1 >nul

echo [3/3] starting 3DBP stage ...
if not exist "%ROOT%/stage/3dbp-stage.pck" echo   [WARN] stage/3dbp-stage.pck missing
pushd "%ROOT%/stage"
start "" "3dbp-stage.exe" -- --neobp-port 19527
popd

echo.
echo Last step: in BP open  FrontManage -^> Web Renderer -^> Start  (port 19527).
echo The stage retries every 3 seconds and connects automatically.
echo.
pause
"""

START_ALL = """@echo off
chcp 437 >nul
title 3DBP stage - NeoBPSys (one click)
setlocal EnableExtensions
set "ROOT=%~dp0"
set "ROOT=%ROOT:~0,-1%"
set "DST=%APPDATA%/neo-bpsys-wpf"

echo ============================================================
echo   3DBP cottage stage  -  one click start
echo ============================================================
echo.

if exist "%DST%/Plugins/3DViewerIDV/wwwroot/survivors" goto lib_ok
echo [1/4] installing character models ...
robocopy "%ROOT%/models" "%DST%/Plugins/3DViewerIDV" /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP >nul
goto bp
:lib_ok
echo [1/4] models already installed - skip

:bp
echo [2/4] starting BP software ...
if not exist "%ROOT%/program/NeoBPSys.AwAUI.exe" goto no_bp
pushd "%ROOT%/program"
start "" "NeoBPSys.AwAUI.exe"
popd
goto web
:no_bp
echo   [ERROR] program/NeoBPSys.AwAUI.exe not found - archive not fully extracted?
pause
exit /b 1

:web
echo [3/4] turning on Web Renderer in BP (background, best effort) ...
start "" /b powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%ROOT%/tools/autoweb.ps1"
ping -n 7 127.0.0.1 >nul

echo [4/4] starting 3DBP stage ...
if not exist "%ROOT%/stage/3dbp-stage.pck" echo   [WARN] stage/3dbp-stage.pck missing
pushd "%ROOT%/stage"
start "" "3dbp-stage.exe" -- --neobp-port 19527
popd

echo.
echo Done. The stage window shows a status bar in the top-left:
echo   neobp: connected :19527  ^| picks ^| models
echo If it says Web Renderer not started, open FrontManage -^> Web Renderer -^> Start once.
echo.
pause
"""

START_STAGE = """@echo off
chcp 437 >nul
title 3DBP stage - cottage (NeoBPSys)
cd /d "%~dp0stage"
echo [3DBP] start stage. First start Web Renderer in BP (default port 19527).
start "" "%~dp0stage/3dbp-stage.exe" -- %*
"""

README = """3DBP 中世纪小屋 · NeoBPSys 完整包（v22）
============================================================

给「新版 BP 软件」NeoBPSys.AwAUI（界面顶上是 5 那一版）配的一整套：
BP 软件本体 + 3D 舞台 + 87 个角色模型 + 一键安装启动。

【为什么不是原来的插件包】
新版宿主是 Native AOT 单文件，不再加载旧 WPF 插件（没有 Plugins 目录、
没有 PluginBase/manifest.yml、不做动态程序集加载）。所以 3D 舞台改成独立窗口，
自己连宿主「前台管理 → Web 推流」拿选人 —— 零插件、零额外进程。

【目录】
  program/NeoBPSys.AwAUI.exe     BP 软件本体（含 Resources/Viewer3D/WebRenderer）
  stage/3dbp-stage.exe + .pck    3D 舞台（中世纪小屋场景）
  models/                        87 个角色模型（求生 52 / 监管 35，约 0.9GB）
  start_all.bat                  一键：装模型 + 起 BP + 自动开 Web 推流 + 起舞台（推荐）
  install_and_start.bat          装模型库 + 起 BP + 起舞台（不动 Web 推流，兜底用）
  start_stage.bat                只起舞台
  tools/autoweb.ps1              自动点开 Web 推流的 UIA 小脚本（start_all 会调）
  使用说明.txt                    本文件

【一键用起来（现在只要一步）】
  解压 → 双击 start_all.bat，它会自动：
    1 装角色模型库（已装则跳过）
    2 起 BP 软件
    3 后台帮你点开「前台管理 → Web 推流 → 启动」
    4 起 3D 舞台
  舞台左上角有状态条，直接告诉你连没连上、每个角色模型找到没：
    3DBP 舞台   neobp: 已连接 :19527  snapshot×12
    选人 3/5: 厂长 园丁 医生 律师
    模型: 厂长 ✓  园丁 ✓  医生 ✓  律师 ✗
  直播时想关掉状态条：start_stage.bat -- --hud off
  （万一手动点的兜底：install_and_start.bat 只起 BP+舞台，不动 Web 推流）
     舞台日志（stage 目录里的控制台窗口）会出现：
       [stage] neobp 连接 ws://127.0.0.1:19527/ws err=0
       [stage] neobp 已 attach BpWindow（等 snapshot）
       [stage] neobp snapshot #1 → hunter=… survivors=[…]
     之后选人，舞台自动上人：新选中的角色给特写，五个人齐了「全员中景 ↔ 单人特写」。

【OBS 怎么摆】
  · 底层：窗口采集「3DBP 舞台」（16:9，建议 1280×720 / 1920×1080）
  · 上层：浏览器源 http://127.0.0.1:19527/（或窗口采集 BP 的前台窗口）
  舞台是不透明窗口，BP 前台是透明叠层 —— 靠 OBS 合成，不要指望嵌进 BP 窗口。

【常用参数】（加在 start_stage.bat 后面的 -- 之后）
  --neobp off            关掉自动选人桥
  --neobp-port 19528     Web 推流端口不是 19527 时改这里
  --char-height 1.6      人物身高（米，默认 1.46）
  --cu group             锁定镜头（porch/three_quarter/door/group/s0..s3/hunter）
  --tonemap linear       回到与 Blender 直出对齐的观感（默认 aces）
  --exposure 0.75        曝光倍率（默认 0.56，觉得暗往上加）
  --wind off             关草地风
  --director off         关自动运镜

【IPC（可选）】
  127.0.0.1:45700，一行一条 JSON：
    {"cmd":"picks","hunter":"厂长","survivors":["园丁","医生","律师","慈善家"]}
    {"cmd":"wind","strength":1.2,"speed":0.8}
    {"cmd":"exposure","scale":0.8}
    {"cmd":"screenshot","path":"D:/shot.png"}
    {"cmd":"debug"}

【常见问题】
  Q: 舞台窗口没出来？
  A: 看 stage 目录有没有 3dbp-stage.pck（必须和 exe 同目录）。
  Q: 左上角状态条写「宿主 Web 推流没开」？
  A: 说明 BP 的 Web 推流没起来。双击 start_all.bat 会自动点；
     手动：BP「前台管理 → Web 推流 → 启动」，看到 19527 即可。
  Q: 状态条里某个角色是 ✗？
  A: 那个名字在模型库里找不到（名字带后缀/新角色）。把状态条截图发我，加别名即可。
  Q: 选了人舞台上没人？
  A: 先看舞台日志有没有 neobp snapshot：
     · 没有 → Web 推流没启动 / 端口不对（--neobp-port 指定）
     · 有但全空 → 宿主里没有进行中的对局或没选人
     · 有名字但缺模型 → 模型库没装到 %APPDATA%/neo-bpsys-wpf/Plugins/3DViewerIDV
       （双击 install_and_start.bat 会自动装）
  Q: 卡？
  A: 1280×720 实测 60~80fps，1920×1080 约 50fps；吃力就 --wind off 或缩窗口。

【版本】
  场景：草地中世纪小房子（含 RFS 电竞馆旧场景，--profile arena 可切）
  画质：ACES + SDFGI/SSIL/SSAO/SSR + 四级级联方向光阴影 + 草/花/树实时风
  桥：NeoBPSys Web Renderer（/ws + snapshot.Values）
  打包：2026-12-28
"""

STORED_EXT = (".exe", ".pck", ".dll", ".glb", ".gltf", ".jpg", ".jpeg", ".png",
              ".bin", ".dat", ".ico", ".bmp", ".webp", ".wav", ".mp3", ".ttf", ".otf")


def add_tree(z, src, arc_prefix):
    n = 0
    total = 0
    for dirpath, _, files in os.walk(src):
        for f in files:
            p = os.path.join(dirpath, f)
            rel = os.path.relpath(p, src).replace(os.sep, "/")
            arc = arc_prefix + rel
            zi = zipfile.ZipInfo.from_file(p, arc)
            zi.compress_type = zipfile.ZIP_STORED if rel.lower().endswith(STORED_EXT) else zipfile.ZIP_DEFLATED
            with open(p, "rb") as fh:
                z.writestr(zi, fh.read())
            n += 1
            total += os.path.getsize(p)
    return n, total


def add_text(z, arc, text):
    # cmd 只认 CRLF；zipfile.writestr(str) 不写 BOM
    zi = zipfile.ZipInfo(arc, date_time=time.localtime()[:6])
    zi.compress_type = zipfile.ZIP_DEFLATED
    body = text.replace(chr(13) + chr(10), chr(10)).replace(chr(10), chr(13) + chr(10))
    z.writestr(zi, body.encode("utf-8"))


def main():
    t0 = time.time()
    if os.path.exists(OUT):
        os.remove(OUT)
    with zipfile.ZipFile(OUT, "w", zipfile.ZIP_DEFLATED, compresslevel=6, allowZip64=True) as z:
        n1, s1 = add_tree(z, BP, ROOT + "program/")
        print("  program/  %5d files  %6.1f MB" % (n1, s1 / 1048576))
        n2, s2 = add_tree(z, STAGE, ROOT + "stage/")
        print("  stage/    %5d files  %6.1f MB" % (n2, s2 / 1048576))
        n3, s3 = add_tree(z, LIB, ROOT + "models/")
        print("  models/   %5d files  %6.1f MB" % (n3, s3 / 1048576))
        add_text(z, ROOT + "install_and_start.bat", INSTALL)
        add_text(z, ROOT + "start_all.bat", START_ALL)
        add_text(z, ROOT + "tools/autoweb.ps1", open(r"C:\Users\win\WorkBuddy\2026-12-13-20-01-43\3dbp\tools\autoweb.ps1", encoding="utf-8").read())
        add_text(z, ROOT + "start_stage.bat", START_STAGE)
        add_text(z, ROOT + "使用说明.txt", README)
    print("zip: %s  %.1f MB  %.0fs" % (OUT, os.path.getsize(OUT) / 1048576.0, time.time() - t0))


main()
