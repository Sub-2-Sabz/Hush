$root = Resolve-Path "$PSScriptRoot\..\.."
Set-Location $root
cargo build --release -p hush_ffi
New-Item -ItemType Directory -Force app\native | Out-Null
Copy-Item target\release\hush_core.dll app\native\
if (-not (Test-Path app\native\arti.exe)) {
  $f = if ($env:ARTI_FEATURES) { $env:ARTI_FEATURES } else { "onion-service-client,onion-service-service" }
  cargo install arti --locked --root target\arti --features $f
  Copy-Item target\arti\bin\arti.exe app\native\
}
Set-Location app
flutter build windows --release
Write-Host "Run: app\build\windows\x64\runner\Release\hush.exe"
