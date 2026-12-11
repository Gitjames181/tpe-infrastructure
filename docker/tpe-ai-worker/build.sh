#!/usr/bin/env bash
# Build the TPE AI worker container image.
#
# Reads the authoritative pins from
# ansible/roles/tpe_ai_worker/defaults/main.yml so the image tag tracks the
# same values the role enforces at preflight. Expects the tpe-ai-stack
# checkout at ${TPE_AI_STACK_DIR:-../../../tpe-ai-stack} (or the CI-staged
# path when run from GitHub Actions) — its worker/ files are hashed into the
# content tag and copied into the build context as docker/tpe-ai-worker/helpers/.
#
# Usage:
#   ./build.sh                     # build and tag locally; prints image reference.
#   REGISTRY=ghcr.io/gitjames181 ./build.sh --push
#   TPE_AI_STACK_DIR=/path/to/tpe-ai-stack ./build.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
DEFAULTS="$REPO_ROOT/ansible/roles/tpe_ai_worker/defaults/main.yml"
STACK_DIR="${TPE_AI_STACK_DIR:-$REPO_ROOT/../tpe-ai-stack}"
REGISTRY="${REGISTRY:-ghcr.io/gitjames181}"
IMAGE_NAME="${IMAGE_NAME:-tpe-ai-worker}"

read_pin() {
  local key="$1"
  grep -E "^${key}:" "$DEFAULTS" | head -n 1 | sed -E 's/^[^:]+:[[:space:]]*"?([^"]+)"?.*$/\1/'
}

LLAMA_SHA="$(read_pin tpe_ai_llama_git_sha)"
LLAMA_VERSION="$(read_pin tpe_ai_llama_version)"
LLAMA_REPO="$(read_pin tpe_ai_llama_git_repo)"
TAILSCALE_VERSION="$(read_pin tpe_ai_tailscale_version)"
STACK_REVISION="$(read_pin tpe_ai_stack_revision)"

for name in LLAMA_SHA LLAMA_VERSION LLAMA_REPO TAILSCALE_VERSION STACK_REVISION; do
  if [ -z "${!name}" ]; then
    echo "build.sh: failed to read ${name} from ${DEFAULTS}" >&2
    exit 1
  fi
done

if [ ! -d "$STACK_DIR/worker" ]; then
  echo "build.sh: tpe-ai-stack worker/ not found at $STACK_DIR/worker" >&2
  echo "          set TPE_AI_STACK_DIR= or check out Gitjames181/tpe-ai-stack at ${STACK_REVISION}" >&2
  exit 1
fi

# Verify the on-disk stack checkout matches the pinned SHA when possible.
if git -C "$STACK_DIR" rev-parse HEAD >/dev/null 2>&1; then
  ACTUAL_SHA="$(git -C "$STACK_DIR" rev-parse HEAD)"
  if [ "$ACTUAL_SHA" != "$STACK_REVISION" ]; then
    echo "build.sh: stack checkout at $STACK_DIR is $ACTUAL_SHA, pin requires $STACK_REVISION" >&2
    exit 1
  fi
fi

# Stage helpers deterministically into the build context.
HELPERS_DIR="$SCRIPT_DIR/helpers"
rm -rf "$HELPERS_DIR"
mkdir -p "$HELPERS_DIR"
for f in bootstrap.py serve.py config.py acceptance.py model-manifest.json; do
  cp "$STACK_DIR/worker/$f" "$HELPERS_DIR/$f"
done

# Compute the content-hash tag: Dockerfile + pins + staged helper bytes.
hash_input=$(
  {
    printf '%s\n' "$LLAMA_SHA" "$LLAMA_VERSION" "$LLAMA_REPO"
    printf '%s\n' "$TAILSCALE_VERSION" "$STACK_REVISION"
    sha256sum "$SCRIPT_DIR/Dockerfile" \
              "$SCRIPT_DIR/entrypoint-check.sh" \
              "$SCRIPT_DIR/check-state-volume.py" \
              "$SCRIPT_DIR/tailscaled-up.sh" \
              "$SCRIPT_DIR/tpe-ai-model-up.sh" \
              "$SCRIPT_DIR/sshd_config.bootstrap" \
              "$SCRIPT_DIR/sshd_config.private"
    find "$SCRIPT_DIR/s6-rc.d" -type f -print0 | sort -z | xargs -0 sha256sum
    for f in "$HELPERS_DIR"/*; do
      sha256sum "$f"
    done
  }
)
TAG="$(printf '%s' "$hash_input" | sha256sum | cut -c1-12)"
IMAGE_REF="${REGISTRY}/${IMAGE_NAME}:${TAG}"

echo "build.sh: building ${IMAGE_REF}"
echo "  llama sha:      ${LLAMA_SHA}"
echo "  llama version:  ${LLAMA_VERSION}"
echo "  tailscale:      ${TAILSCALE_VERSION}"
echo "  stack revision: ${STACK_REVISION}"

BUILD_CMD=(docker buildx build --platform linux/amd64
  --build-arg "LLAMA_GIT_REPO=${LLAMA_REPO}"
  --build-arg "LLAMA_GIT_SHA=${LLAMA_SHA}"
  --build-arg "LLAMA_VERSION=${LLAMA_VERSION}"
  --build-arg "TAILSCALE_VERSION=${TAILSCALE_VERSION}"
  --tag "${IMAGE_REF}")

if [ "${1:-}" = "--push" ]; then
  BUILD_CMD+=(--push)
else
  BUILD_CMD+=(--load)
fi

BUILD_CMD+=("$SCRIPT_DIR")

"${BUILD_CMD[@]}"

echo "build.sh: ${IMAGE_REF}"
echo "build.sh: tag=${TAG}"
