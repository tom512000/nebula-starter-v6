# Nebula — infrastructure Docker Swarm

Réseau social minimal déployé sur un cluster **Docker Swarm de trois machines virtuelles**.
Le sujet est l'infrastructure : cluster, réseaux, placement, secrets, mises à jour
progressives, retour arrière, registry, livraison automatisée et procédures.

| Document | Contenu |
|---|---|
| **README.md** (ce fichier) | Architecture, choix, flux, hypothèses et limites |
| [PROCEDURES.md](PROCEDURES.md) | Les cinq procédures d'exploitation (10 lignes max chacune) |
| [docs/CONSTRUCTION-CLUSTER.md](docs/CONSTRUCTION-CLUSTER.md) | Recréer les trois VMs Proxmox et le cluster depuis zéro (annexe D) |
| [docs/PREUVES.md](docs/PREUVES.md) | Les dix scénarios de vérification, joués, avec leurs sorties |

---

## Démarrage depuis zéro

Deux cibles, choisies dans [cluster.conf](cluster.conf) (seul fichier à adapter) :

| Cible | Machines | Usage |
|---|---|---|
| `CIBLE=proxmox` (défaut) | 3 VMs **Debian 13** du Proxmox de l'école, `manager` / `worker1` / `worker2`, adresses fixes (annexe D) | soutenance |
| `CIBLE=vagrant` | 3 VMs VirtualBox Ubuntu sur le poste (`Vagrantfile`) | répétition ; les preuves actuelles y ont été jouées |

Prérequis sur le poste : Git Bash (ou Linux), `make`, `ssh`. **Docker n'est pas nécessaire
sur le poste** : on construit et on publie sur le manager. Les commandes se lancent **depuis
le poste, à la racine du dépôt** ; sur Proxmox, le commit courant est poussé dans `~/nebula`
sur le manager avant chaque opération (`make sync`).

```bash
# VMs prêtes : voir docs/CONSTRUCTION-CLUSTER.md (make preparer, make verifier)
make cluster                 # Swarm + labels (vagrant : crée aussi les VMs)
make registry                # registry manager:5000, conteneur simple (~1 min)
make secrets                 # secrets générés hors Git → Swarm
make edge                    # point d'entrée Traefik
make admin                   # Portainer (outil d'administration)
make pipeline VERSION=v1.0.0 # SUR LE MANAGER : build, scan, tags, push (~3 min)
make deploy TAG=v1.0.0       # déploiement Nebula                     (~4 min)
make registry-preuve         # les 3 VMs joignent manager:5000, même image partout
make smoke                   # vérification de bout en bout
```

Accès depuis le poste (sans modifier le fichier hosts, qui demanderait les droits admin) :
`curl --resolve nebula.local:80:<MANAGER_IP> http://nebula.local/api/fil`.
Pour un navigateur, ajouter `<MANAGER_IP> nebula.local admin.nebula.local traefik.nebula.local`
au fichier hosts.

`make` seul affiche toutes les commandes.

### Voir Swarm au travail (démonstrations)

Trois scripts montrent Swarm en action **pendant que de vraies requêtes tournent**. Une
ligne s'affiche toutes les ~6 s : les versions qui ont répondu, les erreurs, et ce que fait
Swarm. Chaque démo remet le cluster dans son état initial à la fin.

| Commande | Ce qu'on voit | Durée | Mesuré le 6 oct. |
|---|---|---|---|
| `make demo-version` | comptes change de version, une copie à la fois ; retour arrière manuel ; une version **cassée** (v1.3.1) annulée **seule** par Swarm | ~4 min | 72 requêtes, 0 erreur ; rollback auto en 30 s |
| `make demo-pannes` | un conteneur tué (`docker kill`) remplacé ; la **base** tuée, relancée sur sa machine, données intactes | ~1 min | copie remplacée en 16 s ; base revenue en 23 s |
| `make demo-charge` | comptes de 3 à 6 copies (charge répartie) ; 20 publications traitées par 2 puis 4 workers | ~4 min | 6 × 5 réponses sur 30 ; file vidée en 21 s puis 10 s |

Réglages : `PAUSE=0` enchaîne sans pause, `ETAPES="1 3"` ne joue que certaines étapes,
`make demo-version VISEE=v1.4.0` choisit la version visée (`CASSEE=` la version défectueuse). Journal de chaque démo dans `logs/`.

