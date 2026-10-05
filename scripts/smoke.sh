#!/usr/bin/env bash
# Verifie la chaine complete, depuis le poste :
#   comptes -> publications -> bus -> worker-medias, plus cache et repartition.
#   make smoke                 (NODE_IP=192.168.56.121 make smoke : un autre noeud)
#
# --resolve evite d'avoir a editer le fichier hosts de Windows (droits admin) :
# curl envoie bien "Host: nebula.local" a l'IP du noeud choisi.
set -euo pipefail
H=${1:-nebula.local}
IP=${NODE_IP:-192.168.56.120}
B="http://$H"
C=(curl -fsS --max-time 5 --resolve "$H:80:$IP")
ok=0
t() { printf '  %-52s' "$1"; shift; if "$@" >/dev/null 2>&1; then echo OK; else echo ECHEC; ok=1; fi; }
host() { { "${C[@]}" "$1"; echo; } | sed -n 's/.*"host":"\([^"]*\)".*/\1/p'; }

echo "== chaine applicative sur $B (via le noeud $IP)"
t "le point d'entree repond (/api/health)"   "${C[@]}" "$B/api/health"
PSEUDO="smoke-$RANDOM$RANDOM"
ID=$("${C[@]}" -X POST "$B/api/comptes" -H 'content-type: application/json' -d "{\"pseudo\":\"$PSEUDO\"}" | sed -n 's/.*"id":\([0-9]*\).*/\1/p')
t "creation d'un compte ($PSEUDO -> id ${ID:-?})" test -n "$ID"
t "lecture du compte /api/comptes/$ID"        "${C[@]}" "$B/api/comptes/$ID"
PUB=$("${C[@]}" -X POST "$B/api/publications" -H 'content-type: application/json' -d "{\"auteur_id\":$ID,\"titre\":\"smoke\"}" | sed -n 's/.*"id":\([0-9]*\).*/\1/p')
t "publication (verifie l'auteur aupres de comptes)" test -n "$PUB"
refuse() { [ "$(curl -s -o /dev/null -w '%{http_code}' --resolve "$H:80:$IP" -X POST "$B/api/publications" \
            -H 'content-type: application/json' -d '{"auteur_id":999999,"titre":"x"}')" = 400 ]; }
t "auteur inconnu refuse (400)"               refuse
t "lecture du fil"                            "${C[@]}" "$B/api/fil"
ferme() { ! timeout 2 bash -c "</dev/tcp/$IP/$1" 2>/dev/null; }
internes_fermes() { ferme 5432 && ferme 5672 && ferme 6379 && ferme 15672; }
t "db, bus et cache NON joignables de l'exterieur" internes_fermes

echo
echo "== cache (une ecriture invalide le cache : lecture 1 = db, lecture 2 = cache)"
"${C[@]}" -X POST "$B/api/publications" -H 'content-type: application/json' -d "{\"auteur_id\":$ID,\"titre\":\"cache\"}" >/dev/null
for i in 1 2; do printf '  lecture %s : ' "$i"; { "${C[@]}" "$B/api/fil"; echo; } | sed -n 's/.*"source":"\([^"]*\)".*/\1/p'; done

echo
echo "== repartition (10 appels par service, le hostname doit varier)"
for s in comptes publications worker-medias; do
  echo "  $s :"
  for _ in $(seq 1 10); do host "$B/svc/$s/health"; done | sort | uniq -c | sed 's/^/   /'
done

echo
echo "== asynchrone : publication $PUB traitee par le worker ?"
echo "   make logs S=worker-medias   (ligne publication-$PUB.json ecrit)"
exit $ok
