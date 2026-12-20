@echo off
setlocal
set "ROOT=%USERPROFILE%\_data\sdk"
set "JAVA_HOME=%ROOT%\jdk-17"
set "ANDROID_HOME=%ROOT%\android"
set "ANDROID_SDK_ROOT=%ANDROID_HOME%"
set "GRADLE_USER_HOME=%ROOT%\gradle"
set "PUB_CACHE=%ROOT%\pub-cache"
set "PATH=%ROOT%\flutter-3.50.3\bin;%JAVA_HOME%\bin;%ANDROID_HOME%\cmdline-tools\latest\bin;%ANDROID_HOME%\platform-tools;%PATH%"
set "ANDROID_USER_HOME=%ROOT%\android-user"
set "ANDROID_AVD_HOME=%ROOT%\android-user\avd"
set "ANDROID_EMULATOR_HOME=%ROOT%\android-user"
set "TEMP=%ROOT%\tmp"
set "TMP=%TEMP%"
set "XDG_CONFIG_HOME=%ROOT%\config"
set "FLUTTER_SUPPRESS_ANALYTICS=true"
set "DART_SUPPRESS_ANALYTICS=true"
cd /d "%USERPROFILE%\_data\code\optima" || exit /b 1
if not exist "%ROOT%\tmp" mkdir "%ROOT%\tmp" || exit /b 1
set "npm_config_cache=%ROOT%\npm-cache"
set "PROJECT=%USERPROFILE%\_data\code\optima"
set "CLI=%ROOT%\codex-cli\node_modules\.bin\codex.cmd"
if not exist "%PROJECT%\.git" (
  echo Missing local Git checkout in %PROJECT%.
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PROJECT%\tools\Install.ps1" -Ensure
if errorlevel 1 (
  echo Setup incomplete. Review the error above.
  pause
  exit /b 1
)
if exist "%ROOT%\node22\npm.cmd" set "PATH=%ROOT%\node22;%PATH%"
if exist "%CLI%" goto local
where codex >nul 2>&1
if not errorlevel 1 goto installed
where npm.cmd >nul 2>&1
if errorlevel 1 (
  echo Codex CLI or Node.js with npm is required. No system changes made.
  pause
  exit /b 1
)
choice /C YN /M "Install OpenAI Codex CLI in %ROOT%\codex-cli using npm"
if errorlevel 2 exit /b 1
if errorlevel 1 goto install
exit /b 1
:install
call npm.cmd install --prefix "%ROOT%\codex-cli" --no-audit --no-fund @openai/codex
if not exist "%CLI%" (
  echo Codex CLI installation failed.
  pause
  exit /b 1
)
:local
call "%CLI%" --cd "%PROJECT%" --add-dir "%ROOT%" --sandbox workspace-write --ask-for-approval on-request
exit /b %errorlevel%
:installed
call codex --cd "%PROJECT%" --add-dir "%ROOT%" --sandbox workspace-write --ask-for-approval on-request
exit /b %errorlevel%
