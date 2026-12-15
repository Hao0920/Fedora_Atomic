# stage 3/8: install the OGC LTS kernel while preserving required stock kernels.
#
# Only nvidia-legacy machines run this stage. The closed 580 driver is the last
# branch that supports Maxwell / Pascal / Volta, and it does not build against
# the newest upstream DRM API, so this image boots an OGC LTS 6.18 kernel.
#
# The kernel rpms come from the ublue akmods moving tag ogc-lts-<release> (the
# release number is substituted at build time). The cache holds kernel,
# kernel-core, kernel-modules, kernel-devel and kernel-devel-matched built for
# the same kernel version.
#
# The stock kernel is removed only when no installed package depends on any
# capability it provides. Otherwise both kernels remain installed.

ARG BASE
ARG OGC_IMAGE

FROM ${OGC_IMAGE} AS kernel-cache
FROM ${BASE}

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

COPY --from=kernel-cache /kernel-rpms /tmp/kernel-rpms

RUN set -eux; \
    kernel_install_d=/usr/lib/kernel/install.d; \
    kernel_family=( \
      kernel \
      kernel-core \
      kernel-modules \
      kernel-modules-core \
      kernel-modules-extra \
    ); \
    old_kernel_packages=(); \
    keep_old_kernel=0; \
    \
    # The base kernel's dracut and (on ostree images) rpmostree hooks must not \
    # run while we install the OGC kernel: the initramfs is generated below. \
    for hook in 05-rpmostree.install 50-dracut.install; do \
        if [ -e "$kernel_install_d/$hook" ]; then \
            mv -f "$kernel_install_d/$hook" "$kernel_install_d/$hook.bak"; \
            printf '%s\n' '#!/bin/sh' 'exit 0' > "$kernel_install_d/$hook"; \
            chmod +x "$kernel_install_d/$hook"; \
        fi; \
    done; \
    \
    # Record the exact stock kernel package instances before installing OGC. \
    for pkg in "${kernel_family[@]}"; do \
        while IFS= read -r spec; do \
            [ -n "$spec" ] && old_kernel_packages+=("$spec"); \
        done < <(rpm -q "$pkg" \
          --qf '%{NAME}-%{VERSION}-%{RELEASE}.%{ARCH}\n' 2>/dev/null || true); \
    done; \
    printf 'Stock kernel packages found: %s\n' "${#old_kernel_packages[@]}"; \
    printf '%s\n' "${old_kernel_packages[@]:-none}"; \
    \
    test -d /tmp/kernel-rpms; \
    ls -l /tmp/kernel-rpms; \
    dnf5 -y --setopt=install_weak_deps=False install \
        /tmp/kernel-rpms/kernel-[0-9]*.rpm \
        /tmp/kernel-rpms/kernel-core-*.rpm \
        /tmp/kernel-rpms/kernel-modules-*.rpm \
        /tmp/kernel-rpms/kernel-devel-*.rpm \
        /tmp/kernel-rpms/kernel-devel-matched-*.rpm; \
    \
    # Check every capability provided by every old kernel package. \
    # If a non-kernel package depends on one, preserve the stock kernel. \
    for spec in "${old_kernel_packages[@]}"; do \
        while IFS= read -r provide; do \
            [ -n "$provide" ] || continue; \
            if ! dependents="$(dnf5 repoquery --installed \
                --whatrequires="$provide" \
                --recursive \
                --queryformat='%{name}\n' 2>/dev/null | sort -u)"; then \
                echo "Could not inspect reverse dependencies for $spec ($provide)" >&2; \
                keep_old_kernel=1; \
                break 2; \
            fi; \
            while IFS= read -r dependent; do \
                [ -n "$dependent" ] || continue; \
                case " ${kernel_family[*]} " in \
                    *" $dependent "*) ;; \
                    *) \
                        echo "Keeping stock kernel: $dependent depends on $provide"; \
                        keep_old_kernel=1; \
                        break 3 \
                        ;; \
                esac; \
            done <<< "$dependents"; \
        done < <(rpm -q --provides "$spec"); \
    done; \
    \
    if [ "${#old_kernel_packages[@]}" -gt 0 ]; then \
        if [ "$keep_old_kernel" -eq 0 ]; then \
            echo "No external reverse dependencies found; asking DNF5 to remove old kernel packages"; \
            if ! dnf5 -y remove --no-autoremove "${old_kernel_packages[@]}"; then \
                echo "DNF5 refused old-kernel removal; retaining the stock kernel packages"; \
            fi; \
        else \
            echo "External reverse dependencies found; retaining the stock kernel packages"; \
        fi; \
    fi; \
    \
    # Restore the original kernel-install hooks. \
    for hook in 05-rpmostree.install 50-dracut.install; do \
        if [ -e "$kernel_install_d/$hook.bak" ]; then \
            mv -f "$kernel_install_d/$hook.bak" "$kernel_install_d/$hook"; \
        fi; \
    done; \
    \
    # Select the OGC kernel explicitly; do not rely on RPM version sorting. \
    kver="$(rpm -q kernel --qf '%{VERSION}-%{RELEASE}.%{ARCH}\n' \
      | grep -E 'ogc' | sort -V | tail -1)"; \
    test -n "$kver"; \
    echo "OGC kernel: $kver"; \
    test -d "/usr/lib/modules/$kver"; \
    test -d "/usr/lib/modules/$kver/build" || test -d "/usr/src/kernels/$kver"; \
    command -v dracut >/dev/null 2>&1; \
    initramfs="/usr/lib/modules/$kver/initramfs.img"; \
    env DRACUT_NO_XATTR=1 dracut --force --verbose "$initramfs" "$kver"; \
    test -s "$initramfs"; \
    test -s /usr/lib/bootupd/updates/EFI.json; \
    grep -q 'grub2' /usr/lib/bootupd/updates/EFI.json; \
    rm -rf /tmp/kernel-rpms; \
    dnf5 -y clean all
