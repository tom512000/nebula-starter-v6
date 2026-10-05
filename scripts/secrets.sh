#!/usr/bin/env bash
# Cree les secrets Swarm de Nebula. A lancer SUR LE MANAGER, depuis /vagrant :
#   make secrets            (depuis le poste)
#
# Les valeurs sont generees une fois dans .secrets/ (hors Git, .gitignore),
# puis copiees dans le Raft du Swarm, chiffre. Aucune valeur n'est affichee.
# Idempotent : un secret deja present n'est pas recree (un secret Swarm est
# immuable ; la rotation passe par un nouveau nom _v2, voir PROCEDURES.md).
set -euo pipefail
cd "$(dirname "$0")/.."
D=.secrets
V=v1
mkdir -p "$D"

genere() {  # genere <fichier> : 24 caracteres alphanumeriques (surs dans une URL)
  [ -s "$D/$1" ] || { openssl rand -base64 48 | tr -dc 'A-Za-z0-9' | head -c 24 > "$D/$1"; echo "   genere   $D/$1"; }
}
cree() {    # cree <nom swarm> <fichier>
  if docker secret inspect "$1" >/dev/null 2>&1; then echo "   present  $1"
  else docker secret create "$1" "$2" >/dev/null && echo "   cree     $1"; fi
}

echo "== valeurs (.secrets/, hors Git)"
for s in pg_password bus_password cache_password portainer_password edge_admin_password; do genere "$s"; done

# Traefik attend un fichier htpasswd (bcrypt) pour l'authentification du
# tableau de bord : on le derive du mot de passe, sans l'afficher.
if [ ! -s "$D/edge_admin_users" ]; then
  docker run --rm --entrypoint htpasswd httpd:2.4-alpine -Bbn admin "$(cat "$D/edge_admin_password")" \
    | tr -d '\r' | sed '/^$/d' > "$D/edge_admin_users"
  echo "   genere   $D/edge_admin_users (htpasswd bcrypt)"
fi

echo "== secrets Swarm"
cree "nebula_pg_password_$V"        "$D/pg_password"
cree "nebula_bus_password_$V"       "$D/bus_password"
cree "nebula_cache_password_$V"     "$D/cache_password"
cree "nebula_portainer_password_$V" "$D/portainer_password"
cree "nebula_edge_admin_users_$V"   "$D/edge_admin_users"

echo
docker secret ls --format 'table {{.Name}}\t{{.CreatedAt}}'
