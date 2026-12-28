# Contrôle des hauteurs tirées des images SPOT (mission 363)

## Réponse

**Les seuils d'erreur (3 m sur l'ensemble, 4 m par forêt) et de biais (2 m) sont tenus
nettement. La ligne « erreur ≤ celle de FORMSpoT » ne l'est que de 4 mm avec les choix de la
fiche, et bascule en « non tenu » avec d'autres choix raisonnables : c'est une égalité** (voir
[Solidité de l'égalité avec FORMSpoT](#solidité-de-légalité-avec-formspot)). Sur six forêts, à
10 m, la hauteur calculée avec SPOT (modèle PVTv2) s'écarte du LiDAR HD de **2,26 m en
moyenne**, avec un biais de −0,29 m.

**À savoir avant de décider :** les grands arbres sont sous-estimés. Au-dessus de 20 m, le
biais de SPOT est de **−4,2 m à poids égal par forêt**, et de **−2,6 m en comptant chaque
cellule de 10 m une fois** (FORMSpoT : −4,4 m et −3,6 m). La spec demande de le publier à
part ; il dépasserait le seuil de 2 m, dans les deux cas, s'il lui était appliqué.

| Seuil (à 10 m) | Forêt | Valeur | Limite | Verdict |
|---|---|---|---|---|
| Erreur moyenne | Ensemble | 2,26 m | 3 m | tenu |
| Erreur moyenne | Bercé | 2,57 m | 4 m | tenu |
| Erreur moyenne | Morvan | 3,15 m | 4 m | tenu |
| Erreur moyenne | Landes | 1,48 m | 4 m | tenu |
| Erreur moyenne | Ventoux | 1,43 m | 4 m | tenu |
| Erreur moyenne | Chartreuse | 3,12 m | 4 m | tenu |
| Erreur moyenne | Aigoual | 1,83 m | 4 m | tenu |
| Biais, en valeur absolue | Bercé | 0,54 m | 2 m | tenu |
| Biais, en valeur absolue | Morvan | 0,99 m | 2 m | tenu |
| Biais, en valeur absolue | Landes | 0,67 m | 2 m | tenu |
| Biais, en valeur absolue | Ventoux | 0,88 m | 2 m | tenu |
| Biais, en valeur absolue | Chartreuse | 0,65 m | 2 m | tenu |
| Biais, en valeur absolue | Aigoual | 0,02 m | 2 m | tenu |
| Biais, en valeur absolue | Ensemble | 0,29 m | 2 m | tenu |
| Erreur ≤ celle de FORMSpoT | Ensemble | 2,265 m | 2,269 m | tenu |

Tous les chiffres sont dans [363-controle-des-hauteurs.csv](363-controle-des-hauteurs.csv) ;
ils se rejouent par `inst/scripts/controle_hauteurs.R`.

## Les forêts

Carrés de 2 km. Le peuplement est relevé dans la BD Forêt (parts de la surface boisée du
carré) et remplace celui que la fiche attendait d'après la région.

| Forêt | Peuplement relevé (BD Forêt) | Vol LiDAR HD | Image SPOT | Écartée | Médiane et 95 % du LiDAR (1,5 m, zone comptée) |
|---|---|---|---|---|---|
| Bercé | chêne 92 %, douglas 3 %, pin laricio ou noir 3 % | 11/01/2024 | 10/08/2023 | 10 % | 19 m, 35 m |
| Morvan | douglas 32 %, hêtre 21 %, sapin ou épicéa 15 % | 29/01 au 15/02/2024 | 26/09/2023 | 8 % | 16 m, 34 m |
| Landes | sans couvert arboré 44 %, pin maritime 44 %, chêne 7 % | 05/09 au 11/10/2023 | 24/06/2023 | 22 % | 7 m, 19 m |
| Ventoux | conifère autre que pin 24 %, conifères et feuillus 16 %, conifères mêlés 16 % | 11/05 au 06/06/2022 | 17/06/2022 | 0 % | 7 m, 17 m |
| Chartreuse | sapin ou épicéa 44 %, mélanges conifères et feuillus 54 % | 12/08/2021 | 15/08/2021 | 6 % | 21 m, 33 m |
| Aigoual | hêtre 53 %, sapin ou épicéa 28 % | 01/07 au 11/07/2021 | 14/08/2021 | 20 % | 12 m, 21 m |

Aucune forêt n'a été remplacée. Les images retenues ont moins de 1 % de nuages au
catalogue.

## La mesure

- **Référence** : MNH LiDAR HD de l'IGN à 0,5 m (WMS de la Géoplateforme), ramené à 1,5 m
  par le **maximum**. Open-Canopy prend la plus grande hauteur au-dessus du sol dans chaque
  pixel de 1,5 m ([article](https://arxiv.org/abs/2407.09392), partie sur les données) ;
  FORMSpoT ramène aussi ses références à 1,5 m par le maximum
  ([article](https://doi.org/10.48550/arXiv.2512.17021)). Puis moyenne à 10 m et à l'hectare.
  Les valeurs négatives sont mises à 0, celles au-delà de 80 m écartées.
- **Cartes** : SPOT par `predict_chm_from_spot()` sans aucun réglage ; FORMSpoT de l'année de
  l'image SPOT (décimètres, convertis en mètres). Toutes deux replacées sur la grille de
  référence par interpolation bilinéaire.
- **Zone comptée** : formations boisées de la BD Forêt (landes et formations herbacées
  exclues), moins les bâtiments et les surfaces en eau de la BD TOPO. Mêmes pixels pour
  toutes les cartes. À 10 m et à l'hectare, une cellule compte si la moitié au moins de sa
  surface est comptée.
- **Total** : chaque forêt pèse autant.

## Résultats par forêt

Erreur moyenne absolue, puis biais entre parenthèses (carte moins LiDAR), en mètres.

| Forêt | Carte | 1,5 m | 10 m | 1 ha |
|---|---|---|---|---|
| Bercé | SPOT | 3,93 (−0,53) | 2,57 (−0,54) | 1,47 (−0,53) |
| Bercé | FORMSpoT | 4,06 (−0,56) | 2,57 (−0,57) | 1,56 (−0,56) |
| Morvan | SPOT | 4,14 (+0,99) | 3,15 (+0,99) | 2,34 (+0,97) |
| Morvan | FORMSpoT | 3,56 (−0,16) | 2,67 (−0,16) | 1,98 (−0,18) |
| Landes | SPOT | 2,45 (−0,67) | 1,48 (−0,67) | 0,88 (−0,66) |
| Landes | FORMSpoT | 3,05 (−2,05) | 2,30 (−2,06) | 2,06 (−2,05) |
| Ventoux | SPOT | 2,29 (−0,88) | 1,43 (−0,88) | 1,05 (−0,88) |
| Ventoux | FORMSpoT | 2,02 (−0,48) | 1,13 (−0,48) | 0,72 (−0,48) |
| Chartreuse | SPOT | 4,45 (−0,65) | 3,12 (−0,65) | 1,92 (−0,66) |
| Chartreuse | FORMSpoT | 4,85 (−2,08) | 3,37 (−2,08) | 2,31 (−2,09) |
| Aigoual | SPOT | 2,48 (+0,01) | 1,83 (+0,02) | 1,13 (+0,02) |
| Aigoual | FORMSpoT | 2,20 (−0,72) | 1,58 (−0,72) | 1,02 (−0,73) |
| **Ensemble** | **SPOT** | **3,29 (−0,29)** | **2,26 (−0,29)** | **1,46 (−0,29)** |
| **Ensemble** | **FORMSpoT** | **3,29 (−1,01)** | **2,27 (−1,01)** | **1,61 (−1,01)** |

À 10 m, SPOT fait nettement mieux dans les Landes et en Chartreuse, FORMSpoT au Morvan, au
Ventoux et à l'Aigoual ; Bercé est à égalité. L'égalité d'ensemble tient surtout aux Landes :
sur les cinq autres forêts, FORMSpoT fait mieux (2,26 m contre 2,42 m).

## Solidité de l'égalité avec FORMSpoT

FORMSpoT n'est pas un juge indépendant. D'après
[son article](https://doi.org/10.48550/arXiv.2512.17021), c'est lui aussi un PVTv2, avec les
poids publiés avec Open-Canopy (« we used the pretrained model weights released with the
dataset »), appliqué aux images SPOT 6-7, dont les cartes sont ensuite recalées et lissées
dans le temps (« co-registered and spatio-temporally regularized »). **L'égalité est donc
attendue.**

Erreur moyenne à 10 m sur les six forêts, selon d'autres choix raisonnables. Tableau calculé
par le relecteur de la PR, indépendamment du script ; aucun réglage n'a été changé. Sa
première ligne diffère de 1 mm au plus de celle du rapport (2,265 et 2,269).

| Choix | SPOT | FORMSpoT | « SPOT ≤ FORMSpoT » |
|---|---|---|---|
| Ceux de la fiche et de la PR | 2,266 | 2,268 | tenu |
| Landes et formations herbacées gardées | 2,108 | 2,087 | non tenu |
| « Forêt fermée sans couvert arboré » écartée aussi | 2,331 | 2,282 | non tenu |
| FORMSpoT 2024 pour Bercé, Morvan et Landes | 2,266 | 2,254 | non tenu |
| Sans les Landes | 2,424 | 2,261 | non tenu |

Par rééchantillonnage de blocs de 200 m (calcul du relecteur), l'écart SPOT − FORMSpoT est
compris entre −0,06 et +0,05 m (95 %) : **c'est une égalité.**

## Par classe de hauteur, à 10 m

Classe d'après le LiDAR. `n` : cellules de 10 m.

| Forêt | Carte | 0-5 m | 5-10 m | 10-20 m | plus de 20 m |
|---|---|---|---|---|---|
| Bercé (n) | | 3220 | 2690 | 16251 | 13743 |
| | SPOT | 2,13 (+1,61) | 3,10 (+1,65) | 1,95 (+0,46) | 3,31 (−2,65) |
| | FORMSpoT | 2,72 (+2,56) | 2,50 (+1,69) | 1,73 (+0,61) | 3,54 (−3,13) |
| Morvan (n) | | 9073 | 3205 | 11600 | 12836 |
| | SPOT | 1,98 (+1,74) | 3,79 (+3,06) | 3,61 (+2,86) | 3,41 (−1,75) |
| | FORMSpoT | 2,09 (+1,44) | 2,59 (+1,93) | 2,17 (+1,12) | 3,55 (−2,97) |
| Landes (n) | | 9342 | 11711 | 9529 | 578 |
| | SPOT | 0,72 (+0,17) | 1,18 (−0,30) | 2,40 (−1,73) | 4,40 (−4,32) |
| | FORMSpoT | 1,45 (−1,11) | 2,29 (−2,05) | 3,00 (−2,82) | 4,83 (−4,82) |
| Ventoux (n) | | 10972 | 15895 | 12985 | 138 |
| | SPOT | 0,64 (+0,17) | 1,24 (−0,49) | 2,27 (−2,15) | 8,62 (−8,62) |
| | FORMSpoT | 0,61 (+0,32) | 0,93 (−0,09) | 1,77 (−1,58) | 6,40 (−6,40) |
| Chartreuse (n) | | 1269 | 2813 | 13636 | 20081 |
| | SPOT | 3,17 (+3,01) | 3,21 (+2,84) | 2,62 (+1,44) | 3,44 (−2,78) |
| | FORMSpoT | 3,02 (+2,82) | 2,64 (+1,72) | 2,22 (−0,37) | 4,27 (−4,09) |
| Aigoual (n) | | 3539 | 6519 | 20199 | 1755 |
| | SPOT | 1,06 (+0,80) | 1,77 (+1,24) | 1,71 (−0,08) | 5,04 (−4,99) |
| | FORMSpoT | 0,79 (+0,44) | 1,14 (+0,40) | 1,58 (−0,94) | 4,80 (−4,79) |
| **Ensemble** | **SPOT** | **1,62 (+1,25)** | **2,38 (+1,33)** | **2,43 (+0,13)** | **4,70 (−4,18)** |
| **Ensemble** | **FORMSpoT** | **1,78 (+1,08)** | **2,01 (+0,60)** | **2,08 (−0,66)** | **4,57 (−4,37)** |

Le faible biais d'ensemble de SPOT vient en partie d'une compensation : les petites hauteurs
sont surestimées, les grandes sous-estimées.

## Coupes entre les deux dates

Signalée quand FORMSpoT passe d'au moins 5 m à moins de 5 m entre l'année de l'image et la
suivante, et que les deux dates sont à plus de 60 jours l'une de l'autre. Presque rien n'est
signalé (moins de 0,001 % de Bercé, rien ailleurs). **Les lignes « sans coupe » du CSV ne sont
donc pas un vrai résultat sans coupe : la détection en a manqué.**

La relecture a trouvé **trois coupes manquées au Morvan**, 340 cellules de 10 m (3,4 ha),
vers (779815, 6689059), (779654, 6689485) et (779969, 6688287) : SPOT y donne 21 à 25 m, le
LiDAR 0,2 à 0,6 m. Cause : le critère exige moins de 5 m l'année suivante, et FORMSpoT y rend
5,4 à 5,8 m. Sans ces amas, l'erreur du Morvan passe de 3,16 à 2,98 m (FORMSpoT : de 2,67 à
2,52 m) : ces coupes jouent contre SPOT. **Le critère n'a pas été réglé après coup**, et aucun
chiffre du rapport n'en tient compte.

## Décalage de position

Décalage, en pixels de 1,5 m, qui corrèle le mieux chaque carte à la référence (recherche
sur ±5 pixels). Est : positif ; Sud : positif. **Publié, non corrigé.**

| Forêt | SPOT (est, sud) | corrélation sans → avec | FORMSpoT (est, sud) | corrélation sans → avec |
|---|---|---|---|---|
| Bercé | −1, −2 | 0,772 → 0,819 | −1, 0 | 0,810 → 0,824 |
| Morvan | −2, +2 | 0,848 → 0,876 | 0, +1 | 0,894 → 0,897 |
| Landes | +1, −1 | 0,821 → 0,852 | +2, 0 | 0,848 → 0,866 |
| Ventoux | 0, 0 | 0,810 | 0, 0 | 0,854 |
| Chartreuse | +1, −1 | 0,756 → 0,786 | −2, +2 | 0,760 → 0,836 |
| Aigoual | +1, 0 | 0,840 → 0,866 | 0, +1 | 0,889 → 0,894 |

SPOT est décalé de 3 m au plus sur chaque axe. Cela pèse sur l'erreur à 1,5 m.

## Images de printemps (à titre d'information, sans seuil)

| Forêt | Image | Erreur à 10 m (biais) | Image d'été |
|---|---|---|---|
| Landes (pin) | 12/04/2024 | 1,78 (+0,72) | 1,48 (−0,67) |
| Aigoual (hêtre, épicéa) | 05/04/2022 | **8,38 (−8,24)** | 1,83 (+0,02) |

**L'image d'avril de l'Aigoual est inutilisable** : neige au sol, hêtres sans feuilles,
végétation 2 fois plus claire qu'à l'apprentissage (la fonction a averti). Le catalogue
l'annonce à 0,03 % de nuages : le choix automatique d'une image de printemps doit se méfier
de la neige. Sur les pins des Landes, avril convient.

## Fordead, cas d'essai à part (hors score)

Carré de 2 km autour de la tuile où le modèle rendait **0 m avec l'ortho IGN** (brief du
18 septembre 2026). Image SPOT du 07/06/2024, vol LiDAR HD du 30/11/2024.

| Emprise | Carte | Médiane LiDAR | Médiane de la carte | Erreur (biais), 1,5 m |
|---|---|---|---|---|
| Tuile (819 m) | SPOT | 23,0 m | 22,2 m | 3,31 (−0,59) |
| Tuile (819 m) | FORMSpoT | 23,0 m | 20,6 m | 3,52 (−2,19) |

Sur le carré entier, à 10 m : SPOT 2,09 m (−0,11), FORMSpoT 2,15 m (−0,91). **Avec SPOT, le
défaut ne se reproduit pas.** Sa cause avec l'ortho reste inexpliquée. L'emprise exacte du
rognage de 500 m du brief n'est pas connue : c'est la tuile entière qui est donnée.

## Planches

De gauche à droite : image SPOT, LiDAR HD, SPOT, FORMSpoT, écart SPOT moins LiDAR à 10 m. En
blanc, ce qui n'est pas compté.

![Bercé](363-berce.jpg)
![Morvan](363-morvan.jpg)
![Landes](363-landes.jpg)
![Ventoux](363-ventoux.jpg)
![Chartreuse](363-chartreuse.jpg)
![Aigoual](363-aigoual.jpg)
![Fordead, hors score](363-fordead.jpg)

## Limites

- **Six carrés de 2 km ne représentent pas toute la France** (ni outre-mer, ni Corse, ni
  plusieurs essences et stations).
- **LiDAR d'hiver sur feuillus** : Bercé et Morvan ont été survolés en janvier et février,
  arbres sans feuilles ; la référence y est moins sûre, surtout à 1,5 m. Un LiDAR sur arbres
  nus tend à sous-estimer la hauteur, ce qui peut gonfler le biais positif du Morvan
  (hypothèse non mesurée).
- **FORMSpoT** : son article dit que le modèle est entraîné sur Open-Canopy. Les six carrés
  sont à plus de 3 km des tuiles d'Open-Canopy (choix fait avant tout calcul) : rien
  n'indique qu'il ait été calé sur le LiDAR de ces zones. Cela n'a pas été confirmé par ses
  auteurs.
- **Licence de FORMSpoT à confirmer par écrit avant la vente.**
- **Couleurs** : au Ventoux, la végétation de l'image est 1,6 fois plus claire qu'à
  l'apprentissage et la fonction avertit que « les hauteurs prédites ne sont pas fiables en
  valeur absolue ». L'erreur mesurée reste sous le seuil (1,43 m), mais FORMSpoT y fait mieux
  (1,13 m).
- La BD Forêt, la BD TOPO et le MNH sont ceux servis le 28 décembre 2026.
- AlphaEarth n'est pas contrôlé ici (mission suivante). Ni UNet, ni ortho IGN, ni lissage.
