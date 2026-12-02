#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only
#
# documentserver-flush-cache.sh runs as root and ds may start it through sudo.
# Checks that it refuses every cache tag and restart value that is not plain,
# before it writes anything, and that the sudo rule passes no free arguments.
set -eu
cd "$(dirname "$0")/.."

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
mkdir -p "$root/etc/nginx/includes" "$root/www/web-apps/apps/api/documents" "$root/bin"
api="$root/www/web-apps/apps/api/documents/api.js"
conf="$root/etc/nginx/includes/ds-cache.conf"
marker="$root/marker"
printf "const ver = '/1.2.3-{{HASH_POSTFIX}}';\n" > "$api.tpl"

# As root with a ds account the script writes api.js as ds, so the folder is
# handed to ds the way the packages install it.
as_root_with_ds=
if [ "$(id -u)" = "0" ] && id ds > /dev/null 2>&1 && { command -v runuser || command -v setpriv; } > /dev/null && command -v setsid > /dev/null; then
  as_root_with_ds=1
  chmod 755 "$root"; chown -R ds "$root/www"
fi

# The script under test, with its fixed paths moved into the sandbox.
script="$root/flush-cache.sh"
sed -e "s|/etc/nginx|$root/etc/nginx|g" -e "s|/var/www/M4_DS_PREFIX|$root/www|g" \
  common/documentserver/bin/documentserver-flush-cache.sh.m4 > "$script"
for stub in pgrep service systemctl; do
  printf '#!/bin/sh\nexit 1\n' > "$root/bin/$stub"
