# Anaconda installer environment for the bootc-installer ISO.
# The system image itself is supplied separately as the installer payload.

ARG BASE
FROM ${BASE}

RUN set -eux; \
    dnf5 -y install \
      anaconda \
      anaconda-install-env-deps \
      anaconda-install-img-deps \
      anaconda-dracut \
      dracut-config-generic \
      dracut-network \
      net-tools \
      squashfs-tools \
      xorrisofs \
      grub2-efi-x64-cdboot \
      plymouth \
      default-fonts-core-sans \
      default-fonts-other-sans \
      google-noto-sans-cjk-fonts \
      python3-mako \
      lorax-templates-* \
      biosdevname \
      prefixdevname; \
    dnf5 -y clean all; \
    mkdir -p /boot/efi; \
    cp -ra /usr/lib/efi/*/*/EFI /boot/efi/; \
    mkdir -p /var/mnt; \
    rm -rf /var/cache/* /var/lib/dnf /tmp/* /var/tmp/*
