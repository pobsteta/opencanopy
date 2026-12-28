# opencanopy — spec

> **Statut : validée par Pascal le 28 décembre 2026, seuils compris**, après la critique du
> contradicteur. Écrite à partir du [brief](brief.md) et de ses arbitrages. Les seuils sont
> des estimations de Claude, fixées avant tout essai.

## 1. Le parcours

1. La personne donne le contour d'une forêt (GeoPackage), dans nemetonshiny ou en R.
2. nemetonshiny choisit la source de hauteur, dans cet ordre :
   1. LiDAR HD dont le vol a 5 ans ou moins, avec les parcelles coupées depuis signalées ;
   2. opencanopy avec SPOT, si l'année de son image dépasse la dernière année de FORMSpoT ;
      à année égale, FORMSpoT ;
   3. FORMSpoT, dernière année publiée ;
   4. LiDAR HD de plus de 5 ans, avec son âge affiché ;
   5. hauteur moyenne par parcelle tirée d'AlphaEarth, une fois contrôlée ;
   6. sinon aucune hauteur, et l'application le dit.
3. Quand SPOT est retenu, opencanopy cherche l'image, la télécharge pour la zone, calcule la
   carte et la rend avec sa source, sa date et ses limites.
4. La première fois, la personne enregistre sa clé d'accès THEIA (gratuite) ; ensuite, aucune
   connexion n'est demandée.

## 2. Les données

| Entrée | Rôle | Licence affichée |
|---|---|---|
| SPOT 6-7, catalogue ouvert DINAMIS (`dinamis-openspot-6-7`) | image du modèle | Etalab 2.0 |
| Modèles Open-Canopy (PVTv2 par défaut, UNet) | calcul de la hauteur | Etalab 2.0 sur le jeu de données ; à confirmer pour les modèles |
| LiDAR HD (IGN) | référence des contrôles | à relever par l'`acquereur` |
| FORMSpoT 2014-2024 (THEIA) | référence de continuité | CC BY-NC 4.0 affichée ; à confirmer par écrit avant la vente |
| AlphaEarth, 10 m, annuel, 2017-2025 | hauteur moyenne par parcelle, dans nemetonshiny | CC BY 4.0, avec mention de Google |
| Ortho IGN | sur demande explicite, paquet R seul | à relever par l'`acquereur` |

| Sortie | Contenu |
|---|---|
| Carte de hauteur, GeoTIFF, 1,5 m, Lambert-93, en mètres | carte d'une année, non lissée, toujours livrée |
| Carte lissée | même grille, après recalage et lissage sur plusieurs années (lot 4) |
| Fiche de la carte | source, identifiant et date de l'image, modèle et version, traitements, attributions, avertissements |

`pipeline_aoi_to_chm()` garde son nom, ses arguments et ses résultats. Le passage de
nemetonshiny à SPOT se fait par `predict_chm_from_spot()`, après un brief entre les deux
projets.

## 3. Les lots, dans l'ordre

| Lot | Contenu | Dépend de |
|---|---|---|
| 1. Téléchargement réel | signer les adresses SPOT en R avec la clé THEIA, sans Python ni lien à ouvrir ; un vrai téléchargement | clé de Pascal |
| 2. Contrôle des hauteurs | au moins cinq forêts face au LiDAR HD : SPOT, FORMSpoT, AlphaEarth ; avril contre été | lot 1 ; tourne encore avec Python |
| 3. Sans Python | modèle converti ; ONNX Runtime et tract essayés tous les deux (ADR 0001) | lot 1 |
| 4. Prolonger FORMSpoT | moyenne annuelle, recalage de position sur 2019 (±2 pixels), lissage sur la série, en Rust ; toutes les années sont recalculées depuis SPOT, sans partir des cartes FORMSpoT déjà lissées | lots 2 et 3 ; seulement si le lissage réduit l'erreur d'au moins 10 % sur les forêts du lot 2 |
| 5. Branchement | dans nemetonshiny, par brief et mission dans ce dépôt : nouvel ordre des sources, anciennes cartes tirées de l'ortho écartées du cache, calcul isolé même sans Python | lots 1 et 2 ; Python reste nécessaire tant que le lot 3 n'est pas fini |
| 6. Étude sur l'ortho | adapter un modèle à l'ortho RVB + IRC 20 cm | lot 2 ; coût à présenter à Pascal avant tout entraînement |

## 4. Critères d'acceptation

