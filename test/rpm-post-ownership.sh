#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only
#
# The rpm package installs the nginx configuration that root loads, and its
# %post runs as root over folders that ds writes to. Checks that the package
# gives the nginx configuration to root, that an upgrade hands back what older
# packages gave to ds, and that the ownership changes in %post do not follow
# links that ds puts into its log folder.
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

if [ "$(id -u)" != "0" ] || ! id ds > /dev/null 2>&1; then
  echo "skip: the %post cases need root and a ds account"
  exit "$fail"
fi

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
chmod 755 "$root"
etc="$root/etc"
log="$root/log"

# 2. On an upgrade, %post gives the nginx configuration back to root.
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

# 3. The log folder: ds owns what is in it, and a link that ds puts there
# does not give ds the file it points to.
post_log=$(grep -E '^\s*chown .*%\{_localstatedir\}/log/%\{_ds_prefix\}(/|$)' "$spec" || true)
if [ -z "$post_log" ]; then
  error "%post of $spec does not give the log folder to ds"
else
  mkdir -p "$log/ds/docservice"
  chown -R ds:ds "$log/ds"
  touch "$log/ds/docservice/out.log"
  touch "$root/victim.log" "$root/victim"
  ln -s "$root/victim.log" "$log/ds/docservice/a.log"
  ln -s "$root/victim" "$log/ds/b.log"
  ln -s "$root/victim" "$log/ds/docservice/c.log"
  chown -h ds:ds "$log/ds/docservice/a.log" "$log/ds/b.log" "$log/ds/docservice/c.log"
  bash -c "${post_log//%\{_localstatedir\}\/log\/%\{_ds_prefix\}/$log/ds}"
  [ "$(stat -c %U "$log/ds/docservice/out.log")" = ds ] || error "%post did not give a log file to ds"
  for f in "$root/victim.log" "$root/victim"; do
    [ "$(stat -c %U "$f")" = root ] || error "%post followed a link in the log folder to $f"
  done
fi

if [ "$fail" = 0 ]; then
  echo "rpm %post ownership: all cases passed"
fi
exit "$fail"
