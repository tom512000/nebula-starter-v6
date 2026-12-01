#!/bin/sh
# Point d'entree du bus (config Swarm) : mot de passe lu dans le secret, puis
# file publications.erreurs et policy de dead-letter une fois RabbitMQ pret.
# Policy plutot qu'argument de file : la file "publications" est declaree par le code.
set -eu
RABBITMQ_DEFAULT_PASS="$(cat "${NEBULA_BUS_PASSWORD_FILE:-/run/secrets/bus_password}")"
export RABBITMQ_DEFAULT_PASS

(
  # Outils lances sous rabbitmq, apres creation du cookie Erlang par le serveur.
  until [ -f /var/lib/rabbitmq/.erlang.cookie ] \
        && su-exec rabbitmq rabbitmqctl -q await_startup >/dev/null 2>&1; do sleep 3; done
  su-exec rabbitmq rabbitmqctl -q set_policy --apply-to queues publications-dlx '^publications$' \
    '{"dead-letter-exchange":"","dead-letter-routing-key":"publications.erreurs"}'
  rabbitmqadmin --username "$RABBITMQ_DEFAULT_USER" --password "$RABBITMQ_DEFAULT_PASS" \
    declare queue --name publications.erreurs --durable true >/dev/null
  echo "[nebula-bus] file publications.erreurs et policy publications-dlx en place"
) &

exec docker-entrypoint.sh rabbitmq-server
