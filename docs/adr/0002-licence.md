# ADR 0002 — La licence d'opencanopy

- **Date :** 2026-12-28
- **Statut :** acceptée par Pascal le 28 décembre 2026
- **Proposée par :** Claude (orchestrateur)
- **Tranchée par :** Pascal

## La décision en une phrase

opencanopy passe de MIT à GPL (version 3 ou suivante), la famille de licences du reste de la
plateforme (nemetonshiny et alphaearthnemeton : `GPL (>= 3)` ; nemeton, foretaccess et
nemetonsar : `GPL-3`).

## Contexte

Toute la plateforme sera commercialisée. Options :

1. **Garder MIT** : n'importe qui peut reprendre le code dans un produit fermé et le vendre.
2. **GPL 3 ou suivante** : on peut vendre, mais qui distribue le logiciel doit en donner le
   code source sous la même licence.
3. **Licence propriétaire** : le paquet s'appuie sur `terra`, sous GPL 3 ou suivante. Une
   distribution fermée de l'ensemble demande donc un avis juridique, et elle contredit la
   préférence du projet pour le logiciel libre.
4. **Double licence** (GPL et contrat commercial) : possible seulement pour le code dont
   Pascal détient tous les droits, avec la même réserve sur `terra`.

5. **AGPL 3** : comme la GPL, mais qui héberge une version modifiée doit aussi en donner le
   code aux utilisateurs du service (connaissance générale, texte de la FSF non relu). Elle
   protège surtout une application hébergée : la question est à poser pour nemetonshiny et la
   plateforme entière, dans une autre ADR, pas pour ce seul paquet de calcul.

**Ce que la GPL ne fait pas :** elle n'empêche pas un acheteur de redistribuer le logiciel.
Dans ce cadre, on vend plutôt le service, l'hébergement, les données préparées et l'aide.

Les versions déjà publiées sous MIT le restent. Le code repris d'Open-Canopy
(`inst/python/timmnet_standalone.py`) reste sous Apache 2.0, texte joint et modifications signalées dans le fichier.

**À faire vérifier par un juriste avant la vente :** l'effet de la GPL de `terra` sur un paquet
fermé ou sous double licence ; les droits sur un code écrit en grande partie avec une IA ; la
licence de FORMSpoT ; la licence des modèles Open-Canopy convertis.

## Le crible FRANCE

| Lettre | Question | Réponse (une ligne) | Ce que ça coûte | Prêts à payer ? |
|---|---|---|---|---|
| **F**rugale | La plus simple ? | Une seule licence pour les paquets R de la plateforme | Changer DESCRIPTION, LICENSE et README | oui |
| **R**esponsable | Qui fait quoi ? | Pascal décide et fait vérifier ; Claude n'est pas juriste | Un avis juridique avant la vente | oui |
| **A**nticiper | Et si l'imprévu arrive ? | Un repreneur doit rendre ses modifications s'il distribue | Certains intégrateurs refusent la GPL | oui |
| **N**ovateur | Toutes les idées ? | Cinq options, dont la double licence et l'AGPL | — | oui |
| **C**oût | Pour l'ensemble ? | Cohérence avec le reste | Pas d'exclusivité sur le code | oui |
| **É**cologique | Réutilisation ? | Le code reste réutilisable par tous | Moins libre que MIT pour les repreneurs | oui |

## Valeurs sacrifiées

La liberté totale donnée par MIT aux repreneurs, et l'exclusivité commerciale sur le code.

## Sources

- Licences : fichiers `DESCRIPTION` des dépôts cités, lus le 28 décembre 2026 ; `terra` :
  `packageDescription("terra")$License`, « GPL (>= 3) »
- Open-Canopy, Apache 2.0 : https://github.com/fajwel/Open-Canopy

## Question de contrôle

Cette décision tient-elle nos six valeurs, et que sommes-nous prêts à payer pour cela ?
