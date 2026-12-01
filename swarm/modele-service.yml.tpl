# Service __NOM__, genere par scripts/ajouter-service.sh (scenario 10).
# Route : http://nebula.local/svc/__NOM__/...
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
