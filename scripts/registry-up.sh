#!/usr/bin/env bash
# Monte le registry Nebula SUR LE MANAGER, en conteneur simple (hors Swarm).
#   make registry        (depuis le poste)
#
# Etapes de l'aide-memoire "Le registry et la chaine d'images", etape 1 :
#   1. identifiants generes une fois dans .secrets/ (hors Git) ;
#   2. htpasswd bcrypt copie en local sur le manager (/etc/nebula-registry) ;
#   3. conteneur demarre par compose (restart: always) ;
#   4. verification : 401 sans identifiants, 200 avec ;
#   5. docker login manager:5000 (le manager pousse, et transmet ses
#      identifiants aux workers au deploiement : --with-registry-auth).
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

# htpasswd en bcrypt (-B) : le registry refuse les autres algorithmes.
sudo mkdir -p /etc/nebula-registry
docker run --rm --entrypoint htpasswd httpd:2.4-alpine -Bbn "$USER_R" "$PASS" \
  | sed '/^$/d' | sudo tee /etc/nebula-registry/htpasswd >/dev/null
sudo chmod 644 /etc/nebula-registry/htpasswd

docker compose -f registry/compose.yaml up -d --quiet-pull
for _ in $(seq 1 30); do curl -fs -o /dev/null -u "$USER_R:$PASS" "http://$REG/v2/" && break; sleep 1; done
printf '== sans identifiants : HTTP %s (401 attendu)\n' "$(curl -s -o /dev/null -w '%{http_code}' "http://$REG/v2/")"
printf '== avec identifiants : HTTP %s\n' "$(curl -s -o /dev/null -w '%{http_code}' -u "$USER_R:$PASS" "http://$REG/v2/")"
printf '== catalogue         : %s\n' "$(curl -s -u "$USER_R:$PASS" "http://$REG/v2/_catalog")"

echo "== login du manager sur $REG"
docker login "$REG" -u "$USER_R" --password-stdin < .secrets/registry_password
