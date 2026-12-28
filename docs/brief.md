# opencanopy — brief

> Rédigé par Claude avec `/imperatrice:brief` : à chaque question, une proposition de
> Claude que Pascal retient, corrige ou rejette ; relu par Pascal, puis critiqué par le
> `contradicteur`. Dans l'ordre : 1. ma réponse d'abord, dans les mots de Pascal ;
> 2. les questions et leurs propositions, ajustées aux réponses, puis le brief rédigé ;
> 3. la relecture de Pascal ; 4. la critique du contradicteur, puis les arbitrages de Pascal.

> **Relu et confirmé par Pascal le 28 décembre 2026**, avant la critique du contradicteur.

## Ma réponse d'abord (fiche n° 15)

> « Je m'en passe »
>
> — _Pascal, le 28 décembre 2026, dit avant toute proposition de Claude, recopié mot pour mot._

**Ce qui me ferait changer d'avis :**

> « Rien »
>
> — _Pascal, le même jour, recopié mot pour mot._

## Le problème, et pour qui (Abstraction)

- **Problème** : il faut une hauteur des arbres juste, datée et vendable là où le LiDAR HD
  manque ou a vieilli. En septembre 2026, environ 89 % des communes étaient couvertes : le
  besoin durable vient surtout de l'âge du LiDAR. FORMSpoT donne cette carte à 1,5 m, mais
  s'arrête à 2024 : opencanopy la prolonge. Erreurs moyennes mesurées à 10 m face au LiDAR
  HD, essais du 22 décembre 2026 : à Marsannay-la-Côte (une seule forêt, basse), 1,8 m avec
  une image SPOT 6-7 et 6,2 m avec l'ortho IGN ; en forêt de Chaux, 2,0 m et 16,2 m (image
  SPOT issue du jeu d'entraînement, donc pas un test indépendant). Les auteurs
  d'Open-Canopy publient 2,5 m à 1,5 m ; les grands arbres sont sous-estimés.
- **Bénéficiaires** : d'abord les utilisateurs de nemetonshiny, qui lance opencanopy pour
  obtenir cette carte ; ensuite toute personne qui utilise le paquet R seul.
- **Coût complet aujourd'hui** : inconnu.

## Ce que fait opencanopy

- **En une phrase** : opencanopy calcule la carte de hauteur des arbres d'une zone, à partir
  d'une image SPOT 6-7 ou de l'ortho IGN, avec les modèles déjà entraînés du projet
  Open-Canopy.
- **Les gestes sur le terrain** : aucun geste en forêt, tout se passe à l'ordinateur.
  1. Aujourd'hui, installer une fois l'environnement Python `open_canopy` (à supprimer).
  2. Fournir le contour de la forêt (un fichier GeoPackage).
  3. Choisir l'image : SPOT de préférence, avec un compte DINAMIS gratuit (vrai
     téléchargement pas encore essayé), sinon l'ortho IGN.
  4. Lancer une seule fonction et récupérer la carte. Dans nemetonshiny, c'est
     l'application qui la lance, aujourd'hui avec l'ortho IGN.
- **Ce qu'il produit** : la carte de hauteur à 1,5 m, en GeoTIFF. À partir de l'ortho IGN,
  il ajoute une version à 0,20 m (la carte à 1,5 m redécoupée en pixels plus petits, sans
  détail de plus), les images de la zone, l'indice de végétation NDVI et un PDF
  récapitulatif.

## Ce qu'il ne fait pas (hors périmètre)

- **Il n'entraîne pas de modèle** : il utilise ceux d'Open-Canopy, déjà entraînés (étude
  sur l'ortho : voir l'arbitrage 4).
- **Il ne découpe pas les houppiers** et ne compte pas les arbres un par un.
- **Il ne remplace pas le LiDAR HD** : là où il est disponible et assez récent, c'est lui
  qu'on utilise.
- **Il ne calcule ni volume, ni essence, ni indicateur forestier** : c'est le rôle de
  nemeton.
- **Il ne date pas les coupes rases** : c'est le rôle de nemetonsar. `detect_canopy_loss()`
  reste une simple comparaison de deux cartes de hauteur, sans date ni cause.
- **Il n'a pas d'interface** : c'est le rôle de nemetonshiny.

## Contraintes connues

- **Cible, sans Python chez l'utilisateur** (Pascal, 28 décembre 2026) : ni pour le modèle,
  ni pour le téléchargement SPOT. Le but est fixé, pas l'outil : on essaie, sur les
  mêmes tuiles, un paquet R qui exécute déjà un modèle converti et tract (Rust). Python n'est retiré
  que si les hauteurs concordent avec celles de PyTorch sur les mêmes tuiles. Écart toléré :
  fixé avant l'essai (ADR 0001).
