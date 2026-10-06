#!/usr/bin/env bash
# Preuve que LES TROIS machines tirent bien depuis le registry (aide-memoire,
# etape 3) : sur chaque VM, resolution de "manager", registry joignable et
# protege, et image presente avec le MEME identifiant partout.
#   make registry-preuve [TAG=v1.4.0]          (depuis le poste)
set -uo pipefail
cd "$(dirname "$0")/.."
TAG=${1:-$(vagrant ssh nebula-manager -c "docker service inspect nebula_comptes --format '{{index .Spec.Labels \"com.docker.stack.image\"}}'" 2>/dev/null | tr -d '\r' | sed 's/.*://')}
for h in nebula-manager nebula-worker1 nebula-worker2; do
  echo "== $h"
  vagrant ssh "$h" -c "
    printf '   manager se resout en  : %s\n' \"\$(getent hosts manager | awk '{print \$1}')\"
    printf '   registry manager:5000 : HTTP %s (401 = joignable et protege)\n' \"\$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 http://manager:5000/v2/)\"
    printf '   insecure-registries   : %s\n' \"\$(docker info --format '{{range .RegistryConfig.IndexConfigs}}{{if not .Secure}}{{.Name}} {{end}}{{end}}')\"
    docker image ls --format '{{.Repository}}:{{.Tag}}  id={{.ID}}' | grep -E '^manager:5000/nebula-.*:$TAG' | sort | sed 's/^/   /' || echo '   (aucune image nebula-*:$TAG)'
  " 2>/dev/null | tr -d '\r'
done
echo
echo "Lecture : les trois VMs doivent montrer les memes id pour chaque image."
