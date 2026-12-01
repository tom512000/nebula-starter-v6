#!/usr/bin/env bash
# Provisionnement d'un noeud Vagrant (cluster du projet). Proxmox : infra/debian/.
#   provision-noeud.sh <IP_DU_NOEUD> "<ip nom alias>;<ip nom alias>;..."
# Idempotent : "vagrant provision" le rejoue sans casser le Swarm.
set -euo pipefail
NODE_IP=$1
NOEUDS=$2
export DEBIAN_FRONTEND=noninteractive

if ! command -v docker >/dev/null; then
  echo "== installation de Docker Engine"
  apt-get update -qq
  apt-get install -y -qq ca-certificates curl make jq netcat-openbsd git >/dev/null
  curl -fsSL https://get.docker.com | sh >/dev/null
fi
command -v git >/dev/null || apt-get install -y -qq git >/dev/null
usermod -aG docker vagrant

# Horloge : sous Hyper-V, les VMs prenaient des heures de retard (certificats
# mTLS du Swarm invalides). chrony recale des que l'ecart depasse 1 s.
if ! command -v chronyd >/dev/null; then
  apt-get install -y -qq chrony >/dev/null
fi
grep -q '^makestep 1 -1' /etc/chrony/chrony.conf || {
  sed -i 's/^makestep.*/makestep 1 -1/' /etc/chrony/chrony.conf
  grep -q '^makestep' /etc/chrony/chrony.conf || echo 'makestep 1 -1' >> /etc/chrony/chrony.conf
}
systemctl restart chrony

# Noms des noeuds sur les trois machines : manager:5000 est resolu par la machine qui tire.
sed -i '/# nebula$/d; / registry\.local$/d' /etc/hosts
IFS=';' read -r -a LIGNES <<< "$NOEUDS"
for l in "${LIGNES[@]}"; do echo "$l  # nebula" >> /etc/hosts; done

mkdir -p /etc/docker
cat > /etc/docker/daemon.json <<JSON
{
  "insecure-registries": ["manager:5000"],
  "registry-mirrors": ["https://mirror.gcr.io"],
  "log-driver": "local",
  "log-opts": { "max-size": "10m", "max-file": "3" }
}
JSON
systemctl enable docker >/dev/null 2>&1
# Redemarrage la premiere fois (pilote de journaux), rechargement ensuite :
# redemarrer le daemon d'un noeud du Swarm a deja fait perdre un DNS de service.
if [ "$(docker info --format '{{.LoggingDriver}}' 2>/dev/null)" = local ]; then
  systemctl reload docker
else
  systemctl restart docker
fi

# Manager : le port 5000 du registry n'accepte que les noeuds du cluster.
if [ "$(hostname)" = nebula-manager ]; then
  NOEUDS_IP=$(awk '/# nebula$/{print $1}' /etc/hosts | tr '\n' ' ')
  cat > /usr/local/sbin/nebula-registry-pare-feu <<SH
#!/bin/sh
for i in \$(seq 1 30); do iptables -nL DOCKER-USER >/dev/null 2>&1 && break; sleep 1; done
iptables -C DOCKER-USER -i enp0s8 -p tcp --dport 5000 -j DROP 2>/dev/null \\
  || iptables -I DOCKER-USER -i enp0s8 -p tcp --dport 5000 -j DROP
for ip in ${NOEUDS_IP}; do
  iptables -C DOCKER-USER -i enp0s8 -s \$ip -p tcp --dport 5000 -j RETURN 2>/dev/null \\
    || iptables -I DOCKER-USER -i enp0s8 -s \$ip -p tcp --dport 5000 -j RETURN
done
SH
  chmod 755 /usr/local/sbin/nebula-registry-pare-feu
  cat > /etc/systemd/system/nebula-registry-pare-feu.service <<UNIT
[Unit]
Description=Registry manager:5000 reserve aux noeuds du cluster
After=docker.service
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
  /usr/local/sbin/nebula-registry-pare-feu
fi

# Depot monte depuis Windows : proprietaire different, Git doit l'accepter.
git config --system --get-all safe.directory | grep -qx /vagrant \
  || git config --system --add safe.directory /vagrant

# Adresse a annoncer au Swarm (enp0s8 ; enp0s3 est le NAT, identique partout).
echo "${NODE_IP}" > /etc/nebula-node-ip

docker version --format '   {{.Server.Os}} / Engine {{.Server.Version}} / API {{.Server.APIVersion}}'
