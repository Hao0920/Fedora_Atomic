#!/usr/bin/env bash
# Build the configured Fedora bootc image.
#
# Flow:
#   1. resolve system.toml into validated build variables
#   2. pull the Fedora stable base image and read VERSION_ID
#   3. check and pull the configured OGC LTS kernel tag
#   4. build base -> repos -> kernel -> driver -> desktop -> ime -> update -> overlay
#   5. update every installed RPM except the protected OGC kernel family
#   6. rebuild and verify NVIDIA akmods against the final RPM transaction
#   7. rechunk, verify the bootc label, run bootc container lint, tag and push

set -euo pipefail

cd "$(dirname "$0")"

usage() {
  cat <<'USAGE'
Usage: bash build.sh [options]

  --machine NAME       machine block from system.toml
  --tag TAG            image tag (default: UTC+8 date + short git sha)
  --owner NAME         registry owner
  --push               push TAG and move the configured channel tag
  --dry-run            print the resolved assembly and exit

Environment:
  BASE                 override the configured base image
  CHUNKAH_IMAGE        override the chunkah tool image
USAGE
}

BASE_OVERRIDE="${BASE:-}"
MACHINE=""
TAG=""
OWNER=""
PUSH=0
DRY=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --machine) MACHINE="${2:?--machine needs a value}"; shift 2 ;;
    --tag) TAG="${2:?--tag needs a value}"; shift 2 ;;
    --owner) OWNER="${2:?--owner needs a value}"; shift 2 ;;
    --push) PUSH=1; shift ;;
    --dry-run) DRY=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

# ---- Resolve configuration -------------------------------------------------

RESOLVED_FILE="$(mktemp)"
trap 'rm -f "$RESOLVED_FILE"' EXIT

RESOLVE_ARGS=()
[ -n "$MACHINE" ] && RESOLVE_ARGS+=(--machine "$MACHINE")
[ -n "$OWNER" ] && RESOLVE_ARGS+=(--owner "$OWNER")

python3 lib/resolve.py "${RESOLVE_ARGS[@]}" --format shell > "$RESOLVED_FILE"

set -a
# shellcheck source=/dev/null
. "$RESOLVED_FILE"
set +a

rm -f "$RESOLVED_FILE"
trap - EXIT

if [ -n "$BASE_OVERRIDE" ]; then
  BASE="$BASE_OVERRIDE"
fi

: "${BASE:?resolver did not provide BASE}"
: "${CHANNEL:?resolver did not provide CHANNEL}"

CHUNKAH_IMAGE="${CHUNKAH_IMAGE:-quay.io/coreos/chunkah:latest}"

[ -n "$TAG" ] || TAG="$(
  TZ=Asia/Shanghai date +%Y%m%d
)-$(git rev-parse --short HEAD 2>/dev/null || echo dev)"

REGISTRY="ghcr.io/$OWNER"

printf 'machine          %s\n' "$MACHINE"
printf 'platform         %s\n' "$PLATFORM"
printf 'image            %s:%s\n' "$IMAGE" "$TAG"
printf 'channel          %s:%s\n' "$IMAGE" "$CHANNEL"
printf 'base             %s\n' "$BASE"
printf 'driver           %s (kind=%s)\n' "$DRIVER" "$DRIVER_KIND"
printf 'desktop          %s / %s\n' "$DESKTOP" "$IME"
printf 'kernel           %s (kind=%s)\n' "$KERNEL" "$KERNEL_KIND"
printf 'push             %s\n' "$PUSH"

if [ "$DRY" = 1 ]; then
  exit 0
fi

command -v podman >/dev/null 2>&1 || { echo "podman not found" >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "python3 not found" >&2; exit 1; }

retry() {
  local n="$1"; shift
  local i
  for i in $(seq 1 "$n"); do
    "$@" && return 0
    [ "$i" -lt "$n" ] && sleep $((i * 15))
  done
  return 1
}

# ---- Preflight and base release -------------------------------------------

retry 3 podman pull --platform "$PLATFORM" "$BASE" >/dev/null
BASE_IMAGE_ID="$(podman image inspect --format '{{.Id}}' "$BASE")"
BASE_DIGEST="$(podman image inspect --format '{{.Digest}}' "$BASE" 2>/dev/null || true)"
printf 'base image id    %s\n' "$BASE_IMAGE_ID"
printf 'base digest      %s\n' "${BASE_DIGEST:-unavailable}"

RELEASE="$(podman run --rm --entrypoint cat "$BASE" /usr/lib/os-release \
  | awk -F= '/^VERSION_ID=/{gsub(/"/, "", $2); print $2}')"
case "$RELEASE" in
  [0-9]*) ;;
  *) echo "cannot read VERSION_ID from base $BASE" >&2; exit 1 ;;
esac

OGC_IMAGE=""

