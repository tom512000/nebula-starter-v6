#!/usr/bin/env bash
# Arret / redemarrage complets, chronometres (scenario 2).   make cluster-stop|cluster-start
# Arret : manager d'abord (fige l'etat desire). Demarrage : workers, puis manager.
# Proxmox : API si PROXMOX_URL et .secrets/proxmox_token, sinon ssh + interface web.
set -uo pipefail
cd "$(dirname "$0")/.."
source scripts/lib/cible.sh
ACTION=${1:?usage : cluster-cycle.sh stop|start}
T0=$SECONDS
chrono() { printf '%4ss' "$((SECONDS - T0))"; }
die() { echo "!! $*" >&2; exit 1; }

API=0
[ "$CIBLE" = proxmox ] && [ -n "${PROXMOX_URL:-}" ] && [ -s .secrets/proxmox_token ] && API=1

pve() {  # pve <GET|POST> <role> <action> : appel de l'API Proxmox pour la VM du role
  local var="VMID_${2^^}" h rc
  local vmid=${!var:?$var requis dans cluster.conf}
  # Jeton dans un fichier d'en-tete (absent de la liste des processus). -k : certificat auto-signe.
  h=$(mktemp); chmod 600 "$h"
  printf 'Authorization: PVEAPIToken=%s\n' "$(tr -d '\r\n' < .secrets/proxmox_token)" > "$h"
  curl -fsS -k -X "$1" -H @"$h" \
    "$PROXMOX_URL/api2/json/nodes/${PROXMOX_NOEUD:?PROXMOX_NOEUD requis}/qemu/$vmid/status/$3"
  rc=$?; rm -f "$h"; return $rc
}
pve_etat() { pve GET "$1" current | sed -n 's/.*"status":"\([a-z]*\)".*/\1/p'; }

arreter() {  # arreter <role> : arret propre, attend l'arret effectif
  local r=$1 ip; ip=$(ip_de "$r")
  echo "$(chrono)  $r : arret demande"
  case "$CIBLE.$API" in
    vagrant.*)  vagrant halt "$(nom_de "$r")" >/dev/null ;;
    proxmox.1)  pve POST "$r" shutdown >/dev/null || die "API : arret de $r refuse"
                until [ "$(pve_etat "$r")" = stopped ]; do sleep 2; done ;;
    proxmox.0)  ssh -t -o LogLevel=ERROR "$SSH_USER@$ip" 'sudo systemctl poweroff' 2>/dev/null
                while joignable "$ip"; do sleep 2; done; sleep 5 ;;
  esac
  echo "$(chrono)  $r : arretee"
}

demarrer() {  # demarrer <role>
  local r=$1
  case "$CIBLE.$API" in
    proxmox.1) pve POST "$r" start >/dev/null || die "API : demarrage de $r refuse"
               echo "$(chrono)  $r : demarrage demande" ;;
  esac
  until joignable "$(ip_de "$r")"; do sleep 3; done
  echo "$(chrono)  $r : joignable ($(ip_de "$r"))"
}

attendre_cluster() {
  echo "$(chrono)  attente : 3 noeuds Ready"
  until [ "$(sur manager "docker node ls --format '{{.Status}}'" 2>/dev/null | tr -d '\r' | grep -cx Ready)" = 3 ]; do sleep 3; done
  echo "$(chrono)  3 noeuds Ready"
  echo "$(chrono)  attente : tous les services n/n (10 min au plus ; le bus est le plus long)"
  local fin=$((SECONDS + 600)) l
  while [ $SECONDS -lt $fin ]; do
    l=$(sur manager "docker stack services nebula --format '{{.Replicas}}'" 2>/dev/null | tr -d '\r')
    [ -n "$l" ] && ! echo "$l" | awk -F'[/ ]' '$1!=$2{bad=1} END{exit !bad}' && break
    sleep 5
  done
  echo "$(chrono)  services :"
  sur manager "docker stack services nebula --format '   {{.Name}} {{.Replicas}}' | sort" 2>/dev/null | tr -d '\r'
}

case "$ACTION" in
  stop)
    if [ "$CIBLE" = proxmox ] && [ $API = 0 ]; then
      echo "   (pas d'API Proxmox configuree : arret par ssh, mot de passe sudo demande)"
    fi
    for r in manager worker1 worker2; do arreter "$r"; done
    echo "== cluster arrete en $((SECONDS - T0)) s" ;;
  start)
    if [ "$CIBLE" = vagrant ]; then
      bash scripts/cluster-start.sh || exit 1
    else
      if [ $API = 0 ]; then
        echo "== Demarrez les VMs dans l'interface Proxmox, dans cet ordre :"
        echo "   worker1, worker2, puis manager. Ce script attend et chronometre."
      fi
      for r in worker1 worker2 manager; do demarrer "$r"; done
    fi
    attendre_cluster
    echo "== cluster reforme et services revenus en $((SECONDS - T0)) s (sans intervention)"
    echo "   Verifier les donnees : make smoke" ;;
  *) die "action inconnue : $ACTION" ;;
esac
