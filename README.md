# launcher-catalog

Catalogue des builds proposées par Clauncher. Chaque nuit, le CI reprend les recettes de `recipes/`,
publie une release par build (`<id>-<commit7>`) et met à jour `index.json` (release `index`).
Recette `releaseAsset` : la release contient l'exe amont. Recette `build` : elle contient la source au commit,
que le launcher compile sur le PC du joueur (il installe Rust et les outils Microsoft la première fois).

## Ajouter un projet

Ajouter **un seul fichier** `recipes/<projet>-<variante>.json` (voir `recipes/victory-main.json` et `SPEC.md` §1) :

- `id` = nom du fichier, en `[a-z0-9-]+` ;
- `source.repo` = `owner/repo` sur GitHub, `source.ref` = branche, tag ou commit ;
- `get.build` (commande de compilation + chemin de l'exe produit) **ou** `get.releaseAsset`
  (motif du nom d'un asset de la release amont ; dans ce cas `source.ref` doit être le tag de cette release,
  ou `latest` pour suivre la dernière release amont hors prerelease et brouillon : le CI la résout à chaque passage) ;
- au moins un profil dans `profiles` (le premier est le profil recommandé).

Vérifier localement : `pwsh scripts/check-recipe.ps1 recipes/<id>.json` et `pwsh tests/run-tests.ps1`.

## Publier une nouvelle version du launcher

1. Augmenter `<Version>` dans `launcher\Launcher.csproj` (ex. `1.0.0` → `1.0.1`).
2. Lancer `scripts\publish-launcher.ps1` (depuis ce dépôt, `gh` connecté) : il compile le launcher et envoie
   `Launcher.exe` + `launcher.json` (version, sha256) sur la release fixe `launcher`.
3. Au démarrage suivant, les launchers plus anciens proposent la mise à jour (désactivable : `--no-update`).

## Licences

Seules les sources sous licence libre sont acceptées : MIT, Apache-2.0, BSD-2-Clause, BSD-3-Clause, MPL-2.0,
GPL-2.0, GPL-3.0, LGPL-2.1, LGPL-3.0, AGPL-3.0, Zlib, Unlicense (suffixes `-only`/`-or-later` acceptés).
La source doit contenir un fichier `LICENSE*` ou `COPYING*` à sa racine ; il est joint à chaque zip publié
avec un `SOURCE.txt` (dépôt, ref, commit, licence).

## Interdit

Aucun fichier du jeu (America.exe, données, cache de shaders) ni aucun binaire dans ce dépôt, le CI ou les
releases. Les zips publiés ne contiennent que l'exe (ou la source pour une recette `build`), son `.pdb`,
les licences et `SOURCE.txt`.
