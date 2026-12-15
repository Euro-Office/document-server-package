#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only
#
# The deb postinst hands the document server folder to ds, except for what the
# root owned scripts in /usr/bin run (tools, x2t and its libraries) and the
# folders on the way down to them. Runs that part of the postinst on a small
# folder tree and checks that these paths are never handed to ds, not even for
# a moment, that ds gets the rest, that no link in the tree is followed, and
# that the hand-over also works when PATH holds an empty entry.
set -eu
cd "$(dirname "$0")/.."

template=deb/template/postinst.m4
fail=0
error() {
  echo "::error::$1"
  fail=1
}

block=$(awk '/# grand owner rights for home dir for ds user/{p=1} /# The webroot of documentserver-letsencrypt.sh/{exit} p' "$template")
if [ -z "$block" ]; then
  echo "::error::ownership block not found in $template"
  exit 1
fi

# Every chown in the block goes through the PATH the test sets, so the wrapper
# below sees it, and find hands entries to ds from inside their folder only.
# The one PATH of its own the block may set is the one of the hand-over find.
own_path='PATH=/usr/sbin:/usr/bin:/sbin:/bin find '
code=$(printf '%s\n' "$block" | grep -v '^[[:space:]]*#' | sed 's/[[:space:]]#.*$//')
code=${code//"$own_path"/find }
if printf '%s\n' "$code" | grep -Eq '(^|[[:space:];&|(])[^[:space:];&|()=]*/chown([[:space:];&|)]|$)'; then
  error "the ownership block runs chown by a path"
fi
if printf '%s\n' "$code" | grep -Eq '(^|[^[:alnum:]_])PATH\+?=|(^|[[:space:];&|(])(env|command[[:space:]]+-p)([[:space:]]|$)'; then
  error "the ownership block runs a command with a PATH other than the one of the hand-over find"
fi
case $code in
  *"-exec "*) error "the ownership block hands entries to ds with find -exec, not -execdir" ;;
esac

if [ "$(id -u)" != "0" ] || ! id ds > /dev/null 2>&1; then
  echo "skip: the ownership cases need root and a ds account"
  exit "$fail"
fi

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
chmod 755 "$root"
DIR="$root/www/documentserver"

# The tree as dpkg leaves it, all root's, with the parts that ds got from an
# earlier version (a ds owned folder with a link in it).
mkdir -p "$DIR/server/tools" "$DIR/server/FileConverter/bin" "$DIR/server/DocService" "$DIR/npm" \
  "$DIR/web-apps/apps" "$DIR/sdkjs-plugins" "$DIR-example/files"
for f in server/tools/pluginsmanager server/tools/allfontsgen server/FileConverter/bin/x2t \
  server/FileConverter/bin/libgraphics.so server/FileConverter/bin/libkernel.so.1 \
  server/FileConverter/bin/DoctRenderer.config server/DocService/docservice npm/json npm/package.json \
  web-apps/apps/api.js; do
  echo test > "$DIR/$f"
done
echo test > "$DIR-example/files/example.docx"
touch "$root/victim" "$root/victim-ds"
chown ds:ds "$root/victim-ds"
chown -R ds:ds "$DIR/web-apps"
# The example folder is ds's from an earlier version; ds put a link named npm
# into it that leads to a folder with a file of its own named json.
mkdir "$root/elsewhere"
touch "$root/elsewhere/json"
chown ds:ds "$root/elsewhere/json"
chown -R ds:ds "$DIR-example"
ln -s "$root/elsewhere" "$DIR-example/npm"
chown -h ds:ds "$DIR-example/npm"
ln -s "$root/victim" "$DIR/web-apps/apps/link.js"
ln -s "$root/victim-ds" "$DIR/server/tools/link"
chown -h ds:ds "$DIR/web-apps/apps/link.js"

# Every chown call is logged with the folder it runs in.
wrap="$root/bin"
mkdir "$wrap"
real_chown=$(command -v chown)
cat > "$wrap/chown" <<EOF
#!/usr/bin/env bash
printf '%s' "\$PWD" >> "$root/calls"
printf '\t%s' "\$@" >> "$root/calls"
printf '\n' >> "$root/calls"
exec "$real_chown" "\$@"
EOF
chmod 755 "$wrap/chown"
: > "$root/calls"

