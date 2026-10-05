#!/usr/bin/env bash
# Provisionnement d'un noeud Nebula : Docker Engine + configuration du daemon.
#   provision-noeud.sh <IP_DU_NOEUD> <IP_DU_REGISTRY>
# Appele par le Vagrantfile. Idempotent.
set -euo pipefail
NODE_IP=$1
REGISTRY_IP=$2
export DEBIAN_FRONTEND=noninteractive

if ! command -v docker >/dev/null; then
  echo "== installation de Docker Engine"
  apt-get update -qq
  apt-get install -y -qq ca-certificates curl make jq netcat-openbsd >/dev/null
  curl -fsSL https://get.docker.com | sh >/dev/null
fi
usermod -aG docker vagrant

# Horloge : sous Hyper-V (mode NEM), VirtualBox "abandonne le rattrapage"
# apres une pause ou une charge, et la VM prend des HEURES de retard (constate :
# 3 h 11 sur un worker) sans que timesyncd ne corrige. Un Swarm s'appuie sur
# des certificats mTLS et horodate ses taches : chrony avec "makestep 1 -1"
# remet l'heure d'un coup des que l'ecart depasse 1 s, a tout moment.
if ! command -v chronyd >/dev/null; then
  apt-get install -y -qq chrony >/dev/null
fi
grep -q '^makestep 1 -1' /etc/chrony/chrony.conf || {
  sed -i 's/^makestep.*/makestep 1 -1/' /etc/chrony/chrony.conf
  grep -q '^makestep' /etc/chrony/chrony.conf || echo 'makestep 1 -1' >> /etc/chrony/chrony.conf
}
systemctl restart chrony

# Le registry vit sur le poste hote, hors cluster.
grep -q ' registry.local$' /etc/hosts || echo "${REGISTRY_IP}  registry.local" >> /etc/hosts

# insecure-registries : le registry du TP est en HTTP (authentifie, mais non
# chiffre). Sans cette ligne : "server gave HTTP response to HTTPS client".
# log-driver local + rotation : sans rotation, les journaux remplissent le
# disque de la VM en quelques jours de TP.
mkdir -p /etc/docker
cat > /etc/docker/daemon.json <<JSON
{
  "insecure-registries": ["registry.local:5000"],
  "log-driver": "local",
  "log-opts": { "max-size": "10m", "max-file": "3" }
}
JSON
systemctl enable docker >/dev/null 2>&1
systemctl restart docker

# Deux cartes par VM : enp0s3 (NAT, 10.0.2.15 sur TOUTES les VMs) et enp0s8
# (reseau host-only). Le Swarm doit annoncer enp0s8 : on note l'adresse ici
# pour scripts/cluster-swarm.sh.
echo "${NODE_IP}" > /etc/nebula-node-ip

docker version --format '   {{.Server.Os}} / Engine {{.Server.Version}} / API {{.Server.APIVersion}}'
