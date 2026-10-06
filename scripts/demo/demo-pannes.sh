#!/usr/bin/env bash
# Demo 2 : Swarm REPARE seul ce qui tombe.          make demo-pannes  (~4 min)
#
#   Etape 1  un conteneur de comptes est tue brutalement (docker kill) :
#            les deux autres copies continuent de servir, Swarm en recree une.
#   Etape 2  le conteneur de la BASE est tue : Swarm la relance sur sa machine
#            (son volume y est), et les donnees sont toujours la.
#
# Personne ne relance rien a la main : on se contente de regarder.
source "$(dirname "$0")/commun.sh"

titre "Demo 2 - auto-reparation"
dire "Etat desire (swarm/stack.nebula.yml) : comptes x3, db x1 sur nebula-worker1."
dire "Swarm compare sans cesse l'etat reel a l'etat desire, et corrige l'ecart."
pause

if jouer 1; then
  etape "Etape 1 : on tue une copie de comptes"
  # Une copie au hasard parmi celles qui tournent ; nom du conteneur = <tache>.<id>
  CIBLE=$(m "docker service ps nebula_comptes --no-trunc --filter desired-state=running --format '{{.Name}}.{{.ID}} {{.Node}}'" | shuf -n1)
  TACHE=${CIBLE%% *}; NOEUD=${CIBLE##* }; ID=${TACHE##*.}
  dire "Victime : ${TACHE%.*} sur $NOEUD"
  n "$NOEUD" "docker kill $TACHE >/dev/null && echo '    docker kill : fait ($(date +%T))'"
  T0=$SECONDS
  while :; do
    printf '  %s  reponses : ' "$(chrono)"; rafale /svc/comptes/health 6
    l=$(m "docker service ls --filter name=nebula_comptes --format '{{.Replicas}}'; docker inspect $ID --format '{{.Status.State}}' 2>/dev/null; docker service ps nebula_comptes --filter desired-state=running --format '{{.CurrentState}}' | awk '{print \$1}' | sort | uniq -c | tr '\n' ' '")
    rep=$(printf '%s\n' "$l" | sed -n 1p); vict=$(printf '%s\n' "$l" | sed -n 2p); etats=$(printf '%s\n' "$l" | sed -n 3p)
    printf '  | Swarm : %s copies saines, victime : %s, copies : %s\n' "$rep" "${vict:-?}" "$etats"
    [ "$vict" = failed ] && [ "$rep" = 3/3 ] && [[ $etats != *Starting* ]] && break
    [ $((SECONDS - T0)) -gt 240 ] && { dire "!! pas revenu en 4 min"; break; }
  done
  dire "=> remplacee et saine en $((SECONDS - T0)) s :"
  SLOT=${TACHE%.*}
  m "docker service ps nebula_comptes --filter name=$SLOT --format '{{.Name}} {{.Node}} {{.DesiredState}} {{.CurrentState}} {{.Error}}' | head -2" | sed 's/^/      /'
  dire "(une requete deja en route vers la copie tuee peut etre perdue : docker kill est un arret"
  dire " BRUTAL. Une mise a jour, elle, arrete les copies proprement : voir demo-version, 0 erreur.)"
  pause
fi

if jouer 2; then
  etape "Etape 2 : on tue la BASE de donnees"
  PSEUDO="temoin-$(date +%H%M%S)"
  R=$("${CURL[@]}" -X POST "$B/api/comptes" -H 'content-type: application/json' -d "{\"pseudo\":\"$PSEUDO\"}")
  CID=$(printf '%s' "$R" | sed -n 's/.*"id":\([0-9]*\).*/\1/p')
  dire "Donnee temoin ecrite avant la panne : $R"
  l=$(m "docker service ps nebula_db --filter desired-state=running --format '{{.ID}} {{.Node}}'")
  ANCIENNE=${l%% *}; NOEUD_DB=${l##* }
  n "$NOEUD_DB" "docker kill \$(docker ps -q -f name=nebula_db) >/dev/null && echo '    docker kill de la base : fait ($(date +%T))'"
  T0=$SECONDS; OK_SUITE=0; PREMIERE_ERREUR=""; DERNIERE_ERREUR=""
  while :; do
    t=$((SECONDS - T0)); printf "  %s  lecture du temoin : " "$(chrono)"; rafale "/api/comptes/$CID" 6
    grep -qv '^200' "$JOURNAL.tmp" && { PREMIERE_ERREUR=${PREMIERE_ERREUR:-$t}; DERNIERE_ERREUR=$t; OK_SUITE=0; } || OK_SUITE=$((OK_SUITE + 1))
    l=$(m "docker service ps nebula_db --filter desired-state=running --format '{{.ID}} {{.Node}} {{.CurrentState}}'")
    printf '  | Swarm : db %s\n' "$(printf '%s' "$l" | awk '{print $2, $3}')"
    [ "${l%% *}" != "$ANCIENNE" ] && [[ $l == *Running* ]] && [ "$OK_SUITE" -ge 2 ] && break
    [ $((SECONDS - T0)) -gt 300 ] && { dire "!! pas revenu en 5 min"; break; }
  done
  dire "=> base relancee par Swarm sur la meme machine en $((SECONDS - T0)) s."
  [ -n "$PREMIERE_ERREUR" ] && dire "   Lectures en erreur entre +${PREMIERE_ERREUR}s et +${DERNIERE_ERREUR}s (la seule base est absente)." \
                            || dire "   Aucune lecture en erreur."
  dire "Donnee temoin apres la panne : $("${CURL[@]}" "$B/api/comptes/$CID")"
  dire "   -> intacte : elle est dans le volume db_data de $NOEUD_DB, pas dans le conteneur."
fi

etape "Bilan, vu des utilisateurs"
bilan_journal
dire "Journal detaille : $JOURNAL"
