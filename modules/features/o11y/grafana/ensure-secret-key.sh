#!/usr/bin/env bash
set -euo pipefail

secret_file="@SECRET_KEY_PATH@"
openssl_bin="@OPENSSL_BIN@"

if [[ ! -s $secret_file ]]; then
  umask 0077
  tmp_file="${secret_file}.tmp"
  "$openssl_bin" rand -hex 32 | tr -d '\n' >"$tmp_file"
  mv "$tmp_file" "$secret_file"
fi
