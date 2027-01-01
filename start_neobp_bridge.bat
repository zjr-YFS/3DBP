@echo off
rem 新版 NeoBPSys.AwAUI（AOT，不再加载旧 WPF 插件）→ 3DBP 舞台 的选人桥
rem 前提：新宿主里「前台管理 → Web 推流 → 启动」（默认端口 19527），舞台已启动（IPC 45700）
chcp 65001 >nul
cd /d "%~dp0"
echo [3DBP] 连接 NeoBPSys Web Renderer (ws://127.0.0.1:19527/ws) → 舞台 IPC 45700
python tools\neobp_bridge.py --ws 19527 --stage 45700
pause
