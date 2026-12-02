# Met à jour index.json (SPEC.md §3) et le publie sur la release 'index'.
# Hors ligne (tests) : -OldIndex <fichier> -NoPublish.
param(
    [string]$Repository = $env:GITHUB_REPOSITORY,
    [string]$BuildsFile,   # JSON [{id, tag, commit, sha256, size, date}] des builds publiées à ce passage
    [string]$OldIndex,     # index actuel ; absent => téléchargé depuis la release 'index'
    [string]$RecipesDir = (Join-Path (Split-Path $PSScriptRoot) 'recipes'),
    [string]$Out = 'index.json',
    [switch]$NoPublish
)
$ErrorActionPreference = 'Stop'
function Read-Json($p) { Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json }
$Out = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Out)

$indexExists = $false
if (-not $OldIndex) {
    $msg = gh release view index -R $Repository 2>&1
    if ($LASTEXITCODE -eq 0) {
        $indexExists = $true
        $OldIndex = Join-Path ([IO.Path]::GetTempPath()) "old-index-$PID.json"
        gh release download index -R $Repository -p index.json -O $OldIndex --clobber
        if ($LASTEXITCODE) { throw "échec du téléchargement de l'index actuel" }
    } elseif ("$msg" -notmatch 'not found') {
        throw "impossible de lire la release 'index' : $msg"   # ne pas écraser l'index sur une panne réseau
    }
}

# Dernière release <id>-<commit7> du catalogue, relue depuis GitHub (corps : "sha256: …" et "commit: …").
function Find-Release($id) {
    $all = gh release list -R $Repository --limit 1000 --json tagName,createdAt | ConvertFrom-Json
    if ($LASTEXITCODE) { throw "impossible de lister les releases" }
    $last = $all | Where-Object { $_.tagName -match "^$([regex]::Escape($id))-[0-9a-f]{7}$" } | Sort-Object createdAt -Descending | Select-Object -First 1
    if (-not $last) { return $null }
    $tag = $last.tagName
    $rel = gh release view $tag -R $Repository --json body,assets,createdAt | ConvertFrom-Json
    if ($LASTEXITCODE) { throw "impossible de lire la release $tag" }
    $zip = $rel.assets | Where-Object name -eq "$tag.zip"
    if ($rel.body -notmatch 'sha256: ([0-9a-f]{64})') { return $null }
    $sha = $Matches[1]
    if ($rel.body -notmatch 'commit: ([0-9a-f]{40})' -or -not $zip) { return $null }
    [ordered]@{
        tag    = $tag
        url    = "https://github.com/$Repository/releases/download/$tag/$tag.zip"
        sha256 = $sha
        commit = $Matches[1]
        date   = ([datetime]$rel.createdAt).ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
        size   = [long]$zip.size
    }
}

$old = @{}
if ($OldIndex -and (Test-Path -LiteralPath $OldIndex)) {
    foreach ($e in (Read-Json $OldIndex).builds) { $old[$e.recipe.id] = $e.build }
}
$new = @{}
if ($BuildsFile) { foreach ($b in (Read-Json $BuildsFile)) { $new[$b.id] = $b } }

$entries = foreach ($f in Get-ChildItem -LiteralPath $RecipesDir -Filter *.json | Sort-Object Name) {
    $id = $f.BaseName
    if ($new.ContainsKey($id)) {
        $b = $new[$id]
        $build = [ordered]@{
            tag    = $b.tag
            url    = "https://github.com/$Repository/releases/download/$($b.tag)/$($b.tag).zip"
            sha256 = $b.sha256
            commit = $b.commit
            date   = $b.date
            size   = [long]$b.size
        }
    } elseif ($old.ContainsKey($id)) {
        $build = $old[$id]   # build échouée ou inchangée : on garde l'entrée précédente
    } elseif (-not $NoPublish -and ($build = Find-Release $id)) {
        # release publiée mais absente de l'index (passage précédent interrompu) : reprise
    } else {
        continue             # jamais construite : absente de l'index
    }
    [ordered]@{ recipe = (Read-Json $f.FullName); build = $build }
}

$index = [ordered]@{
    version   = 1
    generated = (Get-Date).ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
    builds    = @($entries)
}
[IO.File]::WriteAllText($Out, (ConvertTo-Json -InputObject $index -Depth 20))
Write-Host "$Out : $(@($entries).Count) build(s)"

if (-not $NoPublish) {
    if (-not $indexExists) { gh release view index -R $Repository *> $null; $indexExists = $LASTEXITCODE -eq 0 }
    if (-not $indexExists) {
        gh release create index -R $Repository --title index --notes "Index du catalogue (généré par le CI)."
        if ($LASTEXITCODE) { throw "échec de la création de la release 'index'" }
    }
    gh release upload index $Out -R $Repository --clobber
    if ($LASTEXITCODE) { throw "échec de l'upload de index.json" }
}