done
# sed writes api.js; this one notes the session it runs in first.
printf '#!/bin/sh\ncut -d" " -f6 /proc/$$/stat > "%s"\nexec "%s" "$@"\n' "$root/sid" "$(command -v sed)" > "$root/bin/sed"
chmod +x "$root"/bin/* "$script"

fail=0
shell=sh
run() { PATH="$root/bin:$PATH" $shell "$script" "$@" > /dev/null 2>&1; }

refused() {
  local label=$1; shift
  rm -f "$conf" "$api" "$marker"
  local status=0
  run "$@" || status=$?
  if [ "$status" -ne 2 ] || [ -e "$conf" ] || [ -e "$api" ] || [ -e "$marker" ]; then
    echo "::error::not refused cleanly: $label (exit $status)"; fail=1
  else
    echo "ok   refused: $label"
  fi
}

accepted() {
  local label=$1 tag=$2; shift 2
  rm -f "$conf" "$api"
  if run "$@" && [ "$(cat "$conf")" = "set \$cache_tag \"$tag\";" ] \
     && [ "$(cat "$api")" = "const ver = '/1.2.3-$tag';" ]; then
    echo "ok   accepted: $label"
  else
    echo "::error::not accepted: $label"; fail=1
  fi
}

accepted 'plain tag'              abc123_DEF  -h abc123_DEF -r false
accepted 'long option'            0f1e2d      --hash 0f1e2d --restart false
accepted '64 characters'          "$(printf 'a%.0s' $(seq 64))" -h "$(printf 'a%.0s' $(seq 64))" -r false

refused 'sed command'             -h "x/;e touch $marker;#" -r false
refused 'sed command, GNU e flag' -h "x/e;s/a/b" -r false
refused 'nginx directive'         -h "x\";load_module $marker;#" -r false
refused 'newline'                 -h "$(printf 'a\nb')" -r false
refused 'shell substitution'      -h "\$(touch $marker)" -r false
refused 'backtick'                -h "\`touch $marker\`" -r false
refused 'path separator'          -h 'a/b' -r false
refused 'dot and dash'            -h '1.2-3' -r false
refused 'ampersand'               -h 'a&b' -r false
refused 'space'                   -h 'a b' -r false
refused '65 characters'           -h "$(printf 'a%.0s' $(seq 65))" -r false
refused 'option as tag'           -h -r false
refused 'tag missing'             -h
refused 'restart value'           -h abc -r "false; touch $marker"
refused 'restart missing'         -r
refused 'unknown option'          --update x
refused 'stray argument'          abc

# The same characters in every locale and shell: bash matches [A-Z] by the
# locale, and its ranges take in letters and digits of other scripts.
if command -v bash > /dev/null && locale -a 2> /dev/null | grep -qi '^C\.utf-\?8$'; then
  shell='env LC_ALL=C.UTF-8 LANG=C.UTF-8 bash --posix'
  refused 'bash, UTF-8: arabic digit'    -h '٣' -r false
  refused 'bash, UTF-8: fullwidth a'     -h 'ａ' -r false
  refused 'bash, UTF-8: umlaut'          -h 'ä' -r false
  refused 'bash, UTF-8: sed command'     -h "x/;e touch $marker;#" -r false
  accepted 'bash, UTF-8: plain tag'      abc123_DEF  -h abc123_DEF -r false
  shell=sh
else
  echo "skip bash with a UTF-8 locale: not available here"
fi

# An api.js.gz from an earlier build would be served in place of the new file.
rm -f "$conf" "$api"; : > "$api.gz"
if run -h abc -r false && [ ! -e "$api.gz" ]; then
  echo "ok   stale api.js.gz removed"
else
  echo "::error::stale api.js.gz kept"; fail=1
fi

# The same with the folder read-only for its owner, as the rpm installs it.
if [ "$(id -u)" != "0" ]; then
  rm -f "$conf" "$api"; : > "$api.gz"; echo old > "$api"; chmod 440 "$api"; chmod 555 "$(dirname "$api")"
  if run -h abc -r false && [ ! -e "$api.gz" ] && grep -q '1.2.3-abc' "$api" \
     && [ "$(stat -c %a "$api")" = "440" ] && [ "$(stat -c %a "$(dirname "$api")")" = "555" ]; then
    echo "ok   read-only file and folder: file written, both modes kept"
  else
    echo "::error::read-only file and folder not handled"; fail=1
  fi
  chmod 755 "$(dirname "$api")"; chmod 644 "$api"
fi

# As root with a ds account: api.js is written as ds, so when it is a link,
# the file behind it, which ds may not change, keeps its content.
if [ -n "$as_root_with_ds" ]; then
  other="$root/other"
  echo original > "$other"
  rm -f "$api"; ln -s "$other" "$api"
  printf 'changed {{HASH_POSTFIX}}\n' > "$api.tpl"
  status=0; run -h abc -r false || status=$?
  if [ "$(cat "$other")" = original ] && [ "$status" -ne 0 ]; then
    echo "ok   api.js as a link: the file behind it is unchanged"
  else
    echo "::error::api.js as a link: the file behind it changed (exit $status)"; fail=1
  fi
  rm -f "$api"; : > "$root/sid"; chmod 666 "$root/sid"; printf "const ver = '/1.2.3-{{HASH_POSTFIX}}';\n" > "$api.tpl"; chown ds "$api.tpl"
  if run -h abc -r false && [ "$(stat -c %U "$api")" = ds ] && grep -q '1.2.3-abc' "$api"; then
    echo "ok   as root: api.js written, owned by ds"
  else
    echo "::error::as root: api.js not written as ds"; fail=1
  fi
  if [ -s "$root/sid" ] && [ "$(cat "$root/sid")" != "$(cut -d' ' -f6 /proc/$$/stat)" ]; then
    echo "ok   as root: api.js written in a session of its own"
  else
    echo "::error::as root: api.js written in the caller's session"; fail=1
  fi

  # Without runuser and setpriv, or without setsid, root writes nothing.
  tools_dir="$root/tools-only"
  for missing in "runuser setpriv" "setsid"; do
    rm -rf "$tools_dir"; mkdir "$tools_dir"
    for t in sh id date openssl awk md5sum dirname chmod rm cut runuser setpriv setsid; do
      case " $missing " in *" $t "*) continue ;; esac
      p=$(command -v "$t") && ln -s "$p" "$tools_dir/$t"
    done
    echo old > "$api"; chown ds "$api"
    status=0; PATH="$root/bin:$tools_dir" sh "$script" -h abc -r false > /dev/null 2>&1 || status=$?
    if [ "$status" -ne 0 ] && [ "$(cat "$api")" = old ]; then
      echo "ok   without $missing: refused, api.js unchanged"
    else
      echo "::error::without $missing: api.js written as root (exit $status)"; fail=1
    fi
  done
  rm -rf "$tools_dir"
else
  echo "skip the root checks: needs root, a ds account, setsid and runuser or setpriv"
fi

# Without a tag, or with an empty one, the script makes its own.
for args in '-r false' "-h '' -r false"; do
  rm -f "$conf" "$api"
  if eval "run $args" && grep -qE '^set \$cache_tag "[0-9a-f]{32}";$' "$conf"; then
    echo "ok   accepted: generated tag ($args)"
  else
    echo "::error::no generated tag ($args)"; fail=1
  fi
done

# ds reaches the script through sudo: the rule must not let it pass arguments.
sudoers=common/documentserver/sudoers/documentserver
if grep -qF '/usr/bin/documentserver-flush-cache.sh "",' "$sudoers" \
   && ! grep -E 'documentserver-(flush-cache|generate-allfonts)\.sh +\*' "$sudoers"; then
  echo "ok   sudo rule passes no free arguments"
else
  echo "::error::the sudo rule lets ds pass free arguments"; fail=1
fi

exit "$fail"
