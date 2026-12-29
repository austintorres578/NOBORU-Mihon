@echo off
rem Builds Noboru-Mihon.vpk: same app as build.bat, but with its own name and title ID,
rem so it installs next to the original Noboru instead of replacing it.
rem Both apps use the same data folder (ux0:data/noboru), so they share library and settings.
rem To replace the original Noboru instead, change TITLE_ID below to NOBOR0001.
setlocal
cd /d "%~dp0"
set "HERE=%~dp0"
if exist "Noboru-Mihon.vpk" del "Noboru-Mihon.vpk"
"%HERE%vita-mksfoex.exe" -s TITLE_ID=NBMH00001 "Noboru-Mihon" param.sfo
if errorlevel 1 goto failed
move /y param.sfo source\sce_sys\ >nul
if errorlevel 1 goto failed
"%HERE%7z.exe" a -tzip "Noboru-Mihon.vpk" -r .\source\* .\source\eboot.bin
if errorlevel 1 goto failed
echo.
echo Built "%HERE%Noboru-Mihon.vpk"
pause
exit /b 0

:failed
echo.
echo BUILD FAILED, see the messages above
pause
exit /b 1
