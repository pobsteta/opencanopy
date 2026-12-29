#!/bin/sh
# Versions calendaires « AAAA.M.N » (mois sans zéro, N repart à 1 chaque mois).
# DESCRIPTION est la seule source de vérité ; entre deux versions elle porte « .9000 ».
# Usage, depuis la racine du dépôt :
#   version.sh verifier            CI : forme de la version, journal NEWS.md à jour
#   version.sh decider oui|non     « oui » si la release GitHub de cette version existe
# decider écrit une ligne : « publier vX » (tag et release), « release vX » (le tag
# est sur ce commit, la release manque) ou « rien : raison ». Code 1 si « erreur : ».
erreur() { echo "erreur : $1"; exit 1; }

V=$(sed -n 's/^Version:[[:space:]]*//p' DESCRIPTION | tr -d '\r ')
NB='(0|[1-9][0-9]*)'
# « .9000 » : la base peut encore être un ancien numéro classique (1.1.0).
if echo "$V" | grep -Eqx "$NB\.([1-9]|[1-9][0-9]+)\.$NB\.9000"; then
  DEV=1
elif echo "$V" | grep -Eqx '[1-9][0-9]{3}\.([1-9]|1[0-2])\.[1-9][0-9]*'; then
  DEV=0
else
  erreur "version « $V » refusée (attendu AAAA.M.N ou AAAA.M.N.9000)"
fi

if [ "$DEV" = 0 ]; then
  ENTREE=$(grep -m1 '^# ' NEWS.md | tr -d '\r')
  [ "$ENTREE" = "# opencanopy $V" ] ||
    erreur "NEWS.md commence par « $ENTREE », attendu « # opencanopy $V »"
fi

case "$1" in
  verifier) echo "ok : version $V" ;;
  decider)
    [ "$DEV" = 0 ] || { echo "rien : version de développement $V"; exit 0; }
    TAG="v$V"
    if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
      if [ "$2" != oui ] && [ "$(git rev-parse "$TAG^{commit}")" = "$(git rev-parse HEAD)" ]; then
        echo "release $TAG"
      else
        echo "rien : $TAG déjà publiée"
      fi
    else
      MOIS=${V%.*}
      DERNIER=$(git tag --list "v$MOIS.*" | sed -n "s/^v$MOIS\.\([0-9][0-9]*\)$/\1/p" | sort -n | tail -n 1)
      ATTENDU="$MOIS.$(( ${DERNIER:-0} + 1 ))"
      [ "$V" = "$ATTENDU" ] || erreur "version $V, attendu $ATTENDU (dernier tag du mois + 1)"
      echo "publier $TAG"
    fi ;;
  *) erreur "usage : version.sh verifier | decider oui|non" ;;
esac
