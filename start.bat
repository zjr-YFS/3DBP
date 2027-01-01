@echo off
chcp 65001 >nul
setlocal
rem 3DBP Studio 一键启动：编译 + 打开程序
set "DOTNET=D:\DevEnv\dotnet\dotnet.exe"
if not exist "%DOTNET%" set "DOTNET=dotnet"

echo [1/2] 编译 3DBP Studio...
"%DOTNET%" build "%~dp0app\ThreeDbpStudio.csproj" -c Release -v q --nologo
if errorlevel 1 (
    echo.
    echo 编译失败。检查是否安装了 .NET 10 SDK。
    pause
    exit /b 1
)

echo [2/2] 启动...
start "" "%~dp0app\bin\Release\net10.0-windows\ThreeDbpStudio.exe"
endlocal
