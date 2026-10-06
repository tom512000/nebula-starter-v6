# -*- mode: ruby -*-
# ===========================================================================
# Nebula : les trois machines du cluster (VirtualBox, via Vagrant).
#
#   vagrant up                          # cree et provisionne les 3 VMs
#   bash scripts/cluster-swarm.sh       # forme le Swarm et pose les labels
#
# Adresses FIXES sur un reseau host-only : le Swarm memorise l'adresse
# annoncee par chaque noeud. Une adresse qui change au redemarrage, et le
# cluster ne se reforme pas.
#
# Registry : conteneur SIMPLE sur nebula-manager (pas un service Swarm),
# joignable par les trois VMs sous le nom manager:5000 (make registry).
# Chaque VM connait les trois noms : nebula-manager/manager, etc.
# ===========================================================================

NODES = {
  "nebula-manager" => { ip: "192.168.56.120", mem: 2048, alias: "manager" },   # construit, pousse, heberge le registry
  "nebula-worker1" => { ip: "192.168.56.121", mem: 2560, alias: "worker1" },   # porte la base
  "nebula-worker2" => { ip: "192.168.56.122", mem: 2560, alias: "worker2" },   # porte le bus
}
# Lignes /etc/hosts communes aux trois VMs : "ip nom alias;ip nom alias;..."
HOSTS = NODES.map { |name, n| "#{n[:ip]}  #{name} #{n[:alias]}" }.join(";")

Vagrant.configure("2") do |config|
  config.vm.box = "ubuntu/jammy64"
  config.vm.box_check_update = false
  # Sous Hyper-V (Docker Desktop / WSL2), VirtualBox passe en mode NEM :
  # le premier demarrage depasse largement les 300 s par defaut.
  config.vm.boot_timeout = 900

  NODES.each do |name, n|
    config.vm.define name do |node|
      node.vm.hostname = name
      node.vm.network "private_network", ip: n[:ip]

      # Seul le manager a besoin du depot (fichiers de stack, scripts).
      # Les workers n'en ont jamais besoin : tout leur arrive par le Swarm.
      if name != "nebula-manager"
        node.vm.synced_folder ".", "/vagrant", disabled: true
      end

      node.vm.provider "virtualbox" do |vb|
        vb.name   = name
        vb.cpus   = 2
        vb.memory = n[:mem]
        # Hyper-V actif : l'horloge paravirtualisee KVM fige le noyau au boot.
        vb.customize ["modifyvm", :id, "--paravirtprovider", "hyperv"]
        # Les box Ubuntu "cloud" ecrivent sur le port serie au demarrage.
        vb.customize ["modifyvm", :id, "--uart1", "0x3F8", "4",
                      "--uartmode1", "file", File::NULL]
      end

      node.vm.provision "docker", type: "shell",
                        path: "infra/provision-noeud.sh",
                        args: [n[:ip], HOSTS]
    end
  end
end
