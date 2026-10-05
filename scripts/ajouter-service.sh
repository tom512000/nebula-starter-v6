#!/usr/bin/env bash
# Ajoute un 8e service a Nebula sans toucher aux sept autres (scenario 10).
#   make service NOM=notifications IMAGE=traefik/whoami:v1.10 PORT=80
#   puis : make deploy TAG=<version en cours>
#
# Genere swarm/services/<nom>.yml depuis swarm/modele-service.yml.tpl.
# Pour une image Nebula construite par le pipeline :
#   IMAGE='${REGISTRY}/nebula-<nom>:${TAG}'   (guillemets simples)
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
echo "== $F cree. Deployer : make deploy TAG=<version en cours>"
echo "   puis : curl --resolve nebula.local:80:192.168.56.120 http://nebula.local/svc/$NOM/"
