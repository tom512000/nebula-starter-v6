#!/usr/bin/env bash
# Ajoute un 8e service sans toucher aux autres (scenario 10).
#   make service NOM=notifications IMAGE=traefik/whoami:v1.10 PORT=80
#   puis make deploy TAG=<version en cours>
# Image Nebula : IMAGE='${REGISTRY}/nebula-<nom>:${TAG}' (guillemets simples).
set -euo pipefail
cd "$(dirname "$0")/.."
NOM=${1:?usage : ajouter-service.sh <nom> <image> <port>}
IMAGE=${2:?image attendue}
PORT=${3:?port du conteneur attendu}
[[ $NOM =~ ^[a-z][a-z0-9-]*$ ]] || { echo "nom invalide : minuscules, chiffres, tirets" >&2; exit 1; }
[[ $IMAGE == *:latest || $IMAGE != *:* ]] && { echo "tag explicite obligatoire (jamais latest)" >&2; exit 1; }
F="swarm/services/$NOM.yml"
[ -e "$F" ] && { echo "$F existe deja" >&2; exit 1; }
sed -e "s|__NOM__|$NOM|g" -e "s|__IMAGE__|$IMAGE|g" -e "s|__PORT__|$PORT|g" swarm/modele-service.yml.tpl > "$F"
# Commite (ce fichier seul) : make deploy envoie au manager ce qui est commite.
git add "$F" && git commit -q -m "Ajout du service $NOM ($IMAGE)" -- "$F"
echo "== $F cree et commite ($(git log -1 --format=%h)). Deployer : make deploy TAG=<version en cours>"
source scripts/lib/cible.sh
echo "   puis : curl --resolve nebula.local:80:$MANAGER_IP http://nebula.local/svc/$NOM/"
