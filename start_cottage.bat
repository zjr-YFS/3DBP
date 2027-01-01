@echo off
rem 3DBP · 草地中世纪小房子（新场景，打包版 3dbp-stage.exe + 3dbp-stage.pck）
rem 默认播放导播环绕运镜；想固定机位就加参数: -- --director off --cam CAM_Overview
cd /d "%~dp0stage_out"
start "" "%~dp0stage_out\3dbp-stage.exe" -- %*
