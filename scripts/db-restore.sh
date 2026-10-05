#!/usr/bin/env bash
# Restauration de la base. A lancer SUR LE MANAGER :
#   make restore F=nebula-AAAAMMJJ-HHMMSS.dump     (depuis le poste)
# Remplace le contenu de la base par celui de la sauvegarde (--clean).
set -euo pipefail
cd "$(dirname "$0")/.."
F=${1:?usage : db-restore.sh <fichier dans backups/>}
F=$(basename "$F")
[ -s "backups/$F" ] || { echo "!! backups/$F introuvable" >&2; exit 1; }
TS=$(date +%Y%m%d-%H%M%S)

docker service create --quiet --detach=false \
  --name "nebula-restore-$TS" --mode replicated-job \
  --constraint node.role==manager \
  --network nebula_interne \
  --secret source=nebula_pg_password_v1,target=pg_password \
  --mount "type=bind,src=$PWD/backups,dst=/backups,readonly" \
  postgres:18-alpine \
  sh -c "PGPASSWORD=\$(cat /run/secrets/pg_password) pg_restore -h db -U nebula -d nebula --clean --if-exists --no-owner /backups/$F" >/dev/null

ETAT=$(docker service ps "nebula-restore-$TS" --format '{{.CurrentState}} {{.Error}}' | head -1)
docker service rm "nebula-restore-$TS" >/dev/null
case "$ETAT" in Complete*) echo "== restauration OK depuis backups/$F" ;;
  *) echo "!! restauration echouee : $ETAT" >&2; exit 1 ;; esac
