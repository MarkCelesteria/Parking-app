$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent (Get-Command flutter.bat).Source)
$engine = Join-Path $root 'bin\cache\artifacts\engine'
$out = 'build\ParkIT-Windows'
New-Item -ItemType Directory -Force -Path "$out\data" | Out-Null
& "$root\bin\cache\dart-sdk\bin\dart.exe" "$root\bin\cache\flutter_tools.snapshot" --no-version-check assemble --output=build/laptop_data '-dTargetPlatform=windows-x64' '-dBuildMode=release' '-dTargetFile=lib/main.dart' release_bundle_windows-x64_assets
if ($LASTEXITCODE -ne 0) { throw 'Flutter build failed' }
Copy-Item "$engine\windows-x64-release\flutter_windows.dll" $out -Force
Copy-Item "$engine\windows-x64\icudtl.dat" "$out\data" -Force
Copy-Item build\laptop_data\windows\app.so "$out\data" -Force
Copy-Item build\laptop_data\flutter_assets "$out\data" -Recurse -Force
if(Test-Path build\native_assets\windows) {Copy-Item build\native_assets\windows\*.dll $out -Force}
g++.exe -std=c++17 -O2 -static-libgcc -static-libstdc++ -mwindows "-I$engine\windows-x64-release" tool\laptop.cpp "$out\flutter_windows.dll" -lole32 -o "$out\ParkIT.exe"
if ($LASTEXITCODE -ne 0) { throw 'Windows runner failed' }
$test = Start-Process -FilePath "$out\ParkIT.exe" -ArgumentList '--check-startup' -WindowStyle Hidden -PassThru -Wait
if ($test.ExitCode -ne 0) { throw "No Flutter frame rendered. Exit code $($test.ExitCode)" }
Write-Host 'ParkIT rendered a Flutter frame.'
Compress-Archive -Path $out -DestinationPath build\ParkIT-Windows.zip -Force
