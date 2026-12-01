# Nebula — variante Proxmox (annexe D)

> **Statut : fournie, non jouée.** Le cluster du projet, des preuves et de la soutenance est
> le cluster VirtualBox (`CIBLE=vagrant`, `make cluster`). Cette variante décrit le même
> cluster sur le **Proxmox de l'école**, Debian 13 en installation minimale ; ses scripts
> n'ont pas été exécutés sur un Proxmox réel. Pour l'utiliser : `CIBLE=proxmox` dans `cluster.conf`.
Toutes les commandes `make` se lancent **depuis le poste**, à la racine du dépôt (Git Bash).

## 0. Renseigner `cluster.conf`

Les trois adresses attribuées par l'école, la passerelle, le compte Debian, et le réseau
d'administration (il doit contenir l'adresse du poste). C'est le seul fichier à adapter.

| Machine | Rôle | vCPU | RAM | Disque | Label Swarm |
|---|---|---|---|---|---|
| `manager` | gestionnaire, point d'entrée HTTP, registry, build | 1 | 1 Go | 10 Go | — |
| `worker1` | base de données **et** file d'événements | 1 | 2 Go | 12 Go | `db=true bus=true` |
| `worker2` | services sans état | 1 | 1 Go | 10 Go | — |

## 1. La première VM, sur Proxmox

1. ISO **Debian 13 « Trixie » netinst amd64**. Disque SCSI, contrôleur **VirtIO SCSI**, carte réseau sur le pont de l'école.
2. Options de la VM : cocher **« Agent QEMU »**. C'est ce qui permet l'arrêt propre depuis Proxmox.
3. Installation de Debian :
   - laisser le **mot de passe root vide** : `sudo` est alors installé et le compte créé (`nebula`) est dans le groupe `sudo` ;
   - sélection des logiciels : **uniquement « serveur SSH » et « utilitaires usuels du système »** ;
   - partitionnement assisté, tout dans une seule partition.
4. Contrôle : environ 1,5 Go occupés, environ 150 Mo de RAM au repos, aucune interface graphique.

## 2. Préparer le modèle

```bash
make preparer NOEUD=modele IP=<adresse actuelle de la VM>
```

Cette commande dépose la clé SSH du poste (les clones en hériteront), installe l'agent QEMU,
Docker, 1 Go de swap, et écrit `daemon.json` : journaux plafonnés, registry `manager:5000`,
miroir Docker Hub. La VM s'éteint ensuite toute seule.

Dans Proxmox : **clic droit → Convert to template**, puis **trois clones complets** (*Full Clone*)
nommés `manager`, `worker1`, `worker2`, aux tailles du tableau ci-dessus. Un modèle ne
démarre pas : les trois nœuds sont donc des clones.

## 3. Préparer chaque clone

Démarrer le clone. Son adresse provisoire s'affiche dans le résumé de la VM grâce à l'agent
QEMU. Sans DHCP, les clones ont tous l'adresse du modèle : il faut alors les démarrer **un par un**.

```bash
make preparer NOEUD=manager IP=<adresse provisoire>
make preparer NOEUD=worker1 IP=<adresse provisoire>
make preparer NOEUD=worker2 IP=<adresse provisoire>
```

Sur chaque clone, cette commande régénère l'identité (**machine-id, clés SSH, identifiant Docker** : sans
ça, deux clones se confondent et des nœuds disparaissent du cluster). Elle donne aussi le nom
de la machine, écrit la table des hôtes, l'**adresse fixe** dans `/etc/network/interfaces`
et, sur le manager, la règle de pare-feu qui réserve le port 5000 aux nœuds. Elle redémarre
ensuite le clone et attend qu'il réponde sur son adresse fixe.

## 4. Vérifier, puis former le cluster

```bash
make verifier       # noms, adresses fixes, docker sans sudo, agent QEMU, swap, ping par nom
                    # → éteindre les 3 VMs, les rallumer, relancer make verifier (adresses identiques)
make cluster        # swarm init --advertise-addr, adhésion des workers, labels ; docker node ls
```

Ports entre les machines : 2377/tcp, 7946/tcp+udp, 4789/udp. Debian minimal n'a pas de pare-feu ;
si vous en ajoutez un, ouvrez ces trois ports.

## 5. Déployer Nebula

```bash
make registry && make secrets && make edge && make admin
make pipeline VERSION=v1.4.0
make pipeline VERSION=v1.5.0
make pipeline VERSION=v1.3.1 REF=demo/version-defectueuse   # version cassée du scénario 8
make deploy TAG=v1.5.0 && make registry-preuve && make smoke
make preuves        # S1, S4, S5, S6 et registry, capturés dans docs/preuves/proxmox/
```

Avant chaque `pipeline`, `deploy`, `edge`, etc., `make sync` pousse le commit courant
dans `~/nebula` sur le manager. Seul ce qui est commité part.

## Arrêt et redémarrage (scénario 2)

```bash
make cluster-stop   # manager, puis worker1, puis worker2 (API Proxmox ou ssh)
make cluster-start  # sans API : démarrer worker1, worker2 puis manager dans l'interface ;
                    # le script attend 3 nœuds Ready et tous les services n/n, et chronomètre
make smoke
```

Facultatif : pour piloter les VMs par l'API, créer un jeton API Proxmox (droit `VM.PowerMgmt`),
le copier dans `.secrets/proxmox_token` (`USER@REALM!ID=SECRET`), puis renseigner
`PROXMOX_URL`, `PROXMOX_NOEUD` et `VMID_*` dans `cluster.conf`.

## Cluster VirtualBox (cible par défaut)

`make cluster` crée les trois VMs du `Vagrantfile` (Ubuntu, 192.168.56.120-122) et forme le
Swarm. Toutes les autres commandes sont les mêmes.