# ---- Gate A: check only the configured OGC kernel tag ---------------------

if [ "$KERNEL_KIND" = "ogc" ]; then
  command -v curl >/dev/null 2>&1 || { echo "curl not found" >&2; exit 1; }
  OGC_REPO="ublue-os/akmods"
  OGC_IMAGE="${KERNEL_IMAGE_TEMPLATE//\{release\}/$RELEASE}"
  OGC_TAG="${OGC_IMAGE##*:}"

  TOKEN="$(curl -fsS "https://ghcr.io/token?scope=repository:${OGC_REPO}:pull" \
    | python3 -c 'import sys,json; print(json.load(sys.stdin)["token"])')"

  tag_exists() {
    local tag="$1" code
    code="$(curl -s -o /dev/null -w '%{http_code}' \
      -H "Authorization: Bearer $TOKEN" \
      -H 'Accept: application/vnd.oci.image.index.v1+json,application/vnd.docker.distribution.manifest.list.v2+json,application/vnd.oci.image.manifest.v1+json' \
      "https://ghcr.io/v2/${OGC_REPO}/manifests/${tag}")"
    [ "$code" = "200" ]
  }

  if ! tag_exists "$OGC_TAG"; then
    echo "gate A: missing OGC tag $OGC_TAG; refusing to build" >&2
    exit 1
  fi
  retry 3 podman pull --platform "$PLATFORM" "$OGC_IMAGE" >/dev/null
  OGC_IMAGE_ID="$(podman image inspect --format '{{.Id}}' "$OGC_IMAGE")"
  OGC_DIGEST="$(podman image inspect --format '{{.Digest}}' "$OGC_IMAGE" 2>/dev/null || true)"
  printf 'OGC image        %s\n' "$OGC_IMAGE"
  printf 'OGC image id     %s\n' "$OGC_IMAGE_ID"
  printf 'OGC digest       %s\n' "${OGC_DIGEST:-unavailable}"
fi

printf 'release          %s\n' "$RELEASE"

# ---- 1. Base ---------------------------------------------------------------

CUR="$REGISTRY/base:$TAG"
podman build --platform "$PLATFORM" \
  --build-arg "BASE=$BASE" \
  -t "$CUR" -f stages/base.Containerfile .

# ---- 2. Repositories -------------------------------------------------------

NEXT="$REGISTRY/repos:$TAG"
podman build --platform "$PLATFORM" \
  --build-arg "BASE=$CUR" \
  --build-arg "RELEASE=$RELEASE" \
  -t "$NEXT" -f stages/repos.Containerfile .
CUR="$NEXT"

# ---- 3. Kernel --------------------------------------------------------------

if [ "$KERNEL_KIND" = "ogc" ]; then
  NEXT="$REGISTRY/kernel-$KERNEL:$TAG"
  podman build --platform "$PLATFORM" \
    --build-arg "BASE=$CUR" \
    --build-arg "OGC_IMAGE=$OGC_IMAGE" \
    -t "$NEXT" -f stages/kernel.Containerfile .
  CUR="$NEXT"
fi

# ---- 4. Driver --------------------------------------------------------------

if [ "$DRIVER_KIND" = "nvidia" ]; then
  NEXT="$REGISTRY/driver-$DRIVER:$TAG"
  podman build --platform "$PLATFORM" \
    --build-arg "BASE=$CUR" \
    --build-arg "AKMOD_PKG=$DRIVER_AKMOD" \
    --build-arg "DRIVER_PKGS=$DRIVER_PKGS" \
    --build-arg "REQUIRE_CLOSED=$DRIVER_CLOSED" \
    -t "$NEXT" -f stages/driver.Containerfile .
  CUR="$NEXT"
fi

# ---- 5. Desktop -------------------------------------------------------------

NEXT="$REGISTRY/desktop:$TAG"
podman build --platform "$PLATFORM" \
  --build-arg "BASE=$CUR" \
  --build-arg "GROUPS=$DESKTOP_GROUPS" \
  --build-arg "PACKAGES=$PACKAGES" \
  --build-arg "COMPONENT_PACKAGES=$COMPONENT_PACKAGES" \
  --build-arg "IME_PACKAGES=$IME_PACKAGES" \
  --build-arg "REMOVE=$REMOVE" \
  -t "$NEXT" -f stages/desktop.Containerfile .
CUR="$NEXT"

# ---- 6. Resolve and install current Rime data -------------------------------

RIME_ENV_FILE="$(mktemp)"
trap 'rm -f "$RIME_ENV_FILE"' EXIT
python3 lib/resolve_rime_assets.py --format shell > "$RIME_ENV_FILE"
set -a
# The resolver shell-quotes every validated URL and digest.
# shellcheck source=/dev/null
. "$RIME_ENV_FILE"
set +a
rm -f "$RIME_ENV_FILE"
trap - EXIT

