# Journal de opencanopy

> **Règle du sommier : on n'efface pas, on ajoute.**
> Chaque inscription est datée et signée (agent ou personne). Une correction est une
> nouvelle ligne qui renvoie à l'ancienne. Un hook refuse toute modification qui
> supprimerait ou réécrirait une inscription existante.
>
> Format : `AAAA-MM-JJ · auteur · mission · ce qui a été fait / décidé / bloqué`
>
> **Le carnet des écarts** (fiche n° 3), en une ligne marquée `écart` :
> `AAAA-MM-JJ · auteur · mission · écart · attendu : … · vu : … · vérifié : comment (ou « non ») · décision : …`
> La décision est l'une des trois : **garder** (vérifié : on adopte), **creuser** (prochain
> essai, daté), **abandonner** (vrai hasard : on le note).
> Règle : on ne sanctionne pas un écart signalé ; on regarde d'abord, on corrige ensuite,
> s'il le faut.
>
> **Les changements de cap** (fiche n° 13), en une ligne marquée `cap`, signée par qui l'a
> décidé : `AAAA-MM-JJ · auteur · mission · cap · ancien → nouveau · pourquoi : … · fait : …`
>
> **La délégation**, en une ligne marquée `délégation`, signée de Pascal :
> `AAAA-MM-JJ · Pascal · — · délégation · portée : … · jusqu'à : … · réservé : …`
> Chaque décision prise par délégation :
> `AAAA-MM-JJ · Claude (orchestrateur, par délégation) · mission · décidé : … · pourquoi : … · ce que Pascal peut défaire : …`

