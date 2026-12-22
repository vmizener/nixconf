#!/usr/bin/env bash
set -euo pipefail

# In nix-user-chroot's user namespace, host root (UID 0) is unmapped and appears
# as nobody (65534), causing OpenSSH to reject /etc/ssh/ssh_config.d/* includes.
# Passing -F skips /etc/ssh/ssh_config while letting any later user -F override it.
cfg="${HOME:+${HOME}/.ssh/config}"
if [[ -z ${cfg} || ! -r ${cfg} ]]; then
	cfg="/dev/null"
fi
exec "@TARGET_BIN@" -F "${cfg}" "$@"
