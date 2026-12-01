# Acces aux noeuds selon la cible (a sourcer). Lit cluster.conf.
#   sur <role> <cmd>    sur_manager <cmd>    ip_de <role>    nom_de <role>
# Roles : manager, worker1, worker2.

RACINE=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)

# Une variable deja definie (non vide) dans l'environnement l'emporte.
if [ -f "$RACINE/cluster.conf" ]; then
  while IFS='=' read -r _k _v; do
    [[ $_k =~ ^[A-Z][A-Z0-9_]*$ ]] || continue
    _v=$(printf '%s' "$_v" | sed -E 's/[[:space:]]+#.*$//; s/[[:space:]]+$//; s/\r$//')
    [ -n "${!_k:-}" ] || export "$_k=$_v"
  done < "$RACINE/cluster.conf"
  unset _k _v
fi
export CIBLE=${CIBLE:-proxmox}

case "$CIBLE" in
  vagrant)
    MANAGER_NOM=nebula-manager WORKER1_NOM=nebula-worker1 WORKER2_NOM=nebula-worker2
    MANAGER_IP=192.168.56.120  WORKER1_IP=192.168.56.121  WORKER2_IP=192.168.56.122
    LABELS_WORKER1="db=true" LABELS_WORKER2="bus=true"
    RESEAU_ADMIN=192.168.56.0/24
    DEPOT=/vagrant ;;
  proxmox)
    MANAGER_NOM=manager WORKER1_NOM=worker1 WORKER2_NOM=worker2
    DEPOT='~/nebula' ;;
  *) echo "!! CIBLE inconnue : '$CIBLE' (proxmox ou vagrant)" >&2; return 1 2>/dev/null || exit 1 ;;
esac
export MANAGER_NOM WORKER1_NOM WORKER2_NOM MANAGER_IP WORKER1_IP WORKER2_IP \
       LABELS_WORKER1 LABELS_WORKER2 RESEAU_ADMIN DEPOT
ROLES=(manager worker1 worker2)

ip_de() {
  case "$1" in
    manager|"$MANAGER_NOM") echo "$MANAGER_IP" ;;
    worker1|"$WORKER1_NOM") echo "$WORKER1_IP" ;;
    worker2|"$WORKER2_NOM") echo "$WORKER2_IP" ;;
    *) echo "$1" ;;
  esac
}
nom_de() {
  case "$1" in
    manager|"$MANAGER_NOM") echo "$MANAGER_NOM" ;;
    worker1|"$WORKER1_NOM") echo "$WORKER1_NOM" ;;
    worker2|"$WORKER2_NOM") echo "$WORKER2_NOM" ;;
    *) echo "$1" ;;
  esac
}

# BatchMode : jamais de mot de passe demande en cours de script.
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new -o LogLevel=ERROR)

sur() {
  local n=$1; shift
  if [ "$CIBLE" = vagrant ]; then
    vagrant ssh "$(nom_de "$n")" -c "$*"
  else
    ssh "${SSH_OPTS[@]}" "${SSH_USER:?SSH_USER requis (cluster.conf)}@$(ip_de "$n")" "$*"
  fi
}

sur_manager() {
  sur manager "cd $DEPOT && export CIBLE='$CIBLE' RESEAU_ADMIN='$RESEAU_ADMIN' && $*"
}

joignable() {  # joignable <ip> [port=22]
  timeout 3 bash -c "</dev/tcp/$1/${2:-22}" 2>/dev/null
}
