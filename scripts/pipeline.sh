#!/usr/bin/env bash
# Chaine d'integration Nebula : construit, analyse, tague, publie. NE DEPLOIE PAS.
#   make pipeline VERSION=v1.0.0     (depuis le poste ; s execute SUR LE MANAGER)
#
# Ou construire : sur nebula-manager. C est lui qui a le code (/vagrant) et qui
# pousse ; les workers ne construisent jamais, ils tirent (aide-memoire, p. 1).
#
# Regles appliquees :
#   - on ne publie que du code COMMITE : le tag sha-<commit> doit designer
#     exactement ce qui a ete construit ;
#   - deux tags par image : vX.Y.Z (lisible) et sha-<commit> (tracable) ;
#     jamais latest ;
#   - un tag de version deja publie ne se reecrit pas (tags immuables) ;
#   - analyse de vulnerabilites BLOQUANTE (CRITICAL corrigeables) avant push ;
#   - le deploiement (scripts/deploy.sh) reutilise ces images bit pour bit.
set -euo pipefail
cd "$(dirname "$0")/.."
export MSYS_NO_PATHCONV=1

# Le nom contient l adresse du registry, resolue par la machine QUI TIRE :
# manager:5000 et jamais localhost:5000 (sur un worker, localhost = lui-meme).
REG=${REGISTRY:-manager:5000}
SERVICES=(comptes publications worker-medias)
TRIVY=aquasec/trivy:0.67.2
die() { echo "!! $*" >&2; exit 1; }

VERSION=${1:-$(git describe --tags --exact-match 2>/dev/null || true)}
[[ $VERSION =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "version attendue au format vX.Y.Z (recu : '${VERSION}')"
[ -z "$(git status --porcelain)" ] || die "arbre de travail non propre : commitez avant de publier"
SHA=$(git rev-parse --short=7 HEAD)
FULL=$(git rev-parse HEAD)

mkdir -p logs
LOG="logs/pipeline-$VERSION-sha-$SHA.log"
exec > >(tee "$LOG") 2>&1
echo "== pipeline $VERSION / commit $FULL / $(date -Iseconds)"

AUTH="nebula:$(cat .secrets/registry_password)"
existe() {  # existe <depot> <tag> : le tag est-il deja publie ?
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
    "./services/$s" >/dev/null
  echo "   $REG/nebula-$s:$VERSION  +  sha-$SHA"
done

if [ "${SCAN:-1}" = 1 ]; then
  echo "== 3. analyse de vulnerabilites (bloquante : CRITICAL corrigeables)"
  for s in "${SERVICES[@]}"; do
    # Le rapport n'est affiche qu'en cas d'echec : sinon il noie le journal.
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
