# Nebula — procédures d'exploitation

Cinq procédures, de dix lignes au plus chacune. Toutes se lancent **depuis le poste, à la
racine du dépôt** (Git Bash). La cible (Proxmox ou Vagrant) est décrite dans `cluster.conf`.
`make` seul liste les commandes. « OK » signifie : ce que la commande doit afficher pour que
l'étape soit réussie. Créer les VMs : [docs/CONSTRUCTION-CLUSTER.md](docs/CONSTRUCTION-CLUSTER.md).

---

## 1. Déploiement initial (depuis zéro)

```bash
make verifier && make cluster  # OK : tout "OK", puis 3 noeuds Ready/Active, manager Leader, labels
make registry                  # OK : registry sur le manager (conteneur simple), 401 sans / 200 avec identifiants, "Login Succeeded"
make secrets                   # OK : 5 secrets nebula_*_v1 "cree" (ou "present")
make edge && make admin        # OK : edge_traefik 3/3 (un par noeud), admin_portainer 1/1
make pipeline VERSION=v1.0.0   # sur le manager ; OK : "aucune CRITICAL", 3 digests, "make deploy TAG=v1.0.0"
make deploy TAG=v1.0.0         # OK : tous les services n/n, base et bus sur le noeud etiquete
make registry-preuve           # OK : sur les 3 VMs, manager se resout, HTTP 401, memes id d image
make smoke                     # OK : 7 lignes OK, cache "db" puis "cache", hostnames varies
```

## 2. Mise à jour

```bash
git commit ...                 # le pipeline refuse un arbre non commite
make pipeline VERSION=v1.4.0   # nouvelle version : un tag publie ne se reecrit jamais
make charge D=300 &            # (facultatif) preuve : requetes pendant la mise a jour
make deploy TAG=v1.4.0         # une tache a la fois, start-first ; echec -> rollback seul
make etat                      # OK : la colonne IMAGE affiche v1.4.0 partout
```

## 3. Retour arrière

```bash
make etat                      # constater : quelle version, quelles taches en echec
make logs S=publications       # comprendre : l'erreur au demarrage
make rollback S=publications   # revient a la version precedente de CE service (~1 min)
make deploy TAG=v1.2.0         # ou : redeployer une version connue saine, tous services
# Automatique : une nouvelle tache qui tombe dans les 30 s (monitor) declenche le rollback
# seul. Verifier : UpdateStatus "rollback_completed" (make etat / docker service inspect).
```

## 4. Arrêt et redémarrage du cluster

```bash
make cluster-stop              # manager d'abord (fige l'etat desire), puis worker1, worker2
                               # Proxmox : API (agent QEMU) ou ssh ; ou "Shutdown" dans l'interface
make cluster-start             # workers d'abord, manager en dernier (API, ou interface dans cet
                               # ordre) ; OK : "cluster reforme et services revenus en N s"
make noeuds && make smoke      # OK : 3 Ready, services n/n, donnees intactes (le registry
                               # revient seul avec le manager : restart always, hors Swarm)
# Adresses fixes : chaque noeud rejoint seul. Aucune autre commande.
```

## 5. Restauration des données

```bash
make backup                    # avant toute operation risquee ; OK : backups/nebula-<date>.dump
ls -t backups/                 # choisir la sauvegarde (copiee sur le POSTE, hors cluster)
make restore F=nebula-AAAAMMJJ-HHMMSS.dump   # OK : "restauration OK" ; ecrase le contenu actuel
make smoke                     # verifier lecture et ecriture
# Volume perdu ou corrompu : make deploy recree une base vide (init.sql), puis make restore.
# Pour SUPPRIMER le volume (noeud db=true) : docker service scale nebula_db=0, puis
# docker rm -f des anciens conteneurs nebula_db, puis docker volume rm nebula_db_data.
```

---

## Annexes

**Journaux** (par service, toutes instances) : `make logs S=comptes`. Pour une seule
instance, sur le manager : `docker service logs <id-de-tache>` (ids : `make etat`).

**Ajouter un service** : `make service NOM=x IMAGE=img:tag PORT=80` (crée et commite
`swarm/services/x.yml`), puis `make deploy TAG=<version en cours>`.
Le retirer : `git rm swarm/services/x.yml && git commit`, puis `make deploy` (`--prune`).

**Messages en erreur du bus** (sur le manager, ou dans le conteneur du bus) :
`docker exec $(docker ps -q -f name=nebula_bus) rabbitmqctl list_queues name messages`.
La file `publications.erreurs` reçoit tout message que le worker n'a pas pu traiter.

**Rotation d'un secret** : `printf '<nouveau>' | docker secret create nebula_pg_password_v2 -`,
changer `name:` en `_v2` dans la stack, puis `make deploy`. Pour la base, changer aussi le mot
de passe dans PostgreSQL (`ALTER USER`) : `POSTGRES_PASSWORD` n'est lu qu'à l'initialisation.

**Service bloqué en `Pending`** alors que son nœud est `Ready` (constaté après un saut
d'horloge) : `docker service update --force nebula_<service>` sur le manager.
