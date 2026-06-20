#!/bin/sh
# Installs/removes the passwordless sudoers rule for DropStop.
# Run as root (the app invokes it once via an admin-privileges prompt).
#
#   dropstop-setup.sh install <username>
#   dropstop-setup.sh remove
#
# The rule allows ONLY the two exact commands the app needs:
#   /sbin/ifconfig awdl0 down
#   /sbin/ifconfig awdl0 up
set -eu

ACTION="${1:-}"
DEST="/etc/sudoers.d/dropstop"

case "$ACTION" in
  install)
    USER_NAME="${2:-}"
    # Defense in depth — the app already validates, but never trust input run as root.
    case "$USER_NAME" in
      "" | *[!a-zA-Z0-9_-]*)
        echo "dropstop-setup: invalid username" >&2
        exit 2
        ;;
    esac

    TMP="$(mktemp)"
    printf '%s ALL=(root) NOPASSWD: /sbin/ifconfig awdl0 down, /sbin/ifconfig awdl0 up\n' "$USER_NAME" > "$TMP"

    # Validate BEFORE moving into place so a bad file can never break sudo.
    if /usr/sbin/visudo -cf "$TMP" >/dev/null 2>&1; then
      /usr/bin/install -m 0440 -o root -g wheel "$TMP" "$DEST"
      rm -f "$TMP"
      echo "dropstop-setup: installed $DEST"
    else
      rm -f "$TMP"
      echo "dropstop-setup: sudoers validation failed; nothing installed" >&2
      exit 1
    fi
    ;;

  remove)
    rm -f "$DEST"
    echo "dropstop-setup: removed $DEST"
    ;;

  *)
    echo "usage: $0 install <username> | remove" >&2
    exit 2
    ;;
esac
