#!/usr/bin/env bash
# Deploie (ou met a jour) Nebula. A lancer SUR LE MANAGER, depuis /vagrant :
#   make deploy TAG=v1.0.0          (depuis le poste)
#
# Ne reconstruit JAMAIS : deploie une image deja publiee par le pipeline,
# designee par son tag (vX.Y.Z ou sha-<commit>). Swarm epingle ensuite le
# digest exact dans la definition du service.
set -euo pipefail
cd "$(dirname "$0")/.."
TAG=${1:?usage : deploy.sh <vX.Y.Z | sha-xxxxxxx>}
export REGISTRY=${REGISTRY:-registry.local:5000} TAG
die() { echo "!! $*" >&2; exit 1; }

[[ $TAG =~ ^(v[0-9]+\.[0-9]+\.[0-9]+|sha-[0-9a-f]{7})$ ]] || die "tag invalide : $TAG (latest est interdit)"

echo "== images publiees ?"
for s in comptes publications worker-medias; do
  docker manifest inspect --insecure "$REGISTRY/nebula-$s:$TAG" >/dev/null 2>&1 \
    || die "$REGISTRY/nebula-$s:$TAG introuvable : lancez d'abord le pipeline"
  echo "   nebula-$s:$TAG OK"
done

# Fichier principal + un fichier par service ajoute (swarm/services/*.yml).
FILES=(-c swarm/stack.nebula.yml)
for f in swarm/services/*.yml; do [ -e "$f" ] && FILES+=(-c "$f"); done
echo "== docker stack deploy ${FILES[*]}"

# --with-registry-auth : le manager transmet ses identifiants aux workers,
# sinon ils ne peuvent pas tirer les images.
# --detach=false : la commande attend la convergence (et montre un rollback).
# --prune : un service dont le fichier a disparu est retire (deploiement
# declaratif : le cluster reflete exactement les fichiers).
docker stack deploy "${FILES[@]}" --with-registry-auth --prune --detach=false nebula

echo
bash scripts/etat.sh