---

## Architecture

```mermaid
flowchart LR
  client([Poste / client]) -- ":80 seul port publié" --> T

  subgraph cluster[Cluster Swarm : 3 VMs Debian 13 - Proxmox]
    subgraph edge_public[réseau edge_public]
      T[edge : Traefik<br/>1 par nœud, mode global]
      C[comptes ×3]
      P[publications ×3]
      W[worker-medias ×2]
      A[admin : Portainer]
    end
    subgraph interne[réseau interne : internal, jamais exposé]
      DB[(db : PostgreSQL 18<br/>worker1)]
      R[(cache : Redis 7.4)]
      B[(bus : RabbitMQ 4.3<br/>worker1)]
    end
    SP[socket-proxy<br/>API Docker lecture seule<br/>manager]
  end

  REG[(registry:3 · manager:5000<br/>conteneur simple sur le manager<br/>PAS un service Swarm)]
  BUILD[build + push<br/>sur le manager]
  BUILD -- "push" --> REG

  T -- "/api/comptes" --> C
  T -- "/api/publications, /api/fil" --> P
  T -. "lit les labels" .-> SP
  P -- "vérifie l'auteur" --> C
  C --> DB
  P --> DB
  P -- "fil (30 s)" --> R
  P -- "événement" --> B
  B -- "consomme" --> W
  B -. "rejets → publications.erreurs" .-> B
  REG -. "pull manager:5000 (les 3 VMs)" .-> cluster
```

| Service | Image | Rôle | Réseaux | Placement | Instances | Mise à jour |
|---|---|---|---|---|---|---|
| **edge** | traefik:v3.6.25 | Point d'entrée HTTP | edge_public | global (1 par nœud) | 3 | stop-first (port en mode host) |
| **comptes** | nebula-comptes | Comptes | interne + edge_public | `node.labels.db != true` | 3 | start-first, rollback auto |
| **publications** | nebula-publications | Publications, fil | interne + edge_public | `node.labels.db != true` | 3 | start-first, rollback auto |
| **worker-medias** | nebula-worker-medias | Traitement asynchrone | interne + edge_public¹ | `node.labels.db != true` | 2 | start-first, rollback auto |
| **db** | postgres:18-alpine | Données durables | interne | `node.labels.db == true` | 1 | stop-first |
| **cache** | redis:7.4-alpine | Cache du fil | interne | `node.role == worker` | 1 | stop-first |
| **bus** | rabbitmq:4.3-management-alpine | File d'événements | interne | `node.labels.bus == true` | 1 | stop-first |

¹ uniquement pour exposer `/svc/worker-medias/health` (preuve de répartition) ; aucune route métier.

Hors des sept services imposés : `socket-proxy` (stack edge), `portainer` + `agent` (stack admin),
et le **registry**, conteneur simple sur le manager, hors Swarm.

### Flux

1. `POST /api/publications` → Traefik → **publications** → `GET /comptes/{id}` sur **comptes** (vérification de l'auteur) → insertion dans **db** → événement JSON `{publication_id, auteur_id, horodatage}` dans la file durable `publications` du **bus** → réponse 201 immédiate.
2. **worker-medias** consomme la file (`prefetch(1)` : une tâche à la fois et par instance), écrit `publication-<id>.json` dans son volume, puis acquitte. Un message en échec part dans **`publications.erreurs`** (dead-letter), au lieu de disparaître.
3. `GET /api/fil` → **publications** → **cache** (30 s) ou **db**. Une écriture invalide le cache.

### Conventions (ce qui rend un 8ᵉ service ajoutable en dix minutes)

| Objet | Convention |
|---|---|
| Image | `${REGISTRY}/nebula-<service>:<vX.Y.Z \| sha-<commit>>`, jamais `latest` |
| Réseaux | `interne` (données) et `edge_public` (routé par Traefik) |
| Secrets | `nebula_<usage>_v<N>`, montés sous `/run/secrets/<usage>` |
| Routage | `/api/<route du contrat>` et `/svc/<service>/…`, déclarés dans les **labels du service** |
| Middlewares partagés | `api-strip@swarm`, `svc-strip@swarm`, `retry@swarm`, `admin@swarm` (définis une fois sur Traefik) |
| Politiques | blocs YAML `x-deploy-sans-etat` / `x-deploy-avec-etat` réutilisés par chaque service |

Ajouter un service : `make service NOM=x IMAGE=img:tag PORT=80`, puis `make deploy TAG=<version>`.
Le service est créé dans **son propre fichier** (`swarm/services/x.yml`), à partir de
[swarm/modele-service.yml.tpl](swarm/modele-service.yml.tpl) ; ni la stack principale ni
l'edge ne sont modifiés (preuve : scénario 10, 3 min 58).

---

## Choix et justifications

### Topologie : 1 manager + 2 workers

Le quorum Raft exige une majorité de managers : 3 managers tolèrent la perte d'un seul,
1 manager n'en tolère aucune. Le choix est **1 manager** pour trois raisons :

- les trois VMs tournent sur **un même hyperviseur** (Proxmox de l'école, ou le poste en
  répétition). Trois managers n'apporteraient aucune vraie tolérance aux pannes (même hôte,
  même alimentation), mais tripleraient la consommation du plan de contrôle, sur des VMs
  de 1 Go ;
