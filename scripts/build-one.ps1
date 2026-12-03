# Prépare une recette au commit donné et produit out/<id>-<commit7>.zip (+ .sha256). SPEC.md §2.
# releaseAsset : zip de l'exe amont. build : zip de la source (le launcher la compile chez le joueur).
# Usage (CI, windows) : ./scripts/build-one.ps1 <id> <commit40> [<ref résolue>]
# <ref résolue> = tag de release amont trouvé par l'étape plan ; obligatoire si source.ref vaut 'latest'.
param([Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)][string]$Commit, [string]$Ref)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

$root = Split-Path $PSScriptRoot
$recipeFile = Join-Path $root "recipes/$Id.json"
& "$PSScriptRoot/check-recipe.ps1" $recipeFile
$r = Get-Content -LiteralPath $recipeFile -Raw -Encoding UTF8 | ConvertFrom-Json
if ($Commit -notmatch '^[0-9a-f]{40}$') { throw "commit invalide : $Commit" }
if (-not $Ref) { $Ref = $r.source.ref }
if ($Ref -ceq 'latest') { throw "source.ref 'latest' : passer le tag résolu par l'étape plan" }
if ($Ref -notmatch '^[A-Za-z0-9_.][A-Za-z0-9_./-]*$') { throw "ref invalide : $Ref" }
$tag = "$Id-$($Commit.Substring(0, 7))"
$tmp = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { [IO.Path]::GetTempPath() }
$src = Join-Path $tmp "src-$tag"
$stage = Join-Path $tmp "stage-$tag"
$dl = Join-Path $tmp "dl-$tag"
Remove-Item $src, $stage, $dl -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory $src, $stage, $dl | Out-Null

# Source au commit exact
git init -q $src
git -C $src fetch -q --depth 1 "https://github.com/$($r.source.repo)" $Commit
git -C $src -c advice.detachedHead=false checkout -q FETCH_HEAD

$licenses = @(Get-ChildItem -LiteralPath $src -File | Where-Object Name -Match '^(LICENSE|COPYING)')
if (-not $licenses) { throw "$($r.source.repo) : aucun fichier LICENSE*/COPYING* à la racine, build refusée" }

$exe = $r.get.exe
$pdb = [IO.Path]::ChangeExtension($exe, '.pdb')
if ($r.get.build) {
    # Compilée sur le PC du joueur par le launcher : on publie la source au commit exact (rien n'est exécuté ici).
    Remove-Item (Join-Path $src '.git') -Recurse -Force
    Copy-Item (Join-Path $src '*') $stage -Recurse -Force
    $mirror = $src   # même garde-fou « fichiers du jeu » que pour les zips amont
} else {
    # releaseAsset : $Ref est le tag de la release amont (source.ref, ou celui résolu pour 'latest').
    gh release download $Ref -R $r.source.repo -p $r.get.releaseAsset -D $dl
    $assets = @(Get-ChildItem $dl -File)
    if ($assets.Count -ne 1) { throw "le motif '$($r.get.releaseAsset)' correspond à $($assets.Count) assets (1 attendu)" }
    if ($assets[0].Extension -eq '.zip') {
        Expand-Archive $assets[0].FullName (Join-Path $dl 'x')
        $found = @(Get-ChildItem (Join-Path $dl 'x') -Recurse -File -Filter $exe)
        if ($found.Count -ne 1) { throw "$exe trouvé $($found.Count) fois dans $($assets[0].Name) (1 attendu)" }
        $exeSrc = $found[0].FullName
        $mirror = $found[0].DirectoryName   # le zip amont est repris tel quel (DLL, scripts, dossiers à côté de l'exe)
    } else {
        $exeSrc = $assets[0].FullName
    }
}
# Plus aucun appel gh après ce point : jeton retiré avant de toucher au contenu amont.
Remove-Item Env:GH_TOKEN, Env:GITHUB_TOKEN -ErrorAction SilentlyContinue
if (-not $r.get.build) {
    if (-not (Test-Path -LiteralPath $exeSrc -PathType Leaf)) { throw "exe introuvable : $exeSrc" }
    if ($mirror) { Copy-Item (Join-Path $mirror '*') $stage -Recurse }
    Copy-Item -LiteralPath $exeSrc (Join-Path $stage $exe) -Force
    $pdbSrc = [IO.Path]::ChangeExtension($exeSrc, '.pdb')
    if (Test-Path -LiteralPath $pdbSrc) { Copy-Item -LiteralPath $pdbSrc (Join-Path $stage $pdb) }
    $licenses | Copy-Item -Destination $stage -Force
}
@"
https://github.com/$($r.source.repo)
ref: $Ref
commit: $Commit
license: $($r.license)
"@ | Set-Content (Join-Path $stage 'SOURCE.txt') -Encoding utf8

if ($mirror) {
    # Garde-fou : jamais de fichier du jeu ni de cache de shaders, même si le zip amont en contenait.
    $bad = @(Get-ChildItem $stage -Recurse -Force -File | Where-Object {
        $_.Name -in 'America.exe', 'game_scarlett_master.exe', 'MicrosoftGame.Config' -or $_.Extension -in '.rpf', '.xvd', '.xvc' })
} else {
    # Garde-fou : rien d'autre que exe, pdb, licences, SOURCE.txt.
    $ok = @($exe, $pdb, 'SOURCE.txt') + $licenses.Name
    $bad = @(Get-ChildItem $stage -Recurse -Force | Where-Object { $_.PSIsContainer -or $_.Name -cnotin $ok })
}
if ($bad) { throw "fichiers non autorisés dans le zip : $($bad.Name -join ', ')" }

$out = Join-Path $root 'out'
New-Item -ItemType Directory $out -Force | Out-Null
$zip = Join-Path $out "$tag.zip"
Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip -Force
$sha = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
"$sha  $tag.zip" | Set-Content "$zip.sha256" -Encoding ascii
Write-Host "$tag.zip  sha256: $sha"
