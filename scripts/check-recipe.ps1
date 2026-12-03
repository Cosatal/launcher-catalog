# Valide une recette (SPEC.md §1). Lève une erreur claire si elle est invalide.
# Usage : ./scripts/check-recipe.ps1 recipes/<id>.json
param([Parameter(Mandatory)][string]$Path)
$ErrorActionPreference = 'Stop'
$file = Split-Path $Path -Leaf
function Fail($msg) { throw "Recette invalide ($file) : $msg" }

try { $r = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json } catch { Fail "JSON illisible : $($_.Exception.Message)" }

foreach ($f in 'id', 'name', 'project', 'source.repo', 'source.ref', 'license', 'get.exe', 'launch', 'profiles') {
    $v = $r
    foreach ($p in $f.Split('.')) { if ($null -ne $v) { $v = $v.$p } }
    if ($null -eq $v -or "$v".Trim() -eq '') { Fail "champ obligatoire manquant : $f" }
}
if ($r.id -cnotmatch '^[a-z0-9-]+$') { Fail "id '$($r.id)' : seuls [a-z0-9-] sont permis" }
if ($r.id -cne [IO.Path]::GetFileNameWithoutExtension($Path)) { Fail "id '$($r.id)' différent du nom du fichier" }
if ($r.source.repo -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') { Fail "source.repo '$($r.source.repo)' doit être de la forme owner/repo" }
# pas de '-' en tête : la ref est passée en argument à git/gh
if ($r.source.ref -notmatch '^[A-Za-z0-9_.][A-Za-z0-9_./-]*$') { Fail "source.ref '$($r.source.ref)' invalide" }
if ($r.get.exe -notmatch '^[^\\/:*?"<>|]+\.exe$' -or $r.get.exe -in 'America.exe', 'game_scarlett_master.exe') { Fail "get.exe doit être un nom de fichier .exe sans chemin (et pas celui du jeu)" }

$hasAsset = [bool]$r.get.releaseAsset
$hasBuild = $null -ne $r.get.build
if ($hasAsset -eq $hasBuild) { Fail "get doit contenir soit releaseAsset, soit build (exactement un des deux)" }
if ($hasBuild -and (-not $r.get.build.command -or -not $r.get.build.output)) { Fail "get.build exige command et output" }
# 'latest' = dernière release amont (hors prerelease), résolue par le CI : n'a de sens qu'avec releaseAsset.
if ($r.source.ref -ceq 'latest' -and -not $hasAsset) { Fail "source.ref 'latest' n'est permis qu'avec get.releaseAsset" }
if (@($r.profiles.PSObject.Properties).Count -lt 1) { Fail "profiles : au moins un profil" }

$allowed = 'MIT', 'Apache-2.0', 'BSD-2-Clause', 'BSD-3-Clause', 'MPL-2.0', 'GPL-2.0', 'GPL-3.0',
           'LGPL-2.1', 'LGPL-3.0', 'AGPL-3.0', 'Zlib', 'Unlicense'
if (($r.license -replace '-(only|or-later)$', '') -cnotin $allowed) {
    Fail "licence '$($r.license)' non autorisée (autorisées : $($allowed -join ', '), suffixes -only/-or-later acceptés)"
}
# caches : dossiers que le launcher propose de vider (fenêtre « Espace disque ») ; il refuse tout chemin hors de
# %LOCALAPPDATA%\<dossier>\<sous-dossier>.
foreach ($c in @($r.caches | Where-Object { $null -ne $_ })) {
    if ($c -notmatch '^%LOCALAPPDATA%(\\[^\\/:*?"<>|.][^\\/:*?"<>|]*){2,}$' -or $c -match '^%LOCALAPPDATA%\\(Clauncher|Microsoft|Temp|Packages)\\') {
        Fail "caches : '$c' doit être de la forme %LOCALAPPDATA%\dossier\sous-dossier"
    }
}
