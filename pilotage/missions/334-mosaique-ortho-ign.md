# Mission 334 — opencanopy : installer la méthode et réparer la mosaïque des ortho IGN

> Écrite le 2026-12-22 par l'orchestrateur. Décision de Pascal du 2026-12-22 : « tu peux ajouter opencanopy aux projets à toucher » (après l'échec de la carte des hauteurs de la forêt communale de Marsannay-la-Côte). Un projet sans la méthode ne reçoit pas de mission de développement : l'installer est la première partie de cette mission, dans la même PR. Dépôt : **opencanopy** (son `CLAUDE.md` prime : code, identifiants et messages en français ; jamais `devtools::document()`, voir son CLAUDE.md). Porte n° 3 déléguée.

## Mission

**En une phrase :** poser dans opencanopy le minimum de la méthode de l'Impératrice (pilotage, commande de tests, plugin), puis faire que la mosaïque des tuiles WMS ne dépasse plus la limite de 4 Go d'un GeoTIFF (assemblage dans le type des tuiles), avec un test.

**Redite par l'agent :** installer le minimum de la méthode dans opencanopy, puis assembler les tuiles WMS dans leur propre type pour ne plus dépasser 4 Go, avec un test.

## Partie 1 — la méthode, au minimum

- `pilotage/journal.md` (ajout seul), `pilotage/kanban.md`, `pilotage/missions/` : gabarits du plugin `imperatrice` (skill `imperatrice:demarrer`, sans le questionnaire du brief : `docs/brief.md` reste à écrire avec Pascal par `/imperatrice:brief`, dis-le dans le kanban).
- `.claude/test-command` : la suite testthat du paquet, en priorité basse, sans réseau ni modèle (les tests qui demandent Python, le réseau ou un checkpoint sont sautés proprement, `skip_if_not`).
- `.claude/settings.json` (versionné) : plugin `imperatrice@pobsteta` activé ; ne touche pas à `.claude/settings.local.json` (local, non versionné : vérifie qu'il est ignoré, sinon ajoute-le à `.gitignore`).
- Une section courte « Méthode » dans `CLAUDE.md` (orchestrateur : nemetonplateforme ; rien d'autre ne change dans ce fichier).

## Partie 2 — la mosaïque

**Constat de l'orchestrateur (reproduit le 2026-12-22 sur les tuiles de `outputs/fc_marsannay/`, à ne pas modifier)** : `download_ign_tiled()` (`R/pipeline_aoi_to_chm.R:411`) appelle `do.call(terra::merge, …)` ; `terra` écrit la mosaïque dans son type par défaut `FLT4S` ; pour 21 350 × 15 902 px × 3 bandes (forêt communale de Marsannay, 520 ha, emprise 4,3 × 3,2 km), cela fait ~4,1 Go et l'écriture échoue : `[merge] cannot write values (err: 3)`. Les tuiles sont en `INT1U` ; `merge(sprc(tuiles), datatype = "INT1U")` réussit (1 Go). Écart secondaire : les tuiles du bord est ont une résolution de 0.2000001 et sont rééchantillonnées par `merge` (avertissement).

1. Assembler dans le type des tuiles (`terra::datatype()` de la première, ou le plus large des types si elles diffèrent) ; vérifier si `run_inference()` / `mosaiquer_predictions()` ou d'autres `merge`/`mosaic` du pipeline ont le même défaut pour les grandes emprises, et le dire (corrige seulement ce qui est du même défaut, avec test).
2. Si c'est simple et sûr : emprise des tuiles calée sur la grille de 0,20 m (résolution exacte, plus de rééchantillonnage au bord) ; sinon le dire.
3. Une tuile en échec WMS (504 répétés) laisse un trou : le pipeline le dit déjà par un avertissement ; dis si une reprise réutilise les tuiles déjà téléchargées (ne change rien d'autre).
4. NEWS, version suivante selon la convention du dépôt (lis `NEWS.md` et `release.yml`).

## Tests

Mosaïque de tuiles `INT1U` synthétiques (petites) : le type de sortie est `INT1U`, les valeurs sont identiques aux tuiles ; contre-épreuve : sans le `datatype`, le type de sortie redevient `FLT4S` (attente en échec, puis remise). Pas de réseau, pas de modèle, pas d'ortho réelle dans les tests ; `outputs/` et `data/` ne sont jamais versionnés.

## Machine

`nice -n 15` ; une seule suite lourde à la fois (`ps -C R -o args --no-headers` : le calcul de C20 de sylvigenese tourne sur un cœur, n'y touche pas). **Interdit** : lancer le pipeline complet ou télécharger des ortho (Pascal le relancera) ; signal à un processus non lancé par l'agent ; `pkill -f` / `pgrep -f` ; recherche de fichiers sur `/` ou `~` ; écrire dans un autre dépôt ; modifier `outputs/` ou `data/`. Fusionner `origin/main` (pas de rebase, pas de push forcé).

## L'Homme

`dev`, donner. Plafond 3 $.
