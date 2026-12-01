#!/usr/bin/env bash
# Execute une commande sur le manager, a la racine du depot (utilise par le Makefile).
source "$(dirname "$0")/lib/cible.sh"
sur_manager "$1"