- la perte du manager n'arrête pas le service : les tâches continuent de tourner et de
  servir ; seul l'ordonnancement s'arrête (mesuré lors du TP ArenaStack, même topologie :
  82 requêtes sur 82 servies pendant l'arrêt du manager) ;
- l'arrêt et le redémarrage complets restent simples : un seul magasin Raft, sans risque
  de perte de quorum si les machines reviennent dans le désordre.

En production, sur des machines séparées : **3 managers** (jamais 2, jamais 1).

### Placement

| Nœud (Proxmox) | Taille | Label | Porte |
|---|---|---|---|
| manager | 1 vCPU, 1 Go | — | manager, **registry** (hors Swarm), build, socket-proxy, Portainer, sans-état |
| worker1 | 1 vCPU, 2 Go | `db=true bus=true` | **base** et **bus** (volumes locaux), cache |
| worker2 | 1 vCPU, 1 Go | — | sans-état |

Conforme à l'annexe D : worker1 est plus grosse parce qu'elle porte PostgreSQL et
RabbitMQ (en dessous de 1,5 Go, RabbitMQ bloque la file). En répétition Vagrant
(`nebula-manager/worker1/worker2`, 192.168.56.120-122), le bus est sur worker2 (`bus=true`) :
les labels viennent de `cluster.conf`, la stack ne change pas.

Les volumes Swarm sont **locaux au nœud** : la base et le bus sont épinglés sur le nœud
de leur volume, sinon une tâche replanifiée ailleurs repartirait sur un volume vide.
Les services sans état évitent le nœud de la base (scénario 5) : ils se répartissent sur le
manager et worker2.

### Réseaux et exposition

- **Un seul port publié sur tout le cluster : 80**, par Traefik, en **mode host** sur chaque
  nœud. Le mode host conserve l'IP du client (le mode ingress la remplace par une IP
  interne), ce qui permet de restreindre l'administration par adresse source.
- `interne` est un overlay **`internal: true`** : db, cache et bus n'y sont **que** sur ce
  réseau et n'ont aucune route vers l'extérieur.
- Traefik n'a pas accès au socket Docker : il lit l'état du cluster par un
  **socket-proxy en lecture seule** (`POST=0`), sur un réseau overlay interne dédié.
  C'est ce qui lui permet de tourner sur chaque nœud (montée en charge horizontale) et non
  uniquement sur le manager.

### Sécurité

- **Secrets Swarm** pour tous les identifiants : base, bus, cache, Portainer et fichier
  htpasswd de Traefik. Les valeurs sont générées par `scripts/secrets.sh` dans `.secrets/`
  (ignoré par Git), puis chiffrées dans le Raft. **Aucune** valeur n'apparaît dans un
  fichier versionné, dans `docker service inspect` ou dans l'historique Git.
- Les URL qui contiennent un mot de passe (`AMQP_URL`, `REDIS_URL`) sont **construites au
  démarrage** à partir des fichiers de secrets, et non écrites dans `environment`. Redis
  reçoit sa configuration par l'entrée standard (aucun mot de passe sur la ligne de commande).
