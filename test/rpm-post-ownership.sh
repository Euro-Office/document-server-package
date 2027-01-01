#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only
#
# The rpm package installs the nginx configuration that root loads, and its
# %post runs as root over folders that ds writes to. Checks that the package
# gives the nginx configuration and the database schema files to root and that
# an upgrade hands back what older packages gave to ds. Older packages also
# gave the schema files to ds, and rpm may keep an unchanged file on an
# upgrade, so %pre deletes them on an upgrade for rpm to install new ones.
set -eu
cd "$(dirname "$0")/.."

spec=rpm/common.spec
fail=0
error() {
  echo "::error::$1"
  fail=1
}

# 1. Every nginx configuration file in %files is root owned.
nginx_files=$(awk '/^%files/{p=1; next} /^%pre/{p=0} p' "$spec" | grep '_sysconfdir}/%{_ds_prefix}.*/nginx/' || true)
if [ -z "$nginx_files" ]; then
  error "no nginx configuration found in %files of $spec"
fi
while IFS= read -r line; do
  [ -n "$line" ] || continue
  case $line in
    *"%attr("*", root, root)"*) ;;
    *) error "not root owned in %files: $line" ;;
  esac
done <<< "$nginx_files"

# 2. The database schema files that root feeds to psql and mysql are root
# owned together with their folders: one %attr line for the folder, not %dir,
# so that it covers everything in it.
if ! awk '/^%files/{p=1; next} /^%pre/{p=0} p' "$spec" |
  grep -q -E '^%attr\([^,]+, root, root\) %\{_localstatedir\}/www/%\{_ds_prefix\}/server/schema$'; then
  error "the database schema folder is not root owned with all in it in %files of $spec"
fi

# 3. ds may run the json tool, with which the font script reads the font
# replacements as ds, but not change it: root runs it too.
if ! awk '/^%files/{p=1; next} /^%pre/{p=0} p' "$spec" |
  grep -q -E '^%attr\(755, root, root\) %\{_localstatedir\}/www/%\{_ds_prefix\}/npm/json$'; then
  error "npm/json is not root owned with mode 755 in %files of $spec"
fi

if [ "$(id -u)" != "0" ] || ! id ds > /dev/null 2>&1; then
  echo "skip: the %post cases need root and a ds account"
  exit "$fail"
fi

# %pre wants every folder above the install folder to be root's and closed to
# others, which /tmp is not, so the tree is made in /run.
root=$(mktemp -d /run/rpm-post-ownership.XXXXXX)
trap 'rm -rf "$root"' EXIT
chmod 755 "$root"
etc="$root/etc"

# 4. On an upgrade, %post gives the nginx configuration back to root and
# closes it to others.
post_nginx=$(grep -E '^\s*find %\{_sysconfdir\}/%\{_ds_prefix\}\*/nginx ' "$spec" || true)
if [ -z "$post_nginx" ]; then
  error "%post of $spec does not give the nginx configuration back to root"
else
  mkdir -p "$etc/ds/nginx/includes" "$etc/ds-example/nginx/includes"
  for f in "$etc/ds/nginx/ds.conf" "$etc/ds/nginx/ds-ssl.conf.tmpl" "$etc/ds/nginx/includes/ds-common.conf" \
    "$etc/ds-example/nginx/includes/ds-example.conf"; do
    echo "# test" > "$f"
    chown ds:ds "$f"
    chmod 440 "$f"
  done
  # ds made two of its files writable for others.
  chmod 666 "$etc/ds/nginx/ds.conf"
  chmod 664 "$etc/ds/nginx/includes/ds-common.conf"
  touch "$root/elsewhere"
  chown ds:ds "$root/elsewhere"
  chmod 666 "$root/elsewhere"
  ln -s "$root/elsewhere" "$etc/ds/nginx/includes/link.conf"
  bash -c "${post_nginx//%\{_sysconfdir\}\/%\{_ds_prefix\}/$etc/ds}"
  for f in "$etc/ds/nginx/ds.conf" "$etc/ds/nginx/ds-ssl.conf.tmpl" "$etc/ds/nginx/includes/ds-common.conf" \
    "$etc/ds-example/nginx/includes/ds-example.conf"; do
    [ "$(stat -c %U:%G "$f")" = root:root ] || error "still owned by $(stat -c %U:%G "$f") after %post: $f"
  done
  while IFS= read -r f; do
    error "still writable for others after %post: $f"
  done < <(find "$etc" ! -type l -perm /022)
  [ "$(stat -c %U:%a "$root/elsewhere")" = ds:666 ] || error "%post followed a link in the nginx configuration"
