# Nebula — les dix scénarios de vérification

> **Cible.** Les preuves ci-dessous ont été jouées sur le cluster **VirtualBox** du projet
> (`CIBLE=vagrant`), celui de la soutenance. La variante Proxmox (annexe D) n'a pas été jouée ;
> elle se rejouerait avec les mêmes commandes : `make preuves` (S1, S4, S5, S6, registry → `docs/preuves/proxmox/`),
> `make cluster-stop` / `make cluster-start` (S2), `make retirer && make deploy` (S3),
> `make demo-version` (S7, S8), `make demo-pannes` et `make restore` (S9), `make service` (S10).
> Différence de placement attendue sur Proxmox : base **et** bus sur worker1.

Chaque scénario a été **joué sur le cluster réel** (3 VMs VirtualBox, Docker Engine 29.8.2)
le 5 octobre 2026. Les sorties brutes, non retouchées, sont dans [preuves/](preuves/).
Quand un essai a échoué, la cause, le correctif et le nouvel essai sont indiqués : un
scénario n'est marqué réussi que sur une exécution complète.

| # | Scénario | Résultat | Preuve |
|---|---|---|---|
| 1 | Les trois machines forment un seul cluster | 3 nœuds `Ready`/`Active`, `nebula-manager` **Leader** | [s1-cluster.txt](preuves/s1-cluster.txt) |
| 2 | Arrêt puis redémarrage complet | Arrêt propre en **125 s** ; donnée témoin intacte, files du bus intactes, smoke test OK. Swarm opérationnel **5 s** après l'arrivée du manager ; 3 démarrages de VM sur 6 ont figé (VirtualBox sous Hyper-V) et ont été relancés automatiquement | [s2-arret-redemarrage.txt](preuves/s2-arret-redemarrage.txt) |
| 3 | Déploiement depuis zéro | Stack retirée puis redéployée par `make deploy` : convergence **208 s**, total **4 min 35**, smoke test OK | [s3-deploiement-depuis-zero.txt](preuves/s3-deploiement-depuis-zero.txt) |
| 4 | Contrôle de l'exposition | Seul le **port 80** répond sur les 3 nœuds ; le registry (5000) n'est ouvert qu'aux nœuds ; 5432, 5672, 6379, 15672, 8080, 8088, 9000 et 2375 sont fermés. db, bus et cache sont uniquement sur un réseau `internal` | [s4-exposition.txt](preuves/s4-exposition.txt) |
| 5 | Placement cohérent | Base sur worker1 (`db=true`), bus sur worker2 (`bus=true`), aucun service sans état sur worker1 ; contraintes visibles dans le fichier | [s5-placement.txt](preuves/s5-placement.txt) |
| 6 | Montée en charge | `comptes` passe de 3 à 6 instances (3 + 3), 30 appels donnent **5 réponses par instance** | [s6-montee-en-charge.txt](preuves/s6-montee-en-charge.txt) |
| 7 | Mise à jour sans interruption | v1.4.0 → v1.5.0 sous charge : **1 184 réponses OK sur 1 184**. Essai du 5 octobre : 839/840 | [s7-mise-a-jour-sans-interruption.txt](preuves/s7-mise-a-jour-sans-interruption.txt) |
| 8 | Version défectueuse puis retour arrière | v1.3.1 (module manquant) : **rollback automatique en 45,2 s**, **0 erreur sur 616 requêtes**, la version cassée n'a servi personne. Rollback manuel : 57 s | [s8-version-defectueuse.txt](preuves/s8-version-defectueuse.txt) |
| 9 | Panne du plan de données | Base tuée : relancée, données intactes. **Volume supprimé** : témoin en 404, puis `make restore` et témoin revenu | [s9-plan-de-donnees.txt](preuves/s9-plan-de-donnees.txt) |
| 10 | Ajout d'un service imprévu | `notifications` ajouté, routé, 2 instances, en **3 min 58** ; edge et stack principale inchangés | [s10-ajout-service.txt](preuves/s10-ajout-service.txt) |

## Preuves complémentaires