- **Administration** (tableau de bord Traefik, Portainer) : aucun port dédié, accès par
  Traefik, **restreint au réseau du lab** (`ipallowlist`, réponse 403 sinon) et **protégé par
  mot de passe** (secrets).
- Images applicatives **non-root** (`USER node`), images d'infrastructure épinglées.
- Registry authentifié (htpasswd bcrypt) ; identifiants dans `.secrets/`.

### Registry et chaîne d'images

Organisation conforme à l'aide-mémoire « Le registry et la chaîne d'images » :

```
 1. build (manager)         ──►  2. push manager:5000  ──►  3. pull par les 3 VMs
    code dans ~/nebula           registry:3, conteneur       manager:5000/nebula-xxx:vX.Y.Z
                                 simple, PAS un service Swarm
```

- **Où :** `registry:3` tourne sur le **manager**, en **conteneur simple** relancé par le
  daemon (`restart: always`) ([registry/compose.yaml](registry/compose.yaml)). Ce n'est pas un
  service Swarm : pour redémarrer le cluster il faut tirer les images, et pour tirer les images
  il faudrait que le cluster tourne. Le conteneur revient avec la VM, avant même le Swarm.
- **Qui construit :** le manager, qui a le code (`~/nebula`, poussé par `make sync` ; `/vagrant` en répétition). Le contexte de build est extrait du commit (`git archive`). Les workers ne construisent
  jamais, ils tirent. Le poste n'a plus besoin de Docker.
- **Le nom de l'image contient l'adresse du registry** : `manager:5000/nebula-comptes:v1.5.0`.
  Ce nom est résolu par la machine **qui tire**. Les trois VMs ont `manager` dans `/etc/hosts`
  et `manager:5000` dans `insecure-registries`. Avec `localhost:5000`, chaque worker
  chercherait un registry chez lui : le service resterait à 1/3 (piège reproduit, voir
  [docs/preuves/registry-pieges.txt](docs/preuves/registry-pieges.txt)).
- **Authentification** (htpasswd bcrypt) : le manager est connecté et transmet ses identifiants
  aux workers au déploiement (`--with-registry-auth`). Sans ce drapeau : « no basic auth
  credentials », 0/3 (reproduit).
- **Preuve** : `make registry-preuve`. Sur chaque VM, `manager` se résout, le registry répond
  401 (joignable et protégé), et l'image est présente avec le **même identifiant**
  ([docs/preuves/registry-trois-machines.txt](docs/preuves/registry-trois-machines.txt)).
- **Exposition** : le port 5000 d'un conteneur simple est ouvert à tout le réseau des VMs,
  poste compris. Une règle `DOCKER-USER` (service systemd sur le manager) ne l'accepte que
  depuis les trois nœuds : depuis le poste, seul le port 80 répond (scénario 4).
- **Miroir Docker Hub** (`mirror.gcr.io`) sur les trois VMs : les images publiques
  (node, postgres, rabbitmq…) ne butent plus sur la limite de Docker Hub (« 429 Too Many
  Requests », rencontrée pendant un build).
- Le registry était d'abord sur le poste (Docker Desktop). Il a été déplacé le 6 octobre :
  36 images **copiées sans reconstruction**, aux digests identiques
  ([docs/preuves/registry-migration.txt](docs/preuves/registry-migration.txt)).

### Livraison

```
make pipeline VERSION=vX.Y.Z           make deploy TAG=vX.Y.Z | sha-xxxxxxx
(s'exécute sur le manager)          (s'exécute sur le manager)    
┌────────────────────────────────┐     ┌──────────────────────────────────────┐
│ arbre Git propre exigé         │     │ image publiée ? (sinon refus)        │
│ tag déjà publié ? → refus      │ ──► │ docker stack deploy --prune          │
│ build (version + commit)       │     │   --with-registry-auth --detach=false│
│ Trivy : CRITICAL → refus       │     │ attend la convergence, affiche l'état│
│ push vX.Y.Z + sha-<commit>     │     └──────────────────────────────────────┘
└────────────────────────────────┘      déclenché à la main, jamais à chaque commit
```

- Le **pipeline produit l'artefact**, le **déploiement ne reconstruit jamais**. Les digests
  déployés sont identiques à ceux publiés (scénario 3, `make etat`).
- **Tags immuables** : republier une version existante est refusé (preuve :
  [docs/preuves/s8-immutabilite-des-tags.txt](docs/preuves/s8-immutabilite-des-tags.txt)).
