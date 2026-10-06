#!/usr/bin/env bash
# MIGRATION PONCTUELLE (6 octobre 2026) : ancien registry (sur le poste,
# 192.168.56.1:5000) -> nouveau registry (manager:5000). A lancer SUR LE MANAGER.
#
# On COPIE, on ne reconstruit pas : skopeo transfere les manifestes et les
# couches tels quels (--preserve-digests). Chaque tag garde exactement le meme
# digest : v1.2.0 designe toujours les memes octets, et les versions deja
# deployees restent des cibles valides de retour arriere.
set -euo pipefail
cd "$(dirname "$0")/.."
SRC=${SRC:-192.168.56.1:5000}
DST=${DST:-manager:5000}
SKOPEO=quay.io/skopeo/stable:v1.16.1

# Fichier d'authentification temporaire (les deux registries ont le meme
# mot de passe) : rien sur la ligne de commande, supprime a la fin.
AUTH=$(mktemp); trap 'rm -f "$AUTH"' EXIT; chmod 600 "$AUTH"
B64=$(printf 'nebula:%s' "$(cat .secrets/registry_password)" | base64 -w0)
printf '{"auths":{"%s":{"auth":"%s"},"%s":{"auth":"%s"}}}' "$SRC" "$B64" "$DST" "$B64" > "$AUTH"

sk() { docker run --rm --network host -v "$AUTH:/auth.json:ro" "$SKOPEO" "$@"; }

for repo in nebula-comptes nebula-publications nebula-worker-medias; do
  TAGS=$(sk list-tags --authfile /auth.json --tls-verify=false "docker://$SRC/$repo" | jq -r '.Tags[]')
  for t in $TAGS; do
    sk copy -q --all --preserve-digests --authfile /auth.json \
      --src-tls-verify=false --dest-tls-verify=false \
      "docker://$SRC/$repo:$t" "docker://$DST/$repo:$t"
    a=$(sk inspect --authfile /auth.json --tls-verify=false --format '{{.Digest}}' "docker://$SRC/$repo:$t")
    b=$(sk inspect --authfile /auth.json --tls-verify=false --format '{{.Digest}}' "docker://$DST/$repo:$t")
    [ "$a" = "$b" ] && r="digest identique" || r="!! DIGEST DIFFERENT"
    printf '   %-22s %-12s %s  %s\n' "$repo" "$t" "${b:7:12}" "$r"
  done
done
