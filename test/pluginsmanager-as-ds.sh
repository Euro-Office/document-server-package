#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only
#
# documentserver-pluginsmanager.sh runs as root from the package scripts, the
# Docker entrypoint and by hand, over the plugins folder of ds. Checks that the
# manager runs as ds in a session of its own, with none of the caller's open
# files, that a link which ds put into the folder leads it nowhere ds could not
# write anyway, that the folder ends up as read-only as it was, and that root's
# own commands after it do not load libraries from the converter's folder. The
# manager is a stub that deletes and writes where the real one does when it
# installs a plugin.
set -eu
cd "$(dirname "$0")/.."

if [ "$(id -u)" != "0" ] || ! id ds > /dev/null 2>&1; then
  echo "skip: needs root and a ds account"
  exit 0
fi

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
chmod 755 "$root"
www="$root/www"
plugins="$www/sdkjs-plugins"
libs="$www/server/FileConverter/bin"
canary="$root/canary"
runs="$root/runs"
mkdir -p "$www/server/tools" "$libs" "$root/stubs"
chmod -R 755 "$www" "$root/stubs"

# The script under test, with its fixed paths moved into the sandbox.
script="$root/documentserver-pluginsmanager.sh"
sed -e "/^dnl /d" -e "s|/var/www/M4_DS_PREFIX|$www|g" \
  common/documentserver/bin/documentserver-pluginsmanager.sh.m4 > "$script"
chmod 755 "$script"

