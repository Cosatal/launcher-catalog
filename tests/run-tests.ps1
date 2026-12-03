# Tests hors ligne de check-recipe.ps1 et make-index.ps1. Usage : pwsh tests/run-tests.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$check = Join-Path $root 'scripts/check-recipe.ps1'
$makeIndex = Join-Path $root 'scripts/make-index.ps1'
$sample = Join-Path $root 'tests/victory-main.json'
$tmp = Join-Path ([IO.Path]::GetTempPath()) "catalog-tests-$PID"
New-Item -ItemType Directory $tmp -Force | Out-Null
$failures = 0
function Assert($cond, $msg) { if ($cond) { Write-Host "OK   $msg" } else { Write-Host "FAIL $msg"; $script:failures++ } }
function Write-Recipe($dir, $obj) {
    New-Item -ItemType Directory $dir -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $dir "$($obj.id).json"), (ConvertTo-Json $obj -Depth 10))
}
function Get-Error($path) { try { & $check $path; $null } catch { "$_" } }
function New-Sample { Get-Content $sample -Raw -Encoding UTF8 | ConvertFrom-Json }

try {
    # --- check-recipe ---
    Assert ($null -eq (Get-Error $sample)) 'recette d''exemple valide'

    $r = New-Sample; $r.PSObject.Properties.Remove('launch')
    Write-Recipe "$tmp/bad1" $r
    $e = Get-Error "$tmp/bad1/victory-main.json"
    Assert ($e -match 'launch') "champ manquant refusé ($e)"

    $r = New-Sample; $r.license = 'Proprietary'
    Write-Recipe "$tmp/bad2" $r
    $e = Get-Error "$tmp/bad2/victory-main.json"
    Assert ($e -match 'Proprietary') "licence interdite refusée ($e)"

    $r = New-Sample; $r.get | Add-Member releaseAsset 'x-*.zip'
    Write-Recipe "$tmp/bad3" $r
    $e = Get-Error "$tmp/bad3/victory-main.json"
    Assert ($e -match 'releaseAsset') "releaseAsset + build refusé ($e)"

    $r = New-Sample; $r.license = 'GPL-3.0-or-later'
    Write-Recipe "$tmp/ok1" $r
    Assert ($null -eq (Get-Error "$tmp/ok1/victory-main.json")) 'suffixe -or-later accepté'

    $r = New-Sample; $r.source.ref = 'latest'; $r.get.PSObject.Properties.Remove('build'); $r.get | Add-Member releaseAsset 'victory.exe'
    Write-Recipe "$tmp/ok2" $r
    Assert ($null -eq (Get-Error "$tmp/ok2/victory-main.json")) 'source.ref latest accepté avec releaseAsset'

    $r = New-Sample; $r.source.ref = 'latest'   # l'exemple est une recette build
    Write-Recipe "$tmp/bad4" $r
    $e = Get-Error "$tmp/bad4/victory-main.json"
    Assert ($e -match 'latest') "source.ref latest refusé avec build ($e)"

    # --- build-one : 'latest' non résolu refusé avant tout accès réseau ---
    $anyId = (Get-ChildItem (Join-Path $root 'recipes') -Filter *.json | Select-Object -First 1).BaseName
    $e = try { & (Join-Path $root 'scripts/build-one.ps1') $anyId ('a' * 40) 'latest'; $null } catch { "$_" }
    Assert ($e -match 'latest') "build-one refuse -Ref latest non résolu ($e)"

    # --- make-index (hors ligne) ---
    $recipes = "$tmp/recipes"
    Write-Recipe $recipes (New-Sample)
    $other = New-Sample; $other.id = 'other-main'; $other.name = 'Other (nouveau nom)'
    Write-Recipe $recipes $other
    $never = New-Sample; $never.id = 'never-main'
    Write-Recipe $recipes $never

    $oldBuild = { param($tag) @{ tag = $tag; url = "u/$tag"; sha256 = ('0' * 64); commit = ('a' * 40); date = '2026-11-01T03:00:00Z'; size = 1 } }
    $oldIndex = @{ version = 1; generated = '2026-11-01T03:00:00Z'; builds = @(
        @{ recipe = @{ id = 'victory-main'; name = 'ancien' }; build = (& $oldBuild 'victory-main-aaaaaaa') },
        @{ recipe = @{ id = 'other-main'; name = 'ancien' }; build = (& $oldBuild 'other-main-aaaaaaa') },
        @{ recipe = @{ id = 'gone-main'; name = 'supprimée' }; build = (& $oldBuild 'gone-main-aaaaaaa') }) }
    [IO.File]::WriteAllText("$tmp/old.json", (ConvertTo-Json $oldIndex -Depth 10))
    $builds = @(@{ id = 'victory-main'; tag = 'victory-main-1a2b3c4'; commit = '1a2b3c4' + ('d' * 33); sha256 = ('f' * 64); size = 123; date = '2026-12-02T03:00:00Z' })
    [IO.File]::WriteAllText("$tmp/builds.json", (ConvertTo-Json -InputObject $builds -Depth 5))

    & $makeIndex -Repository 'me/launcher-catalog' -RecipesDir $recipes -OldIndex "$tmp/old.json" -BuildsFile "$tmp/builds.json" -Out "$tmp/index.json" -NoPublish
    $idx = Get-Content "$tmp/index.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    $ids = @($idx.builds | ForEach-Object { $_.recipe.id })
    Assert ($idx.version -eq 1 -and $idx.generated -match 'Z$') 'version et generated'
    Assert (($ids -join ',') -eq 'other-main,victory-main') "recette supprimée retirée, jamais construite absente ($($ids -join ','))"
    $v = $idx.builds | Where-Object { $_.recipe.id -eq 'victory-main' }
    Assert ($v.build.tag -eq 'victory-main-1a2b3c4') 'nouvelle build publiée'
    Assert ($v.build.url -eq 'https://github.com/me/launcher-catalog/releases/download/victory-main-1a2b3c4/victory-main-1a2b3c4.zip') 'url de la build'
    Assert ($v.build.size -eq 123 -and $v.build.sha256 -eq ('f' * 64)) 'sha256 et size'
    Assert ($v.recipe.launch -like '*America.exe*' -and $v.recipe.variants[0].env.VICTORY_SHADER_OPT -eq '59') 'recette complète dans l''index'
    $o = $idx.builds | Where-Object { $_.recipe.id -eq 'other-main' }
    Assert ($o.build.tag -eq 'other-main-aaaaaaa') 'build précédente conservée'
    Assert ($o.recipe.name -eq 'Other (nouveau nom)') 'champ recipe rafraîchi'

    # premier passage : pas d'ancien index, aucune build
    & $makeIndex -Repository 'me/x' -RecipesDir $recipes -OldIndex "$tmp/absent.json" -Out "$tmp/empty.json" -NoPublish
    Assert (@((Get-Content "$tmp/empty.json" -Raw | ConvertFrom-Json).builds).Count -eq 0) 'index vide au premier passage'
} finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures) { Write-Host "$failures échec(s)"; exit 1 }
Write-Host 'Tous les tests passent.'
