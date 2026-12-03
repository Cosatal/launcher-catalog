# Publie le launcher sur la release fixe 'launcher' : Launcher.exe + launcher.json { version, sha256 }.
# Avant : augmenter <Version> dans src\Launcher\Launcher.csproj.
param(
    [string]$Repository = 'Cosatal/launcher-catalog',
    [string]$Root = (Split-Path (Split-Path $PSScriptRoot))   # dossier contenant src\Launcher\
)
$ErrorActionPreference = 'Stop'

$csproj = Join-Path $Root 'src\Launcher\Launcher.csproj'
$version = ([xml](Get-Content -LiteralPath $csproj -Raw)).Project.PropertyGroup.Version | Where-Object { $_ } | Select-Object -First 1
if ($version -isnot [string] -or -not [version]::TryParse($version, [ref]$null)) { throw "<Version> introuvable ou invalide dans $csproj" }

dotnet publish (Join-Path $Root 'src\Launcher') -c Release
if ($LASTEXITCODE) { throw "échec de dotnet publish" }
$exe = Join-Path $Root 'src\Launcher\bin\Release\net8.0-windows\win-x64\publish\Launcher.exe'
if (-not (Test-Path -LiteralPath $exe)) { throw "introuvable : $exe" }
$sha = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()

$tmp = Join-Path ([IO.Path]::GetTempPath()) "publish-launcher-$PID"
New-Item -ItemType Directory -Force $tmp | Out-Null
$json = Join-Path $tmp 'launcher.json'
[IO.File]::WriteAllText($json, (ConvertTo-Json -InputObject ([ordered]@{ version = $version; sha256 = $sha })))

# « release not found » sur stderr est attendu la première fois : Windows PowerShell 5.1 en ferait une erreur fatale avec Stop.
$ErrorActionPreference = 'Continue'
gh release view launcher -R $Repository *> $null
$ErrorActionPreference = 'Stop'
if ($LASTEXITCODE) {
    gh release create launcher -R $Repository --title launcher --notes "Dernière version du launcher (scripts/publish-launcher.ps1)."
    if ($LASTEXITCODE) { throw "échec de la création de la release 'launcher'" }
}
gh release upload launcher $exe $json -R $Repository --clobber
if ($LASTEXITCODE) { throw "échec de l'upload" }
Remove-Item -Recurse -Force $tmp
Write-Host "Launcher $version publié (sha256 $sha)"
