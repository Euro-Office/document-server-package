#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only
#
# The deb postinst hands the document server folder to ds, except for what the
# root owned scripts in /usr/bin run (tools, x2t and its libraries), the
# database schema files that the postinst runs as root, and the folders on the
# way down to them. Runs that part of the postinst on a small
# folder tree and checks that these paths are never handed to ds, not even for
# a moment, that ds gets the rest, that no link in the tree is followed, and
# that the hand-over also works when PATH holds an empty entry. The code of
# that part must be the reviewed code pinned below. The path checks go by
# name only: they do not see hard links and skip arguments that start with
# a dash, which is left to the pin.
set -eu
# -P: the tree is found also when the script is called through a linked
# folder. CDPATH is cleared so that the relative cd stays in this tree.
CDPATH='' cd -P -- "$(dirname -- "$0")/.."

template=deb/template/postinst.m4
fail=0
error() {
  echo "::error::$1"
  fail=1
}

start='# grand owner rights for home dir for ds user'
end='# The webroot of documentserver-letsencrypt.sh'
# Some awk versions end a line at a NUL byte while bash skips the byte and
# runs the rest, so a template with a NUL byte is not read at all.
if [ "$(tr -cd '\000' < "$template" | wc -c)" -ne 0 ]; then
  echo "::error::$template holds a NUL byte"
  exit 1
fi
for marker in "$start" "$end"; do
  if [ "$(grep -c -F -- "$marker" "$template" || true)" != 1 ]; then
    echo "::error::the line '$marker' must be in $template exactly once"
    exit 1
  fi
done
block=$(awk -v s="$start" -v e="$end" 'index($0, s) {p=1} index($0, e) {exit} p' "$template")
if [ -z "$block" ]; then
  echo "::error::ownership block not found in $template"
  exit 1
fi

# The code of the block (comment lines and indentation aside) must be exactly
# the reviewed code below. The cases further down only see the chown calls
# that go through PATH, so a change to the block has to be checked by hand:
# every chown and chgrp goes through PATH, the one PATH of its own is the one
# of the hand-over find, and find hands entries to ds with -execdir. Then
# update the lines here.
# Only spaces and tabs are taken as indentation, as bash does; any other
# byte outside printable ASCII fails.
if printf '%s\n' "$block" | LC_ALL=C grep -q $'[^\t -~]'; then
  error "the ownership block holds a byte other than printable ASCII or a tab"
