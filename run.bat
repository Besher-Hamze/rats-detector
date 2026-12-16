@echo off
cd /d "%~dp0"
chcp 65001 >nul

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0stop-if-running.ps1"
set "STATE=%errorlevel%"

if "%STATE%"=="0" (
  echo.
  echo الموقع كان شغال، تم إيقافه.
  echo.
  pause
  exit /b 0
)

if "%STATE%"=="3" (
  echo.
  echo المنفذ 8000 مستخدم من برنامج آخر. أوقفه ثم أعد المحاولة.
  echo.
  pause
  exit /b 1
)

if not exist ".venv\Scripts\python.exe" (
  echo Creating the local environment...
  py -3 -m venv .venv
  if errorlevel 1 exit /b 1
  ".venv\Scripts\python.exe" -m pip install --upgrade pip
  ".venv\Scripts\python.exe" -m pip install -r requirements.txt
)
".venv\Scripts\python.exe" -m pip install -q --disable-pip-version-check -r requirements.txt
".venv\Scripts\python.exe" -X utf8 -m app.push
echo.
echo Open http://127.0.0.1:8000
echo.
".venv\Scripts\python.exe" -m uvicorn app.main:app --host 127.0.0.1 --port 8000
