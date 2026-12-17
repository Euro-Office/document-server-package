#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only
#
# The rpm package installs the nginx configuration that root loads, and its
# %post runs as root over folders that ds writes to. Checks that the package
# gives the nginx configuration and the database schema files to root and that
# an upgrade hands back what older packages gave to ds.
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

if [ "$(id -u)" != "0" ] || ! id ds > /dev/null 2>&1; then
  echo "skip: the %post cases need root and a ds account"
  exit "$fail"
fi

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
chmod 755 "$root"
etc="$root/etc"

# 3. On an upgrade, %post gives the nginx configuration back to root.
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
  touch "$root/elsewhere"
  chown ds:ds "$root/elsewhere"
  ln -s "$root/elsewhere" "$etc/ds/nginx/includes/link.conf"
  bash -c "${post_nginx//%\{_sysconfdir\}\/%\{_ds_prefix\}/$etc/ds}"
  for f in "$etc/ds/nginx/ds.conf" "$etc/ds/nginx/ds-ssl.conf.tmpl" "$etc/ds/nginx/includes/ds-common.conf" \
    "$etc/ds-example/nginx/includes/ds-example.conf"; do
    [ "$(stat -c %U:%G "$f")" = root:root ] || error "still owned by $(stat -c %U:%G "$f") after %post: $f"
  done
  [ "$(stat -c %U "$root/elsewhere")" = ds ] || error "%post followed a link in the nginx configuration"
fi

if [ "$fail" = 0 ]; then
  echo "rpm %post ownership: all cases passed"
fi
exit "$fail"
