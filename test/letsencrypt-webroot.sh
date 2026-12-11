#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only
#
# documentserver-letsencrypt.sh runs as root. Checks that certbot only gets a
# webroot that root alone can change, by its real path, and that the files
# certbot writes there stay inside it. certbot is a stub that writes its file
# the way the webroot plugin does: it makes the folders that are missing and
# writes into the folder at the path, wherever that leads.
set -eu
cd "$(dirname "$0")/.."

if [ "$(id -u)" != "0" ] || ! id ds > /dev/null 2>&1; then
  echo "skip: needs root and a ds account"
  exit 0
fi

root=$(mktemp -d)
other=$(mktemp -d)
trap 'rm -rf "$root" "$other"' EXIT
www="$root/www"
webroot="$www/letsencrypt"
outside="$root/outside"
calls="$root/calls"
written="$root/written"
mkdir -p "$root/stubs" "$root/bin" "$root/etc/nginx" "$root/log" "$root/cron.d"

script="$root/bin/documentserver-letsencrypt.sh"
sed -e "/^dnl /d" -e "s|M4_DS_ROOT|$www|g" -e "s|/etc/M4_DS_PREFIX/nginx|$root/etc/nginx|g" \
  -e "s|/var/log/|$root/log/|g" -e "s|/etc/cron.d/|$root/cron.d/|g" \
  common/documentserver/bin/documentserver-letsencrypt.sh.m4 > "$script"

cat > "$root/stubs/certbot" <<EOF
#!/bin/sh
w=
while [ \$# -gt 0 ]; do
  case "\$1" in -w) w=\$2; shift ;; esac
  shift
