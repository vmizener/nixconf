#!/usr/bin/env bash
# Restarts `headplane.service` when its local Headscale API key is missing or
# older than `MAX_AGE_SECONDS` so `ExecStartPre` mints a fresh key and reloads it.
set -euo pipefail

api_key_file="@API_KEY_PATH@"
max_age_seconds="@MAX_AGE_SECONDS@"
systemctl_bin="@SYSTEMCTL_BIN@"

if ! "$systemctl_bin" is-active --quiet headplane.service; then
  exit 0
fi

if [[ ! -s $api_key_file ]]; then
  exec "$systemctl_bin" restart headplane.service
fi

now_epoch=$(date +%s)
file_mtime=$(stat -c %Y "$api_key_file")
if ((now_epoch - file_mtime >= max_age_seconds)); then
  exec "$systemctl_bin" restart headplane.service
fi
