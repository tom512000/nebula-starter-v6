#!/usr/bin/env bash
# Integration : construit, analyse, tague, publie. Ne deploie pas. S'execute sur le manager.
#   make pipeline VERSION=v1.0.0 [REF=<commit|branche>]
# Regles : code commite, tags vX.Y.Z + sha-<commit> (jamais latest), tag publie
# jamais reecrit, Trivy bloquant (CRITICAL corrigeables).
set -euo pipefail
cd "$(dirname "$0")/.."
export MSYS_NO_PATHCONV=1

REG=${REGISTRY:-manager:5000}   # jamais localhost:5000 : le nom est resolu par la machine qui tire
SERVICES=(comptes publications worker-medias)
TRIVY=aquasec/trivy:0.67.2
die() { echo "!! $*" >&2; exit 1; }

VERSION=${1:-$(git describe --tags --exact-match 2>/dev/null || true)}
[[ $VERSION =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "version attendue au format vX.Y.Z (recu : '${VERSION}')"
# REF : republier une version historique, ex. REF=demo/version-defectueuse (scenario 8).
REF=${REF:-HEAD}
FULL=$(git rev-parse --verify --quiet "$REF^{commit}") || die "REF introuvable : $REF"
SHA=$(git rev-parse --short=7 "$FULL")
[ "$REF" != HEAD ] || [ -z "$(git status --porcelain)" ] || die "arbre de travail non propre : commitez avant de publier"
# Contexte extrait du commit : l'image sha-<commit> est exactement ce commit.
CTX=$(mktemp -d); trap 'rm -rf "$CTX"' EXIT
git archive "$FULL" services | tar -x -C "$CTX"

mkdir -p logs
LOG="logs/pipeline-$VERSION-sha-$SHA.log"
exec > >(tee "$LOG") 2>&1
echo "== pipeline $VERSION / commit $FULL ($REF) / $(date -Iseconds)"

AUTH="nebula:$(cat .secrets/registry_password)"
existe() {  # existe <depot> <tag>
  [ "$(curl -s -o /dev/null -w '%{http_code}' -u "$AUTH" -I \
      -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.v2+json, application/vnd.oci.image.manifest.v1+json' \
      "http://$REG/v2/$1/manifests/$2")" = 200 ]
}

echo "== 1. immutabilite : $VERSION ne doit pas deja exister"
for s in "${SERVICES[@]}"; do
  existe "nebula-$s" "$VERSION" && die "nebula-$s:$VERSION est deja publie. Un tag publie ne se reecrit pas : incrementez la version."
  echo "   nebula-$s:$VERSION libre"
done

echo "== 2. construction"
for s in "${SERVICES[@]}"; do
  docker build -q \
    --build-arg "APP_VERSION=$VERSION" --build-arg "VCS_REF=$FULL" \
    -t "$REG/nebula-$s:$VERSION" -t "$REG/nebula-$s:sha-$SHA" \
    "$CTX/services/$s" >/dev/null
  echo "   $REG/nebula-$s:$VERSION  +  sha-$SHA"
done

if [ "${SCAN:-1}" = 1 ]; then
  echo "== 3. analyse de vulnerabilites (bloquante : CRITICAL corrigeables)"
  for s in "${SERVICES[@]}"; do
    rapport=$(docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -v nebula-trivy-cache:/root/.cache \
      "$TRIVY" image --quiet --no-progress --scanners vuln --severity CRITICAL --ignore-unfixed \
      --exit-code 1 --format table "$REG/nebula-$s:$VERSION" 2>&1) \
      || { echo "$rapport"; die "vulnerabilite CRITICAL dans nebula-$s : publication refusee"; }
    echo "   nebula-$s : aucune CRITICAL corrigeable"
  done
else
  echo "== 3. analyse SAUTEE (SCAN=0)"
fi

echo "== 4. publication"
for s in "${SERVICES[@]}"; do
  docker push -q "$REG/nebula-$s:$VERSION" >/dev/null
  docker push -q "$REG/nebula-$s:sha-$SHA" >/dev/null
  printf '   %-22s %s\n' "nebula-$s" "$(docker image inspect --format '{{index .RepoDigests 0}}' "$REG/nebula-$s:$VERSION" | sed 's/.*@//')"
done

echo "== termine. Deploiement (etape distincte, declenchee a la main) :"
echo "   make deploy TAG=$VERSION      ou      make deploy TAG=sha-$SHA"
echo "   journal : $LOG"
