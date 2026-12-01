#!/usr/bin/env bash
# Prepare une VM Debian 13 depuis le poste : cle SSH, envoi et execution
# (sudo) de infra/debian/preparer-noeud.sh, attente sur l'adresse fixe.
#   make preparer NOEUD=modele|manager|worker1|worker2 IP=<adresse actuelle>
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib/cible.sh
die() { echo "!! $*" >&2; exit 1; }
[ "$CIBLE" = proxmox ] || die "make preparer concerne la cible proxmox (CIBLE=$CIBLE)"

NOM=${1:?usage : preparer.sh <modele|manager|worker1|worker2> <ip actuelle>}
IPA=${2:?adresse actuelle de la VM requise (IP=...)}
case "$NOM" in
  modele)  IPF= ;;
  manager|worker1|worker2) IPF=$(ip_de "$NOM") ;;
  *) die "NOEUD inconnu : $NOM" ;;
esac
U="$SSH_USER@$IPA"
HOTES="$MANAGER_IP manager;$WORKER1_IP worker1;$WORKER2_IP worker2"

echo "== 1. cle SSH du poste sur $U"
CLE=$(ls ~/.ssh/id_ed25519.pub ~/.ssh/id_rsa.pub 2>/dev/null | head -1 || true)
if [ -z "$CLE" ]; then
  ssh-keygen -q -t ed25519 -N '' -f ~/.ssh/id_ed25519
  CLE=~/.ssh/id_ed25519.pub
fi
ssh-keygen -R "$IPA" >/dev/null 2>&1 || true   # un clone a de nouvelles cles d'hote
if ! ssh "${SSH_OPTS[@]}" "$U" true 2>/dev/null; then
  echo "   (mot de passe de $SSH_USER demande une fois)"
  ssh -o StrictHostKeyChecking=accept-new "$U" \
    'umask 077; mkdir -p ~/.ssh; cat >> ~/.ssh/authorized_keys' < "$CLE"
fi
echo "   connexion sans mot de passe : OK"

echo "== 2. preparation de $NOM (sudo : mot de passe de $SSH_USER)"
scp -q "${SSH_OPTS[@]}" infra/debian/preparer-noeud.sh "$U:/tmp/preparer-noeud.sh"
ssh -t -o StrictHostKeyChecking=accept-new -o LogLevel=ERROR "$U" \
  "sudo bash /tmp/preparer-noeud.sh '$NOM' '$IPF' '$PREFIXE' '$PASSERELLE' '$DNS' '$HOTES'"

if [ "$NOM" = modele ]; then
  echo "== suite : convertir en modele, creer 3 clones complets, puis"
  echo "   make preparer NOEUD=manager IP=<adresse du clone>   (idem worker1, worker2)"
  exit 0
fi

echo "== 3. attente de $NOM sur son adresse fixe $IPF"
ssh-keygen -R "$IPF" >/dev/null 2>&1 || true
sleep 10
for _ in $(seq 1 60); do
  if joignable "$IPF" && ssh "${SSH_OPTS[@]}" "$SSH_USER@$IPF" true 2>/dev/null; then
    sur "$NOM" "printf '   %s  %s  docker %s  swap %s\n' \"\$(hostname)\" \"\$(cat /etc/nebula-node-ip)\" \"\$(docker version --format '{{.Server.Version}}')\" \"\$(swapon --show=SIZE --noheadings | head -1)\""
    echo "== $NOM pret. Les trois prets : make verifier, puis make cluster"
    exit 0
  fi
  sleep 5
done
die "$NOM injoignable sur $IPF apres 5 min : verifiez la console Proxmox (ip -br addr)"