done
echo "\$w" >> "$calls"
d="\$w/.well-known/acme-challenge"
[ -d "\$d" ] || mkdir -p "\$d"
echo key > "\$d/token"
readlink -f "\$d/token" >> "$written"
EOF
printf '#!/bin/sh\nexit 1\n' > "$root/stubs/pgrep"
for s in nginx service systemctl; do printf '#!/bin/sh\nexit 0\n' > "$root/stubs/$s"; done
chmod 755 "$root"/stubs/*

fail=0
error() { echo "::error::$label: $*"; fail=$((fail + 1)); }

# A webroot as a fresh install leaves it, then $1 changes it for the case.
case_() {
  label=$1; expect=$2; setup=$3; fail_before=$fail
  chown root:root "$root"
  rm -rf "$www" "$outside" "$root/elsewhere" "$other/www" "$other/ds"
  mkdir -m 0755 "$www" "$outside"
  chown ds:ds "$outside"
  : > "$calls"; : > "$written"
  $setup
  set +e
  PATH="$root/stubs:$PATH" bash "$script" admin@example.com docs.example.com > "$root/out" 2>&1
  status=$?
  set -e
  if [ -n "$(ls -A "$outside")" ]; then
    error "certbot wrote outside the webroot: $(ls -A "$outside")"
  fi
  case "$expect" in
    refused)
      [ "$status" = 6 ] || error "exit $status, not 6: $(tail -n 3 "$root/out")"
      [ ! -s "$calls" ] || error "certbot ran"
      # Nothing is made where a link above the webroot leads.
      for d in "$other/www/letsencrypt" "$other/ds/www/letsencrypt"; do
        [ ! -e "$d" ] || error "$d was made"
      done
      ;;
    *)
      [ "$status" = 0 ] || error "exit $status: $(tail -n 3 "$root/out")"
      [ "$(cat "$calls")" = "$expect" ] || error "certbot got '$(cat "$calls")', not '$expect'"
      while read -r f; do
        case "$f" in "$expect"/*) ;; *) error "certbot wrote $f" ;; esac
      done < "$written"
      [ -s "$written" ] || error "certbot wrote nothing"
      left=$(find -P "$expect" \( -type l -o ! -user 0 -o -perm /022 \) -print)
      [ -z "$left" ] || error "left in the webroot: $left"
      ;;
  esac
  [ "$fail" != "$fail_before" ] || echo "ok   $label"
}

fresh() { :; }
ds_webroot() { mkdir "$webroot"; chown ds:ds "$webroot"; }
ds_parent() { chown ds:ds "$www"; }
ds_grandparent() { chown ds:ds "$root"; }
group_writable() { mkdir -m 0775 "$webroot"; }
group_writable_parent() { chmod 0775 "$www"; }
linked_well_known() { mkdir "$webroot"; ln -s "$outside" "$webroot/.well-known"; }
dangling_well_known() { mkdir "$webroot"; ln -s "$outside/later" "$webroot/.well-known"; }
linked_challenge() { mkdir -p "$webroot/.well-known"; ln -s "$outside" "$webroot/.well-known/acme-challenge"; }
open_well_known() { mkdir -p "$webroot/.well-known"; chmod 0777 "$webroot/.well-known"; }
ds_well_known() { mkdir -p "$webroot/.well-known"; chown ds:ds "$webroot/.well-known"; }
ds_challenge() { mkdir -p "$webroot/.well-known/acme-challenge"; chown ds:ds "$webroot/.well-known/acme-challenge"; }
ds_file() { mkdir -p "$webroot/.well-known/acme-challenge"; ln -s "$outside/token" "$webroot/.well-known/acme-challenge/token"; }
linked_webroot() { mkdir -m 0755 "$root/elsewhere"; ln -s "$root/elsewhere" "$webroot"; }
linked_ds_webroot() { mkdir -m 0755 "$root/elsewhere"; chown ds:ds "$root/elsewhere"; ln -s "$root/elsewhere" "$webroot"; }
dangling_webroot() { ln -s "$root/elsewhere" "$webroot"; }
sticky_webroot() { mkdir -m 1777 "$webroot"; }
# The folder above the webroot is a link to a folder of root elsewhere, but
# the folder that holds that link belongs to ds.
ds_holds_link() {
  rmdir "$www"; mkdir -m 0755 "$other/www"; ln -s "$other/www" "$www"; chown ds:ds "$root"
}
# The folder above the webroot is a link to a folder of root in a folder of ds.
link_into_ds() {
  rmdir "$www"; mkdir -m 0755 "$other/ds" "$other/ds/www"; chown ds:ds "$other/ds"
  ln -s "$other/ds/www" "$www"
}
earlier_run() {
  mkdir -p "$webroot/.well-known/acme-challenge"
  echo old > "$webroot/.well-known/acme-challenge/earlier"
}

case_ 'fresh install'                        "$webroot" fresh
case_ 'webroot of ds'                        refused ds_webroot
case_ 'folder above the webroot of ds'       refused ds_parent
case_ 'two folders above the webroot of ds'  refused ds_grandparent
case_ 'webroot writable by its group'        refused group_writable
case_ 'folder above writable by its group'   refused group_writable_parent
case_ '.well-known is a link'                "$webroot" linked_well_known
case_ '.well-known links to no folder yet'    "$webroot" dangling_well_known
case_ 'acme-challenge is a link'             "$webroot" linked_challenge
case_ '.well-known writable by all'          "$webroot" open_well_known
case_ '.well-known of ds'                    "$webroot" ds_well_known
case_ 'acme-challenge of ds'                 "$webroot" ds_challenge
case_ 'a link in acme-challenge'             "$webroot" ds_file
case_ 'webroot is a link to a root folder'   refused linked_webroot
case_ 'webroot is a link to a folder of ds'  refused linked_ds_webroot
case_ 'webroot is a link to no folder yet'   refused dangling_webroot
case_ 'webroot writable by all, sticky'      refused sticky_webroot
case_ 'link above the webroot in a folder of ds' refused ds_holds_link
case_ 'link above the webroot into a folder of ds' refused link_into_ds
case_ 'files of an earlier run'              "$webroot" earlier_run
chown root:root "$root"

# The folder above the webroot is checked before the webroot is made.
label='no webroot made under a folder of ds'
fail_before=$fail
rm -rf "$www"; mkdir -m 0755 "$www"; chown ds:ds "$www"
PATH="$root/stubs:$PATH" bash "$script" admin@example.com docs.example.com > /dev/null 2>&1 || true
[ ! -e "$webroot" ] || error "the webroot was made"
[ "$fail" != "$fail_before" ] || echo "ok   $label"

# Nothing is made where a link at the webroot path leads.
label='no folder made where a webroot link leads'
fail_before=$fail
rm -rf "$www" "$root/elsewhere"; mkdir -m 0755 "$www"; dangling_webroot
PATH="$root/stubs:$PATH" bash "$script" admin@example.com docs.example.com > /dev/null 2>&1 || true
[ ! -e "$root/elsewhere" ] || error "the folder was made"
[ "$fail" != "$fail_before" ] || echo "ok   $label"

# The webroot path above a link in a folder of root, the real path through it.
label='webroot under a link to a root folder'
fail_before=$fail
rm -rf "$www" "$other/www" "$outside"; mkdir -m 0755 "$other/www" "$outside"; chown ds:ds "$outside"
ln -s "$other/www" "$www"; : > "$calls"
PATH="$root/stubs:$PATH" bash "$script" admin@example.com docs.example.com > "$root/out" 2>&1 || error "exit $?: $(tail -n 3 "$root/out")"
[ "$(cat "$calls")" = "$other/www/letsencrypt" ] || error "certbot got '$(cat "$calls")'"
rm -f "$www"
[ "$fail" != "$fail_before" ] || echo "ok   $label"

# What certbot made in an earlier run stays when nothing in it is wrong.
label='files of an earlier run are kept'
fail_before=$fail
earlier_run_check() {
  rm -rf "$www"; mkdir -m 0755 "$www"; earlier_run
  PATH="$root/stubs:$PATH" bash "$script" admin@example.com docs.example.com > /dev/null 2>&1 || true
  [ -f "$webroot/.well-known/acme-challenge/earlier" ] || error "removed"
}
earlier_run_check
[ "$fail" != "$fail_before" ] || echo "ok   $label"

[ "$fail" = 0 ]
