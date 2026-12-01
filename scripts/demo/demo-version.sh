#!/usr/bin/env bash
# Demo 1 : mise a jour sans coupure, rollback manuel, version cassee annulee seule.
#   make demo-version [VISEE=v1.4.0] [CASSEE=v1.3.1]
source "$(dirname "$0")/commun.sh"

# suivre <service> <route> : observe jusqu'a la fin de la mise a jour en cours
suivre() {
  local svc=$1 route=$2 avant=$3 l etat st deb taches
  while :; do
    printf '  %s  reponses : ' "$(chrono)"; rafale "$route" 6
    l=$(m "docker service inspect nebula_$svc --format '{{if .UpdateStatus}}{{.UpdateStatus.State}} {{.UpdateStatus.StartedAt}}{{end}}'; docker service ps nebula_$svc --filter desired-state=running --format '{{.Image}} {{.CurrentState}}'")
    etat=$(printf '%s\n' "$l" | head -1); st=${etat%% *}; deb=${etat#* }
    taches=$(printf '%s\n' "$l" | tail -n +2 | sed 's/@[^ ]*//; s/^[^ ]*://' | awk 'NF{print $1 "/" $2}' | sort | uniq -c | awk '{printf "%s x%s  ", $2, $1}')
    printf '  | Swarm : %s(%s)\n' "$taches" "${st:-?}"
    if [ "$deb" != "$avant" ]; then
      case $st in completed|rollback_completed|paused|rollback_paused) ETAT_FINAL=$st; return;; esac
    fi
    [ $((SECONDS - T0)) -gt 600 ] && { dire "!! plus de 10 min : arret de l'observation"; ETAT_FINAL=$st; return; }
  done
}
debut_maj() { m "docker service inspect nebula_$1 --format '{{if .UpdateStatus}}{{.UpdateStatus.StartedAt}}{{end}}'"; }

ACTUELLE=$(version_service comptes)
VISEE=${1:-$([ "$ACTUELLE" = v1.5.0 ] && echo v1.4.0 || echo v1.5.0)}
CASSEE=${CASSEE:-v1.3.1}   # version defectueuse (REF=demo/version-defectueuse)

titre "Demo 1 - changement de version"
dire "comptes tourne en $ACTUELLE avec 3 copies. Regles (swarm/stack.nebula.yml) :"
dire "  - une copie a la fois (parallelism 1), 10 s entre deux ;"
dire "  - la nouvelle copie doit etre SAINE avant l'arret de l'ancienne (start-first) ;"
dire "  - si elle tombe dans les 30 s (monitor), retour arriere AUTOMATIQUE."
pause

if jouer 1; then
  etape "Etape 1 : comptes $ACTUELLE -> $VISEE, sous requetes continues"
  AVANT=$(debut_maj comptes)
  m "docker service update --detach --quiet --with-registry-auth --image $REG/nebula-comptes:$VISEE nebula_comptes" >/dev/null
  T0=$SECONDS; suivre comptes /svc/comptes/health "$AVANT"
  dire "=> etat final : $ETAT_FINAL en $((SECONDS - T0)) s. comptes est en $(version_service comptes)."
  pause
fi

if jouer 2; then
  etape "Etape 2 : retour arriere MANUEL (docker service rollback nebula_comptes)"
  AVANT=$(debut_maj comptes)
  m "docker service rollback --detach nebula_comptes" >/dev/null
  T0=$SECONDS; suivre comptes /svc/comptes/health "$AVANT"
  dire "=> etat final : $ETAT_FINAL en $((SECONDS - T0)) s. comptes est revenu en $(version_service comptes)."
  pause
fi

if jouer 3; then
  PUB=$(version_service publications)
  etape "Etape 3 : publications $PUB -> $CASSEE, une version CASSEE (elle plante au demarrage)"
  dire "Personne n'intervient : on regarde Swarm faire."
  AVANT=$(debut_maj publications)
  m "docker service update --detach --quiet --with-registry-auth --image $REG/nebula-publications:$CASSEE nebula_publications" >/dev/null
  T0=$SECONDS; suivre publications /svc/publications/health "$AVANT"
  dire "=> etat final : $ETAT_FINAL en $((SECONDS - T0)) s. publications est en $(version_service publications)."
  dire "Les copies $CASSEE que Swarm a lancees, vues tomber, puis abandonnees :"
  m "docker service ps nebula_publications --format '{{.Name}} {{.Image}} {{.CurrentState}} {{.Error}}' | grep $CASSEE | sed 's/@sha256:[^ ]*//' | head -4" | sed 's/^/      /'
  dire "Pourquoi l'echec, dans les journaux du service :"
  m "docker service logs --since 10m nebula_publications 2>&1 | grep -m1 'Cannot find module'" | sed 's/^/      /'
fi

etape "Bilan, vu des utilisateurs"
bilan_journal
dire "Journal detaille : $JOURNAL"
