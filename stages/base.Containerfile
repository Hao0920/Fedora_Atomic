# stage 1/8: the stable Fedora bootc base image with common adaptations.
#
# Only adaptations every image needs belong here. Desktop packages, drivers
# and cleanup do not: this stage stays usable directly as the parent of the
# driver stage.
#
# The full installed-RPM update is deliberately performed after all component
# stages in stages/update.Containerfile, so the NVIDIA module can be rebuilt
# against the final userspace transaction.

ARG BASE=quay.io/fedora/fedora-bootc:latest
FROM ${BASE}

LABEL containers.bootc=1

RUN set -eux; \
    # /opt -> /var/opt: / is read-only, writes under /opt would fail. Written
    # idempotently so an upstream symlink later would not break the build.
    if [ ! -L /opt ]; then rmdir /opt; fi; \
    ln -sfnT /var/opt /opt; \
    test -L /opt; \
    # a few %post scripts still write to /var/roothome
    mkdir -p /var/roothome
