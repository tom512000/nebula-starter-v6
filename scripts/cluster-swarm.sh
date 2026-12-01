#!/usr/bin/env bash
# Forme le Swarm : init du manager, adhesion des workers, labels (cluster.conf).
# Lance par make cluster. Idempotent.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib/cible.sh

# tr : vagrant ssh renvoie des CRLF qui casseraient le jeton d'adhesion.
run() { sur "$1" "$2" 2>/dev/null | tr -d '\r'; }
etat() { run "$1" "docker info --format '{{.Swarm.LocalNodeState}}'"; }

MANAGER_ADDR=$(run manager "cat /etc/nebula-node-ip")
[ "$MANAGER_ADDR" = "$MANAGER_IP" ] || { echo "!! le manager annonce '$MANAGER_ADDR', cluster.conf dit $MANAGER_IP" >&2; exit 1; }
echo "== manager $MANAGER_NOM ($MANAGER_ADDR)"

# grep -x : "active" sans -x reconnait aussi "inactive".
if ! etat manager | grep -qx active; then
  # --advertise-addr : adresse joignable par les autres noeuds (pas la carte NAT).
  run manager "docker swarm init --advertise-addr $MANAGER_ADDR"
fi

TOKEN=$(run manager "docker swarm join-token -q worker")
for w in worker1 worker2; do
  echo "== $(nom_de $w) : ports du manager"
  run "$w" "for p in 2377 7946; do nc -z -w3 $MANAGER_ADDR \$p && echo \"   \$p/tcp OK\" || echo \"   !! \$p/tcp injoignable\"; done"
  if ! etat "$w" | grep -qx active; then
    run "$w" "docker swarm join --advertise-addr \$(cat /etc/nebula-node-ip) --token $TOKEN $MANAGER_ADDR:2377"
  fi
done

# Labels : poses s'ils sont dans cluster.conf, retires sinon.
for w in worker1 worker2; do
  var="LABELS_${w^^}"; voulus=" ${!var:-} "
  for l in db bus; do
    if [[ $voulus == *" $l=true "* ]]; then
      run manager "docker node update --label-add $l=true $(nom_de $w) >/dev/null"
    else
      run manager "docker node update --label-rm $l $(nom_de $w) >/dev/null 2>&1 || true"
    fi
  done
done

echo
run manager "docker node ls"
echo
run manager "docker node ls -q | xargs docker node inspect --format '{{.Description.Hostname}}  addr={{.Status.Addr}}  role={{.Spec.Role}}  labels={{json .Spec.Labels}}'"
