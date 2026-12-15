# stage 7/7: static configuration, first-login scripts and the update timer.
#
# Whatever sits in overlay/ is added to the image, path for path. This stage is
# last, so it can overwrite a file from any earlier stage.
#
# bootc rules: mutable state outside /usr is not the image's business.
#   /usr/lib/...  rolls with the image, replaced on every upgrade
#   /etc/...      three-way merged on upgrade, edited files get an .rpmnew
# Prefer /usr/lib over /etc whenever both would work.

ARG BASE
FROM ${BASE}

COPY overlay/ /

RUN set -eux; \
    chmod 755 /usr/libexec/im-default.sh /usr/libexec/xdg-dirs.sh; \
    test -f /usr/lib/environment.d/90-fcitx5.conf; \
    test -f /etc/xdg/autostart/00-im-default.desktop; \
    test -f /etc/xdg/autostart/10-xdg-dirs.desktop; \
    test -f /usr/lib/modprobe.d/99-nvidia.conf; \
    test -f /etc/flatpak/remotes.d/flathub.flatpakrepo; \
    systemctl enable bootc-fetch-apply-updates.timer

# bootc lint: /boot, /run and /tmp are runtime-owned locations. Package
# scriptlets may leave kernel metadata or empty state directories there; the
# final image must not carry them. The kernel and initramfs stay in
# /usr/lib/modules/$kver, where bootc reads them during install/update.
#
# Keep the paths injected by podman/buildah for build-time DNS/container
# metadata: these are bind mounts, not packaged image state, and bootc lint
# already ignores them. Deleting them here fails with EBUSY.
RUN set -eux; \
    find /boot -mindepth 1 -maxdepth 1 ! -name EFI -exec rm -rf {} +; \
    find /run -mindepth 1 -maxdepth 1 \
      ! -path /run/.containerenv \
      ! -path /run/systemd \
      -exec rm -rf {} +; \
    find /tmp -mindepth 1 -maxdepth 1 -exec rm -rf {} +; \
    rm -rf /var/tmp/*
