#!/usr/bin/env bash
# Verifications avant le cluster (annexe D, section 6).   make verifier
# A rejouer apres extinction et rallumage : les adresses doivent etre identiques.
set -uo pipefail
cd "$(dirname "$0")/.."
source scripts/lib/cible.sh
ko=0
# 2377/7946 n'ouvrent qu'apres "docker swarm init" : testes seulement ensuite.
SWARM=$(sur manager "docker info --format '{{.Swarm.LocalNodeState}}'" 2>/dev/null | tr -d '\r')

for r in "${ROLES[@]}"; do
  ip=$(ip_de "$r"); nom=$(nom_de "$r")
  echo "== $r ($ip)"
  if ! joignable "$ip"; then echo "   !! ssh injoignable"; ko=1; continue; fi
  autres=""; for o in "${ROLES[@]}"; do [ "$o" = "$r" ] || autres="$autres $(nom_de "$o")"; done
  sortie=$(sur "$r" "
    t() { l=\$1; shift; if \"\$@\" >/dev/null 2>&1; then echo \"OK    \$l\"; else echo \"ECHEC \$l\"; fi; }
    t 'nom de la machine = $nom'            test \"\$(hostname)\" = '$nom'
    t 'adresse fixe $ip presente'           sh -c \"ip -br addr | grep -qw '$ip'\"
    t 'adresse annoncee au Swarm = $ip'     test \"\$(cat /etc/nebula-node-ip 2>/dev/null)\" = '$ip'
    t 'docker repond sans sudo'             docker info
    t 'journaux plafonnes (log-driver local)' test \"\$(docker info --format '{{.LoggingDriver}}')\" = local
    t 'registry manager:5000 declare'       sh -c \"docker info --format '{{json .RegistryConfig.IndexConfigs}}' | grep -q manager:5000\"
    t 'memoire d echange active'            sh -c 'swapon --show --noheadings | grep -q .'
    if [ '$CIBLE' = proxmox ]; then t 'agent QEMU actif' systemctl is-active --quiet qemu-guest-agent; fi
    for o in $autres; do t \"\$o joignable par son nom (ping)\" ping -c2 -W2 \$o; done
    if [ '$r' != manager ] && [ '$SWARM' = active ]; then
      for p in 2377 7946; do t \"manager:\$p/tcp ouvert\" nc -z -w3 '$MANAGER_IP' \$p; done
    fi
  " 2>&1 | tr -d '\r')
  echo "$sortie" | sed 's/^/   /'
  echo "$sortie" | grep -q '^ECHEC' && ko=1
done

echo
[ "$SWARM" = active ] || echo "Note : Swarm pas encore forme, ports 2377/7946 testes apres make cluster."
echo "4789/udp (overlay) ne se teste pas par nc : il est prouve par les services qui se voient."
exit $ko
