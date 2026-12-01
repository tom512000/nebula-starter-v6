#!/usr/bin/env bash
# Sauvegarde / restauration depuis le poste. Le dump est copie sur le poste :
# une sauvegarde restee dans le cluster ne protege pas de sa perte.
#   make backup     make restore F=nebula-AAAAMMJJ-HHMMSS.dump
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib/cible.sh
U="$SSH_USER@$MANAGER_IP"
mkdir -p backups

case "${1:?usage : sauvegarde.sh backup | restore <fichier>}" in
  backup)
    out=$(sur_manager "bash scripts/db-backup.sh" 2>&1 | tr -d '\r') || { echo "$out"; exit 1; }
    echo "$out"
    f=$(echo "$out" | sed -n 's/.*backups\/\(nebula-[0-9-]*\.dump\).*/\1/p' | head -1)
    if [ "$CIBLE" = proxmox ] && [ -n "$f" ]; then
      scp -q "${SSH_OPTS[@]}" "$U:nebula/backups/$f" "backups/$f"
      echo "== copie sur le poste : backups/$f ($(du -h "backups/$f" | cut -f1))"
    fi ;;
  restore)
    f=$(basename "${2:?fichier requis : F=nebula-AAAAMMJJ-HHMMSS.dump}")
    if [ "$CIBLE" = proxmox ]; then
      [ -s "backups/$f" ] || { echo "!! backups/$f introuvable sur le poste" >&2; exit 1; }
      sur manager "mkdir -p nebula/backups"
      scp -q "${SSH_OPTS[@]}" "backups/$f" "$U:nebula/backups/$f"
    fi
    sur_manager "bash scripts/db-restore.sh $f" 2>&1 | tr -d '\r' ;;
  *) echo "!! action inconnue : $1" >&2; exit 1 ;;
esac
