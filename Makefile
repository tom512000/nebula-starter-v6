# Nebula : commandes a lancer depuis le poste, a la racine du depot.
# Cluster decrit dans cluster.conf (CIBLE=proxmox ou vagrant).   make -> aide
SHELL       := /bin/bash
.SHELLFLAGS := -o pipefail -c
TAG     ?=
VERSION ?=
S       ?= publications
N       ?= 3

# Commande sur le manager ; erreurs visibles, bruit de progression retire.
SUR_MANAGER = bash scripts/sur-manager.sh '$(1)' 2>&1 | tr -d '\r' \
              | sed -E '/^(Connection to .* closed\.|overall progress|verify: Waiting|[0-9]+\/[0-9]+: *$$)/d'

.DEFAULT_GOAL := help
.PHONY: help dev dev-down preparer verifier cluster cluster-stop cluster-start cluster-detruire noeuds \
        sync registry registry-preuve secrets edge admin pipeline deploy etat logs smoke scale rollback \
        backup restore service retirer charge preuves demo-version demo-pannes demo-charge

help: ## Affiche cette aide
	@grep -hE '^[a-z-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  \033[1m%-16s\033[0m %s\n",$$1,$$2}'

# --- Developpement local (hors Swarm) ---------------------------------------
dev: ## Lance les 7 services en local, hors Swarm (verification du code)
	docker compose -f compose.dev.yml up --build -d && docker compose -f compose.dev.yml ps
dev-down: ## Arrete l'environnement local
	docker compose -f compose.dev.yml down

# --- Machines (Proxmox, annexe D) -------------------------------------------
preparer: ## Prepare une VM Debian 13. NOEUD=modele|manager|worker1|worker2 IP=<adresse actuelle>
	@test -n "$(NOEUD)" -a -n "$(IP)" || { echo "NOEUD=... IP=<adresse actuelle de la VM> requis"; exit 1; }
	bash scripts/preparer.sh $(NOEUD) $(IP)
verifier: ## Verifie les 3 VMs avant le cluster (noms, adresses fixes, docker, ping, ports)
	bash scripts/verifier-noeuds.sh

# --- Cluster : cycle de vie --------------------------------------------------
cluster: ## Forme le Swarm depuis zero (vagrant : cree aussi les VMs)
	bash scripts/cluster.sh
cluster-stop: ## Eteint proprement et chronometre : manager d'abord, puis les workers
	bash scripts/cluster-cycle.sh stop
cluster-start: ## Rallume (workers, puis manager) et attend le retour des services
	bash scripts/cluster-cycle.sh start
cluster-detruire: ## (vagrant) Supprime les 3 VMs : IRREVERSIBLE, donnees comprises
	@[ "$$(source scripts/lib/cible.sh; echo $$CIBLE)" = vagrant ] || { echo "proxmox : supprimer les VMs dans l'interface"; exit 1; }
	vagrant destroy -f
noeuds: ## Liste des noeuds (qui dirige, qui est pret)
	$(call SUR_MANAGER,docker node ls)

# --- Registry (conteneur simple sur le manager, hors Swarm) et secrets --------
sync: ## (proxmox) Pousse le commit courant dans ~/nebula sur le manager
	bash scripts/sync.sh
registry: sync ## Registry manager:5000 en conteneur simple sur le manager (hors Swarm)
	$(call SUR_MANAGER,bash scripts/registry-up.sh)
registry-preuve: ## Les 3 VMs joignent manager:5000 et ont la meme image. TAG=... optionnel
	bash scripts/registry-preuve.sh $(TAG)
secrets: sync ## Genere les secrets (.secrets/, hors Git) et les cree dans le Swarm
	$(call SUR_MANAGER,bash scripts/secrets.sh)

# --- Livraison ---------------------------------------------------------------
pipeline: sync ## CI sur le manager : build, scan, tags vX.Y.Z + sha, push. VERSION=v1.0.0 [REF=commit]
	@test -n "$(VERSION)" || { echo "VERSION=vX.Y.Z requis"; exit 1; }
	$(call SUR_MANAGER,REF=$(or $(REF),HEAD) bash scripts/pipeline.sh $(VERSION))
edge: sync ## Deploie le point d'entree (Traefik) et son reseau
	$(call SUR_MANAGER,docker network inspect edge_public >/dev/null 2>&1 || docker network create --driver overlay edge_public; docker stack deploy -c swarm/stack.edge.yml --detach=false edge)
admin: sync ## Deploie l'outil d'administration (Portainer)
	$(call SUR_MANAGER,docker stack deploy -c swarm/stack.admin.yml --detach=false admin)
deploy: sync ## CD : deploie une version publiee. TAG=v1.0.0 (ou sha-xxxxxxx)
	@test -n "$(TAG)" || { echo "TAG=vX.Y.Z requis"; exit 1; }
	$(call SUR_MANAGER,bash scripts/deploy.sh $(TAG))

# --- Exploitation ------------------------------------------------------------
etat: ## Services, machines, instances, versions (une commande)
	$(call SUR_MANAGER,bash scripts/etat.sh)
logs: ## Journaux d'un service, toutes instances. S=comptes
	$(call SUR_MANAGER,docker service logs --timestamps --tail 30 nebula_$(S))
smoke: ## Verifie la chaine complete depuis le poste (NODE_IP=... optionnel)
	bash scripts/smoke.sh
scale: ## Change le nombre d'instances. S=comptes N=6
	$(call SUR_MANAGER,docker service scale --detach=false nebula_$(S)=$(N))
rollback: ## Retour a la version precedente d'un service. S=publications
	$(call SUR_MANAGER,docker service rollback --detach=false nebula_$(S))
backup: ## Sauvegarde la base, copie dans backups/ sur le poste
	bash scripts/sauvegarde.sh backup
restore: ## Restaure une sauvegarde du poste. F=nebula-AAAAMMJJ-HHMMSS.dump
	@test -n "$(F)" || { echo "F=<fichier de backups/> requis"; exit 1; }
	bash scripts/sauvegarde.sh restore $(F)
service: ## Ajoute (et commite) un service. NOM=x IMAGE=img:tag PORT=80 (puis make deploy)
	bash scripts/ajouter-service.sh $(NOM) '$(IMAGE)' $(PORT)
retirer: ## Retire la stack applicative (volumes conserves)
	$(call SUR_MANAGER,docker stack rm nebula)
charge: ## Charge continue + bilan (codes HTTP, versions). D=120 secondes
	bash scripts/charge.sh $(or $(D),60)
preuves: ## Capture les preuves non destructives (S1, S4, S5, S6, registry) dans docs/preuves/<cible>/
	bash scripts/preuves.sh

# --- Demonstrations : Swarm au travail, sous requetes reelles ----------------
demo-version: ## Demo : changement de version sans coupure, rollback, version cassee refusee. VISEE=v1.4.0
	bash scripts/demo/demo-version.sh $(VISEE)
demo-pannes: ## Demo : un conteneur tue puis la base tuee, Swarm repare seul
	bash scripts/demo/demo-pannes.sh
demo-charge: ## Demo : 3 -> 6 copies, file de 20 messages videe par 2 puis 4 workers
	bash scripts/demo/demo-charge.sh
