#!/usr/bin/env bash
# SPDX-FileCopyrightText: Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only

# Checks that the ds-* units that use the database, broker and redis are
# ordered after the local services of every distro the packages support.
set -eu
cd "$(dirname "$0")/.."
fail=0
trap 'rm -f common/documentserver/systemd/ds-{docservice,converter,adminpanel}.service' EXIT
for s in ds-docservice ds-converter ds-adminpanel; do
  unit=common/documentserver/systemd/$s.service
  make -s -B "$unit" >/dev/null
  after=" $(sed -n 's/^After=//p' "$unit") "
  for dep in postgresql postgresql-{13..19} mariadb mysql mysqld rabbitmq-server redis-server redis valkey valkey@default; do
    [[ "$after" == *" $dep.service "* ]] || { echo "::error::$s is not ordered after $dep.service"; fail=1; }
  done
done
exit $fail
