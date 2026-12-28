# Mission 361 — opencanopy : télécharger les images SPOT sans Python

> Écrite le 2026-12-28 par l'orchestrateur de nemetonplateforme, sur l'accord de Pascal du même jour. Lot 1 de `docs/spec.md` (critère d'acceptation n° 1). Dépôt : **opencanopy** (son `CLAUDE.md` prime : tout en français ; jamais `devtools::document()`). Porte n° 3 déléguée à l'orchestrateur.

## Mission

**En une phrase :** faire signer les adresses des images SPOT directement en R, avec la clé THEIA de la personne, pour que `download_spot_for_aoi()` rende une vraie image sur une machine sans Python et sans lien à ouvrir.

**Première action :** copier cette fiche dans `pilotage/missions/361-telechargement-spot-sans-python.md` de ta branche (c'est là qu'elle vit), et tenir le kanban et le journal (ajout seul) du dépôt.

## Constat (lu à 9222ada, essayé par l'orchestrateur le 2026-12-28)

- `.signer_spot()` (`R/pipeline_aoi_to_chm.R`) passe par le module Python `teledetection` et une connexion dans le navigateur ; tout le reste du téléchargement est déjà en R.
- La passerelle répond avec la clé de Pascal : `POST https://signing.stac.teledetection.fr/sign_urls`, en-têtes `access-key` et `secret-key`, corps JSON `{"urls": [...]}` ; réponse 200, champs `hrefs` (objet : adresse d'origine → adresse signée) et `expiry`. Les deux adresses (PAN, MS) d'une scène SPOT sont signées et se lisent par morceaux (HTTP 206).
- Clé fausse : HTTP 403, `{"detail":"Wrong API Key"}`.
- Exemple qui marche : `theia_sign_urls()` de nemeton (`~/dev/nemeton/R/theia_stac.R`, lecture seule). S'en inspirer ; **ne pas dépendre de nemeton**. `httr2` est déjà dans `Imports`.

## Demandé

1. `.signer_spot(urls)` en R pur : clés lues dans `TLD_ACCESS_KEY` et `TLD_SECRET_KEY`, délai borné, reprise sur 429 et 5xx, envoi seulement en `https://`, en-têtes marqués secrets (`.redact` d'`httr2` si la version le permet). Même ordre en sortie qu'en entrée. Une adresse absente de la réponse, ou rendue non signée, est une erreur claire.
2. Retirer du téléchargement tout recours à Python (`teledetection`, `TLD_CONFIG_DIR`, conseil de `Sys.unsetenv()`). L'inférence garde Python : ne pas y toucher.
3. Messages en français : clé absente (dire de créer une clé gratuite sur `https://gate.stac.teledetection.fr` et de l'écrire dans `~/.Renviron`, puis de redémarrer R) ; clé refusée (401 ou 403) ; passerelle muette. Une clé refusée arrête tout de suite, sans essayer les autres images (comportement actuel, à garder).
4. **Clé et adresses signées n'apparaissent jamais** : ni message, ni erreur (y compris `rlang::last_error()` et la requête qu'elle porte), ni avertissement, ni fichier écrit, ni métadonnée du GeoTIFF rendu (vérifier avec `terra::describe()` ou `sf::gdal_utils("info")`).
5. `download_spot_for_aoi()` et `predict_chm_from_spot()` gardent nom, arguments et résultat.
6. Documentation (roxygen, `man/`, README, `CLAUDE.md` si une phrase devient fausse), NEWS et version selon la convention du dépôt. Pas de tag ni de release.

## Tests

- Sans réseau, avec de **fausses** clés : requête envoyée (adresse, en-têtes, corps), ordre des adresses, clé absente, 403, 5xx répétés, adresse manquante, endpoint en `http://` refusé, clé introuvable dans tout ce qui est affiché ou levé. Vérifier par un test que le téléchargement n'appelle jamais `reticulate`.
- **Contre-épreuve** : retirer le masquage fait échouer le test de la clé ; le remettre ; le dire dans la PR.
- **Un essai réel, hors de la suite** (script dans `inst/scripts/` ou test sauté sans clé) : zone de 600 m de côté, Lambert-93, xmin 848000, ymin 6688000 ; sortie dans un dossier temporaire ; Python rendu introuvable pour cet essai (`RETICULATE_PYTHON` vers un chemin absent, et vérifier que `reticulate` n'a pas démarré Python). Noter dans la PR : identifiant et date de la scène, dimensions, résolution, nombre de bandes, durée. Puis chercher la valeur des clés dans les fichiers et les sorties produits, **en n'affichant que « trouvée » ou « absente »**.

## La clé

Elle est déjà dans `~/.Renviron` de la machine, que R lit tout seul au démarrage dans ton worktree. **Interdit** : ouvrir, afficher, copier ou modifier un `.Renviron` ; afficher `Sys.getenv()` sans test de présence (`nzchar()`) ; écrire la clé ou une adresse signée dans un fichier, un journal, une PR ou un commit. Le dépôt est public.

## Hors mission

Le repli sur une image de printemps (critère n° 2 de la spec), le contrôle des hauteurs, toute inférence, nemetonshiny.

## Machine

`nice -n 15`, une seule suite lourde à la fois. **Interdit** : signal à un processus non lancé par toi ; `pkill -f`, `pgrep -f` ; recherche de fichiers sur `/` ou `~` ; écrire dans un autre dépôt ; modifier `outputs/` ou `data/`. Fusionner `origin/main` au besoin (pas de rebase ni de push forcé).

## L'Homme

`dev`, donner la main. Plafond 3 $.
