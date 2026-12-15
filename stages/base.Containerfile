# stage 1/7: the stable Fedora bootc base image with common adaptations.
#
# Only adaptations every image needs belong here. Desktop packages, drivers
# and cleanup do not: this stage stays usable directly as the parent of the
# driver stage.
#
# Deliberately no `dnf upgrade` here. The base contents are decided by the
# upstream stable compose; to move forward, move the BASE tag/digest. Upgrading
# inside the image would make the same BASE produce different results on two
# days with no way to tell them apart.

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