fi
code=$(printf '%s\n' "$block" | LC_ALL=C sed $'s/^[ \t]*//' | grep -v -e '^#' -e '^$' || true)
expected=$(
  cat << 'EOF'
for f in "$DIR" "$DIR"/server "$DIR"/server/FileConverter "$DIR"/npm "$DIR"/server/tools "$DIR"/server/tools/* "$DIR"/server/FileConverter/bin "$DIR"/server/FileConverter/bin/x2t "$DIR"/server/FileConverter/bin/*.so* "$DIR"/npm/json "$DIR"/server/schema
do
if [ -e "$f" ] || [ -L "$f" ]; then chown -h root:root "$f"; fi
done
for top in "$DIR"*
do
PATH=/usr/sbin:/usr/bin:/sbin:/bin find "$top" \( -path "$DIR/server/schema/*" -execdir chown -h root:root {} + \) -o \( -path "$DIR" -o -path "$DIR/server" -o -path "$DIR/server/FileConverter" -o -path "$DIR/npm" -o -path "$DIR/server/tools" -o -path "$DIR/server/tools/*" -o -path "$DIR/server/FileConverter/bin" -o -path "$DIR/server/FileConverter/bin/x2t" -o -path "$DIR/server/FileConverter/bin/*.so*" -o -path "$DIR/npm/json" -o -path "$DIR/server/schema" \) -o -execdir chown -h ds:ds {} +
done
if command -v runuser > /dev/null 2>&1; then
AS_DS="runuser -u ds --"
else
AS_DS="setpriv --reuid ds --regid ds --init-groups --"
fi
setsid -w $AS_DS find "$DIR"* -user ds ! -type l -exec chmod a-w {} + \
< /dev/null 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- 2>&1 | cat
EOF
)
if [ "$code" != "$expected" ]; then
  error "the code of the ownership block changed; check it as described in $0 and update the expected lines there"
  diff <(printf '%s\n' "$expected") <(printf '%s\n' "$code") || true
fi
own_path='PATH=/usr/sbin:/usr/bin:/sbin:/bin find '

if [ "$(id -u)" != "0" ] || ! id ds > /dev/null 2>&1; then
  echo "skip: the ownership cases need root and a ds account"
  exit "$fail"
fi

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
# The calls log the folder without links, so the tree is named that way too.
root=$(cd "$root" && pwd -P)
chmod 755 "$root"
DIR="$root/www/documentserver"

# The tree as dpkg leaves it, all root's, with the parts that ds got from an
# earlier version (a ds owned folder with a link in it).
mkdir -p "$DIR/server/tools" "$DIR/server/FileConverter/bin" "$DIR/server/DocService" "$DIR/npm" \
  "$DIR/server/schema/postgresql/upgrade" "$DIR/server/schema/mysql" "$DIR/web-apps/apps" "$DIR/sdkjs-plugins" "$DIR-example/files"
for f in server/tools/pluginsmanager server/tools/allfontsgen server/FileConverter/bin/x2t \
  server/FileConverter/bin/libgraphics.so server/FileConverter/bin/libkernel.so.1 \
  server/FileConverter/bin/DoctRenderer.config server/DocService/docservice npm/json npm/package.json \
  server/schema/postgresql/createdb.sql server/schema/postgresql/upgrade/upgradev630.sql \
  server/schema/mysql/createdb.sql web-apps/apps/api.js; do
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
# An earlier version gave the schema folder to ds; ds put a link into it.
chown -R ds:ds "$DIR/server/schema"
ln -s "$root/victim-ds" "$DIR/server/schema/postgresql/link.sql"
chown -h ds:ds "$DIR/server/schema/postgresql/link.sql"
chown -h ds:ds "$DIR/web-apps/apps/link.js"

# Every chown and chgrp call is logged with the folder it runs in. Paths go
# into the generated code quoted with %q, so a TMPDIR with a space works.
wrap="$root/bin"
mkdir "$wrap"
calls_q=$(printf %q "$root/calls")
for cmd in chown chgrp; do
  real_q=$(printf %q "$(command -v "$cmd")")
  cat > "$wrap/$cmd" << EOF
#!/usr/bin/env bash
printf '%s\t%s' "\$(pwd -P)" "$cmd" >> $calls_q
printf '\t%s' "\$@" >> $calls_q
printf '\n' >> $calls_q
exec $real_q "\$@"
EOF
  chmod 755 "$wrap/$cmd"
  # The probe sets owner and group 0 on the wrapper itself, which root may
  # always do and GNU and busybox both accept. Its log line is dropped below.
  if ! "$wrap/$cmd" -h 0 "$wrap/$cmd" > /dev/null 2>&1; then
    echo "::error::the $cmd wrapper in $wrap does not run (noexec TMPDIR?)"
    exit 1
  fi
done
: > "$root/calls"

# True when an owner (chown) or :group (chgrp) leaves the path with root:
# root, 0 or +0 for the user and the group, the group may be left out.
stays_root() {
  local user group part
  case $1 in
    *:*) user=${1%%:*} group=${1#*:} ;;
    *.*) user=${1%%.*} group=${1#*.} ;;
    *) user=$1 group="" ;;
  esac
  for part in "$user" "$group"; do
    case ${part#+} in
      "" | root | 0) ;;
      *) return 1 ;;
    esac
  done
}

kept=("$DIR" "$DIR/server" "$DIR/server/FileConverter" "$DIR/server/FileConverter/bin"
  "$DIR/server/FileConverter/bin/x2t" "$DIR/server/FileConverter/bin/libgraphics.so"
  "$DIR/server/FileConverter/bin/libkernel.so.1" "$DIR/server/tools" "$DIR/server/tools/pluginsmanager"
  "$DIR/server/tools/allfontsgen" "$DIR/server/tools/link" "$DIR/npm" "$DIR/npm/json"
  "$DIR/server/schema" "$DIR/server/schema/postgresql" "$DIR/server/schema/postgresql/createdb.sql"
  "$DIR/server/schema/postgresql/link.sql" "$DIR/server/schema/postgresql/upgrade"
  "$DIR/server/schema/postgresql/upgrade/upgradev630.sql" "$DIR/server/schema/mysql"
  "$DIR/server/schema/mysql/createdb.sql")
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

# The modes of the entries kept root's, which the block leaves as they are.
chmod 0644 "$DIR/server/FileConverter/bin/x2t" "$DIR/server/schema/postgresql/createdb.sql"
chmod 0755 "$DIR" "$DIR/server/tools"
kept_modes=$(for k in "${kept[@]}"; do stat -c '%a %n' "$k"; done)

# The hand-over runs find with a PATH of its own; the wrapper goes in front of
# it. The block itself runs with an empty entry in PATH, which find -execdir
# refuses when it gets that PATH.
case $block in
  *"$own_path"*) block=${block//"$own_path"/"PATH=$(printf %q "$wrap"):/usr/sbin:/usr/bin:/sbin:/bin find "} ;;
  *) error "the hand-over find does not run with a PATH of its own" ;;
esac
if ! PATH="$wrap:$PATH:" DIR="$DIR" bash -c "set -e; $block"; then
  error "the ownership block of $template stopped with an error"
fi

# 1. No chown call gives ds a kept path, a folder above one with -R, or
# anything outside the document server folders, and
# every call that gives ds something works from inside the folder (./name, as
# find -execdir passes it), so a folder swapped on the way cannot redirect it.
# A chown that does not go through PATH is not logged, so every path that ds
# gets must show up in a logged call.
ds_calls=0
handed=()
while IFS=$'\t' read -r -a call; do
  pwd=${call[0]}
  cmd=${call[1]}
  args=("${call[@]:2}")
  owner="" recursive=0
  for a in "${args[@]}"; do
    case $a in
      --ref*) error "$cmd takes the owner from another file: ${call[*]:2}" ;;
      --f*) error "$cmd changes only files of a given owner (--from), not read here: ${call[*]:2}" ;;
      --rec*) recursive=1 ;;
      --*) ;;
      # No short option takes an argument, so -R may come with others (-hR).
      -*R*) recursive=1 ;;
      -*) ;;
      *) if [ -z "$owner" ]; then owner=$a; fi ;;
    esac
  done
  # Any owner or group other than root (ds, ds:, ds:root, :ds, a number)
  # counts as giving the path away.
  if [ "$cmd" = chgrp ]; then
    owner=":$owner"
  fi
  if stays_root "$owner"; then
    continue
  fi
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
      ./*/* | /* | ./. | ./..) error "handed to ds by a path, not from inside its folder: $a" ;;
      ./*) ;;
      *) error "handed to ds by a path, not from inside its folder: $a" ;;
    esac
    case $a in
      /*) p=$a ;;
      *) p="$pwd/${a#./}" ;;
    esac
    p=${p%/}
    case $p in
      "$DIR"/* | "$DIR-example" | "$DIR-example"/*) ;;
      *) error "handed to ds outside the document server folders: $p" ;;
    esac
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
  [ "$(stat -c %U:%G "$k")" = root:root ] || error "not root's after the postinst: $k"
done
for g in "${given[@]}"; do
  [ "$(stat -c %U:%G "$g")" = ds:ds ] || error "not given to ds by the postinst: $g"
done

# 3. Links are not followed.
[ "$(stat -c %U:%G "$root/victim")" = root:root ] || error "the postinst followed a link in a folder of ds"
[ "$(stat -c %U:%G "$root/victim-ds")" = ds:ds ] || error "the postinst followed a link in the tools or schema folder"
[ "$(stat -c %U:%G "$root/elsewhere/json")" = ds:ds ] || error "the postinst followed a link in the example folder"

# 4. ds makes its own entries read-only; root changes no mode in the tree,
# so the entries kept root's keep theirs.
while IFS= read -r p; do
  error "still writable after the postinst: $p"
done < <(find "$DIR" "$DIR-example" -user ds ! -type l -perm /222)
if [ "$(for k in "${kept[@]}"; do stat -c '%a %n' "$k"; done)" != "$kept_modes" ]; then
  error "the postinst changed the mode of an entry kept root's"
  diff <(printf '%s\n' "$kept_modes") <(for k in "${kept[@]}"; do stat -c '%a %n' "$k"; done) || true
fi

if [ "$fail" = 0 ]; then
  echo "deb postinst ownership: all cases passed"
fi
exit "$fail"
