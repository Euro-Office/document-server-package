#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only
#
# Root runs two cleanups over folders of ds: logrotate's stanza for the
# converter's errors folder (daily) and the cache cleanup in the deb postinst
# and the rpm %post (on every upgrade). Checks that ds does the deleting
# there, in a session of its own, with its input from /dev/null, its output
# through a pipe and none of the caller's other open files (3 to 9); that old
# entries are still removed; and that when these folders are links, only what
# ds may delete is removed. What ds cannot delete must not stop the package
# script, and the package scripts empty the cache only after they have given
# the data folder to ds. The logrotate cases need logrotate.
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
# lib stands for /var/lib/<prefix>.
lib="$root/lib"
files="$lib/App_Data/cache/files"
stubs="$root/stubs"
mkdir -p "$files" "$stubs"
chmod 755 "$stubs"
chown -R ds:ds "$lib"
our_session=$(cut -d ' ' -f 6 "/proc/$$/stat")
# The callers get a file as their input and on fds 3 to 9, so that the tools
# show whether they read /dev/null instead and whether these fds were closed.
echo input > "$root/input"

# A stub in front of PATH notes who runs the tool, in which session, where its
# input and output go and which of the fds 3 to 9 are open, then runs the real
# tool.
for tool in find rm; do
  real=$(command -v "$tool")
  : > "$root/calls-$tool"
  chmod 666 "$root/calls-$tool"
  cat > "$stubs/$tool" << EOF
#!/bin/sh
open=none
for fd in 3 4 5 6 7 8 9; do
  if [ -e "/proc/\$\$/fd/\$fd" ]; then
    open="\${open#none},\$fd"
  fi
done
echo "\$(id -un) \$(cut -d ' ' -f 6 /proc/\$\$/stat) \$(readlink /proc/\$\$/fd/0) \$(readlink /proc/\$\$/fd/1) \$open" >> "$root/calls-$tool"
exec "$real" "\$@"
EOF
  chmod 755 "$stubs/$tool"
done

# check_calls <tool> <case>: every run of the tool was by ds, in a session
# other than ours, with input from /dev/null, output into a pipe and none of
# the fds 3 to 9 open.
check_calls() {
  if [ ! -s "$root/calls-$1" ]; then
    error "$2: $1 did not run"
  fi
  while read -r user session input output open; do
    [ "$user" = ds ] || error "$2: $1 ran as $user, not as ds"
    [ "$session" != "$our_session" ] || error "$2: $1 ran in the caller's session"
    [ "$input" = /dev/null ] || error "$2: the input of $1 was $input, not /dev/null"
    case $output in
      pipe:*) ;;
      *) error "$2: the output of $1 went to $output, not into a pipe" ;;
    esac
    [ "$open" = none ] || error "$2: $1 had the caller's fds ${open#,} open"
  done < "$root/calls-$1"
  : > "$root/calls-$1"
}

# A tree of root's like the errors folder: folders two levels down that are
# 60 days old, with files in them.
make_victim() {
  mkdir -p "$1/a/b" "$1/a/c"
  echo keep > "$1/a/b/file"
  echo keep > "$1/a/c/file"
  echo keep > "$1/top"
  touch -d '60 days ago' "$1/a/b" "$1/a/c"
}
check_victim() {
  if [ ! -f "$1/a/b/file" ] || [ ! -f "$1/a/c/file" ] || [ ! -f "$1/top" ]; then
    error "$2: root deleted in the folder a link led to"
  fi
}

