@echo off
rem 3DBP · RFS 电竞馆（旧场景，档案 arena；资产与脚本都保留，随时可切回）
cd /d "%~dp0stage_out"
start "" "%~dp0stage_out\3dbp-stage.exe" -- --profile arena %*
