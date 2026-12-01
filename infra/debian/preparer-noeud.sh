#!/usr/bin/env bash
# Prepare une VM Debian 13 du Proxmox (annexe D, sections 3 et 5). En root, sur la VM.
# Lance par "make preparer" depuis le poste. Idempotent.
#   modele : logiciels seulement, puis arret (VM prete a devenir un modele)
#   noeud  : + identite unique, adresse fixe, table des hotes, puis redemarrage
# usage : preparer-noeud.sh <modele|manager|worker1|worker2> [ip prefixe passerelle dns "ip nom;..."]
set -euo pipefail
die() { echo "!! $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || die "a lancer en root : sudo bash $0 ..."

NOM=${1:?usage : preparer-noeud.sh <modele|manager|worker1|worker2> [ip prefixe passerelle dns hotes]}
IP=${2:-}; PREFIXE=${3:-24}; GW=${4:-}; DNS=${5:-}; HOTES=${6:-}
UTIL=${SUDO_USER:-$(id -un 1000 2>/dev/null || echo nebula)}
export DEBIAN_FRONTEND=noninteractive

case "$NOM" in
  modele) ;;
  manager|worker1|worker2)
    [[ $IP =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "adresse invalide : '$IP'"
    [ -n "$GW" ] || die "passerelle requise"
    [ -n "$HOTES" ] || die "table des hotes requise" ;;
  *) die "nom inconnu : $NOM (modele, manager, worker1, worker2)" ;;
esac

. /etc/os-release
[ "${VERSION_CODENAME:-}" = trixie ] || echo "   attention : Debian 13 (trixie) attendue, trouve ${PRETTY_NAME:-?}"
if systemctl list-units --type=target --state=active | grep -q graphical.target; then
  echo "   attention : environnement graphique actif, l'annexe D demande une installation minimale"
fi

echo "== 1. logiciels : agent QEMU, outils, Docker"
apt-get update -qq
apt-get install -y -qq qemu-guest-agent curl ca-certificates git jq netcat-openbsd iputils-ping >/dev/null
systemctl start qemu-guest-agent 2>/dev/null || echo "   (agent QEMU : cochez 'Agent QEMU' dans les options de la VM)"
if ! command -v docker >/dev/null; then
  curl -fsSL https://get.docker.com | sh >/dev/null
fi
usermod -aG docker "$UTIL"

echo "== 2. memoire d'echange 1 Go"
if ! swapon --show=NAME --noheadings | grep -qx /swapfile; then
  [ -f /swapfile ] || { fallocate -l 1G /swapfile; chmod 600 /swapfile; mkswap /swapfile >/dev/null; }
  swapon /swapfile
fi
grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab

echo "== 3. daemon Docker : journaux plafonnes, registry manager:5000, miroir Docker Hub"
mkdir -p /etc/docker
cat > /etc/docker/daemon.json <<'JSON'
{
  "insecure-registries": ["manager:5000"],
  "registry-mirrors": ["https://mirror.gcr.io"],
  "log-driver": "local",
  "log-opts": { "max-size": "10m", "max-file": "3" }
}
JSON
systemctl enable docker >/dev/null 2>&1
# Redemarrage la premiere fois (pilote de journaux), rechargement ensuite.
if [ "$(docker info --format '{{.LoggingDriver}}' 2>/dev/null)" = local ]; then
  systemctl reload docker
else
  systemctl restart docker
fi

if [ "$NOM" = modele ]; then
  echo
  echo "== modele pret. Arret : convertissez la VM en modele, puis creez trois clones complets."
  systemd-run --quiet --on-active=3 systemctl poweroff
  exit 0
fi

DANS_SWARM=$(docker info --format '{{.Swarm.LocalNodeState}}' 2>/dev/null || true)

echo "== 4. identite unique (obligatoire apres un clonage)"
hostnamectl set-hostname "$NOM"
if [ "$DANS_SWARM" = active ]; then
  echo "   noeud deja dans le Swarm : identite conservee"
else
  rm -f /etc/machine-id /var/lib/dbus/machine-id /etc/ssh/ssh_host_*
  systemd-machine-id-setup >/dev/null
  dpkg-reconfigure -f noninteractive openssh-server >/dev/null 2>&1
  # L'identifiant du moteur Docker est copie avec le disque : regenere au demarrage.
  systemctl stop docker docker.socket
  rm -f /var/lib/docker/engine-id
  echo "   machine-id, cles SSH et identifiant Docker regeneres"
fi

echo "== 5. table des hotes"
# 127.0.1.1 retire : le nom du noeud doit designer sa vraie adresse.
sed -i '/# nebula$/d; /^127\.0\.1\.1[[:space:]]/d' /etc/hosts
IFS=';' read -r -a LIGNES <<< "$HOTES"
for l in "${LIGNES[@]}"; do echo "$l  # nebula" >> /etc/hosts; done
echo "$IP" > /etc/nebula-node-ip     # adresse annoncee au Swarm

echo "== 6. pare-feu du registry (manager)"
# Le port 5000 ne repond qu'aux trois noeuds ; regle reposee a chaque demarrage.
if [ "$NOM" = manager ]; then
  NOEUDS_IP=$(printf '%s\n' "${LIGNES[@]}" | awk '{print $1}' | tr '\n' ' ')
  cat > /usr/local/sbin/nebula-registry-pare-feu <<SH
#!/bin/sh
IP=\$(cat /etc/nebula-node-ip)
for i in \$(seq 1 30); do iptables -nL DOCKER-USER >/dev/null 2>&1 && break; sleep 1; done
IFACE=\$(ip -o -4 addr show | awk -v ip="\$IP" '{split(\$4,a,"/"); if (a[1]==ip) {print \$2; exit}}')
[ -n "\$IFACE" ] || { echo "interface de \$IP introuvable" >&2; exit 1; }
iptables -C DOCKER-USER -i \$IFACE -p tcp --dport 5000 -j DROP 2>/dev/null \\
  || iptables -I DOCKER-USER -i \$IFACE -p tcp --dport 5000 -j DROP
for ip in ${NOEUDS_IP}; do
  iptables -C DOCKER-USER -i \$IFACE -s \$ip -p tcp --dport 5000 -j RETURN 2>/dev/null \\
    || iptables -I DOCKER-USER -i \$IFACE -s \$ip -p tcp --dport 5000 -j RETURN
done
SH
  chmod 755 /usr/local/sbin/nebula-registry-pare-feu
  cat > /etc/systemd/system/nebula-registry-pare-feu.service <<'UNIT'
[Unit]
Description=Registry manager:5000 reserve aux noeuds du cluster
After=docker.service network-online.target
Requires=docker.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/nebula-registry-pare-feu
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload
  systemctl enable nebula-registry-pare-feu >/dev/null 2>&1
  echo "   service nebula-registry-pare-feu active"
else
  echo "   rien a faire sur $NOM"
fi

echo "== 7. adresse fixe dans /etc/network/interfaces"
IFACE=$(ip route show default 2>/dev/null | awk '{print $5; exit}')
[ -n "$IFACE" ] || IFACE=$(ip -o link show | awk -F': ' '$2!="lo" && $2!~/^(docker|br-|veth|vx)/{print $2; exit}')
[ -n "$IFACE" ] || die "carte reseau introuvable (ip -br link)"
[ -f /etc/network/interfaces.origine ] || cp /etc/network/interfaces /etc/network/interfaces.origine
cat > /etc/network/interfaces <<EOF
# Nebula : adresse fixe de $NOM (original : interfaces.origine)
source /etc/network/interfaces.d/*

auto lo
iface lo inet loopback

auto $IFACE
iface $IFACE inet static
    address $IP/$PREFIXE
    gateway $GW
EOF
if [ -n "$DNS" ]; then printf 'nameserver %s\n' "$DNS" > /etc/resolv.conf; fi
echo "   $IFACE : $IP/$PREFIXE via $GW"

echo
echo "== $NOM pret. Redemarrage dans 3 s, sur l'adresse $IP"
systemd-run --quiet --on-active=3 systemctl reboot