- **Analyse de vulnérabilités bloquante** (Trivy, CRITICAL corrigeables) avant tout push.
- Le manager joue le rôle de runner. [.github/workflows/livraison.yml](.github/workflows/livraison.yml)
  décrit le même flux pour un runner auto-hébergé : pipeline sur tag, déploiement
  déclenché manuellement (`workflow_dispatch`).

### Traçabilité

`make etat` répond en une commande : quels services, sur quelles machines, combien
d'instances, quelle version (tag) et quel digest exact. La version est aussi lisible dans
`/health` (`"version":"v1.2.0"`) et le commit exact dans les labels OCI de l'image
(`org.opencontainers.image.revision`).

### Mises à jour et retour arrière

Services sans état : `parallelism: 1`, `order: start-first` (la nouvelle tâche doit être
*healthy* avant l'arrêt de l'ancienne), `failure_action: rollback`, `monitor: 30s`.
Traefik rejoue une requête sur une autre instance en cas d'erreur réseau (`retry`).
Résultats mesurés : **1 184 réponses OK sur 1 184** pendant une mise à jour sous charge
(scénario 7, v1.4.0 → v1.5.0) ; **rollback automatique en 45 s, 0 erreur sur 616 requêtes** avec une version
défectueuse (scénario 8).

Services avec état : `order: stop-first`, car deux PostgreSQL sur le même volume
corrompraient les données.

---

## Hypothèses et limites assumées