kept=("$DIR" "$DIR/server" "$DIR/server/FileConverter" "$DIR/server/FileConverter/bin"
  "$DIR/server/FileConverter/bin/x2t" "$DIR/server/FileConverter/bin/libgraphics.so"
  "$DIR/server/FileConverter/bin/libkernel.so.1" "$DIR/server/tools" "$DIR/server/tools/pluginsmanager"
  "$DIR/server/tools/allfontsgen" "$DIR/server/tools/link" "$DIR/npm" "$DIR/npm/json")
# ds gets every other entry of the tree, links included. The list is taken
# before the block runs, so an entry that the block removes counts as missing.
given=()
while IFS= read -r p; do
  for k in "${kept[@]}"; do
    if [ "$p" = "$k" ]; then
      continue 2
    fi
  done
  given+=("$p")
done < <(find "$DIR" "$DIR-example")

# The hand-over runs find with a PATH of its own; the wrapper goes in front of
# it. The block itself runs with an empty entry in PATH, which find -execdir
# refuses when it gets that PATH.
case $block in
  *"$own_path"*) block=${block//"$own_path"/"PATH=$wrap:/usr/sbin:/usr/bin:/sbin:/bin find "} ;;
  *) error "the hand-over find does not run with a PATH of its own" ;;
esac
if ! PATH="$wrap:$PATH:" DIR="$DIR" bash -c "set -e; $block"; then
  error "the ownership block of $template stopped with an error"
fi

# 1. No chown call gives ds a kept path, or a folder above one with -R, and
# every call that gives ds something works from inside the folder (./name, as
# find -execdir passes it), so a folder swapped on the way cannot redirect it.
# A chown that does not go through PATH is not logged, so every path that ds
# gets must show up in a logged call.
ds_calls=0
handed=()
while IFS=$'\t' read -r -a call; do
  pwd=${call[0]}
  args=("${call[@]:1}")
  owner="" recursive=0
  for a in "${args[@]}"; do
    case $a in
      -R | --recursive) recursive=1 ;;
      -*) ;;
      *) if [ -z "$owner" ]; then owner=$a; fi ;;
    esac
  done
  # Any owner other than root (ds, ds:, ds:root, a number, a group) counts as
  # giving the path away.
  case $owner in
    root | root: | root:root | root:0 | 0 | 0: | 0:0 | 0:root) continue ;;
  esac
  ds_calls=$((ds_calls + 1))
  seen=0
  for a in "${args[@]}"; do
    case $a in
      -*) continue ;;
    esac
    if [ "$seen" = 0 ]; then
      seen=1
      continue
    fi
    case $a in
      ./*/* | /*) error "handed to ds by a path, not from inside its folder: $a" ;;
      ./*) ;;
      *) error "handed to ds by a path, not from inside its folder: $a" ;;
    esac
    case $a in
      /*) p=$a ;;
      *) p="$pwd/${a#./}" ;;
    esac
    p=${p%/}
    handed+=("$p")
    for k in "${kept[@]}"; do
      if [ "$p" = "$k" ]; then
        error "handed to ds: $k"
      elif [ "$recursive" = 1 ]; then
        case $k in "$p"/*) error "handed to ds with all in it: $p (holds $k)" ;; esac
      fi
    done
  done
done < "$root/calls"
if [ "$ds_calls" = 0 ]; then
  error "no chown call that gives ds something was logged"
fi
for g in "${given[@]}"; do
  found=0
  for h in "${handed[@]}"; do
    if [ "$h" = "$g" ]; then
      found=1
      break
    fi
  done
  [ "$found" = 1 ] || error "given to ds without a logged chown call: $g"
done

# 2. What root runs stays root's, ds gets the rest.
for k in "${kept[@]}"; do
  [ "$(stat -c %U "$k")" = root ] || error "not root's after the postinst: $k"
done
for g in "${given[@]}"; do
  [ "$(stat -c %U "$g")" = ds ] || error "not given to ds by the postinst: $g"
done

# 3. Links are not followed.
[ "$(stat -c %U "$root/victim")" = root ] || error "the postinst followed a link in a folder of ds"
[ "$(stat -c %U "$root/victim-ds")" = ds ] || error "the postinst followed a link in the tools folder"
[ "$(stat -c %U "$root/elsewhere/json")" = ds ] || error "the postinst followed a link in the example folder"

if [ "$fail" = 0 ]; then
  echo "deb postinst ownership: all cases passed"
fi
exit "$fail"
