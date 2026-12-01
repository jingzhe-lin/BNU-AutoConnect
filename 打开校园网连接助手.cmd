@echo off
start "Campus Network App" powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0CampusNetworkApp.ps1"