# The stub notes who ran it, in which session, with which files and
# arguments, then empties and fills the temporary folder and a plugin folder
# the way the real manager does: it deletes the files in the folder, and
# where the folder is a link, it deletes and writes in the folder the link
# leads to.
cat > "$www/server/tools/pluginsmanager" <<EOF
#!/bin/sh
open=; for n in 3 4 5 6 7 8 9; do [ ! -e /proc/\$\$/fd/\$n ] || open="\$open \$n"; done
fds="\$(readlink /proc/\$\$/fd/0) \$(readlink /proc/\$\$/fd/1) \$(readlink /proc/\$\$/fd/2) open:\$open"
{
  echo "user \$(id -un)"
  echo "sid \$(cut -d' ' -f6 /proc/\$\$/stat)"
  echo "fds \$fds"
  echo "libs \${LD_LIBRARY_PATH:-}"
  for a in "\$@"; do echo "arg \$a"; done
} >> "$runs"
for a in "\$@"; do
  case "\$a" in --directory=*) dir=\${a#--directory=}; dir=\${dir#\\"}; dir=\${dir%\\"} ;; esac
done
temp="\$dir/temp_asc_plugin_directory"
{
  for f in "\$temp"/*; do [ ! -f "\$f" ] || rm -f "\$f"; done
  rmdir "\$temp"
  mkdir -p "\$temp"
  echo plugin > "\$temp/config.json"
  mkdir -p "\$dir/{guid}"
  echo plugin > "\$dir/{guid}/config.json"
} 2> /dev/null
echo "manager output"
echo "manager message" >&2
exit 0
EOF
chmod 755 "$www/server/tools/pluginsmanager"

# Root's commands after the manager: no service to restart, and the cache
# flush notes which libraries it would load.
printf '#!/bin/sh\nexit 1\n' > "$root/stubs/pgrep"
printf '#!/bin/sh\necho "flush ${LD_LIBRARY_PATH:-}" >> "%s"\n' "$root/flush" > "$root/stubs/documentserver-flush-cache.sh"
chmod 755 "$root/stubs/pgrep" "$root/stubs/documentserver-flush-cache.sh"

failures=0
bad() { echo "FAIL $1"; failures=$((failures + 1)); }
ok() { echo "ok   $1"; }

# A plugins folder of ds as the packages leave it ($1: its mode), with a link
# where the manager unpacks plugins that leads to a folder of root.
setup() {
  chmod -R u+w "$plugins" 2> /dev/null || true
  rm -rf "$plugins" "$canary" "$runs" "$root/flush" "$root/out" "$root/err"
  mkdir -p "$plugins/{old}" "$canary"
  echo keep > "$canary/keep"
  echo old > "$plugins/{old}/config.json"
  echo '["{guid}"]' > "$plugins/plugin-list-default.json"
  ln -s "$canary" "$plugins/temp_asc_plugin_directory"
  chown -hR ds:ds "$plugins"
  chmod -R "$1" "$plugins"
  : > "$runs"; chmod 666 "$runs"
}

run() {
  status=0
  PATH="$root/stubs:$PATH" bash "$script" "$@" > "$root/out" 2> "$root/err" || status=$?
}

check_common() {
  local name=$1
  # The package scripts call it without checking, as before: it ends with 0.
  if [ "$status" != 0 ]; then
    bad "$name: the script ended with $status"
  else
    ok "$name: the script ended with 0"
  fi
  if [ ! -f "$canary/keep" ] || [ -e "$canary/config.json" ]; then
    bad "$name: root's folder behind the link was changed: $(ls -A "$canary" | tr '\n' ' ')"
  else
    ok "$name: root's folder behind the link is unchanged"
  fi
  if ! grep -qx 'user ds' "$runs" || grep '^user ' "$runs" | grep -vqx 'user ds'; then
    bad "$name: the manager did not run as ds: $(grep '^user ' "$runs" | tr '\n' ' ')"
  else
    ok "$name: the manager ran as ds"
  fi
  if grep -qx "sid $(cut -d' ' -f6 /proc/$$/stat)" "$runs"; then
    bad "$name: the manager ran in the caller's session"
  else
    ok "$name: the manager ran in a session of its own"
  fi
  if ! grep -qx 'fds /dev/null pipe:\[[0-9]*\] pipe:\[[0-9]*\] open:' "$runs"; then
    bad "$name: the manager got the caller's files: $(grep '^fds ' "$runs")"
  else
    ok "$name: the manager got none of the caller's files"
  fi
  if ! grep -qx "arg --directory=\"$plugins/\"" "$runs" \
      || ! grep -qx "arg --update=\"$plugins/plugin-list-default.json\"" "$runs"; then
    bad "$name: the manager got other arguments: $(grep '^arg ' "$runs" | tr '\n' ' ')"
  else
    ok "$name: the manager got the folder and the caller's arguments"
  fi
  if ! grep -q "^libs $libs\(:\|$\)" "$runs"; then
    bad "$name: the manager does not load the converter's libraries: $(grep '^libs' "$runs")"
  else
    ok "$name: the manager loads the converter's libraries"
  fi
  if [ "$(cat "$root/out")" != "manager output" ] || [ "$(cat "$root/err")" != "manager message" ]; then
    bad "$name: the manager's output did not reach the caller: out '$(cat "$root/out")' err '$(cat "$root/err")'"
  else
    ok "$name: the manager's output and messages reach the caller"
  fi
  if [ ! -f "$plugins/{guid}/config.json" ] || [ "$(stat -c %U "$plugins/{guid}/config.json")" != ds ]; then
    bad "$name: the new plugin is missing or not ds's"
  else
    ok "$name: the new plugin is there and belongs to ds"
  fi
  if [ "$(stat -c %U "$plugins/temp_asc_plugin_directory")" != ds ] || [ "$(stat -c %U "$canary")" != root ]; then
    bad "$name: the owner of the link or of the folder behind it changed"
  else
    ok "$name: the link and the folder behind it keep their owners"
  fi
}

setup a-w
run -r false --update=\"$plugins/plugin-list-default.json\"
check_common "read-only folder"
if find "$plugins" ! -type l -perm /222 | grep -q .; then
  bad "read-only folder: writable after the run: $(find "$plugins" ! -type l -perm /222 | tr '\n' ' ')"
else
  ok "read-only folder: read-only again after the run"
fi

setup u+w
run -r false -k true --update=\"$plugins/plugin-list-default.json\"
check_common "writable folder, k8s"
if [ ! -w "$plugins" ] || [ "$(stat -c %A "$plugins" | cut -c3)" != w ]; then
  bad "writable folder, k8s: the folder is no longer writable for ds"
else
  ok "writable folder, k8s: the folder stays writable for ds"
fi

# With a restart, root flushes the cache; its commands do not get the
# converter's folder as a library path.
setup a-w
run --update=\"$plugins/plugin-list-default.json\"
check_common "with a restart"
if ! [ -s "$root/flush" ] || grep -q "$libs" "$root/flush"; then
  bad "with a restart: root's cache flush did not run or got the library path: $(cat "$root/flush" 2> /dev/null)"
else
  ok "with a restart: root's cache flush runs without the library path"
fi

if [ "$failures" -ne 0 ]; then
  echo "$failures check(s) failed"
  exit 1
fi
echo "all cases passed"
