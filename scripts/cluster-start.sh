#!/usr/bin/env bash
# Vagrant : rallume workers puis manager (appele par scripts/cluster-cycle.sh).
# Chien de garde : VirtualBox sous Hyper-V fige parfois une VM au boot ; une VM
# injoignable apres DELAI s est eteinte de force et relancee (ESSAIS fois).
set -uo pipefail
cd "$(dirname "$0")/.."
VBOX=${VBOX:-"/c/Program Files/Oracle/VirtualBox/VBoxManage.exe"}
command -v VBoxManage >/dev/null && VBOX=VBoxManage
DELAI=${DELAI:-240}   # un demarrage normal prend 90 a 110 s (mesure)
ESSAIS=${ESSAIS:-3}

demarre() {  # demarre <vm>
  local vm=$1 i
  for i in $(seq 1 "$ESSAIS"); do
    local t0=$SECONDS
    echo "== $vm : demarrage (essai $i/$ESSAIS, delai ${DELAI}s)"
    if timeout "$DELAI" vagrant up "$vm" --no-provision >/dev/null 2>&1 \
       && vagrant ssh "$vm" -c true >/dev/null 2>&1; then
      echo "   $vm joignable en $((SECONDS - t0)) s"
      return 0
    fi
    echo "   !! $vm figee ou injoignable apres $((SECONDS - t0)) s : arret force puis nouvel essai"
    "$VBOX" controlvm "$vm" poweroff >/dev/null 2>&1
    sleep 5
  done
  echo "!! $vm n'a pas demarre en $ESSAIS essais" >&2
  return 1
}

T0=$SECONDS
demarre nebula-worker1 && demarre nebula-worker2 && demarre nebula-manager || exit 1
echo "== 3 VMs demarrees en $((SECONDS - T0)) s"
