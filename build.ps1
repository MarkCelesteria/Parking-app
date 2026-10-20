$v = (Select-String -Path pubspec.yaml -Pattern '^version:\s*(\S+)').Matches[0].Groups[1].Value
$tag = $v -replace '\+', '_'

flutter build apk --release --obfuscate --split-debug-info=build/symbols
if ($LASTEXITCODE -ne 0) { Write-Host "Build failed"; exit 1 }

$out = "build\app\outputs\flutter-apk"
Copy-Item "$out\app-release.apk" "$out\ParkIT-$tag.apk" -Force

# keep this build's symbols so crash reports can still be decoded later
New-Item -ItemType Directory -Force -Path "symbols_archive" | Out-Null
Copy-Item "build\symbols" "symbols_archive\$tag" -Recurse -Force

Write-Host "Done: $out\ParkIT-$tag.apk"