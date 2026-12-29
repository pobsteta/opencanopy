#!/bin/sh
# Tests de version.sh : dépôt temporaire, tags synthétiques.
S="$(cd "$(dirname "$0")" && pwd)/version.sh"
ECHECS=0
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cd "$T" || exit 1
git init -q . && git config user.email t@t && git config user.name t && git config commit.gpgsign false && git config tag.gpgsign false

pose() { # version, titre de la première entrée du journal
  printf 'Package: x\nVersion: %s\n' "$1" > DESCRIPTION
  printf '# opencanopy %s\n\n* a\n\n# opencanopy 1.1.0\n' "$2" > NEWS.md
  git add -A && git commit -q --allow-empty -m "$1"
}
verifie() { # nom, code attendu, début de sortie attendu, arguments de version.sh
  nom=$1; code=$2; debut=$3; shift 3
  sortie=$(sh "$S" "$@" 2>&1); obtenu=$?
  case "$sortie" in
    "$debut"*) [ "$obtenu" = "$code" ] && { echo "ok   $nom"; return; } ;;
  esac
  echo "ECHEC $nom : attendu $code '$debut', obtenu $obtenu '$sortie'"; ECHECS=$((ECHECS+1))
}

pose 1.1.0.9000 "(développement)"
verifie "9000 de transition : CI verte" 0 "ok" verifier
verifie "9000 : rien à publier" 0 "rien" decider non
pose 2026.12.1.9000 "(développement)"
verifie "9000 calendaire : rien à publier" 0 "rien" decider non
for v in 2026.12.1.9001 2026.01.1.9000 2026.01.1 2026.13.1 2026.12.0 1.1.0 2026.12; do
  pose "$v" "$v"
  verifie "$v refusée en CI" 1 "erreur" verifier
  verifie "$v jamais publiée" 1 "erreur" decider non
done

pose 2026.12.1 "(développement)"
verifie "journal en retard : CI rouge" 1 "erreur" verifier
verifie "journal en retard : pas de publication" 1 "erreur" decider non
pose 2026.12.1 2026.12.10
verifie "journal au numéro voisin" 1 "erreur" verifier

pose 2026.12.1 2026.12.1
verifie "stable : CI verte" 0 "ok" verifier
verifie "stable sans tag : publier" 0 "publier v2026.12.1" decider non
git tag -a v2026.12.1 -m r
verifie "tag sur ce commit, release manquante : la créer" 0 "release v2026.12.1" decider non
verifie "tag et release présents" 0 "rien" decider oui
git commit -q --allow-empty -m suite
verifie "tag existant sur un autre commit" 0 "rien" decider non

pose 2026.12.3 2026.12.3
verifie "numéro sauté" 1 "erreur" decider non
pose 2026.12.2 2026.12.2
verifie "dernier tag du mois + 1" 0 "publier v2026.12.2" decider non
pose 2027.1.1 2027.1.1
verifie "nouveau mois : N repart à 1" 0 "publier v2027.1.1" decider non
for n in 2 3 4 5 6 7 8 9 10; do git tag "v2026.12.$n"; done
pose 2026.12.11 2026.12.11
verifie "tri numérique des tags" 0 "publier v2026.12.11" decider non

if [ "$ECHECS" -eq 0 ]; then echo "Tous les tests passent."; else echo "$ECHECS échec(s)."; exit 1; fi
