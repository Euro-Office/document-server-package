#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only
#
# Runs a command with a PATH that has everything of the current one except
# runuser, so that the scripts that root runs, and their tests, switch to ds
# with setpriv, as on a system without runuser.
set -eu

# ds runs tools through this PATH too.
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
chmod 755 "$dir"

IFS=: read -ra folders <<< "$PATH"
for folder in "${folders[@]}"; do
  for file in "$folder"/*; do
    name=${file##*/}
    if [ "$name" != runuser ] && [ -f "$file" ] && [ -x "$file" ] && [ ! -e "$dir/$name" ]; then
      ln -s "$file" "$dir/$name"
    fi
  done
done

if PATH=$dir command -v runuser > /dev/null || ! PATH=$dir command -v setpriv > /dev/null; then
  echo "::error::could not make a PATH with setpriv and without runuser"
  exit 1
fi

PATH=$dir "$@"
