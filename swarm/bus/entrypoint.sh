#!/bin/sh
# Point d'entree du bus, livre par une config Swarm (aucune image a construire).
#
# 1. Le mot de passe vient du secret Swarm : il n'apparait ni dans le fichier
#    de stack, ni dans "docker service inspect".
#    NEBULA_BUS_PASSWORD_FILE et non RABBITMQ_DEFAULT_PASS_FILE : l'image
#    refuse toute variable RABBITMQ_*_FILE ("deprecated environment variables").
# 2. Une fois RabbitMQ demarre, on declare la file des messages en erreur et
#    la policy qui y envoie tout message rejete par le worker.
#    Une POLICY plutot qu'un argument de file : la file "publications" est
#    declaree par le code applicatif ; lui ajouter un argument ferait echouer
#    son assertQueue (PRECONDITION_FAILED). La policy s'applique sans y toucher.
set -eu
RABBITMQ_DEFAULT_PASS="$(cat "${NEBULA_BUS_PASSWORD_FILE:-/run/secrets/bus_password}")"
export RABBITMQ_DEFAULT_PASS

(
  # Les outils tournent sous l'utilisateur rabbitmq, et seulement une fois le
  # cookie Erlang cree par le serveur : lances en root, ils creeraient un
  # cookie illisible pour le serveur (eacces au demarrage).
  until [ -f /var/lib/rabbitmq/.erlang.cookie ] \
        && su-exec rabbitmq rabbitmqctl -q await_startup >/dev/null 2>&1; do sleep 3; done
  su-exec rabbitmq rabbitmqctl -q set_policy --apply-to queues publications-dlx '^publications$' \
    '{"dead-letter-exchange":"","dead-letter-routing-key":"publications.erreurs"}'
  rabbitmqadmin --username "$RABBITMQ_DEFAULT_USER" --password "$RABBITMQ_DEFAULT_PASS" \
    declare queue --name publications.erreurs --durable true >/dev/null
  echo "[nebula-bus] file publications.erreurs et policy publications-dlx en place"
) &

exec docker-entrypoint.sh rabbitmq-server
