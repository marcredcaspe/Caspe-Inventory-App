@echo off
rem Takes the screenshots for the cashier guide. Your own app data is not touched.
cd /d "%~dp0"
call flutter run -d windows -t tool/guide_shots.dart --dart-define="OUT=%~dp0guide_screens"
echo.
echo Result:
type "%~dp0guide_screens\result.txt"
echo.