fi

# 5. On an upgrade, %pre makes the schema folders root's and closed to others
# and deletes the schema files that root reads, also one that is still open
# for writing. It leaves a folder that is a link as it is.
www="$root/www"
stubs="$root/stubs"
mkdir -p "$stubs"
for tool in getent groupadd useradd usermod systemctl documentserver-prepare4shutdown.sh; do
  printf '#!/bin/sh\nexit 0\n' > "$stubs/$tool"
  chmod 755 "$stubs/$tool"
done
pre=$(awk '/^%pre$/ {p=1; next} /^%post$/ {exit} p' "$spec" |
  sed -e "s|%{_localstatedir}/www/%{_ds_prefix}|$www|g" -e "s|%{package_services}|ds-docservice|g")
if ! printf '%s\n' "$pre" | grep -q schema; then
  error "%pre of $spec does not clean up the schema files"
fi
# The tree as an older package left it: all of it ds's and open to all.
make_schema() {
  local db
  rm -rf "$www" "$root/linked" "$root/other" "$root/data" "$root/open"
  chmod 755 "$root"
  for db in postgresql mysql; do
    mkdir -p "$www/server/schema/$db/upgrade"
    echo "-- package" > "$www/server/schema/$db/createdb.sql"
    echo "-- package" > "$www/server/schema/$db/removetbl.sql"
    echo "-- package" > "$www/server/schema/$db/upgrade/upgradev1.sql"
  done
  chown -R ds:ds "$www"
  find "$www" -type d -exec chmod 777 {} +
}
# run_pre <case> <argument>: runs %pre with sh, as rpm does.
run_pre() {
  PATH="$stubs:$PATH" sh -c "$pre" sh "$2" > "$root/out" 2>&1 || error "$1: %pre stopped: $(cat "$root/out")"
}
schema_gone() {
  local db f
  for db in postgresql mysql; do
    for f in createdb removetbl; do
      [ ! -e "$1/server/schema/$db/$f.sql" ] || error "$2: $db/$f.sql was not deleted"
    done
    [ -f "$1/server/schema/$db/upgrade/upgradev1.sql" ] || error "$2: $db/upgrade/upgradev1.sql was deleted"
  done
  for d in "$1" "$1/server" "$1/server/schema" "$1/server/schema/postgresql" "$1/server/schema/mysql"; do
    [ "$(stat -c %U:%G "$d")" = root:root ] || error "$2: ${d#"$root"/} is not root's"
    [ -z "$(find "$d" -maxdepth 0 -perm /022)" ] || error "$2: ${d#"$root"/} is open to others"
  done
}

# Upgrade, with createdb.sql open for writing: the file is deleted, so the
# open file is no longer the one at that path.
make_schema
exec 9>> "$www/server/schema/postgresql/createdb.sql"
run_pre "upgrade" 2
exec 9>&-
schema_gone "$www" "upgrade"

# Install: nothing is changed.
make_schema
run_pre "install" 1
[ -f "$www/server/schema/postgresql/createdb.sql" ] || error "install: createdb.sql was deleted"
[ "$(stat -c %U "$www/server")" = ds ] || error "install: the folders were changed"

# The install folder a link of root's: the folder it leads to is cleaned up.
make_schema
mv "$www" "$root/linked"
ln -s "$root/linked" "$www"
run_pre "install folder a link of root's" 2
schema_gone "$root/linked" "install folder a link of root's"

