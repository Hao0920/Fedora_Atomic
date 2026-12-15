#!/bin/sh
# Set the input method on first login.
#
# The image is built without any user, so the user-level configuration cannot
# be written at build time. This runs once per user from XDG autostart, fills
# in what the image could not, and is idempotent: an existing profile wins.
set -eu

cfg="$HOME/.config/fcitx5/profile"
if [ ! -f "$cfg" ] && [ -f /usr/libexec/fcitx5-profile ]; then
    mkdir -p "$HOME/.config/fcitx5"
    cp /usr/libexec/fcitx5-profile "$cfg"
fi
command -v fcitx5-remote >/dev/null 2>&1 && fcitx5-remote -r >/dev/null 2>&1 || true
