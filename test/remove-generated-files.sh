#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only
#
# When the package is removed or upgraded, root deletes the files that were
# generated in sdkjs, a folder of ds: the deb postrm (clean_ds_files) and the
# rpm %postun. Checks that these files are still deleted, that nothing else
# in sdkjs is, and that links in sdkjs are not followed: only the entries in
# sdkjs itself are deleted. The deb purge and the rpm uninstall also delete
# sdkjs-plugins, a folder of ds; when it is a link, only the link goes.
set -eu
# -P: the tree is found also when the script is called through a linked
# folder. CDPATH is cleared so that the relative cd stays in this tree.
CDPATH='' cd -P -- "$(dirname -- "$0")/.."

if [ "$(id -u)" != "0" ] || ! id ds > /dev/null 2>&1; then
  echo "skip: needs root and a ds account"
  exit 0
fi

fail=0
error() {
  echo "::error::$1"
  fail=1
}

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
chmod 755 "$root"
# www stands for /var/www/<prefix>, root's as after the postinst.
www="$root/www"
sdkjs="$www/sdkjs"
stubs="$root/stubs"
mkdir -p "$www" "$stubs" "$root/nginx/conf.d"
# The scripts reload nginx; the stubs do nothing.
for tool in service systemctl; do
  printf '#!/bin/sh\nexit 0\n' > "$stubs/$tool"
  chmod 755 "$stubs/$tool"
done

# The deb function and the rpm scriptlet, with their paths moved into the
# sandbox.
deb_block=$(awk '/^clean_ds_files\(\) \{/ {p=1} p; p && /^}/ {exit}' deb/template/postrm.m4 |
  sed -e "s|/var/www/M4_DS_PREFIX|$www|g" -e "s|/var/log/M4_DS_PREFIX|$root/log|g" \
    -e "s|/var/lib/M4_DS_PREFIX|$root/lib|g" -e "s|/etc/nginx|$root/nginx|g")
rpm_block=$(awk '/^%postun/ {p=1; next} p; p && /^esac/ {exit}' rpm/common.spec |
  sed -e "s|%{_localstatedir}/www/%{_ds_prefix}|$www|g")
if ! printf '%s\n' "$deb_block" | grep -q sdkjs; then
  error "the clean_ds_files function of the deb postrm was not found"
fi
if ! printf '%s\n' "$rpm_block" | grep -q sdkjs; then
  error "the %postun of the rpm was not found"
fi
# The plugins part of the deb purge.
plugins_block=$(awk '/# purge plugins/ {p=1; next} p; p && /^[[:space:]]*fi$/ {exit}' deb/template/postrm.m4)
if ! printf '%s\n' "$plugins_block" | grep -q sdkjs-plugins; then
  error "the plugins part of the deb purge was not found"
fi

# run <name> <how>: deb runs the function and the plugins part with sh -e as
# the postrm does on purge; rpm-0 and rpm-1 run the scriptlet with sh for an
# uninstall and for an upgrade.
run() {
  case $2 in
    deb) PATH="$stubs:$PATH" sh -e -c "$deb_block
clean_ds_files" > "$root/out" 2>&1 || error "$1, deb: the postrm stopped: $(cat "$root/out")"
      DIR=$www sh -e -c "$plugins_block" > "$root/out" 2>&1 ||
        error "$1, deb: the purge of the plugins stopped: $(cat "$root/out")" ;;
    rpm-0) PATH="$stubs:$PATH" sh -c "$rpm_block" sh 0 > "$root/out" 2>&1 || true ;;
    rpm-1) PATH="$stubs:$PATH" sh -c "$rpm_block" sh 1 > "$root/out" 2>&1 || true ;;
  esac
}

# A tree of ds like the one the font script and the editors leave, and the
# plugins folder. fonts_thumbnailD is a folder whose name starts like the
# thumbnails; what is in it is not generated and stays.
make_tree() {
  rm -rf "$sdkjs" "$www/sdkjs-plugins"
  mkdir -p "$sdkjs/common/Images/fonts_thumbnailD" "$sdkjs/word/sub" "$sdkjs/cell" "$www/sdkjs-plugins/p"
  for f in common/AllFonts.js common/Images/fonts_thumbnail.png common/Images/fonts_thumbnail@2x.png \
    word/sdk-all.cache cell/sdk-all.cache common/other.js common/Images/other.png word/sdk-all.js \
    word/sub/sdk-all.cache common/Images/fonts_thumbnailD/x; do
    echo x > "$sdkjs/$f"
  done
  echo x > "$www/sdkjs-plugins/p/config.json"
  chown -R ds:ds "$sdkjs" "$www/sdkjs-plugins"
}
gone() {
  for f in "$@"; do
    [ ! -e "$sdkjs/$f" ] || error "$how, normal use: sdkjs/$f was not deleted"
  done
}
kept() {
  for f in "$@"; do
    [ -e "$sdkjs/$f" ] || error "$how, normal use: sdkjs/$f was deleted"
  done
}

