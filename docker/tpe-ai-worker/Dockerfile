# syntax=docker/dockerfile:1.7
# TPE AI worker — container-mode image. Baked artifacts:
#   /opt/tpe-ai/llama/<version>/llama-server   (CUDA 12.8 build, SM 89/90/120)
#   /opt/tpe-ai/{bootstrap,serve,config,acceptance}.py + model-manifest.json
#   Tailscale 1.98.9 (userspace mode), openssh-server, s6-overlay.
# Vast mounts the volume at /workspace; /var/lib/tpe-ai is a compatibility
# symlink into /workspace/tpe-ai-state for the pinned worker and SSH helpers.

ARG CUDA_IMAGE_TAG=12.8.1-cudnn-devel-ubuntu24.04
ARG CUDA_RUNTIME_TAG=12.8.1-cudnn-runtime-ubuntu24.04

# ─── builder ───────────────────────────────────────────────────────────────
FROM nvidia/cuda:${CUDA_IMAGE_TAG} AS builder

ARG LLAMA_GIT_REPO=https://github.com/danielhanchen/llama.cpp.git
ARG LLAMA_GIT_SHA
ARG LLAMA_VERSION
ARG CUDA_ARCHS=89;90;120
# Bound NVCC concurrency to fit the standard GitHub-hosted runner.
ARG BUILD_JOBS=2

RUN test -n "$LLAMA_GIT_SHA" && test -n "$LLAMA_VERSION"

ENV DEBIAN_FRONTEND=noninteractive
# The devel base already contains matching CUDA headers and cuBLAS libraries.
# Installing the latest cuBLAS dev package conflicts with its held runtime.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      build-essential cmake ninja-build git ca-certificates \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /src
# A GPU-less builder has CUDA's link stub, not the host NVIDIA driver.
# Downstream shared-library links resolve its SONAME (libcuda.so.1), so give
# the linker a builder-only alias and prove that chain before the long build.
RUN <<'SH'
set -eu
stub=/usr/local/cuda/lib64/stubs
test -f "$stub/libcuda.so"
ln -sf libcuda.so "$stub/libcuda.so.1"
probe_dir="$(mktemp -d)"
trap 'rm -rf "$probe_dir"' EXIT
printf '%s\n' '#include <cuda.h>' 'int probe(void) { return (int) cuInit(0); }' > "$probe_dir/probe.c"
printf '%s\n' 'int probe(void);' 'int main(void) { return probe(); }' > "$probe_dir/main.c"
cc -shared -fPIC -I/usr/local/cuda/include "$probe_dir/probe.c" \
  -L"$stub" -lcuda -Wl,-soname,libcuda-link-probe.so -o "$probe_dir/libcuda-link-probe.so"
cc "$probe_dir/main.c" -L"$probe_dir" -lcuda-link-probe \
  -Wl,-rpath-link,"$stub" -Wl,-rpath,'$ORIGIN' -o "$probe_dir/probe"
readelf -d "$probe_dir/probe" | grep -F '$ORIGIN'
SH

RUN git init llama.cpp \
 && cd llama.cpp \
 && git remote add origin "$LLAMA_GIT_REPO" \
 && git fetch --depth 1 origin "$LLAMA_GIT_SHA" \
 && git checkout --detach FETCH_HEAD \
 && git rev-parse HEAD | tee /src/llama.sha

# The worker serves the API; OpenWebUI runs separately on rmt1.
# Disable both UI build and remote UI downloads. Validate this cheap target
# before CUDA compilation so asset failures cannot waste a full compile.
RUN cd llama.cpp \
 && cmake -S . -B build -G Ninja \
      -DCMAKE_BUILD_TYPE=Release \
      -DGGML_CUDA=ON -DGGML_NATIVE=OFF \
      -DCMAKE_CUDA_ARCHITECTURES="${CUDA_ARCHS}" \
      -DCMAKE_EXE_LINKER_FLAGS="-Wl,-rpath-link,/usr/local/cuda/lib64/stubs" \
      -DCMAKE_SHARED_LINKER_FLAGS="-Wl,-rpath-link,/usr/local/cuda/lib64/stubs" \
      -DCMAKE_INSTALL_RPATH='$ORIGIN' \
      -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON \
      -DLLAMA_CURL=OFF \
      -DLLAMA_BUILD_UI=OFF -DLLAMA_USE_PREBUILT_UI=OFF \
 && cmake --build build --target llama-ui-assets \
 && cmake --build build --target llama-server --parallel "${BUILD_JOBS}"

# Materialize an ORIGIN-local layout so the server resolves its .so neighbours
# at runtime without LD_LIBRARY_PATH or system installs.
# The binary lives alongside its .so's directly under the version dir — matches
# worker/config.py BINARY = /opt/tpe-ai/llama/current/llama-server (no bin/
# subdir), identical to the KVM role's artefact placement loop.
RUN set -eux; \
    install -d /out; \
    cp /src/llama.cpp/build/bin/llama-server /out/; \
    find /src/llama.cpp/build -maxdepth 4 -name 'lib*.so*' -exec cp -a {} /out/ \; ; \
    printf 'sha: %s\ncuda: 12.8.1\narchs: %s\nversion: %s\n' \
      "$(cat /src/llama.sha)" "$CUDA_ARCHS" "$LLAMA_VERSION" > /out/SOURCE_PIN; \
    readelf -d /out/llama-server | grep -F '$ORIGIN'; \
    test ! -e /out/libcuda.so.1; \
    LD_LIBRARY_PATH="/usr/local/cuda/lib64/stubs${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
      ldd /out/llama-server > /tmp/llama-link-check.txt; \
    cat /tmp/llama-link-check.txt; \
    if grep -q 'not found' /tmp/llama-link-check.txt; then exit 1; fi; \
    rm /tmp/llama-link-check.txt; \
    ls -la /out

