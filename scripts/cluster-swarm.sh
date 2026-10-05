#!/usr/bin/env bash
# Forme le Swarm Nebula : init du manager, adhesion des workers, labels.
# A lancer depuis le POSTE, a la racine du depot, apres "vagrant up".
#   bash scripts/cluster-swarm.sh
# Idempotent : relance sans effet sur un cluster deja forme.
#
# Topologie : 1 manager + 2 workers (justification : README, "Topologie").
# Labels :
#   nebula-worker1  db=true    -> porte la base (volume local)
#   nebula-worker2  bus=true   -> porte le bus  (volume local)
set -euo pipefail
cd "$(dirname "$0")/.."

MANAGER=nebula-manager
WORKERS=(nebula-worker1 nebula-worker2)

# vagrant ssh renvoie des CRLF sous Windows : sans le tr, le jeton d'adhesion
# porte un \r et le join echoue.
run() { vagrant ssh "$1" -c "$2" 2>/dev/null | tr -d '\r'; }
etat() { run "$1" "docker info --format '{{.Swarm.LocalNodeState}}'"; }

MANAGER_IP=$(run "$MANAGER" "cat /etc/nebula-node-ip")
echo "== manager $MANAGER ($MANAGER_IP)"

# grep -x : "active" sans -x reconnait aussi "inactive".
if ! etat "$MANAGER" | grep -qx active; then
  run "$MANAGER" "docker swarm init --advertise-addr $MANAGER_IP"
fi

TOKEN=$(run "$MANAGER" "docker swarm join-token -q worker")
for w in "${WORKERS[@]}"; do
  echo "== $w : ports du manager"
  run "$w" "for p in 2377 7946; do nc -z -w3 $MANAGER_IP \$p && echo \"   \$p/tcp OK\" || echo \"   !! \$p/tcp injoignable\"; done"
  if ! etat "$w" | grep -qx active; then
    # --advertise-addr : chaque VM a aussi une carte NAT en 10.0.2.15,
    # identique partout. Sans ce drapeau, l'overlay (4789/udp) ne passe pas.
    run "$w" "docker swarm join --advertise-addr \$(cat /etc/nebula-node-ip) --token $TOKEN $MANAGER_IP:2377"
  fi
done

run "$MANAGER" "docker node update --label-add db=true  nebula-worker1 >/dev/null"
run "$MANAGER" "docker node update --label-add bus=true nebula-worker2 >/dev/null"

echo
run "$MANAGER" "docker node ls"
echo
run "$MANAGER" "docker node ls -q | xargs docker node inspect --format '{{.Description.Hostname}}  addr={{.Status.Addr}}  role={{.Spec.Role}}  labels={{json .Spec.Labels}}'"
