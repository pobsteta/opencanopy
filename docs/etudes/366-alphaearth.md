# La hauteur par parcelle tirée d'AlphaEarth est-elle assez juste ? (mission 366)

## Réponse

**Non : le seuil de 3 m n'est pas tenu.** Pour une forêt sans LiDAR à proximité, la hauteur
moyenne tirée d'AlphaEarth s'écarte du LiDAR HD de **3,12 m** en moyenne, chaque forêt pesant
autant (intervalle à 95 % : 2,85 à 3,41 m). Le dépassement est faible et l'intervalle contient
3 m, mais la règle fixée d'avance porte sur la valeur : elle n'est pas tenue.

AlphaEarth fait nettement mieux que la **prédiction naïve** (6,58 m), donc il porte une
information sur la hauteur. Il fait deux fois moins bien que SPOT (1,46 m) et FORMSpoT
(1,61 m) sur les mêmes hectares.

**Recommandation : ne pas l'offrir sans LiDAR à proximité.** Avec un LiDAR partiel, l'erreur
est au niveau du seuil et l'étude ne tranche pas.

## Résultats sans LiDAR à proximité (cas A, qui décide)

Modèle appris sur cinq forêts, sixième prédite. Erreur moyenne absolue par hectare, en mètres,
et, entre parenthèses, biais (prédit moins LiDAR).

| Forêt | Hectares | **AlphaEarth** | Naïve | SPOT | FORMSpoT | Ridge (information) |
|---|---|---|---|---|---|---|
| Bercé | 362 | **4,09** (−2,97) | 6,80 | 1,47 | 1,56 | 3,32 |
| Morvan | 370 | **3,40** (+0,22) | 7,61 | 2,34 | 1,98 | 2,73 |
| Landes | 318 | **2,94** (+1,74) | 6,70 | 0,88 | 2,06 | 1,63 |
| Ventoux | 400 | **2,56** (+2,43) | 7,00 | 1,05 | 0,72 | 2,07 |
| Chartreuse | 379 | **3,17** (−1,91) | 8,04 | 1,92 | 2,31 | 3,82 |
| Aigoual | 321 | **2,56** (+1,93) | 3,32 | 1,13 | 1,02 | 1,97 |
| **Ensemble** | 2150 | **3,12** (+0,24) | 6,58 (+0,10) | 1,46 (−0,29) | 1,61 (−1,01) | 2,59 (+0,27) |
| Intervalle à 95 % | | 2,85 à 3,41 | 6,03 à 7,13 | 1,34 à 1,60 | 1,48 à 1,73 | 2,35 à 2,84 |

- **Grands arbres** (450 hectares de plus de 20 m de moyenne, sur quatre forêts) : AlphaEarth
  se trompe de **6,1 m** et les sous-estime d'autant (biais −6,1 m). SPOT : 3,0 m ;
  FORMSpoT : 3,4 m ; naïve : 12,1 m. Ces chiffres donnent aux 4 hectares d'Aigoual le poids
  d'une forêt entière : sans Aigoual, AlphaEarth est à **5,6 m** ; à poids égal par hectare,
  à **5,4 m**.
- **Biais par forêt** : de −3,0 à +2,4 m. Le biais d'ensemble, proche de zéro, vient de
  compensations.
- **Ridge** passe sous 3 m (2,59 m), mais elle n'était là que pour information. La retenir
  après avoir vu les chiffres serait choisir le modèle sur le résultat.

## Avec un LiDAR partiel (cas B, pour information)

Dans chaque forêt, une moitié (ouest ou est) prédit l'autre, 200 m retirés de part et d'autre
de la limite (1717 hectares). AlphaEarth : **3,00 m** (3,004 ; 2,77 à 3,25), naïve 5,05 m,
ridge 2,51 m, SPOT 1,48 m, FORMSpoT 1,60 m. Par forêt, AlphaEarth va de 2,13 m (Aigoual) à
4,70 m (Morvan). La forêt aléatoire reste à 3,00 m (2,98 à 3,00 avec cinq autres graines, calcul du
relecteur). Sur les mêmes hectares, le cas A donne 3,13 m : apprendre sur la même forêt change
peu la moyenne, mais beaucoup certaines forêts (Morvan 3,39 → 4,70 m, Landes 2,89 → 2,23 m).

## La mesure, fixée d'avance

- **Unité** : carré d'un hectare dont la moitié au moins est comptée. **Il tient lieu de
  parcelle : ce ne sont pas de vraies parcelles.** Zone comptée et référence de la mission 363
  (BD Forêt sans landes, ni bâti, ni eau ; MNH LiDAR HD ramené à 1,5 m par le maximum). Les
  erreurs de SPOT et FORMSpoT à l'hectare redonnent celles de la 363.
- **Entrée** : moyenne des 64 bandes AlphaEarth (10 m) sur les pixels comptés, année de
  l'image SPOT (Bercé, Morvan, Landes 2023 ; Ventoux 2022 ; Chartreuse, Aigoual 2021).
- **Modèles** : forêt aléatoire `ranger`, 500 arbres, réglages par défaut, graine 366.
  Ridge sur variables centrées réduites, pénalité choisie sur l'apprentissage seul (une forêt
  laissée de côté à tour de rôle ; au cas B, des blocs de 500 m).
- **Naïve** : moyenne des hauteurs des hectares d'apprentissage.
- **Intervalle** : 2000 rééchantillonnages de blocs de 500 m dans chaque forêt, modèles non
  réappris.
- **Contre-épreuve** : hauteurs d'apprentissage mélangées, 20 tirages, cas A. L'erreur monte à
  6,73 m en moyenne (6,39 à 7,07), soit le niveau de la naïve (6,58 m).

## Limites

- **Six forêts seulement pour apprendre**, donc cinq à chaque fois. Avec davantage de forêts
  d'apprentissage, l'erreur pourrait baisser ; cette étude ne le mesure pas.
- **Le verdict vaut pour les réglages par défaut fixés d'avance.** Il est stable à la graine
  (13 graines : 3,10 à 3,15 m). Mais avec plus de bandes essayées à chaque coupure (`mtry` de
  16 à 32 au lieu de 8), l'erreur descend vers 2,8 m (calculs du relecteur). La règle ne change
  pas, mais une nouvelle mission pourrait passer.
- L'intervalle ne dit rien du choix des forêts : avec six autres, le chiffre pourrait passer
  d'un côté ou de l'autre de 3 m.
- Carrés d'un hectare, et non de vraies parcelles, souvent plus grandes.
- Vols LiDAR et images ne sont pas du même jour (jusqu'à cinq mois d'écart).
- Valeurs au millimètre : [366-alphaearth.csv](366-alphaearth.csv) (par cas, forêt et méthode).
  Calcul rejouable : `inst/scripts/controle_alphaearth.R`.

## Si la question revient

Une nouvelle mission, avec sa mesure fixée avant tout calcul : plus de forêts
d'apprentissage, ridge annoncée comme modèle principal, et des forêts de contrôle qui n'ont
pas servi ici. FORMSpoT passe avant AlphaEarth dans l'ordre des sources, mais il s'arrête en
2024 alors qu'AlphaEarth va jusqu'en 2025, et sa licence reste à confirmer par écrit avant la
vente. Une zone sans SPOT après 2024, ou un refus de licence, rouvrirait la question.
