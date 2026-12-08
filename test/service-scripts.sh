#!/usr/bin/env bash
# SPDX-FileCopyrightText: Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only

# Runs the "restart dependent services" loops of the rendered deb postinst and
# the rpm %post against a stubbed systemctl and checks which units get enabled
# or restarted on a fresh install and on upgrades.
set -eu
cd "$(dirname "$0")/.."
make -s -B deb/build/debian/postinst >/dev/null
units=$(mktemp -d)
trap 'rm -rf "$units"' EXIT
for s in ds-docservice ds-converter ds-metrics ds-example ds-adminpanel; do touch "$units/$s.service"; done

services=$(sed -n 's/^PACKAGE_SERVICES ?= //p' Makefile)
deb=$(awk '/# restart dependent services/{p=1} p&&/service nginx restart/{exit} p' deb/build/debian/postinst |
  sed -e '1,2d' -e "s#/usr/lib/systemd/system#$units#g")
rpm=$(sed -n '/^#restart dependent services/,/^if systemctl is-active --quiet nginx/p' rpm/common.spec | sed '$d' |
  sed -e "s#%{package_services}#$services#g" -e 's#%{?adminpanel:ds-adminpanel}#ds-adminpanel#g' -e "s#/usr/lib/systemd/system#$units#g")

# run <script> <enabled units> <active units> <IS_UPGRADE>: prints the systemctl enable/restart calls
run() {
  ENABLED=" $2 " ACTIVE=" $3 " IS_UPGRADE=$4 bash -c '
    log=""
    systemctl() {
      [ "$1" = --quiet ] && shift
      [ "${2:-}" = --quiet ] && set -- "$1" "$3"
      case $1 in
        enable) log="$log enable:$2" ;;
        restart) log="$log restart:$2" ;;
        is-active) [[ "$ACTIVE" == *" $2 "* ]] ;;
        is-enabled) [[ "$ENABLED" == *" $2 "* ]] ;;
      esac
    }
    '"$1"'
    echo "$log "'
}

fail=0
expect() { # <label> <log> <has|lacks> <call>
  local found=lacks
  [[ "$2" == *" $4 "* ]] && found=has
  [ "$found" = "$3" ] && return
  echo "::error::$1: want $3 '$4', got:$2"
  fail=1
}

base="ds-docservice ds-converter"
log=$(run "$deb" "" "" false)
expect "deb fresh install" "$log" lacks enable:ds-metrics
expect "deb fresh install" "$log" lacks restart:ds-metrics
log=$(run "$rpm" "" "" false)
expect "rpm fresh install" "$log" has enable:ds-docservice
expect "rpm fresh install" "$log" lacks restart:ds-docservice
expect "rpm fresh install" "$log" lacks enable:ds-metrics
expect "rpm fresh install" "$log" lacks restart:ds-metrics

for pkg in deb rpm; do
  log=$(run "${!pkg}" "$base ds-metrics" "$base ds-metrics" true)
  expect "$pkg upgrade with ds-metrics running" "$log" has restart:ds-docservice
  expect "$pkg upgrade with ds-metrics running" "$log" has restart:ds-metrics
  log=$(run "${!pkg}" "$base" "$base" true)
  expect "$pkg upgrade with ds-metrics disabled" "$log" lacks enable:ds-metrics
  expect "$pkg upgrade with ds-metrics disabled" "$log" lacks restart:ds-metrics
done

log=$(run "$deb" "$base ds-example" "$base" true)
expect "deb upgrade with ds-example enabled but stopped" "$log" has restart:ds-example

[ "$fail" = 0 ] && echo "service scripts: ok"
exit "$fail"