1. **Téléchargement** : sur une machine sans Python, `download_spot_for_aoi()` rend une vraie
   image SPOT pour une zone d'essai. La clé n'apparaît ni dans les messages, ni dans les
   fichiers, ni dans les erreurs. Sans clé, le message dit comment l'obtenir.
2. **Choix de l'image** : l'image de mai à septembre la plus récente est retenue ; si elle a
   plus de 2 ans, une image de printemps plus récente est proposée et signalée.
   Dans nemetonshiny, sans choix de la personne, c'est l'image d'été qui sert.
3. **Contrôle** : le rapport donne, par forêt et au total, l'erreur moyenne, le biais et
   l'erreur par classe de hauteur, à 1,5 m, à 10 m et par parcelle. Les forêts présentes dans
   l'entraînement d'Open-Canopy sont signalées. Les seuils sont fixés avant l'essai.
   SPOT est branché si, à 10 m :
   - son erreur moyenne ne dépasse pas 3 m sur l'ensemble et 4 m sur chaque forêt ;
   - son biais ne dépasse pas 2 m, et il est publié à part pour les arbres de plus de 20 m ;
   - son erreur ne dépasse pas celle de FORMSpoT 2024 sur les mêmes forêts, face à un LiDAR
     de date proche.
   AlphaEarth n'est proposé que si son erreur moyenne par parcelle ne dépasse pas 3 m.
   **Deux écarts validés par Pascal le 28 décembre 2026** (mission 363), seuils inchangés :
   FORMSpoT est pris à **l'année de l'image SPOT** et non en 2024, car quatre LiDAR sur six
   datent de 2021 à 2023 et la croissance et les coupes compteraient comme des erreurs ;
   **AlphaEarth est contrôlé dans une mission suivante**, car il demande un calage à part.
   **Fordead est exclue du score** (Pascal, 28 décembre 2026) : la forêt a été ravagée par les
   scolytes et largement rasée ; une coupe entre le vol LiDAR et l'image fausserait l'écart.
   Elle ne compte ni dans les moyennes, ni parmi les cinq forêts, ni dans les seuils. Elle reste
   un **cas d'essai à part**, publié dans le rapport : sur 500 m de forêt encore debout (hauteur
   médiane 20,9 m au LiDAR HD), le modèle a rendu 0 m avec l'ortho IGN ; à refaire avec SPOT.
   **Résultat AlphaEarth** (mission 366, [rapport](etudes/366-alphaearth.md)) : **seuil non
   tenu**. Sur les six forêts, chacune prédite à partir des cinq autres, l'erreur moyenne par
   carré d'un hectare (tenant lieu de parcelle) est de **3,12 m** (intervalle à 95 % : 2,85 à
   3,41 m), contre 6,58 m pour la prédiction naïve. AlphaEarth n'est donc pas proposé sans
   LiDAR à proximité ; avec un LiDAR partiel, l'erreur est au niveau du seuil (3,00 m) et
   l'étude ne tranche pas.
4. **Sans Python** : mêmes tuiles, écart avec PyTorch dans la tolérance de l'ADR 0001, sur
   Linux et Windows.
5. **Continuité** : la carte 2024 recalculée est comparée à FORMSpoT 2024 ; l'écart est publié. Une coupe connue
   de la dernière année reste visible ou signalée sur la carte lissée. La durée de calcul
   pour 25 km² est donnée.
6. **Traçabilité** : aucune carte sans fiche ; une carte lissée renvoie à sa carte non lissée.
7. **Non-régression** : les tests actuels restent verts et l'appel actuel de nemetonshiny ne
   casse pas. nemetonshiny ne cesse d'utiliser l'ortho qu'au lot 5 : **aucune version vendue
   avant le lot 5**.

## 5. Hors périmètre

Celui du [brief](brief.md) : pas d'entraînement, de houppiers, de volume, d'essence,
d'indicateur, de date de coupe ni d'interface.

## 6. Référentiels à confier à l'`acquereur`

- Licences et textes d'attribution exacts : AlphaEarth, SPOT ouvert, modèles Open-Canopy, poids de départ,
  LiDAR HD, ortho IGN, FORMSpoT.
- Emprises d'entraînement d'Open-Canopy, pour choisir des forêts de contrôle indépendantes.
- Dates de vol du LiDAR HD des forêts de contrôle.

## 7. Demandes que Pascal est seul à pouvoir faire

- Aux auteurs d'Open-Canopy : confirmation écrite de la licence des modèles, version
  convertie comprise. Le modèle converti n'est pas publié avant leur réponse.
- Au propriétaire de FORMSpoT : licence à confirmer par écrit avant la vente, code et
  réglages du lissage.