| Limite | Conséquence | Pour aller plus loin |
|---|---|---|
| Preuves jouées sur le cluster de **répétition VirtualBox** | Les chiffres de [docs/PREUVES.md](docs/PREUVES.md) viennent de VirtualBox | `make preuves` et les démos rejouent les scénarios sur Proxmox (`docs/preuves/proxmox/`) |
| Manager de **1 Go** (annexe D) qui construit et analyse les images | Build et Trivy lents, appui sur le swap | Builder sur une machine dédiée |
| **VirtualBox sous Hyper-V** (répétition) : mode NEM, plus lent et instable | Une VM s'est **figée** pendant les essais (retour automatique en 205 s après reset) | Sans objet sur Proxmox |
| Registry **sur le manager** | Manager arrêté = plus de nouvelles images à tirer (les tâches en cours continuent ; l'ordonnancement est de toute façon arrêté) | Registry sur une 4ᵉ machine, ou miroir sur un worker |
| Une seule instance de **base** et de **bus**, sur volume local | Perte du nœud = service dégradé jusqu'à son retour (hors périmètre : HA du plan de données) | Réplication PostgreSQL, quorum queues RabbitMQ sur 3 nœuds |
| `publications` n'écoute qu'**après** s'être connecté au bus | Bus absent = publications indisponible, **lecture comprise** | Démarrer sans le bus et publier quand il revient (évolution applicative) |
| Registry en **HTTP** (authentifié, non chiffré), `insecure-registries` sur les nœuds | Identifiants du registry non chiffrés sur le réseau host-only | Variante TLS avec une CA déposée sur chaque nœud |
| Un seul manager | Pas d'ordonnancement si le manager tombe (les tâches continuent) | 3 managers sur machines séparées |
| Traefik en mode host + `stop-first` | Pendant une mise à jour de l'edge, coupure de quelques secondes **sur un nœud à la fois** | Répartiteur externe devant les nœuds |
| Résolution `nebula.local` | Pas de DNS : `curl --resolve`, ou entrée dans le fichier hosts | DNS interne |

## Écarts assumés par rapport au starter

| Fichier fourni | Problème constaté | Correction |
|---|---|---|
| `stack.edge.yml` | `traefik:v3.3` parle l'API Docker 1.24, refusée par **Engine 29** (« client version 1.24 is too old ») → aucune route, 404 partout | `traefik:v3.6.25` |
| `stack.edge.yml` | **2 ports publiés** (80 et 8088) et tableau de bord sans authentification (`--api.insecure`) | Un seul port ; tableau de bord derrière mot de passe + restriction réseau |
| `worker-medias/Dockerfile` | Volume `/data` créé en root, worker en utilisateur `node` → `EACCES`, message **rejeté et perdu** | `/data` créé dans l'image et attribué à `node` |
| `publications`, `worker-medias` (code) | Après un redémarrage du bus : 500 en boucle (« Channel closed ») ou consommation arrêtée, alors que `/health` reste à 200 | 2 lignes : arrêt sur perte de connexion, Swarm relance une tâche neuve |
| Dockerfiles | Version seulement dans le tag | Labels OCI `version` et `revision` (commit) |

## Pièges rencontrés (et à connaître en exploitation)

- **`grep -q active`** reconnaît aussi `inactive` : un script d'adhésion croyait le nœud déjà dans le Swarm. Utiliser `grep -qx`.
- **Deux cartes réseau par VM** (NAT en 10.0.2.15 partout) : sans `--advertise-addr`, l'overlay ne passe pas.
- **Dérive d'horloge** sous Hyper-V : un worker avait 3 h 11 de retard malgré timesyncd. Le provisionnement installe chrony avec `makestep 1 -1`.
- **Sondes de santé lourdes** : `traefik healthcheck` (timeout 3 s, 0,5 CPU) a expiré pendant une mise à jour sous charge, et Swarm a remplacé le Traefik du manager (6 échecs sur 840). Délai porté à 10 s, 1 CPU.
- **RabbitMQ** : `rabbitmq-diagnostics` comme sonde lance une VM Erlang à chaque appel. Sur ces VMs, le broker était tué avant la fin de son démarrage (~3 min), d'où un redémarrage en boucle. Sonde `nc -z 5672` et `start_period: 240s`.
- **RabbitMQ** range ses données sous `rabbit@<hostname>` : `hostname: nebula-bus` fixe, sinon chaque nouvelle tâche repart sur un répertoire vide.
- **Le `command:` de la stack remplace le `CMD` de l'image** : une modification du CMD dans un Dockerfile n'a aucun effet ici.
- **Supprimer le volume de la base** exige de supprimer d'abord ses anciens conteneurs (gardés dans l'historique des tâches), sinon `docker volume rm` échoue.
- Sous Git Bash, `openssl` termine par CRLF : un `\r` dans un mot de passe fait échouer `docker login` alors que `curl` passe.
- **Redémarrer le daemon Docker** d'un nœud déjà dans le Swarm a fait perdre aux autres nœuds l'entrée DNS du bus (`ENOTFOUND bus`, `publications` à 0/3). Reprise : `docker service update --force nebula_bus`. Le provisionnement **recharge** désormais le daemon (`systemctl reload`) au lieu de le redémarrer.
- **Docker Hub** limite les téléchargements anonymes par IP : « 429 Too Many Requests » pendant un build. Miroir `mirror.gcr.io` dans `daemon.json`.
- **Déplacer le registry sur le manager a ouvert un 2ᵉ port** (5000) depuis le poste : régression du scénario 4, détectée et corrigée par une règle `DOCKER-USER` réservant 5000 aux nœuds.
- Masquer la sortie d'erreur de `vagrant ssh` (`2>/dev/null`) a caché la cause d'un build raté. Le Makefile ne retire plus que la ligne « Connection to … closed ».

---

## Arborescence

```
cluster.conf                 description du cluster (cible, adresses, labels)
infra/debian/                preparation d'une VM Debian 13 Proxmox (annexe D)
Vagrantfile, infra/          VMs de repetition VirtualBox et leur provisionnement
registry/                    registry manager:5000, conteneur simple (compose, hors Swarm)
swarm/stack.nebula.yml       LA stack : 6 services + réseaux, volumes, secrets, configs
swarm/stack.edge.yml         point d'entrée (Traefik + socket-proxy)
swarm/stack.admin.yml        Portainer
swarm/bus/entrypoint.sh      démarrage du bus (secret, file d'erreurs)
swarm/modele-service.yml.tpl modèle d'un service ajouté (scénario 10)
swarm/services/              services ajoutés (un fichier chacun)
scripts/lib/cible.sh         acces aux noeuds (ssh Proxmox ou vagrant ssh)
scripts/                     cluster, registry, secrets, pipeline, déploiement,
                             état, sauvegarde/restauration, smoke, charge
services/                    code de référence (comptes, publications, worker-medias)
docs/preuves/                sorties brutes des scénarios
.secrets/ backups/ logs/     HORS Git (.gitignore)
```
