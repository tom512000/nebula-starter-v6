#!/usr/bin/env bash
# Monte le registry sur le manager, en conteneur simple (hors Swarm).   make registry
# Identifiants dans .secrets/, htpasswd bcrypt, verification 401/200, docker login.
# Idempotent.
set -euo pipefail
cd "$(dirname "$0")/.."
USER_R=nebula
REG=manager:5000
mkdir -p .secrets

if [ ! -s .secrets/registry_password ]; then
  openssl rand -hex 16 | tr -d '\r\n' > .secrets/registry_password
  echo "== identifiants du registry generes dans .secrets/registry_password"
fi
PASS=$(cat .secrets/registry_password)

# Ecrit par un conteneur (pas de sudo) ; mot de passe par l'entree standard.
printf '%s' "$PASS" | docker run -i --rm -v /etc/nebula-registry:/out --entrypoint sh httpd:2.4-alpine \
  -c "htpasswd -iBn '$USER_R' | sed '/^\$/d' > /out/htpasswd && chmod 644 /out/htpasswd"

docker compose -f registry/compose.yaml up -d --quiet-pull
for _ in $(seq 1 30); do curl -fs -o /dev/null -u "$USER_R:$PASS" "http://$REG/v2/" && break; sleep 1; done
printf '== sans identifiants : HTTP %s (401 attendu)\n' "$(curl -s -o /dev/null -w '%{http_code}' "http://$REG/v2/")"
printf '== avec identifiants : HTTP %s\n' "$(curl -s -o /dev/null -w '%{http_code}' -u "$USER_R:$PASS" "http://$REG/v2/")"
printf '== catalogue         : %s\n' "$(curl -s -u "$USER_R:$PASS" "http://$REG/v2/_catalog")"

echo "== login du manager sur $REG"
docker login "$REG" -u "$USER_R" --password-stdin < .secrets/registry_password
