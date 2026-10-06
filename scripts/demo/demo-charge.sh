#!/usr/bin/env bash
# Demo 3 : Swarm MULTIPLIE un service et REPARTIT le travail.
#                                                    make demo-charge  (~6 min)
#
#   Etape 1  comptes passe de 3 a 6 copies : Swarm les place sur les machines
#            autorisees, et les requetes se repartissent sur les 6.
#   Etape 2  20 publications d'un coup : le worker les traite en arriere-plan.
#            Avec 2 copies, puis avec 4 : on mesure le temps pour vider la file.
#
# Tout revient a l'etat initial a la fin (3 comptes, 2 workers).
source "$(dirname "$0")/commun.sh"

par_machine() { m "docker service ps nebula_$1 --filter desired-state=running --format '{{.Node}}'" | sort | uniq -c | awk '{printf "%s x%s  ", $2, $1}'; }
mise_a_l_echelle() { m "docker service scale --detach=false nebula_$1=$2 >/dev/null 2>&1; docker service ls --filter name=nebula_$1 --format '{{.Replicas}}'"; }

# hotes <route> <nb> : sur nb requetes, combien de fois chaque copie a repondu
hotes() { local i; for i in $(seq 1 "$2"); do sonde "$1"; done | tee -a "$JOURNAL" | awk '$1==200{print $3}' | sort | uniq -c | awk '{printf "%s x%s  ", $2, $1}'; }

# traites : "hote nombre" pour chaque copie du worker (compteur depuis son demarrage)
traites() {
  local i
  for i in $(seq 1 24); do "${CURL[@]}" "$B/svc/worker-medias/health"; echo; done \
    | sed -n 's/.*"host":"\([^"]*\)".*"traites":\([0-9]*\).*/\1 \2/p' \
    | awk '{if ($2 > max[$1]) max[$1] = $2} END {for (h in max) print h, max[h]}' | sort
}

# vider_la_file <nb> : publie nb messages, mesure le temps de traitement complet
vider_la_file() {
  local nb=$1 avant apres fait i
  avant=$(traites)
  T0=$SECONDS
  for i in $(seq 1 "$nb"); do
    "${CURL[@]}" -o /dev/null -w '%{http_code} POST\n' -X POST "$B/api/publications" -H 'content-type: application/json' \
      -d "{\"auteur_id\":1,\"titre\":\"demo-charge $i\"}" >> "$JOURNAL"
  done
  dire "$nb publications envoyees en $((SECONDS - T0)) s (reponse 201 immediate : le travail part dans la file)"
  while :; do
    sleep 2
    apres=$(traites)
    fait=$(join -a2 -e 0 -o 2.1,2.2,1.2 <(printf '%s\n' "$avant") <(printf '%s\n' "$apres") | awk '{s += $2 - $3} END {print s+0}')
    printf '  %s  traitees : %2s / %s\n' "$(chrono)" "$fait" "$nb"
    [ "$fait" -ge "$nb" ] && break
    [ $((SECONDS - T0)) -gt 180 ] && { dire "!! file non videe en 3 min"; break; }
  done
  DUREE=$((SECONDS - T0))
  dire "=> file videe en $DUREE s. Travail par copie du worker :"
  join -a2 -e 0 -o 2.1,2.2,1.2 <(printf '%s\n' "$avant") <(printf '%s\n' "$apres") \
    | awk '{printf "      %s : %s publications\n", $1, $2 - $3}'
}

titre "Demo 3 - montee en charge"
dire "Les services sans etat se multiplient sans rien perdre : rien n'est garde en memoire."
dire "Contrainte de placement : jamais sur la machine de la base (node.labels.db != true)."
pause

if jouer 1; then
  etape "Etape 1 : comptes de 3 a 6 copies"
  dire "Avant : $(par_machine comptes)"
  dire "30 requetes -> $(hotes /svc/comptes/health 30)"
  T0=$SECONDS
  dire "docker service scale nebula_comptes=6 ... $(mise_a_l_echelle comptes 6) en $((SECONDS - T0)) s"
  dire "Apres : $(par_machine comptes)"
  dire "30 requetes -> $(hotes /svc/comptes/health 30)"
  dire "=> 6 copies repondent, a tour de role. Retour a 3 : $(mise_a_l_echelle comptes 3)"
  pause
fi

if jouer 2; then
  etape "Etape 2 : traitement asynchrone, avec 2 copies du worker"
  dire "Copies : $(par_machine worker-medias)"
  vider_la_file 20; D2=$DUREE
  pause

  etape "Etape 2 bis : la meme chose avec 4 copies du worker"
  T0=$SECONDS
  dire "docker service scale nebula_worker-medias=4 ... $(mise_a_l_echelle worker-medias 4) en $((SECONDS - T0)) s"
  dire "Copies : $(par_machine worker-medias)"
  vider_la_file 20; D4=$DUREE
  dire "Comparaison : 2 copies = $D2 s, 4 copies = $D4 s pour 20 publications."
  dire "Chaque copie prend un message a la fois (prefetch 1) : plus de copies, file videe plus vite."
  dire "Retour a 2 copies : $(mise_a_l_echelle worker-medias 2)"
fi

etape "Bilan"
bilan_journal
dire "Journal detaille : $JOURNAL"