# The same link, but of ds: the folder it leads to stays as it was.
make_schema
mv "$www" "$root/linked"
ln -s "$root/linked" "$www"
chown -h ds:ds "$www"
run_pre "install folder a link of ds" 2
[ -f "$root/linked/server/schema/postgresql/createdb.sql" ] ||
  error "install folder a link of ds: a file in the folder it led to was deleted"
[ "$(stat -c %U:%a "$root/linked/server")" = ds:777 ] ||
  error "install folder a link of ds: the folder it led to was changed"

# The install folder a link of root's that leads on through a link of ds in
# a folder of ds: the folder it leads to stays as it was.
make_schema
mkdir -p "$root/data"
mv "$www" "$root/linked"
ln -s "$root/linked" "$root/data/link"
ln -s "$root/data/link" "$www"
chown -hR ds:ds "$root/data"
run_pre "link chain through a folder of ds" 2
[ -f "$root/linked/server/schema/postgresql/createdb.sql" ] ||
  error "link chain through a folder of ds: a file in the folder it led to was deleted"
[ "$(stat -c %U:%a "$root/linked/server")" = ds:777 ] ||
  error "link chain through a folder of ds: the folder it led to was changed"

# A link of root's in a folder of root's that is open to others: the folder
# it leads to stays as it was.
make_schema
mkdir -p "$root/open"
chmod 1777 "$root/open"
mv "$www" "$root/linked"
ln -s "$root/linked" "$root/open/link"
ln -s "$root/open/link" "$www"
run_pre "link in a folder open to others" 2
[ -f "$root/linked/server/schema/postgresql/createdb.sql" ] ||
  error "link in a folder open to others: a file in the folder it led to was deleted"
[ "$(stat -c %U:%a "$root/linked/server")" = ds:777 ] ||
  error "link in a folder open to others: the folder it led to was changed"

# The folder that holds the install folder open to others: nothing changed.
make_schema
chmod 777 "$root"
run_pre "the folder above the install folder open to others" 2
chmod 755 "$root"
[ -f "$www/server/schema/postgresql/createdb.sql" ] ||
  error "the folder above open to others: createdb.sql was deleted"
[ "$(stat -c %U:%a "$www/server")" = ds:777 ] || error "the folder above open to others: the folders were changed"

# schema/postgresql a link of ds to a folder of root's: what is in that
# folder stays as it was; mysql is cleaned up.
make_schema
mkdir -p "$root/other"
echo "-- other" > "$root/other/createdb.sql"
chmod 777 "$root/other"
rm -rf "$www/server/schema/postgresql"
ln -s "$root/other" "$www/server/schema/postgresql"
chown -h ds:ds "$www/server/schema/postgresql"
run_pre "schema/postgresql a link" 2
[ -f "$root/other/createdb.sql" ] || error "schema/postgresql a link: the file in the folder it led to was deleted"
[ "$(stat -c %a "$root/other")" = 777 ] || error "schema/postgresql a link: the folder it led to was changed"
[ ! -e "$www/server/schema/mysql/createdb.sql" ] || error "schema/postgresql a link: mysql/createdb.sql was not deleted"

# server a link of ds: nothing below it is touched.
make_schema
mv "$www/server" "$root/other"
ln -s "$root/other" "$www/server"
chown -h ds:ds "$www/server"
run_pre "server a link" 2
[ -f "$root/other/schema/mysql/createdb.sql" ] || error "server a link: a file in the folder it led to was deleted"

# The install folder a link of root's that leads to itself: %pre goes on.
make_schema
rm -rf "$www"
ln -s "$www" "$www"
run_pre "a link that leads to itself" 2

# No schema folders: %pre goes on.
rm -rf "$www" "$root/other"
run_pre "no schema folders" 2

if [ "$fail" = 0 ]; then
  echo "rpm %post ownership: all cases passed"
fi
exit "$fail"
