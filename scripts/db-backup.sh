#!/usr/bin/env bash
# Sauvegarde de la base (pg_dump) par un job Swarm ephemere. S'execute sur le manager.
#   make backup      (copie ensuite le dump sur le poste)
set -euo pipefail
cd "$(dirname "$0")/.."
TS=$(date +%Y%m%d-%H%M%S)
F="nebula-$TS.dump"
mkdir -p backups

docker service create --quiet --detach=false \
  --name "nebula-backup-$TS" --mode replicated-job \
  --constraint node.role==manager \
  --network nebula_interne \
  --secret source=nebula_pg_password_v1,target=pg_password \
  --mount "type=bind,src=$PWD/backups,dst=/backups" \
  postgres:18-alpine \
  sh -c "PGPASSWORD=\$(cat /run/secrets/pg_password) pg_dump -h db -U nebula -d nebula -Fc -f /backups/$F" >/dev/null

ETAT=$(docker service ps "nebula-backup-$TS" --format '{{.CurrentState}} {{.Error}}' | head -1)
docker service rm "nebula-backup-$TS" >/dev/null
[ -s "backups/$F" ] || { echo "!! sauvegarde echouee : $ETAT" >&2; exit 1; }
echo "== sauvegarde OK : backups/$F ($(du -h "backups/$F" | cut -f1))"