- **Usage commercial** (Pascal, 28 décembre 2026) : toute la plateforme Néméton sera
  commercialisée, opencanopy compris. Chaque donnée, modèle et code utilisé doit donc le
  permettre. Licences affichées : jeu de données
  Open-Canopy, Etalab 2.0 (rien de propre aux modèles : confirmation écrite à demander aux
  auteurs) ; code Open-Canopy,
  Apache 2.0 ; images SPOT 6-7 du catalogue ouvert de DINAMIS, Etalab 2.0, « tous publics »
  (charte DINAMIS 2025). Le catalogue des adhérents DINAMIS est réservé hors activités
  commerciales : on ne l'utilise pas. Le texte Apache 2.0 est joint au paquet, et chaque
  carte cite ses sources.
- **Image par défaut** : l'image SPOT libre la plus récente prise de mai à septembre, y
  compris depuis nemetonshiny. Si elle a plus de 2 ans, une image de printemps plus récente
  est proposée, signalée comme telle. Règle à confirmer en comparant avril et été sur une
  même forêt. 2026 est un objectif, pas une condition : DINAMIS annonce son ouverture pour
  le premier trimestre 2027. Si le catalogue ouvert s'arrête, on garde la dernière carte et
  on passe à l'étude sur l'ortho. L'ortho IGN ne sert plus de repli dans nemetonshiny
  (arbitrage 3).
- **Préalable** : réussir un vrai téléchargement SPOT depuis DINAMIS avant de changer ce
  défaut.
- **Traçabilité** : chaque carte dit de quelle image elle vient, et de quelle date.
- **Contrat du modèle** : quatre bandes dans l'ordre rouge, vert, bleu, proche infrarouge, à
  1,5 m, en valeurs de 0 à 255 préparées comme chez les auteurs, sans autre normalisation
  (une normalisation a déjà donné des hauteurs fausses).
- **Contrat avec nemetonshiny** : `pipeline_aoi_to_chm()` garde son nom et ses résultats ;
  tout changement passe par un brief entre les deux projets.
- **Territoire** : la France métropolitaine, en Lambert-93.
- **Taille** : au-delà d'environ 25 km², le calcul est long ; la mémoire doit rester bornée.
- **Langue** : code et messages en français.
- **Licence d'opencanopy** : GPL, version 3 ou suivante (ADR 0002, acceptée par Pascal).

## Arbitrages après la critique du contradicteur (28 décembre 2026)

1. **FORMSpoT** (carte de hauteur à 1,5 m, 2014 à 2024, tirée des images SPOT 6-7, essayée
   par nemetonshiny avant opencanopy ; page de THEIA : CC BY-NC 4.0) : Pascal la garde
   telle quelle dans nemetonshiny. Licence à confirmer par écrit avant la vente.
2. **Prolonger FORMSpoT** (Pascal, retenu) : opencanopy prolonge FORMSpoT après 2024, sur la
   zone demandée, avec la même méthode publiée (Open-Canopy PVTv2, moyenne des images d'une
   année, recalage sur 2019, lissage par variation totale ; arXiv 2512.17021). Le recalage
   et le lissage sont écrits en Rust. La carte non lissée est toujours livrée avec la carte
   lissée : le lissage peut effacer une coupe rase la dernière année.
3. **Ordre des sources de hauteur dans nemetonshiny** (Pascal, retenu) : LiDAR HD assez
   récent ; puis opencanopy avec SPOT, si son image est plus récente que FORMSpoT ; puis
   FORMSpoT, dernière année publiée ; sinon aucune hauteur, et l'application le dit. L'ortho
   IGN reste possible dans le paquet R seul, sur demande explicite et avec avertissement.
   SPOT n'entre en service qu'après un vrai téléchargement réussi et un contrôle sur
   plusieurs forêts.
4. **Ortho IGN RVB + IRC à 20 cm** (Pascal : « SPOT d'abord et l'étude sur l'ortho
   ensuite ») : étude à part, après SPOT, pour adapter un modèle à l'ortho avec le LiDAR HD
   comme référence. Un vrai entraînement reste hors périmètre tant que Pascal n'a pas
   tranché au vu de l'étude.
5. **AlphaEarth** (Pascal, retenu) : hors du cœur d'opencanopy. Sans LiDAR HD, ni SPOT, ni
   FORMSpoT, nemetonshiny peut proposer une hauteur moyenne par parcelle tirée
   d'AlphaEarth, à 10 m, signalée comme telle, et seulement après comparaison au LiDAR HD
   sur plusieurs forêts. AlphaEarth est aussi à essayer dans l'étude sur l'ortho et comme
   contrôle des coupes de nemetonsar.
6. **Âge du LiDAR HD** (Pascal : « oui on retient 5 ans ») : assez récent jusqu'à 5 ans
   après le vol. Au-delà, SPOT ou FORMSpoT s'ils sont plus récents. Avant 5 ans, les
   parcelles coupées depuis le vol sont signalées, car leur hauteur est fausse. Le seuil est
   une estimation de Claude, sans source (croissance d'environ 40 cm par an, soit 2 m en
   5 ans, proche de l'erreur de SPOT).
7. **Corrections de détail** (Pascal : « je valide ») : erreurs de SPOT et de l'ortho,
   couverture du LiDAR HD, saison des images, SPOT 2026 comme objectif, ordre des essais sans
   Python, licences, valeurs du modèle. Reportées ci-dessus.
