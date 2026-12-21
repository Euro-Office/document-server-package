#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only

# The admin panel saves uploaded fonts in $EO_ROOT/../Data/custom-fonts, and the
# font script reads them from Data/custom-fonts next to its own DIR. Renders the
# admin panel unit and the font script for two prefixes and checks that the unit
# sets EO_ROOT to that DIR, so the fonts end up where the script looks for them.
set -eu
cd "$(dirname "$0")/.."

fail=0
for prefix in euro-office/documentserver nextcloud-office/documentserver; do
  root=$(m4 -D M4_DS_PREFIX="$prefix" common/documentserver/systemd/ds-adminpanel.service.m4 |
    sed -n 's/^Environment=//p' | tr ' ' '\n' | sed -n 's/^EO_ROOT=//p')
  dir=$(m4 -D M4_DS_PREFIX="$prefix" common/documentserver/bin/documentserver-generate-allfonts.sh.m4 |
    sed -n 's/^DIR="\(.*\)"$/\1/p')
  if [ -z "$root" ] || [ "$root" != "$dir" ]; then
    echo "::error::$prefix: the admin panel unit sets EO_ROOT '$root', the font script uses '$dir'"
    fail=1
  fi
done

[ "$fail" = 0 ] && echo "admin panel fonts path OK"
exit "$fail"