# A folder of root's, outside the tree, with files of the names that are
# deleted.
make_outside() {
  rm -rf "$1"
  mkdir -p "$1/Images"
  echo keep > "$1/AllFonts.js"
  echo keep > "$1/sdk-all.cache"
  echo keep > "$1/fonts_thumbnail.png"
  echo keep > "$1/Images/fonts_thumbnail.png"
}
check_outside() {
  for f in AllFonts.js sdk-all.cache fonts_thumbnail.png Images/fonts_thumbnail.png; do
    [ -f "$1/$f" ] || error "$2: root deleted $f in the folder a link led to"
  done
}

for how in deb rpm-0 rpm-1; do
  # Normal use.
  make_tree
  run "normal use" "$how"
  case $how in
    rpm-1)
      gone word/sdk-all.cache cell/sdk-all.cache
      kept common/AllFonts.js common/Images/fonts_thumbnail.png common/Images/fonts_thumbnail@2x.png ;;
    *)
      gone word/sdk-all.cache cell/sdk-all.cache common/AllFonts.js common/Images/fonts_thumbnail.png \
        common/Images/fonts_thumbnail@2x.png ;;
  esac
  kept common/other.js common/Images/other.png word/sdk-all.js word/sub/sdk-all.cache \
    common/Images/fonts_thumbnailD/x
  case $how in
    rpm-1) [ -f "$www/sdkjs-plugins/p/config.json" ] || error "$how, normal use: sdkjs-plugins was deleted" ;;
    *) [ ! -e "$www/sdkjs-plugins" ] || error "$how, normal use: sdkjs-plugins was not deleted" ;;
  esac

  # sdkjs/common is a link of ds to a folder of root's.
  make_tree
  rm -rf "$sdkjs/common"
  make_outside "$root/outside-common"
  ln -s "$root/outside-common" "$sdkjs/common"
  chown -h ds:ds "$sdkjs/common"
  run "common a link" "$how"
  check_outside "$root/outside-common" "$how, sdkjs/common a link"

  # sdkjs/common/Images is a link of ds to a folder of root's.
  make_tree
  rm -rf "$sdkjs/common/Images"
  make_outside "$root/outside-images"
  ln -s "$root/outside-images" "$sdkjs/common/Images"
  chown -h ds:ds "$sdkjs/common/Images"
  run "Images a link" "$how"
  check_outside "$root/outside-images" "$how, sdkjs/common/Images a link"

  # The generated files themselves are links of ds to files of root's: at
  # most the links go, the files stay.
  make_tree
  make_outside "$root/outside-files"
  for f in common/AllFonts.js common/Images/fonts_thumbnail.png word/sdk-all.cache; do
    rm -f "$sdkjs/$f"
    ln -s "$root/outside-files/$(basename "$f")" "$sdkjs/$f"
    chown -h ds:ds "$sdkjs/$f"
  done
  run "files links" "$how"
  check_outside "$root/outside-files" "$how, generated files links"

  # sdkjs-plugins is a link of ds to a folder of root's: at most the link
  # goes, what is in the folder stays.
  make_tree
  rm -rf "$www/sdkjs-plugins" "$root/outside-plugins"
  mkdir -p "$root/outside-plugins/p"
  echo keep > "$root/outside-plugins/p/config.json"
  ln -s "$root/outside-plugins" "$www/sdkjs-plugins"
  chown -h ds:ds "$www/sdkjs-plugins"
  run "plugins a link" "$how"
  [ -f "$root/outside-plugins/p/config.json" ] ||
    error "$how, sdkjs-plugins a link: root deleted what is in the folder the link led to"

  # No sdkjs left: the scripts go on.
  rm -rf "$sdkjs"
  run "no sdkjs" "$how"
done

if [ "$fail" != 0 ]; then
  exit 1
fi
echo "all cases passed"
