@echo off
rem Makes the store's permanent signing key. Run this once, ever.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tool\make_key.ps1" %*