# ─── runtime ───────────────────────────────────────────────────────────────
FROM nvidia/cuda:${CUDA_RUNTIME_TAG}

ARG LLAMA_VERSION
ARG TAILSCALE_VERSION=1.98.9
ARG S6_OVERLAY_VERSION=3.2.0.2

RUN test -n "$LLAMA_VERSION"

ENV DEBIAN_FRONTEND=noninteractive \
    S6_KEEP_ENV=1 \
    S6_BEHAVIOUR_IF_STAGE2_FAILS=2 \
    PATH=/opt/tpe-ai/bin:/command:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      python3 python3-pip \
      curl ca-certificates gnupg \
      libgomp1 libssl3t64 \
      iproute2 iputils-ping \
      openssh-server \
      util-linux procps \
      jq xz-utils \
 && rm -rf /var/lib/apt/lists/*

# s6-overlay direct from upstream release (not in Ubuntu repos).
RUN set -eux; \
    curl -fsSL -o /tmp/s6-noarch.tar.xz \
      "https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}/s6-overlay-noarch.tar.xz"; \
    curl -fsSL -o /tmp/s6-x86_64.tar.xz \
      "https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}/s6-overlay-x86_64.tar.xz"; \
    tar -C / -Jxpf /tmp/s6-noarch.tar.xz; \
    tar -C / -Jxpf /tmp/s6-x86_64.tar.xz; \
    rm /tmp/s6-noarch.tar.xz /tmp/s6-x86_64.tar.xz

# Pinned Tailscale client. Held so an accidental apt upgrade can't move it.
RUN set -eux; \
    curl -fsSL https://pkgs.tailscale.com/stable/ubuntu/noble.noarmor.gpg \
      -o /usr/share/keyrings/tailscale-archive-keyring.gpg; \
    curl -fsSL https://pkgs.tailscale.com/stable/ubuntu/noble.tailscale-keyring.list \
      -o /etc/apt/sources.list.d/tailscale.list; \
    apt-get update; \
    apt-get install -y --no-install-recommends "tailscale=${TAILSCALE_VERSION}"; \
    apt-mark hold tailscale; \
    rm -rf /var/lib/apt/lists/*

# Baked llama-server + helpers. Helpers are copied from the CI-staged
# tpe-ai-stack checkout (see .github/workflows/build-tpe-ai-worker-image.yml).
COPY --from=builder /out/ /opt/tpe-ai/llama/${LLAMA_VERSION}/
RUN ln -s "${LLAMA_VERSION}" /opt/tpe-ai/llama/current

COPY helpers/bootstrap.py       /opt/tpe-ai/bootstrap.py
COPY helpers/serve.py           /opt/tpe-ai/serve.py
COPY helpers/config.py          /opt/tpe-ai/config.py
COPY helpers/acceptance.py      /opt/tpe-ai/acceptance.py
COPY helpers/model-manifest.json /opt/tpe-ai/model-manifest.json
COPY entrypoint-check.sh        /opt/tpe-ai/bin/entrypoint-check.sh
COPY check-state-volume.py      /opt/tpe-ai/bin/check-state-volume.py
COPY tailscaled-up.sh           /opt/tpe-ai/bin/tailscaled-up.sh
COPY tpe-ai-model-up.sh         /opt/tpe-ai/bin/tpe-ai-model-up.sh
COPY sshd_config.bootstrap      /opt/tpe-ai/share/sshd_config.bootstrap
COPY sshd_config.private        /opt/tpe-ai/share/sshd_config.private
COPY s6-rc.d/                   /etc/s6-overlay/s6-rc.d/

RUN set -eux; \
    chmod 0755 /opt/tpe-ai/bin/entrypoint-check.sh \
               /opt/tpe-ai/bin/check-state-volume.py \
               /opt/tpe-ai/bin/tailscaled-up.sh \
               /opt/tpe-ai/bin/tpe-ai-model-up.sh \
               /opt/tpe-ai/llama/${LLAMA_VERSION}/llama-server; \
    groupadd --system tpe-ai; \
    useradd --system --no-create-home --gid tpe-ai --home-dir /var/lib/tpe-ai \
            --shell /usr/sbin/nologin tpe-ai; \
    install -d -m 0755 /opt/tpe-ai /etc/tpe-ai /workspace /run/tpe-ai /run/sshd; \
    ln -s /workspace/tpe-ai-state /var/lib/tpe-ai; \
    # /etc/ssh/sshd_config is a symlink the entrypoint oneshot re-targets per boot.
    rm -f /etc/ssh/sshd_config; \
    ln -s /opt/tpe-ai/share/sshd_config.bootstrap /etc/ssh/sshd_config; \
    # Remove default moduli regeneration triggers; host keys live on the volume.
    rm -f /etc/ssh/ssh_host_*

ENV LLAMA_VERSION=${LLAMA_VERSION} \
    TAILSCALE_VERSION=${TAILSCALE_VERSION}

EXPOSE 22 11434

ENTRYPOINT ["/init"]
