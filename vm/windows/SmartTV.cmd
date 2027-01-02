@echo off
title SmartTV OS
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0SmartTV.ps1" %*
echo.
pause
