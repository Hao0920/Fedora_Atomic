# stage 2/7: third-party repositories.
#
# RPM Fusion lives here and not in the driver stage: a driver=none image still
# wants the codecs and multimedia packages that only RPM Fusion ships.
#
# RELEASE is the base image's VERSION_ID (read from /usr/lib/os-release at
# build time), e.g. 45. The repo metalink suffix follows that release number;
# nothing here pins a release.

ARG BASE

FROM ${BASE}

ARG RELEASE

RUN set -eux; \
    case "$RELEASE" in \
      [0-9]*) ;; \
      *) echo "unsupported RELEASE: $RELEASE" >&2; exit 1 ;; \
    esac; \

    command -v curl >/dev/null 2>&1 || dnf5 -y install curl-minimal; \
    install -d -m 0755 /etc/yum.repos.d /usr/share/pki/rpm-gpg; \
    rm -f /usr/share/dnf5/repos.d/rpmfusion-*.repo \
          /etc/yum.repos.d/rpmfusion-*.repo; \
    curl -fL --retry 3 --retry-all-errors \
      https://download1.rpmfusion.org/free/fedora/RPM-GPG-KEY-rpmfusion-free-fedora-2020 \
      -o /usr/share/pki/rpm-gpg/RPM-GPG-KEY-rpmfusion-free-fedora-2020; \
    curl -fL --retry 3 --retry-all-errors \
      https://download1.rpmfusion.org/nonfree/fedora/RPM-GPG-KEY-rpmfusion-nonfree-fedora-2020 \
      -o /usr/share/pki/rpm-gpg/RPM-GPG-KEY-rpmfusion-nonfree-fedora-2020; \
    grep -q 'BEGIN PGP PUBLIC KEY BLOCK' /usr/share/pki/rpm-gpg/RPM-GPG-KEY-rpmfusion-free-fedora-2020; \
    grep -q 'BEGIN PGP PUBLIC KEY BLOCK' /usr/share/pki/rpm-gpg/RPM-GPG-KEY-rpmfusion-nonfree-fedora-2020; \
    ln -sf RPM-GPG-KEY-rpmfusion-free-fedora-2020 \
      /usr/share/pki/rpm-gpg/RPM-GPG-KEY-rpmfusion-free-fedora-latest; \
    ln -sf RPM-GPG-KEY-rpmfusion-nonfree-fedora-2020 \
      /usr/share/pki/rpm-gpg/RPM-GPG-KEY-rpmfusion-nonfree-fedora-latest; \
    rpm --import /usr/share/pki/rpm-gpg/RPM-GPG-KEY-rpmfusion-free-fedora-2020; \
    rpm --import /usr/share/pki/rpm-gpg/RPM-GPG-KEY-rpmfusion-nonfree-fedora-2020; \
    printf '%s\n' \
      "[rpmfusion-free-$RELEASE]" \
      "name=RPM Fusion for Fedora $RELEASE - Free" \
      "metalink=https://mirrors.rpmfusion.org/metalink?repo=free-fedora-$RELEASE&arch=\$basearch" \
      'enabled=1' \
      'enabled_metadata=1' \
      'type=rpm-md' \
      'gpgcheck=1' \
      'gpgkey=file:///usr/share/pki/rpm-gpg/RPM-GPG-KEY-rpmfusion-free-fedora-latest' \
      '' \
      "[rpmfusion-nonfree-$RELEASE]" \
      "name=RPM Fusion for Fedora $RELEASE - Nonfree" \
      "metalink=https://mirrors.rpmfusion.org/metalink?repo=nonfree-fedora-$RELEASE&arch=\$basearch" \
      'enabled=1' \
      'enabled_metadata=1' \
      'type=rpm-md' \
      'gpgcheck=1' \
      'gpgkey=file:///usr/share/pki/rpm-gpg/RPM-GPG-KEY-rpmfusion-nonfree-fedora-latest' \
      > /etc/yum.repos.d/rpmfusion-fedora.repo; \
    dnf5 -y makecache; \
    dnf5 -y clean all
