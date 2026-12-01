#!/usr/bin/env bash
# Preuves non destructives (S1, S4, S5, S6, registry) -> docs/preuves/<cible>/.
#   make preuves      (S6 passe comptes a 6 puis revient a 3)
set -uo pipefail
cd "$(dirname "$0")/.."
source scripts/lib/cible.sh
D=docs/preuves/$CIBLE
mkdir -p "$D"
H=nebula.local
m() { sur manager "$1" 2>&1 | tr -d '\r'; }
entete() { echo "### $1  ($(date '+%Y-%m-%d %H:%M:%S'), cible $CIBLE)"; }

echo "== S1 -> $D/s1-cluster.txt"
{
  entete "S1 - les trois machines forment un seul cluster"
  echo '$ docker node ls'; m "docker node ls"
  echo; echo '$ docker info (manager) : qui dirige'
  m "docker info --format 'Swarm={{.Swarm.LocalNodeState}}  managers={{.Swarm.Managers}}  noeuds={{.Swarm.Nodes}}  engine={{.ServerVersion}}'"
  echo; m "docker node ls -q | xargs docker node inspect --format '{{.Description.Hostname}}  addr={{.Status.Addr}}  role={{.Spec.Role}}  leader={{if .ManagerStatus}}{{.ManagerStatus.Leader}}{{end}}  labels={{json .Spec.Labels}}'"
} > "$D/s1-cluster.txt"

echo "== S4 -> $D/s4-exposition.txt"
{
  entete "S4 - controle de l'exposition"
  echo "== depuis le poste : ports testes sur chaque noeud (ouvert = repond)"
  for r in "${ROLES[@]}"; do
    ip=$(ip_de "$r"); l="$ip :"
    for p in 80 5000 5432 5672 6379 15672 3000 8080 8088 9000 9001 2375; do
      joignable "$ip" "$p" && l="$l $p=OUVERT" || l="$l $p=ferme"
    done
    echo "$l"
  done
  echo; echo "== le registry (manager:5000) n'est ouvert qu'aux noeuds du cluster"
  for r in worker1 worker2; do
    echo "   depuis $(nom_de $r) : HTTP $(sur $r "curl -s -o /dev/null -w '%{http_code}' --max-time 5 http://manager:5000/v2/" 2>/dev/null | tr -d '\r')"
  done
  m "sudo -n iptables -nL DOCKER-USER 2>/dev/null || systemctl is-active nebula-registry-pare-feu" | sed 's/^/   /'
  echo; echo "== ports publies par Swarm (tous services, toutes stacks)"
  m "docker service ls --format '{{.Name}} {{.Ports}}' | awk 'NF>1'"
  echo; echo "== reseaux de la base, du bus et du cache"
  m 'for s in db bus cache; do printf "nebula_%s : " $s; for n in $(docker service inspect nebula_$s --format "{{range .Spec.TaskTemplate.Networks}}{{.Target}} {{end}}"); do docker network inspect $n --format "{{.Name}}(internal={{.Internal}}) " | tr -d "\n"; done; echo; done'
} > "$D/s4-exposition.txt"

echo "== S5 -> $D/s5-placement.txt"
{
  entete "S5 - placement coherent"
  echo '$ grep -n "constraints" swarm/stack.nebula.yml'; grep -n "constraints" swarm/stack.nebula.yml
  echo; echo '== labels des noeuds'
  m "docker node ls -q | xargs docker node inspect --format '{{.Description.Hostname}}  {{json .Spec.Labels}}'"
  echo; m "bash scripts/etat.sh"
} > "$D/s5-placement.txt"

echo "== S6 -> $D/s6-montee-en-charge.txt (comptes 3 -> 6 -> 3)"
{
  entete "S6 - montee en charge d'un service sans etat"
  echo '$ docker service scale nebula_comptes=6'
  m "docker service scale --detach=false nebula_comptes=6 >/dev/null; docker service ps nebula_comptes --filter desired-state=running --format '{{.Name}} {{.Node}} {{.CurrentState}}' | sort"
  echo; echo "== 30 appels /svc/comptes/health depuis le poste : instances (hostname) qui ont repondu"
  for _ in $(seq 1 30); do
    curl -s --max-time 3 --resolve "$H:80:$MANAGER_IP" "http://$H/svc/comptes/health" | sed -n 's/.*"host":"\([^"]*\)".*/\1/p'
  done | sort | uniq -c
  echo; echo '$ docker service scale nebula_comptes=3   (retour a l etat desire du fichier)'
  m "docker service scale --detach=false nebula_comptes=3 >/dev/null; docker service ls --filter name=nebula_comptes --format '{{.Name}} {{.Replicas}}'"
} > "$D/s6-montee-en-charge.txt"

echo "== registry -> $D/registry-trois-machines.txt"
{ entete "Registry : les trois machines tirent depuis manager:5000"; bash scripts/registry-preuve.sh; } > "$D/registry-trois-machines.txt" 2>&1

echo
echo "Preuves ecrites dans $D/ :"; ls -1 "$D" | sed 's/^/   /'
