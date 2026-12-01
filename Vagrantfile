# -*- mode: ruby -*-
# Cluster de REPETITION locale : 3 VMs VirtualBox (CIBLE=vagrant).
# La soutenance se fait sur le Proxmox de l'ecole (docs/CONSTRUCTION-CLUSTER.md).
#   CIBLE=vagrant make cluster
# Adresses fixes sur un reseau host-only : le Swarm memorise l'adresse annoncee.

NODES = {
  "nebula-manager" => { ip: "192.168.56.120", mem: 2048, alias: "manager" },
  "nebula-worker1" => { ip: "192.168.56.121", mem: 2560, alias: "worker1" },
  "nebula-worker2" => { ip: "192.168.56.122", mem: 2560, alias: "worker2" },
}
HOSTS = NODES.map { |name, n| "#{n[:ip]}  #{name} #{n[:alias]}" }.join(";")

Vagrant.configure("2") do |config|
  config.vm.box = "ubuntu/jammy64"
  config.vm.box_check_update = false
  config.vm.boot_timeout = 900   # VirtualBox sous Hyper-V : premier demarrage lent

  NODES.each do |name, n|
    config.vm.define name do |node|
      node.vm.hostname = name
      node.vm.network "private_network", ip: n[:ip]

      # Seul le manager a besoin du depot : il construit et deploie.
      if name != "nebula-manager"
        node.vm.synced_folder ".", "/vagrant", disabled: true
      end

      node.vm.provider "virtualbox" do |vb|
        vb.name   = name
        vb.cpus   = 2
        vb.memory = n[:mem]
        # Sous Hyper-V, l'horloge paravirtualisee KVM fige le noyau au boot.
        vb.customize ["modifyvm", :id, "--paravirtprovider", "hyperv"]
        vb.customize ["modifyvm", :id, "--uart1", "0x3F8", "4",
                      "--uartmode1", "file", File::NULL]
      end

      node.vm.provision "docker", type: "shell",
                        path: "infra/provision-noeud.sh",
                        args: [n[:ip], HOSTS]
    end
  end
end
