@echo off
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
call flutter test test\lobody_test.dart || goto fail
call flutter build apk --debug || goto fail
echo APK: %CD%\build\app\outputs\flutter-apk\app-debug.apk
pause
exit /b 0
:fail
echo Build failed. Check output.
pause
exit /b 1
