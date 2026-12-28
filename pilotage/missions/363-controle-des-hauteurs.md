# Mission 363 — opencanopy : contrôler les hauteurs tirées des images SPOT

> **Validée par Pascal le 2026-12-28 (« Oui »), avec ses deux écarts à la spec.** Écrite par l'orchestrateur de nemetonplateforme sur l'accord de Pascal du même jour pour préparer la fiche. Lot 2 de `docs/spec.md` (critère d'acceptation n° 3). Dépôt : **opencanopy** (son `CLAUDE.md` prime : tout en français ; jamais `devtools::document()`). Porte n° 3 déléguée à l'orchestrateur.

## Mission

**En une phrase :** mesurer, sur six forêts françaises absentes du jeu d'entraînement, l'écart entre la hauteur calculée avec SPOT et le LiDAR HD, et dire si les seuils fixés d'avance sont tenus.

**Première action :** copier cette fiche dans `pilotage/missions/` de ta branche ; tenir le kanban et le journal (ajout seul) du dépôt.

## Les six forêts

Un carré de 2 km de côté par forêt (Lambert-93, coin sud-ouest). Choisies sur le type de forêt, la date et l'absence de tuile d'Open-Canopy à moins de 3 km, **avant tout calcul de hauteur par le modèle**. Dates relevées par l'orchestrateur le 2026-12-28 (métadonnées LiDAR HD de l'IGN, catalogue DINAMIS).

| Forêt | xmin, ymin | Peuplement attendu | Vol LiDAR HD | Image SPOT d'été la plus proche | Hauteur LiDAR, médiane et 95 % |
|---|---|---|---|---|---|
| Bercé | 504000, 6748000 | chêne | 11/01/2024 | 10/08/2023 | 15 m, 33 m |
| Morvan (Breuil) | 778000, 6688000 | douglas, feuillus | 29/01 au 15/02/2024 | 26/09/2023 | 13 m, 32 m |
| Landes (Sabres) | 399000, 6345000 | pin maritime | 05/09 au 11/10/2023 | 24/06/2023 | 4 m, 17 m |
| Ventoux | 879000, 6339000 | cèdre, pin | 11/05 au 06/06/2022 | 17/06/2022 | 6 m, 15 m |
| Chartreuse | 917000, 6473000 | sapin, hêtre, forte pente | 12/08/2021 | 15/08/2021 | 18 m, 31 m |
| Aigoual | 745000, 6335000 | hêtre, épicéa | 01/07 au 11/07/2021 | 14/08/2021 | 10 m, 20 m |

- Le peuplement est attendu d'après la région, **pas vérifié** : le relever dans la BD Forêt et corriger le tableau.
- Remplacement, seulement si une donnée manque ou si un nuage couvre la zone (à montrer) : Iraty (370000, 6222000), puis Orléans (651000, 6768000). **Jamais à cause d'un mauvais résultat.**
- **Fordead est hors score** (Pascal) : cas d'essai à part, à refaire avec SPOT ; emplacement dans `~/dev/briefs/vers-opencanopy/` (lecture seule).

## La mesure

1. **Référence** : LiDAR HD, modèle de hauteur de l'IGN à 0,5 m, ramené à 1,5 m comme dans le jeu Open-Canopy (relire leur article ou leur code et le citer), puis à 10 m par la moyenne. Même chaîne pour toutes les cartes.
2. **Zone comptée** : la forêt seulement (BD Forêt), sans bâti ni eau. Publier la part écartée. Une coupe probable entre les deux dates est signalée et comptée ; donner aussi le résultat sans elle, sans l'utiliser pour les seuils.
3. **Cartes comparées** : SPOT avec PVTv2 (modèle par défaut) ; FORMSpoT de **l'année de l'image SPOT**. Même forêt, mêmes pixels.
4. **Résultats**, par forêt et au total : erreur moyenne absolue, biais, erreur par classe de hauteur (0-5, 5-10, 10-20, plus de 20 m), à 1,5 m, à 10 m et par carré d'un hectare, qui tient lieu de parcelle. Au total, chaque forêt pèse autant.
5. **Contrôle de l'instrument** : le calcul d'erreur est testé sur des cartes synthétiques à écart connu ; vérifier aussi le décalage de position entre cartes et le publier.
6. **Printemps, à titre d'information, sans seuil** : Landes (12/04/2024) et Aigoual (05/04/2022), comparés à l'image d'été.

## Les seuils (spec, fixés avant l'essai, à ne pas changer)

SPOT est accepté si, à 10 m : erreur moyenne ≤ 3 m sur l'ensemble **et** ≤ 4 m sur chaque forêt ; biais ≤ 2 m en valeur absolue (publié à part au-dessus de 20 m) ; erreur ≤ celle de FORMSpoT sur les mêmes forêts. Le rapport répond « tenu » ou « non tenu » ligne par ligne. **Un « non tenu » est un résultat, pas un échec de la mission** : ne régler aucun paramètre pour le corriger.

**Écart à la spec, validé par Pascal :** elle demande FORMSpoT 2024. Quatre LiDAR sur six datent de 2021 à 2023 ; comparer la même année évite de compter la croissance et les coupes comme des erreurs.

## Livrables

- `inst/scripts/controle_hauteurs.R` : rejouable, reprend où il s'est arrêté, une forêt à la fois.
- `docs/etudes/363-controle-des-hauteurs.md` : réponse en tête, tableaux, une planche par forêt (légère), limites ; tableau des résultats en CSV à côté. Cartes et images restent hors du dépôt (`~/.cache/nemetonplateforme/m363/`).
- Tests du calcul d'erreur, sans réseau ni modèle. Aucune fonction publique changée. Ni tag ni release.
- `docs/spec.md` : reporter les deux écarts validés par Pascal le 2026-12-28 (FORMSpoT de l'année de l'image ; AlphaEarth contrôlé dans une mission suivante), sans toucher aux seuils.

## Limites à écrire dans le rapport

Six carrés ne représentent pas toute la France. FORMSpoT a pu être calé sur du LiDAR HD de ces zones, ce qui l'avantagerait : à vérifier dans sa publication, sinon le dire. Licence de FORMSpoT à confirmer par écrit avant la vente.

## Hors mission

AlphaEarth (demande un calage à part : mission suivante) ; UNet ; ortho IGN ; lissage ; conversion du modèle ; branchement dans nemetonshiny.

## La clé et la machine

Clé THEIA lue par R dans `~/.Renviron`. **Interdit** : ouvrir, afficher, copier ou modifier un `.Renviron` ; afficher `Sys.getenv()` sans `nzchar()` ; écrire la clé ou une adresse signée dans un fichier, un journal, une PR ou un commit. Le dépôt est public.

`nice -n 15`, un seul calcul lourd à la fois. **Chronométrer d'abord une forêt**, annoncer la durée des autres, puis continuer. La session est coupée après 2 heures : si le calcul complet n'y tient pas, livrer le script, les tests et les forêts finies, et dire ce qui manque. **Interdit** : signal à un processus non lancé par toi ; `pkill -f`, `pgrep -f` ; recherche de fichiers sur `/` ou `~` ; écrire dans un autre dépôt ; modifier `outputs/` ou `data/`. Fusionner `origin/main` au besoin (pas de rebase ni de push forcé).

## L'Homme

`dev`, donner la main. Plafond 4 $. Relecture de la PR par le `relecteur`, qui recalcule lui-même les chiffres d'une forêt.
