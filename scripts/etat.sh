#!/usr/bin/env bash
# "Quels services tournent, sur quelles machines, en combien d'instances,
# dans quelle version ?" -- en une commande.   make etat   (depuis le poste)
# A lancer sur le manager.
set -uo pipefail
STACK=${1:-nebula}

echo "== services de la stack $STACK (instances et version)"
docker stack services "$STACK" --format 'table {{.Name}}\t{{.Mode}}\t{{.Replicas}}\t{{.Image}}' | sort

echo
echo "== taches en cours : quelle instance, sur quelle machine"
docker stack ps "$STACK" --filter desired-state=running \
  --format 'table {{.Name}}\t{{.Node}}\t{{.CurrentState}}\t{{.Image}}' | sort -k1,1

echo
echo "== repartition par machine"
docker stack ps "$STACK" --filter desired-state=running --format '{{.Node}}' | sort | uniq -c

echo
echo "== digest exact deploye (immuable)"
for s in $(docker stack services "$STACK" --format '{{.Name}}' | sort); do
  printf '   %-26s %s\n' "$s" "$(docker service inspect "$s" --format '{{.Spec.TaskTemplate.ContainerSpec.Image}}' | sed 's/.*@sha256:/sha256:/' | cut -c1-19)"
done
