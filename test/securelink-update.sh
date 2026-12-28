#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only

# Runs the rendered documentserver-update-securelink.sh against a stubbed json
# tool and checks that nginx and local.json end up with the same secret: both
# get the new one, or, when local.json cannot be written, neither does and the
# script ends with status 1.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/etc/nginx" "$work/npm" "$work/bin"
m4 -D M4_DS_PREFIX=PREFIX common/documentserver/bin/documentserver-update-securelink.sh.m4 |
  sed -e "s#/etc/PREFIX#$work/etc#g" -e "s#/var/www/PREFIX#$work#g" > "$work/update.sh"
printf '#!/bin/sh\n' > "$work/bin/chown"
chmod +x "$work/bin/chown"

fail=0
# run <json stub body> <want status> <want secret in both files>
run() {
  rm -f "$work"/etc/local.json.*
  printf '#!/bin/sh\n%s\n' "$1" > "$work/npm/json"
  chmod +x "$work/npm/json"
  printf 'set $secure_link_secret old;\n' > "$work/etc/nginx/ds.conf"
  printf '{"storage":{"fs":{"secretString":"old"}}}\n' > "$work/etc/local.json"
  status=0
  PATH="$work/bin:$PATH" SECURE_LINK_SECRET=new sh "$work/update.sh" -r false 2>/dev/null || status=$?
  [ "$status" = "$2" ] || { echo "::error::json stub '$1': status $status, want $2"; fail=1; }
  grep -qF "set \$secure_link_secret $3;" "$work/etc/nginx/ds.conf" || { echo "::error::json stub '$1': nginx lacks secret $3"; fail=1; }
  grep -qF "\"secretString\":\"$3\"" "$work/etc/local.json" || { echo "::error::json stub '$1': local.json lacks secret $3"; fail=1; }
  for f in "$work"/etc/local.json.*; do
    [ -e "$f" ] && { echo "::error::json stub '$1': temporary file left behind"; fail=1; }
  done
  return 0
}

run 'tail -n 1' 0 new
run 'exit 1' 1 old
run 'cat > /dev/null' 1 old

[ "$fail" = 0 ] && echo "securelink update OK"
exit "$fail"
