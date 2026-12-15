#!/usr/bin/env bash
set -euo pipefail

glance_bin="@GLANCE_BIN@"
config_file="@CONFIG_FILE@"
out_path="$1"

"$glance_bin" --config "$config_file" config:validate
touch "$out_path"
