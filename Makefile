# ===========================================================================
# Nebula : toutes les commandes se lancent depuis le POSTE, a la racine du
# depot (Git Bash sous Windows). Les cibles "cluster" s'executent sur le
# manager via vagrant ssh ; le depot y est monte dans /vagrant.
#   make            -> cette aide
# ===========================================================================
SHELL       := /bin/bash
.SHELLFLAGS := -o pipefail -c
TAG     ?=
VERSION ?=
S       ?= publications
N       ?= 3

# Execute une commande sur le manager, a la racine du depot. Les ERREURS
# distantes restent visibles (seule la ligne "Connection to ... closed" de
# vagrant est retiree) : les masquer a deja cache la cause d'un build rate.
# Le sed retire le suivi de progression de "--detach=false", illisible hors terminal.
SUR_MANAGER = vagrant ssh nebula-manager -c 'cd /vagrant && $(1)' 2>&1 | tr -d '\r' \
              | sed -E '/^(Connection to .* closed\.|overall progress|verify: Waiting|[0-9]+\/[0-9]+: *$$)/d'

.DEFAULT_GOAL := help
.PHONY: demo-version demo-pannes demo-charge registry-preuve help dev dev-down cluster cluster-stop cluster-start cluster-detruire noeuds \
        registry secrets edge admin pipeline deploy etat logs smoke scale rollback \
        backup restore service retirer charge

help: ## Affiche cette aide
	@grep -hE '^[a-z-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  \033[1m%-16s\033[0m %s\n",$$1,$$2}'

# --- Developpement local (hors Swarm) ---------------------------------------
dev: ## Lance les 7 services en local, hors Swarm (verification du code)
	docker compose -f compose.dev.yml up --build -d && docker compose -f compose.dev.yml ps
dev-down: ## Arrete l'environnement local
	docker compose -f compose.dev.yml down

# --- Cluster : cycle de vie des machines ------------------------------------
cluster: ## Cree les 3 VMs et forme le Swarm (depuis zero)
	vagrant up
	bash scripts/cluster-swarm.sh
cluster-stop: ## Eteint proprement : manager d'abord, puis les workers
	vagrant halt nebula-manager
	vagrant halt nebula-worker1
	vagrant halt nebula-worker2
cluster-start: ## Rallume : workers d abord, puis le manager (chien de garde anti-gel)
	bash scripts/cluster-start.sh
cluster-detruire: ## Supprime les 3 VMs (IRREVERSIBLE : donnees comprises)
	vagrant destroy -f
noeuds: ## Liste des noeuds (qui dirige, qui est pret)
	$(call SUR_MANAGER,docker node ls)

# --- Registry (conteneur simple sur le manager, hors Swarm) et secrets --------
registry: ## Registry manager:5000 en conteneur simple sur le manager (hors Swarm)
	$(call SUR_MANAGER,bash scripts/registry-up.sh)
registry-preuve: ## Les 3 VMs joignent manager:5000 et ont la meme image. TAG=... optionnel
	bash scripts/registry-preuve.sh $(TAG)
secrets: ## Genere les secrets (.secrets/, hors Git) et les cree dans le Swarm
	$(call SUR_MANAGER,bash scripts/secrets.sh)

# --- Livraison ---------------------------------------------------------------
pipeline: ## CI sur le manager : build, scan, tags vX.Y.Z + sha, push. VERSION=v1.0.0
	@test -n "$(VERSION)" || { echo "VERSION=vX.Y.Z requis"; exit 1; }
	$(call SUR_MANAGER,bash scripts/pipeline.sh $(VERSION))
edge: ## Deploie le point d'entree (Traefik) et son reseau
	$(call SUR_MANAGER,docker network inspect edge_public >/dev/null 2>&1 || docker network create --driver overlay edge_public; docker stack deploy -c swarm/stack.edge.yml --detach=false edge)
admin: ## Deploie l'outil d'administration (Portainer)
	$(call SUR_MANAGER,docker stack deploy -c swarm/stack.admin.yml --detach=false admin)
deploy: ## CD : deploie une version publiee. TAG=v1.0.0 (ou sha-xxxxxxx)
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
backup: ## Sauvegarde la base dans backups/ (sur le poste)
	$(call SUR_MANAGER,bash scripts/db-backup.sh)
restore: ## Restaure une sauvegarde. F=nebula-AAAAMMJJ-HHMMSS.dump
	@test -n "$(F)" || { echo "F=<fichier de backups/> requis"; exit 1; }
	$(call SUR_MANAGER,bash scripts/db-restore.sh $(F))
service: ## Ajoute un service. NOM=x IMAGE=img:tag PORT=80 (puis make deploy)
	bash scripts/ajouter-service.sh $(NOM) '$(IMAGE)' $(PORT)
retirer: ## Retire la stack applicative (volumes conserves)
	$(call SUR_MANAGER,docker stack rm nebula)
charge: ## Charge continue + bilan (codes HTTP, versions). D=120 secondes
	bash scripts/charge.sh $(or $(D),60)

# --- Demonstrations : Swarm au travail, sous requetes reelles ----------------
demo-version: ## Demo : changement de version sans coupure, rollback, version cassee refusee
	bash scripts/demo/demo-version.sh $(CIBLE)
demo-pannes: ## Demo : un conteneur tue puis la base tuee, Swarm repare seul
	bash scripts/demo/demo-pannes.sh
demo-charge: ## Demo : 3 -> 6 copies, file de 20 messages videe par 2 puis 4 workers
	bash scripts/demo/demo-charge.sh
