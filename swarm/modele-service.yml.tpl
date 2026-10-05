# ===========================================================================
# Service __NOM__ : ajoute par scripts/ajouter-service.sh (scenario 10).
# Deploye avec la stack nebula (make deploy fusionne swarm/services/*.yml).
# Memes conventions que les sept autres : reseaux, rolling update, rollback,
# limites, routage par labels. Aucune modification de l'edge ni des autres.
#
#   http://nebula.local/svc/__NOM__/...    (prefixe retire avant le service)
# ===========================================================================
services:
  __NOM__:
    image: __IMAGE__
    networks: [interne, edge_public]
    deploy:
      replicas: 2
      placement:
        constraints: [node.labels.db != true]
      update_config:
        parallelism: 1
        delay: 10s
        order: start-first
        failure_action: rollback
        monitor: 30s
      rollback_config:
        parallelism: 1
        order: start-first
      restart_policy:
        condition: any
        delay: 5s
      resources:
        limits: { cpus: "0.25", memory: 64M }
      labels:
        - traefik.enable=true
        - traefik.http.routers.__NOM__.rule=Host(`nebula.local`) && PathPrefix(`/svc/__NOM__`)
        - traefik.http.routers.__NOM__.middlewares=retry@swarm,svc-strip@swarm
        - traefik.http.services.__NOM__.loadbalancer.server.port=__PORT__
