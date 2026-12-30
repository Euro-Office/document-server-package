#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only

# Run the rendered database and cache sections without touching system services.
set -eo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
version=1.2.3-4+deb12
m4 -D M4_PACKAGE_VERSION="$version" -D M4_PRODUCT_NAME=documentserver \
  -D M4_ONLYOFFICE_VALUE=documentserver -D M4_DS_ADMINPANEL_ENABLE=0 \
  deb/template/postinst.m4 > "$work/postinst"

sed -n '/^OLD_VERSION=/,/^create_local_configs()/{ /^create_local_configs()/!p; }
        /^install_db()/,/^save_db_params()/{ /^save_db_params()/!p; }' "$work/postinst" > "$work/db"
sed -n '/^[[:space:]]*CACHE_PATH=/,/^$/p' "$work/postinst" > "$work/cache"
grep -Fq 'CACHE_PATH="${APP_DIR}/App_Data/cache/files/data"' "$work/cache"

DIR=$work
APP_DIR=$work
JSON_BIN=true
mkdir -p "$DIR/server/schema/mysql"
echo drop > "$DIR/server/schema/mysql/removetbl.sql"
echo create > "$DIR/server/schema/mysql/createdb.sql"
cache=$APP_DIR/App_Data/cache/files/data/doc
psql() {
  case "${!#}" in
    */removetbl.sql) echo drop >> "$work/sql" ;;
    */createdb.sql) echo create >> "$work/sql" ;;
  esac
}
mysql() {
  case "${!#}" in
    ';') return 0 ;;
    'SHOW DATABASES;') echo "$DB_NAME" ;;
    *) cat >> "$work/sql" ;;
  esac
}

check() (
  echo "$1: configure ${2:-fresh}, cluster=$3"
  # dpkg passes the most recently configured version as the second argument.
  source "$work/db" configure "$2"
  DB_TYPE=$1
  DB_NAME=docs
  CLUSTER_MODE=$3
  : > "$work/sql"
  mkdir -p "$cache"
  echo pending > "$cache/changes"
  install_db
  source "$work/cache"
  if [[ $(<"$work/sql") != "$4" ]]; then
    echo "Unexpected schema operations: $(cat "$work/sql")" >&2
    exit 1
  fi
  if [[ $5 = keep ]]; then
    grep -qx pending "$cache/changes"
  else
    test ! -e "$cache"
  fi
)

for db in postgres mysql mariadb; do
  check "$db" "$version" false create keep
  check "$db" '' false $'drop\ncreate' clear
  check "$db" 1.2.3-3+deb12 false $'drop\ncreate' clear
  check "$db" 1.2.3-4+deb11 false $'drop\ncreate' clear
  check "$db" 1.3.0-1 false $'drop\ncreate' clear
  check "$db" "$version" true create keep
  check "$db" 1.2.2-1 true create clear
  check "$db" 1.2.2-1 '' create clear
done