# logrotate, the stanza of the errors folder only, with its paths moved into
# the sandbox.
if command -v logrotate > /dev/null 2>&1; then
  errors_pattern='^/var/lib/M4_DS_PREFIX/App_Data/cache/files/errors/'
  awk -v s="$errors_pattern" '$0 ~ s {p=1} p; p && /^}/ {exit}' common/documentserver/logrotate/ds.conf.m4 |
    sed "s|/var/lib/M4_DS_PREFIX|$lib|g" > "$root/logrotate.conf"
  if ! grep -q 'prerotate' "$root/logrotate.conf"; then
    error "the logrotate stanza of the errors folder was not found"
  fi
  chmod 644 "$root/logrotate.conf"
  run_logrotate() {
    rm -f "$root/logrotate.state"
    PATH="$stubs:$PATH" logrotate -f -s "$root/logrotate.state" "$root/logrotate.conf" < "$root/input" > "$root/logrotate.out" 2>&1 \
      3< "$root/input" 4< "$root/input" 5< "$root/input" 6< "$root/input" 7< "$root/input" 8< "$root/input" 9< "$root/input" ||
      true
  }

  # Normal use: old folders go, newer ones stay; the files in them are rotated away.
  errors="$files/errors"
  mkdir -p "$errors/x/old" "$errors/x/new"
  echo old > "$errors/x/old/file"
  echo new > "$errors/x/new/file"
  chown -R ds:ds "$errors"
  touch -d '60 days ago' "$errors/x/old"
  run_logrotate
  [ ! -e "$errors/x/old" ] || error "logrotate: the old errors folder is still there"
  [ -d "$errors/x/new" ] || error "logrotate: the newer errors folder was removed"
  [ ! -e "$errors/x/new/file" ] || error "logrotate: the file in the newer errors folder was not rotated"
  check_calls find "logrotate, normal use"

  # The errors folder is a link of ds to a folder of root's.
  rm -rf "$errors"
  make_victim "$root/victim-logrotate"
  ln -s "$root/victim-logrotate" "$errors"
  chown -h ds:ds "$errors"
  run_logrotate
  check_victim "$root/victim-logrotate" "logrotate, errors folder a link"
  check_calls find "logrotate, errors folder a link"
  rm -f "$errors"
else
  echo "skip: the logrotate cases need logrotate"
fi
# The find of an older stanza may have run rm through the stub.
: > "$root/calls-rm"

# The cache cleanup of the deb postinst and of the rpm %post: the lines from
# CACHE_PATH= to the next empty line, run by bash -e as the package does.
data="$files/data"
for script in deb/template/postinst.m4 rpm/common.spec; do
  block=$(awk '/^[ \t]*CACHE_PATH=/ {p=1} p && /^[ \t]*$/ {exit} p' "$script")
  if [ -z "$block" ]; then
    error "$script: the cache cleanup was not found"
    continue
  fi
  block=$(printf '%s\n' "$block" | sed "s|/var/lib/%{_ds_prefix}|$lib|g")

  # The cache is emptied after the data folder is given to ds, so that ds can
  # empty all of it, also what an older version left there as root.
  owner=$(grep -n -m 1 -E '^[[:space:]]*chown (ds:ds -R "\$APP_DIR"|-R ds:ds %\{_localstatedir\}/lib/%\{_ds_prefix\})$' "$script" | cut -d: -f1)
  cache=$(grep -n -m 1 -E '^[[:space:]]*CACHE_PATH=' "$script" | cut -d: -f1)
  if [ -z "$owner" ] || [ "$cache" -lt "$owner" ]; then
    error "$script: the cache is emptied before the data folder is given to ds"
  fi
  run_block() {
    APP_DIR="$lib" PATH="$stubs:$PATH" bash -e -c "$block" < "$root/input" > "$root/block.out" 2>&1 \
      3< "$root/input" 4< "$root/input" 5< "$root/input" 6< "$root/input" 7< "$root/input" 8< "$root/input" 9< "$root/input" ||
      error "$script, $1: the cache cleanup stopped the script: $(cat "$root/block.out")"
  }

  # Normal use: the cache is emptied, hidden entries stay, as before.
  mkdir -p "$data/doc1/sub" "$data/doc2"
  echo x > "$data/doc1/sub/file"
  echo x > "$data/file"
  echo x > "$data/.hidden"
  chown -R ds:ds "$data"
  run_block "normal use"
  if [ -e "$data/doc1" ] || [ -e "$data/doc2" ] || [ -e "$data/file" ]; then
    error "$script, normal use: the cache was not emptied"
  fi
  [ -e "$data/.hidden" ] || error "$script, normal use: a hidden entry was removed"
  check_calls rm "$script, normal use"

  # A folder of root's in the cache that ds cannot empty: it stays, and the
  # script goes on.
  mkdir -p "$data/rootdir"
  echo x > "$data/rootdir/file"
  run_block "folder of root's"
  [ -f "$data/rootdir/file" ] || error "$script, folder of root's: a file of root's in the cache was deleted"
  check_calls rm "$script, folder of root's"
  rm -rf "$data"

  # The cache folder is a link of ds to a folder of root's.
  make_victim "$root/victim-cache"
  ln -s "$root/victim-cache" "$data"
  chown -h ds:ds "$data"
  run_block "cache folder a link"
  check_victim "$root/victim-cache" "$script, cache folder a link"
  check_calls rm "$script, cache folder a link"
  rm -f "$data"
  rm -rf "$root/victim-cache"
done

if [ "$fail" != 0 ]; then
  exit 1
fi
echo "all cases passed"
