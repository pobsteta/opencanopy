# ADR 0001 — Calculer les hauteurs sans Python chez l'utilisateur

- **Date :** 2026-12-28
- **Statut :** acceptée par Pascal le 28 décembre 2026, amendée : les deux moteurs sont
  essayés (« Fais les 2 »)
- **Proposée par :** Claude (orchestrateur)
- **Tranchée par :** Pascal

## La décision en une phrase

Le modèle PVTv2 est converti une fois au format ouvert ONNX, puis exécuté depuis R sans
Python ; ONNX Runtime (par un paquet R) et tract (par un noyau Rust) sont essayés tous les
deux, sur les mêmes tuiles, et Pascal choisit au vu des mesures.

## Contexte

opencanopy demande aujourd'hui un environnement conda avec PyTorch. Pascal veut que
l'utilisateur n'ait plus à installer Python. Options :

1. **Garder Python** : rien à écrire, l'installation reste lourde.
2. **ONNX Runtime depuis R**, par `onnxr` ou `nativeORT` : paquets sur le CRAN depuis 2026,
   licence MIT, une bibliothèque d'environ 35 Mo à télécharger.
3. **Paquet R `torch`** : charge un modèle TorchScript, avec toute la bibliothèque LibTorch.
4. **tract, par un noyau Rust** : une seule compilation, pas de bibliothèque extérieure ;
   compatibilité avec PVTv2 non démontrée.
5. **Récrire le réseau à la main en Rust** : écarté, long et sans gain connu.

**Essais :** 2 et 4, dans la même mission, sur les mêmes tuiles et avec la même tolérance ; 3
seulement si les deux échouent. Sont comparés : écarts de hauteur, temps de calcul, mémoire,
taille et facilité d'installation sous Linux et Windows.

**Tolérance, fixée avant l'essai**, sur au moins 20 tuiles variées et trois tailles,
face à PyTorch sur processeur :

- avant l'arrondi à 10 cm : écart moyen de 1 mm au plus, écart maximal de 1 cm au plus ;
- après l'arrondi : un cran de 10 cm au plus, et la part de pixels changés est publiée ;
- temps de calcul : au plus deux fois celui de PyTorch, au même nombre de fils.

La chaîne entière est comparée, pas seulement le réseau : bords, trous et arrondi sont
aujourd'hui en Python. La version d'ONNX Runtime testée est notée, et un avertissement est
émis si elle change. Le modèle est exporté avec des dimensions variables. UNet n'est converti
que si PVTv2 l'est sans difficulté.

Python reste utilisé une fois, par nous, pour convertir et contrôler le modèle.

## Le crible FRANCE

| Lettre | Question | Réponse (une ligne) | Ce que ça coûte | Prêts à payer ? |
|---|---|---|---|---|
| **F**rugale | Solution la plus simple qui tienne ? | Oui : un paquet existant au lieu d'un environnement conda | Une bibliothèque de 35 Mo | oui |
| **R**esponsable | Qui fait quoi ? | Nous convertissons et contrôlons ; l'utilisateur installe un paquet R | Refaire la conversion à chaque nouveau modèle | oui |
| **A**nticiper | De qui dépendons-nous ? | D'un paquet R jeune ; le format ONNX permet d'en changer | Paquets jeunes, un mainteneur chacun : garder un second moteur possible | oui |
| **N**ovateur | Toutes les idées ? | Cinq options, dont tout récrire | Deux essais au lieu d'un | oui |
| **C**oût | Pour l'ensemble ? | Installation plus simple pour chaque utilisateur | Le travail d'essai ; montant inconnu | oui |
| **É**cologique | Réutilisation ? | Le modèle converti sert à tout langage qui lit ONNX | Héberger le fichier converti | oui |

## Valeurs sacrifiées

Le temps d'un second essai. Et, si ONNX Runtime est retenu, l'indépendance complète : il est
maintenu par Microsoft, mais libre, et le format reste ouvert.

## Sources

- `onnxr` 0.1.2 et `nativeORT` 1.0.1 : https://cran.r-project.org/package=onnxr et
  https://cran.r-project.org/package=nativeORT
- Contrôles du CRAN pour `onnxr` :
  https://cran.r-project.org/web/checks/check_results_onnxr.html
- `torch` 0.17.0 : https://cran.r-project.org/package=torch
- tract : https://github.com/sonos/tract
- Arrondi à 10 cm : `R/pipeline_aoi_to_chm.R`, script `.PY_PREDICT_TUILE`

## Question de contrôle

Cette décision tient-elle nos six valeurs, et que sommes-nous prêts à payer pour cela ?
