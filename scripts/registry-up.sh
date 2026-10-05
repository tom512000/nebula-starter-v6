#!/usr/bin/env bash
# Demarre le registry Nebula sur le POSTE (hors cluster) et y connecte :
#   - le poste (qui construit et pousse : localhost:5000)
#   - le manager (qui deploie et transmet les identifiants aux workers)
# Idempotent. Les identifiants sont generes une fois dans .secrets/ (hors Git).
#   bash scripts/registry-up.sh
set -euo pipefail
cd "$(dirname "$0")/.."
export MSYS_NO_PATHCONV=1
USER_R=nebula
mkdir -p .secrets

if [ ! -s .secrets/registry_password ]; then
  # tr -d '\r\n' : sous Git Bash, openssl termine par CRLF. Un \r garde dans
  # le fichier fait echouer docker login (qui le retire) alors que curl passe.
  openssl rand -hex 16 | tr -d '\r\n' > .secrets/registry_password
  echo "== identifiants du registry generes dans .secrets/registry_password"
fi
# htpasswd en bcrypt (-B) : le registry refuse les autres algorithmes.
docker run --rm --entrypoint htpasswd httpd:2.4-alpine -Bbn "$USER_R" "$(cat .secrets/registry_password)" \
  | tr -d '\r' > .secrets/registry-htpasswd

docker compose -f registry/compose.yaml up -d
for _ in $(seq 1 20); do curl -fs -o /dev/null -u "$USER_R:$(cat .secrets/registry_password)" http://localhost:5000/v2/ && break; sleep 1; done
printf '== sans identifiants   : HTTP %s (401 attendu)\n' "$(curl -s -o /dev/null -w '%{http_code}' http://localhost:5000/v2/)"
printf '== avec identifiants   : HTTP %s\n' "$(curl -s -o /dev/null -w '%{http_code}' -u "$USER_R:$(cat .secrets/registry_password)" http://localhost:5000/v2/)"

echo "== login du poste (push)"
docker login localhost:5000 -u "$USER_R" --password-stdin < .secrets/registry_password
echo "== login du manager (deploiement)"
# Le mot de passe est lu SUR le manager depuis /vagrant/.secrets : il ne
# transite pas sur la ligne de commande.
vagrant ssh nebula-manager -c "docker login registry.local:5000 -u $USER_R --password-stdin < /vagrant/.secrets/registry_password" 2>/dev/null | tr -d '\r'
