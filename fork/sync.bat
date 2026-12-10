@echo off
rem [fork: runas-other-user] 双击运行：同步上游、在 fork 的 CI 上构建，等构建完成后下载并核验安装程序
rem （即 sync.ps1 -Wait）。命令行里可追加参数，原样传给 sync.ps1，例如 sync.bat -RunId 运行编号。
rem 结束后（包括出错时）暂停，窗口不会自动关闭。
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0sync.ps1" -Wait %*
echo.
echo exit code: %errorlevel%
pause
