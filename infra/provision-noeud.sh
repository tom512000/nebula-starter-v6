#!/usr/bin/env bash
# Provisionnement d'un noeud Nebula : Docker Engine + configuration du daemon.
#   provision-noeud.sh <IP_DU_NOEUD> "<ip nom alias>;<ip nom alias>;..."
# Appele par le Vagrantfile. Idempotent : "vagrant provision" le rejoue sans
# casser le Swarm (le daemon redemarre, les taches reprennent seules).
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

# Noms des noeuds sur LES TROIS machines (aide-memoire, annexe D) : l'image
# s'appelle manager:5000/nebula-xxx, et ce nom est resolu par la machine QUI
# TIRE. Sans cette entree, worker1 ne sait pas ou est "manager" ("no such host").
sed -i '/# nebula$/d; / registry\.local$/d' /etc/hosts
IFS=';' read -r -a LIGNES <<< "$NOEUDS"
for l in "${LIGNES[@]}"; do echo "$l  # nebula" >> /etc/hosts; done

# insecure-registries : le registry tourne en HTTP (authentifie, non chiffre).
# Sans cette ligne : "http: server gave HTTP response to HTTPS client".
# registry-mirrors : les trois VMs sortent par l'IP publique du poste ; Docker
# Hub limite les telechargements anonymes et a repondu "429 Too Many Requests"
# pendant un build (constate). mirror.gcr.io sert les images Docker Hub sans
# cette limite ; en cas d'echec du miroir, le daemon retombe sur Docker Hub.
# log-driver local + rotation : sans rotation, les journaux remplissent le
# disque de la VM en quelques jours de TP.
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
# Premier passage : redemarrage (le pilote de journaux ne se recharge pas).
# Ensuite : simple rechargement (registres et miroirs se rechargent a chaud).
# Un redemarrage du daemon d'un noeud deja dans le Swarm a fait perdre aux
# autres noeuds l'entree DNS d'un service (constate : "ENOTFOUND bus").
if [ "$(docker info --format '{{.LoggingDriver}}' 2>/dev/null)" = local ]; then
  systemctl reload docker
else
  systemctl restart docker
fi

# Registry (manager uniquement) : son port 5000 est publie par un conteneur
# simple, donc ouvert a tout le reseau host-only, poste compris. Or un seul
# port doit repondre depuis l'exterieur (le 80). Regle DOCKER-USER : sur
# l'interface du reseau des VMs, 5000 n'est accepte QUE depuis les noeuds du
# cluster. Service systemd : la regle est reposee a chaque demarrage.
if [ "$(hostname)" = nebula-manager ]; then
  NOEUDS_IP=$(awk '/# nebula$/{print $1}' /etc/hosts | tr '\n' ' ')
  cat > /usr/local/sbin/nebula-registry-pare-feu <<SH
#!/bin/sh
# Registry manager:5000 : accessible aux seuls noeuds du cluster.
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

# Le manager construit les images depuis le depot monte en /vagrant (dossier
# Windows) : Git doit l'accepter malgre un proprietaire different.
git config --system --get-all safe.directory | grep -qx /vagrant \
  || git config --system --add safe.directory /vagrant

# Deux cartes par VM : enp0s3 (NAT, 10.0.2.15 sur TOUTES les VMs) et enp0s8
# (reseau host-only). Le Swarm doit annoncer enp0s8 : on note l'adresse ici
# pour scripts/cluster-swarm.sh.
echo "${NODE_IP}" > /etc/nebula-node-ip

docker version --format '   {{.Server.Os}} / Engine {{.Server.Version}} / API {{.Server.APIVersion}}'
