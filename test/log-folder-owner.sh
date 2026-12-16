#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only
#
# The deb and rpm scripts set the owners of the log folder as root. Runs their
# owner lines on a log folder as an older version left it and checks that the
# folder and the files in it are root's, the service folders ds's, and that no
# link is followed. Checks that logrotate rotates the files of ds as ds.
set -eu
cd "$(dirname "$0")/.."

fail=0
error() { echo "::error::$label: $*"; fail=$((fail + 1)); }

# The service folders are rotated as ds, nginx.error.log as root.
label=logrotate
conf=$(m4 -D M4_DS_PREFIX=ds common/documentserver/logrotate/ds.conf.m4)
block() { awk -v p="$1" 'index($0, p) == 1 { f = 1 } f; f && /^}/ { exit }' <<<"$conf"; }
for p in '/var/log/ds/**/*.log' '/var/log/ds-example/*.log'; do
  grep -qx ' *su ds ds' <<<"$(block "$p")" || error "$p is not rotated as ds"
done
! grep -q ' *su ' <<<"$(block /var/log/ds/nginx.error.log)" || error "nginx.error.log is not rotated as root"

# The rpm installs the log folder as root's and its service folders as ds's.
label=rpm
grep -qxF '%dir %attr(755, root, root) %{_localstatedir}/log/%{_ds_prefix}' rpm/common.spec || error "the log folder is not root's"
grep -qxF '%attr(755, ds, ds) %{_localstatedir}/log/%{_ds_prefix}/*' rpm/common.spec || error "the service folders are not ds's"

if [ "$(id -u)" != "0" ] || ! id ds > /dev/null 2>&1; then
  echo "skip: the owner checks need root and a ds account"
  exit $((fail > 0))
fi

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
log="$root/log/ds"
outside="$root/outside"

# The owner lines of each script, with the log folder at $log.
# shellcheck disable=SC2016 # $LOG_DIR as written in the script
deb_lines=$(grep -E '^\s*(chown|chmod|find)\b.*"\$LOG_DIR' deb/template/postinst.m4 | sed "s|\$LOG_DIR|$log|g")
rpm_lines=$(sed -n '/^%post$/,/^%preun$/p' rpm/common.spec | grep -E '^\s*(chown|chmod|find)\b.*%\{_localstatedir\}/log/' \
  | sed "s|%{_localstatedir}/log/%{_ds_prefix}|$log|g")

# With a third argument, the log folder is a link of root to another disk.
check() {
  label=$1; lines=$2
  [ -n "$lines" ] || { error "no owner lines found"; return; }
  rm -rf "$root/log" "$root/disk" "$outside"
  if [ -n "${3:-}" ]; then
    label="$label, linked folder"
    mkdir -p "$root/log" "$root/disk"
    ln -s "$root/disk" "$log"
  fi
  mkdir -p "$log/docservice" "$log/converter" "$log-example" "$outside/folder"
  echo old > "$log/nginx.error.log"
  echo old > "$log/nginx.error.log-20261201.gz"
  echo old > "$log/docservice/out.log"
  echo old > "$log-example/out.log"
  echo secret > "$outside/file"
  ln -s "$outside/file" "$log/nginx.access.log"
  ln -s "$outside/folder" "$log/folder"
  ln -s "$outside/file" "$log/docservice/link.log"
  chown -R ds:ds "$log/" "$log-example"
  chown -h ds:ds "$log/nginx.access.log" "$log/folder" "$log/docservice/link.log"
  ln -s "$outside" "$log/admin"
  chown -R root:root "$outside"
  chmod 0775 "$log/"

  bash -euc "$lines" > "$root/out" 2>&1 || error "the owner lines failed: $(cat "$root/out")"

  [ "$(stat -L -c %U:%G:%a "$log")" = root:root:755 ] || error "log folder is $(stat -L -c %U:%G:%a "$log")"
  for f in nginx.error.log nginx.error.log-20261201.gz; do
    [ "$(stat -c %U "$log/$f")" = root ] || error "$f is $(stat -c %U "$log/$f")'s"
  done
  for f in nginx.access.log folder; do
    [ ! -L "$log/$f" ] || error "the link $f is still there"
  done
  [ -L "$log/admin" ] || error "a link of root was removed"
  for f in "$log/docservice" "$log/docservice/out.log" "$log/docservice/link.log" "$log/converter" "$log-example" "$log-example/out.log"; do
    [ "$(stat -c %U "$f")" = ds ] || error "${f#"$root"/} is not ds's"
  done
  [ -z "$(find "$outside" ! -user root)" ] || error "a link was followed: $(find "$outside" ! -user root)"
}

check deb "$deb_lines"
check rpm "$rpm_lines"
check deb "$deb_lines" linked
check rpm "$rpm_lines" linked

[ "$fail" = 0 ] || exit 1
echo "log folder owners OK"