2026-12-22 · Claude (agent dev) · 334 · méthode installée au minimum (journal, kanban, missions, commande de tests, plugin). Restent à écrire avec Pascal : `docs/brief.md` (`/imperatrice:brief`), `pilotage/equipe.md`.
2026-12-22 · Claude (agent dev, par délégation) · 334 · décidé : emprise WMS élargie à la grille de 0,20 m ; mosaïque et découpage écrits dans le type des tuiles ; version 1.0.4 ; CHM et indices en flottants laissés tels quels · pourquoi : choix les plus prudents, hors du même défaut pour le reste · ce que Pascal peut défaire : la PR entière.
2026-12-22 · Claude (agent dev) · 334 · reprise 1, demandée par Pascal : une relance garde les tuiles WMS valables ; `reutiliser_tuiles = FALSE` force le retéléchargement. Contre-épreuve faite (sans contrôle, les tests échouent), puis code remis.
2026-12-22 · Claude (agent dev, par délégation) · 334 · décidé : couche notée dans `<tuile>.couche`, tuile sans note retéléchargée ; `FALSE` ignore aussi le cache `ortho_*.tif` ; avertissement de tuile en échec corrigé (il faut supprimer `ortho_*.tif`) · pourquoi : ne pas resservir un autre millésime ni une tuile d'avant le calage (un écart sous le demi-pixel passerait le contrôle d'emprise) · ce que Pascal peut défaire : le second commit de la PR.
2026-12-22 · Claude (à la demande de Pascal, hors mission) · couleurs · écart · attendu : sauts entre tuiles dus au recouvrement trop court · vu : tuiles de 224 px à 50 % (réglage des auteurs) font pire (8,5 m contre 6,2 m) ; la cause est la clarté de l'ortho IGN face au SPOT · vérifié : même modèle sur SPOT et sur ortho en forêt de Chaux, puis Marsannay face au LiDAR HD · décision : garder (option `couleurs = "spot"`, défaut inchangé, et alerte).
2026-12-22 · Claude (à la demande de Pascal, hors mission) · entrée SPOT · fait · vérifié : SPOT d'août 2024 et de mai 2022 à Marsannay face au LiDAR HD (banc d'essai 1,7 et 2,1 m d'erreur à 10 m ; fonction R sur août 2024 1,8 m ; ortho IGN 6,2 m) ; houppiers toujours non découpables · décision : garder (`predict_chm_from_spot()`, branche `feat/entree-spot`).
2026-12-23 · Claude (à la demande de Pascal, hors mission) · téléchargement SPOT · fait · vérifié : tests, et essai complet contre un faux serveur DINAMIS local avec le vrai module `teledetection` ; structure du vrai catalogue lue, vrai téléchargement non essayé (connexion personnelle) · décision : garder (`download_spot_for_aoi()`, branche `feat/entree-spot`).
2026-12-23 · Claude (signalé par Pascal, hors mission) · Python de reticulate · fait · vérifié : erreur « already bound » reproduite dans une session neuve, disparue après correction · décision : garder (`.python_deja_lance()`, branche `fix/python-reticulate`).
2026-12-28 · Pascal · brief · validé : brief, spec (seuils compris), ADR 0001 (sans Python : ONNX Runtime et tract essayés tous les deux) et ADR 0002 (licence GPL, version 3 ou suivante) · critiques du contradicteur rendues avant ; réponse d'abord : « Je m'en passe » ; contradicteur humain : aucun.
2026-12-28 · Claude (orchestrateur) · licence · fait : DESCRIPTION, LICENSE.md, README, NEWS et texte Apache 2.0 du code repris d'Open-Canopy ; site pkgdown fabriqué dans `site/`, car pkgdown refuse un `docs/` qu'il n'a pas créé.
2026-12-28 · Pascal · spec · décision : la forêt Fordead est exclue du score du contrôle des hauteurs (lot 2) et gardée comme cas d'essai à part, publié · pourquoi : forêt largement rasée après les scolytes ; mais le modèle y rend 0 m sur une forêt debout avec l'ortho, défaut à ne pas cacher.
2026-12-28 · Claude (agent dev) · 361 · fait : adresses SPOT signées en R avec la clé THEIA, plus de Python au téléchargement · vérifié : tests sans réseau, contre-épreuve du masquage, un essai réel (600 m, scène du 24/08/2024, 3 s, Python non démarré, clé et signature absentes des sorties).
2026-12-28 · Claude (agent dev, par délégation) · 361 · décidé : version laissée à 1.0.4 (NEWS « développement ») ; `httr2 (>= 1.0.0)` ; redirections de la passerelle non suivies ; 4 essais au plus sur 429/5xx, 30 s par essai ; aucune reprise sur panne de réseau ; `docs/brief.md`, qui parle de « compte DINAMIS », non retouché · pourquoi : choix les plus prudents · ce que Pascal peut défaire : la PR.
2026-12-28 · Claude (agent dev) · 361 · reprise 1 après relecture · écart · attendu : clé masquée dans tout ce qu'httr2 garde · vu : les fonctions de reprise, créées dans `.signer_spot()`, l'emportaient en clair ; les simulations d'envoi ne garnissaient pas `last_request()`, donc le test ne voyait rien · vérifié : sérialisation après succès et échecs · décision : garder (clé lue par `.joindre_cle_theia()` seule, fonctions définies à part ; test du masquage GDAL ; `httr2 (>= 1.2.0)`).
2026-12-28 · Claude (agent dev) · 363 · fait : contrôle des hauteurs SPOT sur six forêts ; seuils de la spec tous tenus (2,26 m à 10 m, biais −0,29 m), égalité avec FORMSpoT (2,265 contre 2,269 m), biais de −4,2 m au-dessus de 20 m · vérifié : tests sur cartes synthétiques, script rejoué sur les six forêts ; rapport `docs/etudes/363-controle-des-hauteurs.md`.
2026-12-28 · Claude (agent dev, par délégation) · 363 · décidé : référence à 1,5 m par le maximum ; landes et formations herbacées hors forêt ; cellule comptée à 50 % au moins ; coupe probable = FORMSpoT de ≥ 5 m à < 5 m d'une année à l'autre, dates à plus de 60 jours ; bilinéaire pour les deux cartes · pourquoi : choix les plus simples et les plus prudents, aucun réglé sur les résultats · ce que Pascal peut défaire : la PR.
2026-12-28 · Claude (agent dev) · 363 · écart · attendu : image de printemps un peu moins bonne · vu : Aigoual du 05/04/2022, biais de −8,2 m (neige, hêtres nus, 0,03 % de nuages annoncés) · vérifié : image regardée · décision : creuser (au branchement, ne pas proposer une image de printemps sans contrôle de la neige).
2026-12-28 · Claude (agent dev) · 363 · reprise 1 après relecture, corrige la ligne « fait » ci-dessus · seuils d'erreur et de biais tenus nettement ; « erreur ≤ FORMSpoT » tenue de 4 mm, « non tenu » avec d'autres choix raisonnables : égalité · coupes : trois manquées au Morvan (3,4 ha, trouvées par le relecteur), « sans coupe » n'est pas un vrai résultat sans coupe ; critère non réglé après coup · texte seul, aucun calcul par le modèle.
2026-12-28 · Pascal · 363 · décision : l'emplacement de Fordead n'est pas publié · fait par l'orchestrateur : rapport, script et tableau sans position, image ni détail ; les chiffres des six forêts sont inchangés.
2026-12-28 · Claude (agent dev) · 366 · fait : contrôle des hauteurs par hectare tirées d'AlphaEarth sur les six forêts ; seuil de 3 m non tenu (3,12 m sans LiDAR à proximité, intervalle 2,85 à 3,41 ; naïve 6,58 m) ; recommandation : ne pas l'offrir · vérifié : tests sur données simulées, hectares identiques à la 363, contre-épreuve par mélange (6,73 m) ; rapport `docs/etudes/366-alphaearth.md`.
2026-12-28 · Claude (agent dev, par délégation) · 366 · décidé : zone comptée de la 363 reprise telle quelle (carte de printemps comprise) ; naïve = moyenne des hectares d'apprentissage ; au cas B, hectares dont le centre est à 200 m ou moins de la limite retirés des deux moitiés, pénalité ridge choisie par blocs de 500 m ; ridge écrite dans le script (glmnet absent) ; graine 366 ; calculs purs dans un second fichier `controle_alphaearth_calcul.R`, comme en 363 ; version inchangée · pourquoi : choix les plus simples, aucun réglé sur les résultats · ce que Pascal peut défaire : la PR.