printf 'Rime Frost      %s (%s)\n' "$RIME_FROST_TAG" "$RIME_FROST_SHA256"
printf 'Wanxiang LTS    %s\n' "$WANXIANG_SHA256"

NEXT="$REGISTRY/ime:$TAG"
podman build --platform "$PLATFORM" \
  --build-arg "BASE=$CUR" \
  --build-arg "RIME_FROST_URL=$RIME_FROST_URL" \
  --build-arg "RIME_FROST_SHA256=$RIME_FROST_SHA256" \
  --build-arg "WANXIANG_URL=$WANXIANG_URL" \
  --build-arg "WANXIANG_SHA256=$WANXIANG_SHA256" \
  -t "$NEXT" -f stages/ime.Containerfile .
CUR="$NEXT"

# ---- 7. Full RPM rolling update --------------------------------------------

NEXT="$REGISTRY/update:$TAG"
podman build --platform "$PLATFORM" \
  --build-arg "BASE=$CUR" \
  --build-arg "KERNEL_KIND=$KERNEL_KIND" \
  --build-arg "DRIVER_KIND=$DRIVER_KIND" \
  --build-arg "DRIVER_CLOSED=$DRIVER_CLOSED" \
  --build-arg "AKMOD_PKG=$DRIVER_AKMOD" \
  -t "$NEXT" -f stages/update.Containerfile .
CUR="$NEXT"

# ---- 8. Overlay -------------------------------------------------------------

NEXT="$REGISTRY/overlay:$TAG"
podman build --platform "$PLATFORM" \
  --build-arg "BASE=$CUR" \
  --build-arg "FIRMWARE=$DRIVER_FIRMWARE" \
  -t "$NEXT" -f stages/overlay.Containerfile .
CUR="$NEXT"

# ---- 9. Chunkah (mandatory) -------------------------------------------------

retry 3 podman pull --platform "$PLATFORM" "$CHUNKAH_IMAGE" >/dev/null
CHUNKAH_IMAGE_ID="$(podman image inspect --format '{{.Id}}' "$CHUNKAH_IMAGE")"
CHUNKAH_DIGEST="$(podman image inspect --format '{{.Digest}}' "$CHUNKAH_IMAGE" 2>/dev/null || true)"
printf 'chunkah image id %s\n' "$CHUNKAH_IMAGE_ID"
printf 'chunkah digest   %s\n' "${CHUNKAH_DIGEST:-unavailable}"

CFG="$(mktemp)"
OUT="$(mktemp -d "$PWD/.chunkah.XXXXXX")"
cleanup_chunkah() {
  rm -rf "$OUT"
  rm -f "$CFG"
}
trap cleanup_chunkah EXIT

podman inspect "$CUR" > "$CFG"

printf 'rechunk          %s\n' "$CHUNKAH_IMAGE"

podman run --rm --platform "$PLATFORM" \
  --mount=type=image,src="$CUR",target=/chunkah \
  -v "$CFG:/chunkah-config.json:ro" \
  -v "$OUT:/run/out" \
  --entrypoint /usr/bin/chunkah \
  "$CHUNKAH_IMAGE" \
  build --verbose --compressed --compression-level 9 --max-layers 384 \
  --prune /sysroot/ \
  --label ostree.commit- --label ostree.final-diffid- --label ostree.bootable- \
  --label ostree.linux- --label rpmostree.inputhash- \
  --annotation "org.opencontainers.image.version=$TAG" \
  --config /chunkah-config.json \
  --output oci:/run/out/chunked

FINAL="$(podman pull --quiet "oci:$OUT/chunked")"

BOOTC_LABEL="$(podman image inspect "$FINAL" \
  --format '{{ index .Labels "containers.bootc" }}')"
if [ "$BOOTC_LABEL" != "1" ]; then
  echo "Chunkah output is missing required containers.bootc=1 label" >&2
  exit 1
fi

podman run --rm --entrypoint bootc "$FINAL" \
  container lint --fatal-warnings \
  --skip sysusers --skip var-tmpfiles

podman rmi "$CUR" || true
cleanup_chunkah
trap - EXIT

# ---- 10. Tags ---------------------------------------------------------------

podman tag "$FINAL" "$IMAGE:$TAG"
podman tag "$FINAL" "$IMAGE:$CHANNEL"

if [ "$PUSH" = 0 ]; then
  echo "built: $IMAGE:$TAG (not pushed)"
  echo "channel tag: $IMAGE:$CHANNEL (not pushed)"
  exit 0
fi

retry 3 podman push "$IMAGE:$TAG"
retry 3 podman push "$IMAGE:$CHANNEL"

echo "pushed: $IMAGE:$TAG"
echo "pushed: $IMAGE:$CHANNEL"
