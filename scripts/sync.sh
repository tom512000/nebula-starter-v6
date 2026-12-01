#!/usr/bin/env bash
# Pousse le commit courant dans ~/nebula sur le manager (proxmox).   make sync
# Lance avant pipeline, deploy, edge... Seul ce qui est commite part.
# Vagrant : rien a faire, /vagrant est le depot du poste.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib/cible.sh
[ "$CIBLE" = vagrant ] && exit 0

U="$SSH_USER@$MANAGER_IP"
sur manager 'test -d nebula/.git || { git init -q -b main nebula && git -C nebula config receive.denyCurrentBranch updateInstead && echo "   depot ~/nebula cree sur le manager"; }'
if [ -n "$(git status --porcelain)" ]; then
  echo "   attention : modifications NON commitees, non envoyees au manager :"
  git status --short | sed 's/^/     /'
fi
# Le manager est un miroir : "+" suit l'historique du poste. demo/* pour REF=.
REFS=("+HEAD:refs/heads/main")
for b in $(git for-each-ref --format='%(refname)' refs/heads/demo/); do REFS+=("+$b:$b"); done
GIT_SSH_COMMAND="ssh ${SSH_OPTS[*]}" git push -q "$U:nebula" "${REFS[@]}"
echo "== manager a jour : $(sur manager 'git -C nebula log -1 --format="%h %s"' | tr -d '\r')"
