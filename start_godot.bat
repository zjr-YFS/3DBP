@echo off
rem 3DBP Stage —— Godot 实时舞台（97 盏灯实时照明 + 体积雾 + 27 机位）
cd /d "%~dp0"
set GODOT=%~dp0..\tools\godot\Godot_v4.8-stable_win64.exe
if not exist "%GODOT%" (
  echo [3DBP] 找不到 Godot: %GODOT%
  pause
  exit /b 1
)
start "" "%GODOT%" --path "%~dp0godot"
