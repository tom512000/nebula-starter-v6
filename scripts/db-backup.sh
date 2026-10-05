#!/usr/bin/env bash
# Sauvegarde de la base. A lancer SUR LE MANAGER :   make backup   (depuis le poste)
#
# Un job Swarm ephemere (replicated-job) sur le manager se connecte a "db" par
# le reseau interne et ecrit un pg_dump (format custom) dans /vagrant/backups,
# c'est-a-dire DIRECTEMENT sur le poste, hors du cluster : une sauvegarde
# stockee sur le meme disque que la base ne protege de rien.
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
