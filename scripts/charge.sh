#!/usr/bin/env bash
# Charge continue pendant une operation (mise a jour, scale, panne), depuis le
# poste. Chaque cycle : 1 lecture du fil, 1 lecture de compte, 1 /api/health
# (qui donne la VERSION servie), 1 publication (ecriture). Bilan a la fin.
#   bash scripts/charge.sh 120 &      # 120 s, puis lancer l'operation
#   make charge D=120
set -uo pipefail
D=${1:-60}
IP=${NODE_IP:-192.168.56.120}
H=nebula.local
OUT=${OUT:-logs/charge-$(date +%H%M%S).log}
mkdir -p "$(dirname "$OUT")"
c() { curl -s -o /dev/null -w '%{http_code}' --max-time 5 --resolve "$H:80:$IP" "$@"; }
: > "$OUT"
fin=$((SECONDS + D))
while [ $SECONDS -lt $fin ]; do
  t=$(date +%T)
  echo "$t GET  /api/fil          $(c "http://$H/api/fil")" >> "$OUT"
  echo "$t GET  /api/comptes/1    $(c "http://$H/api/comptes/1")" >> "$OUT"
  v=$(curl -s --max-time 5 --resolve "$H:80:$IP" "http://$H/api/health" | sed -n 's/.*"version":"\([^"]*\)".*/\1/p')
  echo "$t GET  /api/health       ${v:+200} version=${v:-ECHEC}" >> "$OUT"
  echo "$t POST /api/publications $(c -X POST "http://$H/api/publications" -H 'content-type: application/json' -d '{"auteur_id":1,"titre":"charge"}')" >> "$OUT"
done
echo "== bilan de charge ($D s via $IP) : $(wc -l < "$OUT") requetes"
echo "   codes HTTP :"; awk '$2!="GET"||$3!="/api/health"{print $4}' "$OUT" | sort | uniq -c | sed 's/^/     /'
echo "   versions servies (/api/health), dans l'ordre :"
awk '/health/{print $5}' "$OUT" | uniq -c | sed 's/^/     /'
echo "   echecs : $(grep -cvE ' (200|201) *$| 200 version=v' "$OUT")   (detail : $OUT)"