| Exigence | Résultat | Preuve |
|---|---|---|
| Livraison automatisée | Journaux réels du pipeline : immutabilité, build, Trivy (0 CRITICAL), push, digests. v1.5.0 : construite **sur le manager** | [pipeline-v1.5.0-sha-73fe778.log](preuves/pipeline-v1.5.0-sha-73fe778.log), [pipeline-v1.2.0-sha-39be4b6.log](preuves/pipeline-v1.2.0-sha-39be4b6.log) |
| Tags immuables | Republier `v1.3.0` est **refusé** par le pipeline | [s8-immutabilite-des-tags.txt](preuves/s8-immutabilite-des-tags.txt) |
| Registry : les trois machines tirent | Sur les 3 VMs, `manager` se résout, `manager:5000` répond 401 (joignable et protégé), même identifiant d image partout (aide-mémoire, étape 3) | [registry-trois-machines.txt](preuves/registry-trois-machines.txt) |
| Registry : pièges | `localhost:5000` donne **1/3** (« connection refused » sur les workers) ; sans `--with-registry-auth`, **0/3** (« no basic auth credentials ») ; correct, **3/3** | [registry-pieges.txt](preuves/registry-pieges.txt) |
| Registry : migration | Registry déplacé du poste vers le manager : 36 images copiées, **36 digests identiques**, aucune reconstruction | [registry-migration.txt](preuves/registry-migration.txt) |
| Messages en erreur visibles | Message invalide rejeté par le worker et retrouvé dans `publications.erreurs` (en-tête `x-death`, `reason: rejected`) | [bus-messages-en-erreur.txt](preuves/bus-messages-en-erreur.txt) |
| Journaux par service et par instance | `make logs S=comptes` et `docker service logs <tâche>` | [exploitation-journaux.txt](preuves/exploitation-journaux.txt) |
| Machine indisponible (incident réel) | worker2 s'est figé : `comptes` est resté servi, `publications` est tombé (bus épinglé sur worker2). Après le reset de la VM, retour automatique en **205 s** | [incident-worker2-fige.txt](preuves/incident-worker2-fige.txt) |
| Secrets hors Git | 0 occurrence des 8 valeurs secrètes dans tout l'historique, toutes branches | commande d'audit ci-dessous |

```bash
# Audit : aucune valeur de .secrets/ dans l'historique Git (toutes branches)
for f in .secrets/*; do git log --all -p | grep -cF -- "$(cat "$f")"; done   # 0 partout
```

## Ce que les essais ratés ont appris (et ce qui a été corrigé)

| Essai | Constat | Correctif |
|---|---|---|
| Edge, 1ᵉʳ déploiement | `traefik:v3.3` refusé par Engine 29 (API 1.24) → 404 partout | Traefik v3.6.25 |
| S7, essai 1 | Bus redémarré, puis 148 erreurs 500 « Channel closed » : publications ne se reconnectait pas | Arrêt sur perte de connexion, Swarm relance (v1.2.0) |
| S7, essai 2 | Bus en redémarrage permanent (sonde Erlang trop lourde), charge 10 sur le nœud | Sonde `nc -z 5672`, `start_period: 240s` |
| S7, essai 3 | 6 erreurs sur 840 : la sonde de Traefik a expiré, Traefik remplacé | Délai 10 s, 1 CPU |
| Horloges | worker2 avec 3 h 11 de retard → nœud perdu, base bloquée en `Pending` | chrony `makestep 1 -1` au provisionnement |
| S8, essai 1 | Version « défectueuse » sans effet : la stack remplace le `CMD` de l'image | Défaut placé dans le code (v1.3.1) |
| S9, essai 1 | `docker volume rm` refusé en silence (anciens conteneurs) : perte non simulée | Suppression des conteneurs avant le volume ; procédure 5 mise à jour |
| S7, essai 4 | v1.4.0 → v1.5.0 : 1 184/1 184 | (après tous les correctifs ci-dessus) |
| Registry, 6 oct. | Docker Desktop arrêté au matin → registry du poste injoignable, projet bloqué | Registry et build déplacés sur le manager (aide-mémoire) |
| Build sur le manager | Docker Hub : « 429 Too Many Requests » | Miroir `mirror.gcr.io` |
| Provisionnement | Redémarrage du daemon → `ENOTFOUND bus`, publications 0/3 | `service update --force nebula_bus` ; rechargement du daemon au lieu du redémarrage |
| S4, 6 oct. | Registry sur le manager : port 5000 joignable depuis le poste (2 ports ouverts) | Règle DOCKER-USER : 5000 réservé aux nœuds |
