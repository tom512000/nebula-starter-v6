#!/usr/bin/env bash
# Migration ponctuelle (6 oct. 2026) d'un registry a l'autre, sur le manager.
# Copie sans reconstruction (skopeo --preserve-digests) : digests identiques.
set -euo pipefail
cd "$(dirname "$0")/.."
SRC=${SRC:-192.168.56.1:5000}
DST=${DST:-manager:5000}
SKOPEO=quay.io/skopeo/stable:v1.16.1

# Identifiants dans un fichier temporaire, jamais sur la ligne de commande.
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
