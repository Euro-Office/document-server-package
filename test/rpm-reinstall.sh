#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only

# Exercise the actual %post decisions without installing DocumentServer or touching
# a real database. The SQL clients record the scripts they would run.
set -euo pipefail
cd "$(dirname "$0")/.."
spec=$PWD/rpm/common.spec
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
cache=$work/App_Data/cache/files/data
mkdir -p "$cache/doc" db server/schema/mysql
touch local.json
echo drop > server/schema/mysql/removetbl.sql
echo create > server/schema/mysql/createdb.sql

# Use the RPM transaction's own package list, isolated from the system database.
cat > post <<'EOF'
set -e
cd "@WORK@"
DIR=$PWD
LOCAL_CONFIG=$PWD/local.json
JSON=json
rpm() { command rpm --dbpath "$PWD/db" "$@"; }
json() {
  case "$1" in
    services.CoAuthoring.sql) echo configured ;;
    *.type) echo "$(<backend)" ;;
  esac
}
psql() {
  case "${!#}" in
    */removetbl.sql) echo drop >> sql ;;
    */createdb.sql) echo create >> sql ;;
  esac
}
mysql() {
  if [[ " $* " != *" -e "* ]]; then
    cat >> sql
  fi
}
EOF
sed -i "s|@WORK@|$work|" post
sed -n '/^IS_UPGRADE=/,/^esac$/p' "$spec" >> post
echo 'if [ "$IS_UPGRADE" = true ]; then' >> post
sed -n '/^  if ! rpm -q /,/^  fi$/p' "$spec" >> post
echo 'fi' >> post
sed -n '/^CACHE_PATH=/,/^$/p' "$spec" |
  sed "s|/var/lib/%{_ds_prefix}|$work|" >> post
grep -q removetbl.sql post
grep -Fxq "CACHE_PATH=\"$cache\"" post
echo 'echo "$1" > ran' >> post

build() {
  cat > probe.spec <<EOF
Name: eo-reinstall-probe
Version: $1
Release: $2
Summary: DocumentServer RPM transaction test
License: AGPL-3.0-only
BuildArch: noarch
%description
Fileless test package
%post -p /bin/bash
$(cat post)
%files
EOF
  rpmbuild -bb --quiet --define "_topdir $work/build" probe.spec
}

build 1 1
build 1 2
build 2 2

transaction() {
  local build=$1 expected=$2
  shift 2
  echo "$(<backend): $* $build ($expected)"
  mkdir -p "$cache/doc"
  echo pending > "$cache/doc/changes"
  : > sql
  : > ran
  rpm --dbpath "$work/db" --nodeps "$@" "build/RPMS/noarch/eo-reinstall-probe-$build.noarch.rpm"
  # A failed scriptlet need not make rpm fail.
  case "$expected" in
    install) [[ $(<ran) = 1 && ! -s sql && ! -e "$cache/doc" ]] ;;
    reinstall)
      [[ $(<ran) = 2 && ! -s sql ]]
      grep -qx pending "$cache/doc/changes" || { echo "Lost cached changes on reinstall" >&2; exit 1; }
      ;;
    upgrade)
      [[ $(<ran) = 2 && $(<sql) = $'drop\ncreate' && ! -e "$cache/doc" ]]
      ;;
  esac
}

for backend in postgres mysql; do
  echo "$backend" > backend
  transaction 1-1 install -i
  transaction 1-1 reinstall --reinstall
  transaction 1-1 reinstall -U --replacepkgs
  transaction 1-2 upgrade -U
  transaction 2-2 upgrade -U
  transaction 1-1 upgrade -U --oldpackage
  rpm --dbpath "$work/db" -e eo-reinstall-probe
done
