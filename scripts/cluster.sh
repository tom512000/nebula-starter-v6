#!/usr/bin/env bash
# Forme le cluster.   make cluster
# proxmox : VMs deja preparees, verification puis Swarm. vagrant : vagrant up puis Swarm.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib/cible.sh

if [ "$CIBLE" = vagrant ]; then
  vagrant up
else
  bash scripts/verifier-noeuds.sh || { echo "!! verifications en echec : voir ci-dessus" >&2; exit 1; }
fi
bash scripts/cluster-swarm.sh
