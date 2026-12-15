# stage 7/8: roll every installed RPM, then rebuild kernel-coupled modules.
#
# For the OGC kernel, the entire kernel* package family is deliberately
# excluded: OGC owns the kernel and matching kernel-devel ABI. Every other
# installed RPM from Fedora and enabled RPM Fusion is upgraded to the newest
# available compatible version. NVIDIA akmods are rebuilt after that final
# userspace transaction, against the exact retained OGC kernel.

ARG BASE
FROM ${BASE}

ARG KERNEL_KIND=stock
ARG DRIVER_KIND=none
ARG DRIVER_CLOSED=0
ARG AKMOD_PKG=akmod-nvidia-580xx

RUN set -eux; \
    rpm -qa --qf '%{NAME}.%{ARCH} %{VERSION}-%{RELEASE}\n' | sort > /tmp/rpm-before-update.txt; \
    case "$KERNEL_KIND" in \
      ogc) \
        echo "Full RPM update; protecting OGC kernel and matching devel packages"; \
        dnf5 -y upgrade --best --refresh --exclude='kernel*' \
        ;; \
      stock) \
        echo "Full RPM update including the stock Fedora kernel"; \
        dnf5 -y upgrade --best --refresh \
        ;; \
      *) echo "unsupported KERNEL_KIND: $KERNEL_KIND" >&2; exit 1 ;; \
    esac; \
    rpm -qa --qf '%{NAME}.%{ARCH} %{VERSION}-%{RELEASE}\n' | sort > /tmp/rpm-after-update.txt; \
    dnf5 check; \
    echo "RPM changes from final full-upgrade transaction:"; \
    diff -u /tmp/rpm-before-update.txt /tmp/rpm-after-update.txt || test "$?" -eq 1; \
    case "$DRIVER_KIND" in \
      none) echo "No out-of-tree NVIDIA module to rebuild" ;; \
      nvidia) \
        test "$KERNEL_KIND" = ogc || { echo "NVIDIA currently requires the single-kernel OGC build path" >&2; exit 1; }; \
        test "$DRIVER_CLOSED" = 0 || test "$DRIVER_CLOSED" = 1; \
        kver="$(rpm -q kernel --qf '%{VERSION}-%{RELEASE}.%{ARCH}\n' | sort -V | tail -1)"; \
        test -n "$kver"; \
        test "$(find /usr/lib/modules -mindepth 1 -maxdepth 1 -type d | wc -l)" -eq 1; \
        test -d "/usr/lib/modules/$kver"; \
        test -d "/usr/lib/modules/$kver/build" || test -d "/usr/src/kernels/$kver"; \
        rpm -q "$AKMOD_PKG"; \
        rpm -q "kernel-devel-$kver"; \
        getent passwd akmods >/dev/null; \
        echo "Rebuilding NVIDIA akmods after all RPM updates for kernel $kver"; \
        akmods --force --kernels "$kver"; \
        nvidia_module="$(find "/usr/lib/modules/$kver/extra" -type f -name 'nvidia.ko*' -print -quit)"; \
        test -n "$nvidia_module"; \
        module_license="$(modinfo -F license "$nvidia_module")"; \
        module_vermagic="$(modinfo -F vermagic "$nvidia_module")"; \
        echo "Final NVIDIA module: $nvidia_module"; \
        echo "Final NVIDIA module license: $module_license"; \
        echo "Final NVIDIA module vermagic: $module_vermagic"; \
        case "$module_license" in \
          NVIDIA) ;; \
          "Dual MIT/GPL") \
            if [ "$DRIVER_CLOSED" = 1 ]; then \
              echo "closed NVIDIA module required, but an open module was built" >&2; exit 1; \
            fi ;; \
          *) echo "unrecognized NVIDIA module license: $module_license" >&2; exit 1 ;; \
        esac; \
        if [ "$DRIVER_CLOSED" = 1 ]; then test "$module_license" = NVIDIA; fi; \
        test "${module_vermagic%% *}" = "$kver"; \
        depmod -a "$kver"; \
        initramfs="/usr/lib/modules/$kver/initramfs.img"; \
        test -s "$initramfs"; \
        env DRACUT_NO_XATTR=1 dracut --force --verbose "$initramfs" "$kver"; \
        test -s "$initramfs"; \
        for module in nvidia nvidia_modeset nvidia_drm nvidia_uvm; do \
          alt="$(printf '%s' "$module" | tr '_' '-')"; \
          if ! lsinitrd "$initramfs" | grep -Eq "/(${module}|${alt})\.ko(\.(xz|zst|gz))?$"; then \
            echo "final initramfs is missing NVIDIA module: $module" >&2; exit 1; \
          fi; \
        done; \
        echo "Final NVIDIA modules verified in initramfs"; \
        for pkg in akmods kmodtool kernel-devel-matched "kernel-devel-$kver" \
                   gcc cpp make rpm-build; do \
          if rpm -q "$pkg" >/dev/null 2>&1; then rpm -e --nodeps "$pkg"; fi; \
        done; \
        rm -rf /run/akmods /var/cache/akmods /usr/lib/rpm/macros.d/macros.nvidia-closed \
          /tmp/rpm-before-update.txt /tmp/rpm-after-update.txt; \
        dnf5 -y clean all \
        ;; \
      *) echo "unsupported DRIVER_KIND: $DRIVER_KIND" >&2; exit 1 ;; \
    esac; \
    rm -f /var/log/dnf5.log* /var/log/dnf.log* /var/log/hawkey.log* \
      /var/log/akmods/akmods.log*; \
    rm -rf /tmp/* /var/tmp/* /var/cache/* /var/lib/dnf
