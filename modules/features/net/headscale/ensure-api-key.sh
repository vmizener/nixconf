#!/usr/bin/env bash
# Bootstraps and rotates Headplane's local Headscale API key before expiry.
# Runs in `headplane.service` `ExecStartPre` as the `headscale` user so it can
# talk to Headscale's CLI Unix socket and keep `/var/lib/headplane/api_key`
# readable by Headplane without committing rotating keys to `secrets.yaml`.
set -euo pipefail

api_key_file="@API_KEY_PATH@"
headscale_bin="@HEADSCALE_BIN@"
headscale_socket="@HEADSCALE_SOCKET@"
jq_bin="@JQ_BIN@"
max_age_seconds="@MAX_AGE_SECONDS@"
key_expiration="@KEY_EXPIRATION@"

needs_rotation=0
if [[ ! -s $api_key_file ]]; then
  needs_rotation=1
else
  now_epoch=$(date +%s)
  file_mtime=$(stat -c %Y "$api_key_file")
  if ((now_epoch - file_mtime >= max_age_seconds)); then
    needs_rotation=1
  fi
fi

if [[ $needs_rotation -eq 0 ]]; then
  exit 0
fi

# `headscale.service` is `Type=simple`, so wait briefly for its CLI socket to bind.
ready=0
for ((i = 0; i < 30; i++)); do
  if [[ -S $headscale_socket ]] && "$headscale_bin" apikeys list -o json >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 0.5
done
if [[ $ready -ne 1 ]]; then
  echo "Timed out waiting for Headscale CLI socket at $headscale_socket" >&2
  exit 1
fi

old_key=""
if [[ -s $api_key_file ]]; then
  old_key=$(tr -d '\r\n' <"$api_key_file")
fi

umask 0077
tmp_file="${api_key_file}.tmp"
new_key=$("$headscale_bin" apikeys create --expiration "$key_expiration" | tr -d '\r\n')
if [[ -z $new_key ]]; then
  echo "Headscale returned an empty API key" >&2
  exit 1
fi
printf '%s' "$new_key" >"$tmp_file"
mv "$tmp_file" "$api_key_file"

# Best-effort revoke only the previous Headplane-managed key so rotated tokens do not pile up.
if [[ -n $old_key && $old_key != "$new_key" ]]; then
  old_prefix=$(
    # shellcheck disable=SC2016
    "$headscale_bin" apikeys list -o json 2>/dev/null |
      "$jq_bin" -r --arg key "$old_key" '
          [.. | objects | .prefix? // empty | select(type == "string" and ($key | startswith(.)))]
          | first // empty
        ' || true
  )
  if [[ -n $old_prefix ]]; then
    "$headscale_bin" apikeys expire --prefix "$old_prefix" >/dev/null 2>&1 || true
  fi
fi
