param([switch]$Ensure)
$ErrorActionPreference = 'Stop'
$root = "$env:USERPROFILE\_data\sdk"
$env:ANDROID_USER_HOME = "$root\android-user"
$env:ANDROID_EMULATOR_HOME = "$root\android-user"
$env:ANDROID_AVD_HOME = "$root\android-user\avd"
$env:TEMP = "$root\tmp"
$env:TMP = $env:TEMP
$env:XDG_CONFIG_HOME = "$root\config"
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
$env:DART_SUPPRESS_ANALYTICS = 'true'
New-Item -ItemType Directory -Force -Path $env:TEMP,$env:ANDROID_USER_HOME,$env:XDG_CONFIG_HOME | Out-Null
$env:JAVA_HOME = "$root\jdk-17"
$env:ANDROID_HOME = "$root\android"
$env:ANDROID_SDK_ROOT = $env:ANDROID_HOME
$env:GRADLE_USER_HOME = "$root\gradle"
$env:PUB_CACHE = "$root\pub-cache"
$flutter = "$root\flutter-3.50.3"
$cli = "$env:ANDROID_HOME\cmdline-tools\latest"
$env:Path = "$flutter\bin;$env:JAVA_HOME\bin;$cli\bin;$env:ANDROID_HOME\platform-tools;$env:Path"
foreach ($command in 'git.exe','curl.exe','tar.exe') { Get-Command $command | Out-Null }
New-Item -ItemType Directory -Force -Path "$root\downloads" | Out-Null
function Get-OptimaArchive($name,$url,$digest,$zip) {
  $part = "$zip.part"
  $sources = @($url)
  if ($name -eq 'flutter-3.50.3') {
    $sources += 'https://www.googleapis.com/download/storage/v1/b/flutter_infra_release/o/releases%2Fstable%2Fwindows%2Fflutter_windows_3.50.3-stable.zip?alt=media'
  }
  for ($attempt = 0; $attempt -lt 5; $attempt++) {
    $source = $sources[$attempt % $sources.Count]
    $offset = 0
    if (Test-Path -LiteralPath $part -PathType Leaf) {
      $offset = (Get-Item -LiteralPath $part).Length
      if ($attempt -eq 0 -and (Get-FileHash -LiteralPath $part -Algorithm SHA256).Hash -eq $digest) {
        Move-Item -LiteralPath $part -Destination $zip -Force
        return
      }
    }
    Write-Host "Downloading $name (attempt $($attempt + 1)/5, offset $offset bytes) from $source"
    & curl.exe -q --fail --location --http1.1 --connect-timeout 25 --speed-limit 1024 --speed-time 90 --continue-at - --output $part $source
    $code = $LASTEXITCODE
    if ($code -eq 0 -and (Test-Path -LiteralPath $part) -and (Get-FileHash -LiteralPath $part -Algorithm SHA256).Hash -eq $digest) {
      Move-Item -LiteralPath $part -Destination $zip -Force
      return
    }
    $reason = "curl exit $code"
    if ($code -eq 0) { $reason = 'Invalid SHA256' }
    Write-Warning "$name - $reason"
    if ($code -eq 23) { throw "curl exit 23: cannot write $part. Check free space and permissions." }
    # Only discard the installer-owned partial file if corrupt or resume is unsupported.
    if ($code -eq 0 -or $code -eq 33 -or $code -eq 36) {
      if (Test-Path -LiteralPath $part -PathType Leaf) { Remove-Item -LiteralPath $part }
    }
    if ($attempt -lt 4) { Start-Sleep -Seconds ($attempt + 1) }
  }
  throw "Download failed: $name ($reason). Retry setup or save $url as $zip and run setup again."
}
function Install-OptimaArchive($name,$url,$digest,$dest,$testFile) {
  if (Test-Path "$dest\$testFile") { Write-Host "Using existing $dest"; return }
  if (Test-Path $dest) { throw "Existing folder needs review: $dest" }
  $zip = "$root\downloads\$name.zip"
  if (!(Test-Path $zip) -or (Get-FileHash $zip).Hash -ne $digest) {
    Get-OptimaArchive $name $url $digest $zip
  }
  $temp = "$root\stage-$([guid]::NewGuid().ToString('N'))"
  New-Item -ItemType Directory -Path $temp | Out-Null
  tar.exe -xf $zip -C $temp
  if ($LASTEXITCODE -ne 0) { throw "Extraction failed: $name" }
  $src = @(Get-ChildItem $temp -Directory)
  if ($src.Count -ne 1 -or !(Test-Path "$($src[0].FullName)\$testFile")) { throw "Unexpected archive: $name" }
  New-Item -ItemType Directory -Path (Split-Path $dest) -Force | Out-Null
  Move-Item $src[0].FullName $dest
  Remove-Item $temp
}
Install-OptimaArchive 'jdk17' 'https://github.com/adoptium/temurin17-binaries/releases/download/jdk-17.0.21.1%2B2/OpenJDK17U-jdk_x64_windows_hotspot_17.0.21.1_2.zip' 'eafba0944f777abdc74d5aad16049c9b5a1275b6ce99e2939ba9f7f3e6f08c87' $env:JAVA_HOME 'bin\java.exe'
Install-OptimaArchive 'android-cli' 'https://dl.google.com/android/repository/commandlinetools-win-17093898_latest.zip' '38b020bc7228564ced7ca5657410569f2528e1a64d4987d9a3eb5ca19c2fdf4a' $cli 'bin\sdkmanager.bat'
Install-OptimaArchive 'flutter-3.50.3' 'https://storage.googleapis.com/flutter_infra_release/releases/stable/windows/flutter_windows_3.50.3-stable.zip' '83e0f5179acbef95a2f01db609753820296834fb7b4e15907a425726fb9963b3' $flutter 'bin\flutter.bat'
if ($Ensure -and !(Get-Command codex -ErrorAction SilentlyContinue) -and !(Test-Path "$root\codex-cli\node_modules\.bin\codex.cmd") -and !(Get-Command npm.cmd -ErrorAction SilentlyContinue) -and !(Test-Path "$root\node22\npm.cmd")) {
  $base = 'https://nodejs.org/dist/latest-v22.x'
  $checks = (Invoke-WebRequest "$base/SHASUMS256.txt" -UseBasicParsing).Content
  if ($checks -is [byte[]]) { $checks = [Text.Encoding]::UTF8.GetString($checks) }
  if ($checks -notmatch '(?m)^([0-9a-f]{64})\s+(node-v22\.\d+\.\d+-win-x64\.zip)\s*$') { throw 'Node.js checksum not found' }
  $fileName = $Matches[2]
  $fileDigest = $Matches[1]
  Install-OptimaArchive $fileName "$base/$fileName" $fileDigest "$root\node22" 'npm.cmd'
}
$project = "$env:USERPROFILE\_data\code\optima"
$required = @('cmake\3.22.1\bin\cmake.exe','platform-tools\adb.exe','platforms\android-36\android.jar','build-tools\36.0.0\aapt2.exe','ndk\28.2.13676358\source.properties')
$missing = @($required | Where-Object { !(Test-Path "$env:ANDROID_HOME\$_") })
$stamp = "$root\optima-flutter-3.50.3.ready"
Set-Location $root
if (!$Ensure -or $missing.Count -gt 0) {
  & "$cli\bin\sdkmanager.bat" "--sdk_root=$env:ANDROID_HOME" 'platform-tools' 'platforms;android-36' 'build-tools;36.0.0' 'ndk;28.2.13676358' 'cmake;3.22.1'
  if ($LASTEXITCODE -ne 0) { throw 'Android setup incomplete' }
  foreach ($item in $required) {
    if (!(Test-Path "$env:ANDROID_HOME\$item")) { throw "Missing $item. Check Android licenses and retry." }
  }
}
if (!$Ensure -or !(Test-Path $stamp) -or !(Test-Path "$flutter\bin\cache\dart-sdk\bin\dart.exe")) {
  & "$flutter\bin\flutter.bat" precache --android
  if ($LASTEXITCODE -ne 0) { throw 'Flutter precache failed' }
  & "$flutter\bin\flutter.bat" doctor -v
  if ($LASTEXITCODE -ne 0) { throw 'Review Flutter diagnostics' }
  New-Item -ItemType File -Force -Path $stamp | Out-Null
}
Set-Location $project
$config = Get-Item '.dart_tool\package_config.json' -ErrorAction SilentlyContinue
$changed = @(Get-Item pubspec.yaml,pubspec.lock | Where-Object { !$config -or $_.LastWriteTimeUtc -gt $config.LastWriteTimeUtc })
if (!$Ensure -or !$config -or $changed.Count -gt 0) {
  & "$flutter\bin\flutter.bat" pub get
  if ($LASTEXITCODE -ne 0) { throw 'Check dependencies' }
}
