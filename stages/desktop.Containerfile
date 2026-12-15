# stage 5/7: KDE Plasma desktop plus the fcitx5-rime stack and shared shelf.
#
# The desktop groups come from catalog/desktop.toml, copied verbatim from the
# KDE comps environment. The component shelf and input method packages are
# flattened by lib/resolve.py; one place decides what the image contains.

ARG BASE
FROM ${BASE}

ARG GROUPS
ARG PACKAGES
ARG COMPONENT_PACKAGES
ARG IME_PACKAGES
ARG REMOVE

# ---- 1. Desktop + input method --------------------------------------------
# One transaction, weak deps left at dnf's default (on): part of a KDE session
# arrives exactly that way, and turning them off is a size decision this stage
# deliberately does not make yet.
RUN set -eux; \
    if [ -z "$GROUPS" ] && [ -z "$PACKAGES" ]; then \
      echo "No desktop groups or packages specified" >&2; \
      exit 1; \
    fi; \
    dnf5 -y install $GROUPS $PACKAGES $COMPONENT_PACKAGES $IME_PACKAGES; \
    dnf5 -y clean all

# ---- 2. Remove ------------------------------------------------------------
# Resolve every installed ibus daemon/engine/binding in one transaction so
# dnf5 can remove related dependencies consistently. ibus-libs stays because
# plasma-desktop links libibus-1.0.so.5.
RUN set -eux; \
    remove_packages=""; \
    for p in $REMOVE; do \
      if rpm -q "$p" >/dev/null 2>&1; then \
        remove_packages="$remove_packages $p"; \
      fi; \
    done; \
    if [ -n "$remove_packages" ]; then \
      dnf5 -y remove --no-autoremove $remove_packages; \
    fi; \
    dnf5 -y clean all

# ---- 3. Identity + cleanup ------------------------------------------------
# Avoid sharing a baked-in machine identity.
RUN truncate -s 0 /etc/machine-id || rm -f /etc/machine-id

RUN set -eux; \
    dnf5 -y clean all; \
    rm -f /var/log/dnf5.log* /var/log/dnf.log* /var/log/hawkey.log* /var/log/akmods/akmods.log*; \
    rm -rf /var/lib/dnf /var/cache/* /tmp/* /var/tmp/*
