# Outils communs aux demos (a sourcer). Requetes depuis le poste, etat lu sur le manager.
# Reglages : NODE_IP (defaut : manager), PAUSE (defaut 4 s), ETAPES (ex. "1 3").

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
source scripts/lib/cible.sh
NODE_IP=${NODE_IP:-$MANAGER_IP}
PAUSE=${PAUSE:-4}
B=http://nebula.local
CURL=(curl -s --max-time 3 --resolve "nebula.local:80:$NODE_IP")
REG=manager:5000

# --- affichage ---------------------------------------------------------------
titre() { printf '\n==================================================================\n %s\n==================================================================\n' "$*"; }
etape() { printf '\n--- %s\n' "$*"; }
dire()  { printf '    %s\n' "$*"; }
pause() { [ "$PAUSE" -gt 0 ] && sleep "$PAUSE"; return 0; }
jouer() { [ -z "${ETAPES:-}" ] || [[ " $ETAPES " == *" $1 "* ]]; }
chrono() { printf '+%3ss' "$((SECONDS - T0))"; }

# --- acces au cluster ----------------------------------------------------------
# m <commande> : sur le manager.  n <noeud> <commande> : sur une VM.
# Vagrant : ssh direct via ssh-config (vagrant ssh coute 3 a 12 s par appel).
SSHCFG=logs/ssh-config
mkdir -p logs
if [ "$CIBLE" = vagrant ]; then vagrant ssh-config > "$SSHCFG" 2>/dev/null || rm -f "$SSHCFG"; else rm -f "$SSHCFG"; fi
n() {
  if [ "$CIBLE" != vagrant ]; then sur "$1" "$2" 2>/dev/null | tr -d '\r'
  elif [ -s "$SSHCFG" ]; then ssh -F "$SSHCFG" -o LogLevel=ERROR -o ConnectTimeout=10 "$1" "$2" 2>/dev/null | tr -d '\r'
  else vagrant ssh "$1" -c "$2" 2>/dev/null | tr -d '\r'; fi
}
m() { n "$MANAGER_NOM" "$1"; }

# version deployee d'un service (tag de l'image dans la definition Swarm)
version_service() { m "docker service inspect nebula_$1 --format '{{.Spec.TaskTemplate.ContainerSpec.Image}}'" | sed 's/@.*//; s/.*://'; }

# sonde <route> : imprime "CODE VERSION HOTE" (version et hote lus dans /health)
sonde() {
  local r code
  r=$("${CURL[@]}" -w '\n%{http_code}' "$B$1")
  code=$(printf '%s' "$r" | tail -1)
  printf '%s %s %s\n' "$code" \
    "$(printf '%s' "$r" | sed -n 's/.*"version":"\([^"]*\)".*/\1/p' | head -1)" \
    "$(printf '%s' "$r" | sed -n 's/.*"host":"\([^"]*\)".*/\1/p' | head -1)"
}

# rafale <route> <nb> : envoie nb sondes ; ajoute au journal $JOURNAL, imprime
# un resume "v1.5.0x6 v1.4.0x2 | erreurs 0"
rafale() {
  local route=$1 nb=$2 i l
  : > "$JOURNAL.tmp"
  for i in $(seq 1 "$nb"); do sonde "$route" >> "$JOURNAL.tmp"; done
  cat "$JOURNAL.tmp" >> "$JOURNAL"
  l=$(awk '$1==200{print ($2=="" ? "OK" : $2)}' "$JOURNAL.tmp" | sort | uniq -c | awk '{printf "%sx%s ", $2, $1}')
  printf '%-26s| erreurs %s' "${l:-aucune reponse}" "$(awk '$1!=200' "$JOURNAL.tmp" | wc -l)"
}

bilan_journal() {
  local tot ko
  tot=$(wc -l < "$JOURNAL"); ko=$(awk '$1!=200 && $1!=201' "$JOURNAL" | wc -l)
  dire "Requetes envoyees pendant l'operation : $tot, en echec : $ko"
  [ "$ko" -gt 0 ] && awk '$1!=200 && $1!=201{print "      code " $1}' "$JOURNAL" | sort | uniq -c | sed 's/^/    /'
  return 0
}

mkdir -p logs
JOURNAL=logs/demo-$(basename "$0" .sh)-$(date +%H%M%S).log
: > "$JOURNAL"
