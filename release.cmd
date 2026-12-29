@echo off
rem Publishes a new version for the store tablet. Example:  .\release "Faster reports"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tool\release.ps1" %*
