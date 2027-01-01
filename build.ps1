$properties = if ($env:PARKIT_KEY_PROPERTIES) { $env:PARKIT_KEY_PROPERTIES } else { 'android/key.properties' }
if (!(Test-Path -LiteralPath $properties)) { throw 'Set PARKIT_KEY_PROPERTIES or configure android/key.properties before signing.' }
$v = (Select-String -Path pubspec.yaml -Pattern '^version:\s*(\S+)').Matches[0].Groups[1].Value
$tag = $v -replace '\+', '_'
$versionName = $v.Split('+')[0]

flutter build apk --no-pub --release --obfuscate --split-debug-info=build/symbols
if ($LASTEXITCODE -ne 0) { Write-Host "Build failed"; exit 1 }

$out = "build\app\outputs\flutter-apk"
Copy-Item "$out\app-release.apk" "build\ParkIT-$versionName.apk" -Force

flutter build apk --no-pub --release --split-per-abi --obfuscate --split-debug-info=build/symbols
if ($LASTEXITCODE -ne 0) { throw 'Processor-specific APK build failed' }
foreach ($abi in 'arm64-v8a', 'armeabi-v7a', 'x86_64') {
    Copy-Item "$out\app-$abi-release.apk" "build\ParkIT-$versionName-$abi.apk" -Force -ErrorAction Stop
}

# keep this build's symbols so crash reports can still be decoded later
New-Item -ItemType Directory -Force -Path "symbols_archive" | Out-Null
Copy-Item "build\symbols" "symbols_archive\$tag" -Recurse -Force

Write-Host "Done: build\ParkIT-$versionName.apk"
