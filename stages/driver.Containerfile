# stage 4/7: NVIDIA 580 closed driver block.

ARG BASE
FROM ${BASE}

ARG AKMOD_PKG
ARG DRIVER_PKGS
ARG REQUIRE_CLOSED=0

RUN set -eux; \
    install -d /usr/lib/modules-load.d; \
    printf '%s\n' nvidia_drm nvidia_uvm > /usr/lib/modules-load.d/nvidia.conf; \
    case "$REQUIRE_CLOSED" in \
      0|1) ;; \
      *) echo "REQUIRE_CLOSED must be 0 or 1" >&2; exit 1 ;; \
    esac

# RPM Fusion is configured by stages/repos.Containerfile. Verify it is here
# instead of silently installing an NVIDIA driver without a repo behind it.
RUN set -eux; \
    test -f /etc/yum.repos.d/rpmfusion-fedora.repo; \
    grep -q '^\[rpmfusion-free-' /etc/yum.repos.d/rpmfusion-fedora.repo; \
    grep -q '^\[rpmfusion-nonfree-' /etc/yum.repos.d/rpmfusion-fedora.repo

# Compile the NVIDIA kernel module for the kernel included in the image.
RUN set -eux; \
    trap 'rc=$?; [ "$rc" -eq 0 ] || { echo "== build failed rc=$rc =="; tail -n 200 /var/cache/akmods/*/*.log 2>/dev/null || true; }' EXIT; \
    kver="$(rpm -q kernel --qf '%{VERSION}-%{RELEASE}.%{ARCH}\n' | sort -V | tail -1)"; \
    test -n "$kver"; \
    echo "kernel: $kver"; \
    test -d "/usr/lib/modules/$kver"; \
    module_dir_count="$(find /usr/lib/modules -mindepth 1 -maxdepth 1 -type d | wc -l)"; \
    test "$module_dir_count" -eq 1; \
    initramfs="/usr/lib/modules/$kver/initramfs.img"; \
    test -f "$initramfs"; \
    command -v dracut >/dev/null 2>&1; \
    command -v lsinitrd >/dev/null 2>&1; \
    dnf5 -y --setopt=install_weak_deps=False install akmods kmodtool; \
    if rpm -q "kernel-devel-$kver" >/dev/null 2>&1; then \
        echo "kernel-devel-$kver already installed (OGC kernel)"; \
    else \
        dnf5 -y --setopt=install_weak_deps=False install "kernel-devel-$kver"; \
    fi; \
    getent passwd akmods >/dev/null || systemd-sysusers /usr/lib/sysusers.d/akmods.conf; \
    install -d /usr/lib/rpm/macros.d; \
    rm -f /usr/lib/rpm/macros.d/macros.nvidia-closed; \
    if [ "$REQUIRE_CLOSED" = 1 ]; then \
        echo '%_without_kmod_nvidia_detect 1' > /usr/lib/rpm/macros.d/macros.nvidia-closed; \
        test "$(rpm --eval '%{?_without_kmod_nvidia_detect}')" = 1; \
        echo "NVIDIA module selection: forced closed"; \
    else \
        test -z "$(rpm --eval '%{?_without_kmod_nvidia_detect}')"; \
        echo "NVIDIA module selection: RPM Fusion automatic detection"; \
    fi; \
    install -d -o akmods -g akmods /run/akmods; \
    dnf5 -y --setopt=install_weak_deps=False install $AKMOD_PKG $DRIVER_PKGS; \
    rpm -q xorg-x11-drv-nvidia-580xx-power; \
    for unit in nvidia-suspend.service nvidia-resume.service nvidia-hibernate.service; do \
        test -f "/usr/lib/systemd/system/$unit"; \
    done; \
    akmods --force --kernels "$kver"; \
    nvidia_module="$(find "/usr/lib/modules/$kver/extra" -type f -name 'nvidia.ko*' -print -quit)"; \
    test -n "$nvidia_module"; \
    module_license="$(modinfo -F license "$nvidia_module")"; \
    echo "NVIDIA core module: $nvidia_module"; \
    echo "NVIDIA module license: $module_license"; \
    case "$module_license" in \
      NVIDIA) ;; \
      "Dual MIT/GPL") \
        if [ "$REQUIRE_CLOSED" = 1 ]; then \
            echo "this driver branch requires a closed NVIDIA module, but an open module was built" >&2; \
            exit 1; \
        fi; \
        ;; \
      *) \
        echo "unrecognized NVIDIA module license: $module_license" >&2; \
        exit 1; \
        ;; \
    esac; \
    if [ "$REQUIRE_CLOSED" = 1 ]; then test "$module_license" = NVIDIA; fi; \
    depmod -a "$kver"; \
    install -d /etc/dracut.conf.d; \
    # Same basename as RPM Fusion's /usr/lib config: /etc replaces that file.
    # This deliberately chooses early NVIDIA module inclusion in initramfs.
    printf '%s\n' \
      'add_drivers+=" nvidia nvidia_modeset nvidia_drm nvidia_uvm "' \
      > /etc/dracut.conf.d/99-nvidia-dracut.conf; \
    echo "Rebuilding initramfs for kernel $kver"; \
    env DRACUT_NO_XATTR=1 dracut --force --verbose "$initramfs" "$kver"; \
    test -s "$initramfs"; \
    for module in nvidia nvidia_modeset nvidia_drm nvidia_uvm; do \
        alt="$(printf '%s' "$module" | tr '_' '-')"; \
        if ! lsinitrd "$initramfs" | grep -Eq "/(${module}|${alt})\.ko(\.(xz|zst|gz))?$"; then \
            echo "initramfs is missing NVIDIA module: $module (tried $alt.ko too)" >&2; \
            exit 1; \
        fi; \
    done; \
    echo "NVIDIA modules verified in initramfs"; \
    for pkg in akmods kmodtool kernel-devel-matched "kernel-devel-$kver" \
               gcc cpp make rpm-build; do \
        if rpm -q "$pkg" >/dev/null 2>&1; then \
            rpm -e --nodeps "$pkg"; \
        fi; \
    done; \
    rm -rf /run/akmods /var/cache/akmods /usr/lib/rpm/macros.d/macros.nvidia-closed; \
    dnf5 -y clean all
