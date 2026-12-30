#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only
#
# documentserver-generate-allfonts.sh runs as root and ds may start it through
# sudo. Checks that the generators run as ds in a session of their own, that
# root writes nothing in the folders of ds, and that the files of the converter
# end up owned by root with the content ds generated, and only while the
# converter's folder belongs to root alone, and that a step that fails or is
# refused makes the script end with a failure. The generators are stubs that
# write what the real ones write, to the paths they get.
set -eu
cd "$(dirname "$0")/.."

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
www="$root/www"
bin="$www/server/FileConverter/bin"
tools="$www/server/tools"
mkdir -p "$bin" "$tools" "$www/sdkjs/common/Images" "$www/sdkjs/slide/themes" "$www/sdkjs/word" \
  "$www/fonts" "$www/core-fonts" "$root/Data/custom-fonts" "$root/stubs"
runs="$root/runs"
sids="$root/sids"
fds="$root/fds"
input="$root/input"
: > "$input"

as_root_with_ds=
no_switch=
if [ "$(id -u)" = "0" ] && id ds > /dev/null 2>&1; then
  if command -v runuser > /dev/null; then
    as_root_with_ds=1; as_ds() { runuser -u ds -- "$@"; }
  elif command -v setpriv > /dev/null; then
    as_root_with_ds=1; as_ds() { setpriv --reuid ds --regid ds --init-groups -- "$@"; }
  else
    no_switch=1
  fi
fi

# Each stub notes who ran it, then writes its outputs.
cat > "$tools/allfontsgen" <<EOF
#!/bin/sh
echo "allfontsgen \$(id -un)" >> "$runs"
cut -d' ' -f6 /proc/\$\$/stat >> "$sids"
open=; for n in 3 4 5 6 7 8 9; do [ ! -e /proc/\$\$/fd/\$n ] || open="\$open \$n"; done
echo "\$(readlink /proc/\$\$/fd/0) \$(readlink /proc/\$\$/fd/1) \$(readlink /proc/\$\$/fd/2) open:\$open" >> "$fds"
for a in "\$@"; do
  case "\$a" in
    --allfonts-web=*) web=\${a#*=} ;;
    --allfonts=*) all=\${a#*=} ;;
    --selection=*) sel=\${a#*=} ;;
    --images=*) img=\${a#*=} ;;
    --output-web=*) out=\${a#*=} ;;
    --replacements=*) rep=\${a#*=} ;;
  esac
done
echo web-fonts > "\$web"
echo all-fonts > "\$all"
echo selection > "\$sel"
echo fonts-log > "\$(dirname "\$sel")/fonts.log"
echo thumb > "\$img/fonts_thumbnail.png"
echo font > "\$out/000"
[ ! -e "\$rep" ] || cat "\$rep" > "\$img/replacements"
# Marker files make the stub leave a link, a pipe or a larger file among its outputs.
[ ! -e "$root/link-stage" ] || ln -sf "$root/root-only" "\$(dirname "\$sel")/fonts.log"
[ ! -e "$root/big-stage" ] || echo fonts-log-0 > "\$(dirname "\$sel")/fonts.log"
[ ! -e "$root/pipe-stage" ] || { rm -f "\$(dirname "\$sel")/fonts.log"; mkfifo "\$(dirname "\$sel")/fonts.log"; }
if [ -e "$root/full-stage" ]; then
  ulimit -S -f unlimited
  head -c 2000 /dev/zero > "\$all"
fi
[ ! -e "$root/fontsgen-fails" ] || exit 1
exit 0
EOF
cat > "$tools/allthemesgen" <<EOF
#!/bin/sh
echo "allthemesgen \$(id -un) \$(cat "$bin/AllFonts.js" 2> /dev/null)" >> "$runs"
postfix=plain
for a in "\$@"; do
  case "\$a" in --output=*) out=\${a#*=} ;; --postfix=*) postfix=\${a#*=} ;; esac
done
echo theme > "\$out/themes_thumbnail.png"
# The file themes-fails names the one run that fails.
[ "\$(cat "$root/themes-fails" 2> /dev/null)" != "\$postfix" ] || exit 1
exit 0
EOF
cat > "$bin/x2t" <<EOF
#!/bin/sh
echo "x2t \$(id -un) \$*" >> "$runs"
cut -d' ' -f6 /proc/\$\$/stat >> "$sids"
open=; for n in 3 4 5 6 7 8 9; do [ ! -e /proc/\$\$/fd/\$n ] || open="\$open \$n"; done
echo "\$(readlink /proc/\$\$/fd/0) \$(readlink /proc/\$\$/fd/1) \$(readlink /proc/\$\$/fd/2) open:\$open" >> "$fds"
echo cache > "$www/sdkjs/word/sdk-all.cache"
[ ! -e "$root/cache-fails" ] || exit 1
exit 0
EOF
# The json tool of the packages, when JSON_TOOL is its path, or else a script that
# does the same for "-f FILE -e CODE KEY", the way the font script calls it.
mkdir -p "$www/npm" "$root/etc"
if [ -n "${JSON_TOOL:-}" ]; then
  cp "$JSON_TOOL" "$www/npm/json"
else
  cat > "$www/npm/json" <<'EOF'
#!/usr/bin/env node
const [, , f, file, e, code, key] = process.argv;
if (f !== '-f' || e !== '-e') throw new Error('unexpected arguments');
const value = JSON.parse(require('fs').readFileSync(file, 'utf8'));
new Function(code).call(value);
if (value[key] !== undefined) console.log(value[key]);
EOF
fi
chmod 755 "$www/npm/json"
for stub in pgrep systemctl supervisorctl; do
  printf '#!/bin/sh\nexit 1\n' > "$root/stubs/$stub"
done
printf '#!/bin/sh\n[ ! -e "%s" ] || exit 1\n' "$root/flush-fails" > "$root/stubs/documentserver-flush-cache.sh"
chmod 755 "$tools"/* "$bin/x2t" "$root/stubs"/*

script="$root/generate-allfonts.sh"
sed -e "s|/var/www/M4_DS_PREFIX|$www|g" -e "s|/etc/M4_DS_PREFIX|$root/etc|g" \
  common/documentserver/bin/documentserver-generate-allfonts.sh.m4 > "$script"
chmod 755 "$script"
# The same script with a size limit of 10 bytes for the converter's files.
small="$root/generate-allfonts-small.sh"
sed -e 's/^MAX_SIZE=.*/MAX_SIZE=10/' "$script" > "$small"
grep -qx 'MAX_SIZE=10' "$small" || { echo "::error::no MAX_SIZE line in the script"; exit 1; }

fail=0
ok() { echo "ok   $1"; }
bad() { echo "::error::$1"; fail=1; }

reset() {
  rm -rf "$runs" "$sids" "$fds" "$root/link-stage" "$root/pipe-stage" "$root/big-stage" "$root/full-stage" \
    "$root/fontsgen-fails" "$root/themes-fails" "$root/cache-fails" "$root/flush-fails" \
    "$bin/AllFonts.js" "$bin/font_selection.bin" "$bin/fonts.log"
  : > "$runs"; chmod 666 "$runs"; : > "$sids"; chmod 666 "$sids"; : > "$fds"; chmod 666 "$fds"
  if [ -n "$as_root_with_ds" ]; then
    # As the packages install it: the tree and the converter's folder belong to
    # root, sdkjs and fonts to ds.
    chmod 755 "$root"
    chown -R root:root "$root"
    chown -R ds:ds "$www/sdkjs" "$www/fonts" "$root/Data"
  fi
}

# The caller has more files open than 0 to 2.
run() { PATH="$root/stubs:$PATH" timeout 120 sh "${1:-$script}" true < "$input" > /dev/null 2>&1 3< "$input" 4< "$input" 5< "$input" 6< "$input" 7< "$input" 8< "$input" 9< "$input"; }
stages() { find /tmp -maxdepth 1 -name 'allfonts.*' 2> /dev/null | wc -l; }
stages_before=$(stages)

# As root with a ds account but no way to become ds, nothing may run as root.
if [ -n "$no_switch" ]; then
  reset
  status=0; run || status=$?
  if [ "$status" -ne 0 ] && [ ! -s "$runs" ] && [ ! -e "$bin/AllFonts.js" ]; then
    ok "without runuser or setpriv: refused, no generator ran"
  else
    bad "without runuser or setpriv: a generator ran as root (exit $status)"
  fi
  exit "$fail"
fi

# The plain run: every output in place, old compressed copies gone.
reset
: > "$www/fonts/000.gz"; : > "$www/sdkjs/common/AllFonts.js.gz"; : > "$www/sdkjs/common/Images/a.png.gz"
: > "$www/sdkjs/slide/themes/themes.js.gz"
if run && [ "$(cat "$bin/AllFonts.js")" = all-fonts ] && [ "$(cat "$bin/font_selection.bin")" = selection ] \
   && [ "$(cat "$bin/fonts.log")" = fonts-log ] && [ "$(cat "$www/sdkjs/common/AllFonts.js")" = web-fonts ] \
   && [ -e "$www/sdkjs/common/Images/themes_thumbnail.png" ] && [ -e "$www/sdkjs/word/sdk-all.cache" ] \
   && grep -q 'all-fonts' <(grep '^allthemesgen' "$runs"); then
  ok "every file generated, themes made with the new fonts"
else
  bad "files missing after a run"
fi
if ls -A "$bin" | grep -q '^\.'; then bad "temporary files left in the converter's folder"; else ok "no temporary files left"; fi
if [ -z "$(find "$www" -name '*.gz')" ]; then ok "old .gz files removed"; else bad "old .gz files kept: $(find "$www" -name '*.gz')"; fi
if [ "$(stages)" = "$stages_before" ]; then ok "the generators' folder was removed"; else bad "a folder of the generators was left in /tmp"; fi

# The font replacements are a setting. allfontsgen, which runs as ds, gets them as
# lines in a file of its own run. Without the setting the list is empty.
passed() { sed "/^#/d" "$www/sdkjs/common/Images/replacements" 2> /dev/null; }
setting() { printf '{"services": {}, "fonts": {"replacements": %s}}\n' "$2" > "$1"; }
two=$(printf 'Garamond = EB Garamond\nÆrø = A = B')
if [ -n "$(passed)" ]; then bad "font replacements without the setting"; fi
setting "$root/Data/runtime.json" '[{"font": "Garamond", "replacement": "EB Garamond"}, {"font": "Ærø", "replacement": "A = B"}]'
chmod 600 "$root/Data/runtime.json"
reset
if run && [ "$(passed)" = "$two" ]; then
  ok "the font replacements in runtime.json are passed to allfontsgen"
else
  bad "allfontsgen did not get the font replacements of runtime.json: $(passed)"
fi

# runtime.json comes before local.json, also with an empty list. local.json
# counts when runtime.json has no list or is not there.
setting "$root/etc/local.json" '[{"font": "Consolas", "replacement": "Liberation Mono"}]'
reset
if run && [ "$(passed)" = "$two" ]; then ok "runtime.json comes before local.json"; else bad "local.json came before runtime.json: $(passed)"; fi
setting "$root/Data/runtime.json" '[]'
reset
if run && [ -z "$(passed)" ]; then ok "an empty list in runtime.json comes before local.json too"; else bad "an empty list in runtime.json did not count: $(passed)"; fi
echo '{"services": {}}' > "$root/Data/runtime.json"
reset
if run && [ "$(passed)" = "Consolas = Liberation Mono" ]; then ok "local.json counts when runtime.json has no list"; else bad "the list of local.json was not used: $(passed)"; fi
rm -f "$root/Data/runtime.json"
reset
if run && [ "$(passed)" = "Consolas = Liberation Mono" ]; then ok "local.json counts without runtime.json"; else bad "the list of local.json was not used without runtime.json: $(passed)"; fi

# The admin panel shows the list of local.json for these too.
for none in '{"fonts": null}' '{"fonts": false}' '{"fonts": ""}' '{"fonts": {"replacements": null}}' '[]'; do
  echo "$none" > "$root/Data/runtime.json"
  reset
  if run && [ "$(passed)" = "Consolas = Liberation Mono" ]; then ok "local.json counts when runtime.json is $none"; else bad "the list of local.json was not used with $none: $(passed)"; fi
done

# What is not a list is an empty one, and an item that a line cannot hold is left
# out: a line break would add a replacement that the admin panel does not show.
for empty in '"Garamond = EB Garamond"' '{"font": "Garamond", "replacement": "EB Garamond"}' 7; do
  setting "$root/Data/runtime.json" "$empty"
  reset
  if run && [ -z "$(passed)" ]; then ok "not a list: $empty"; else bad "used as a list: $empty: $(passed)"; fi
done
setting "$root/Data/runtime.json" '[null, "a", {"font": "A"}, {"font": 3, "replacement": "B"}, {"font": "A", "replacement": "B\nC = D"},
  {"font": "A\u0085", "replacement": "B\u0085C"}, {"font": "A\ud83d", "replacement": "\ude00B"}, {"font": "#A", "replacement": "B"}, {"font": "A=B", "replacement": "C"}, {"font": " - ", "replacement": "B"},
  {"font": "A", "replacement": ""}, {"font": "\u2003Garamond\ufeff", "replacement": "\u00a0EB Garamond\n"}]'
reset
if run && [ "$(passed)" = "Garamond = EB Garamond" ]; then ok "items that a line cannot hold are left out"; else bad "wrong items: $(passed)"; fi

# Settings that cannot be read must not go unnoticed, but the fonts are still
# made, with the list of local.json.
warned() {
  out=$(PATH="$root/stubs:$PATH" timeout 120 sh "$script" true 2>&1 < "$input") \
    && [ -s "$bin/AllFonts.js" ] && [ "$(passed)" = "Consolas = Liberation Mono" ] \
    && echo "$out" | grep -q "/Data/runtime.json cannot be read by"
}
echo '{"fonts": ' > "$root/Data/runtime.json"
reset
if warned; then ok "warns about a runtime.json that is no JSON"; else bad "no warning about a broken runtime.json: $out"; fi
# root can read every file, so this needs the switch to ds.
if [ -n "$as_root_with_ds" ]; then
  setting "$root/Data/runtime.json" '[{"font": "Garamond", "replacement": "EB Garamond"}]'
  reset
  chown root:root "$root/Data/runtime.json"
  chmod 600 "$root/Data/runtime.json"
  if warned; then ok "warns about a runtime.json that ds cannot read"; else bad "no warning about an unreadable runtime.json: $out"; fi
fi
rm -f "$root/Data/runtime.json" "$root/etc/local.json" "$www/sdkjs/common/Images/replacements"

# A generator that fails: the run ends with a failure, the steps after it still ran.
for step in fontsgen themes:plain themes:ios themes:android cache; do
  reset
  echo "${step#*:}" > "$root/${step%%:*}-fails"
  status=0; run || status=$?
  if [ "$status" -eq 1 ] && [ "$(cat "$bin/AllFonts.js" 2> /dev/null)" = all-fonts ] && grep -q '^x2t' "$runs"; then
    ok "a failing $step step: exit 1, the other steps ran"
  else
    bad "a failing $step step: exit $status"
  fi
done

# Without the argument "true" the script also flushes the cache; when that
# fails, so does the run.
for flush in works fails; do
  reset
  [ "$flush" = works ] || : > "$root/flush-fails"
  status=0; PATH="$root/stubs:$PATH" timeout 120 sh "$script" < "$input" > /dev/null 2>&1 || status=$?
  if [ "$status" -eq "$( [ "$flush" = works ] && echo 0 || echo 1 )" ]; then
    ok "without 'true', the cache flush $flush: exit $status"
  else
    bad "without 'true', the cache flush $flush: exit $status"
  fi
done

if [ -n "$as_root_with_ds" ]; then
  # Who ran the generators: the editor scripts, themes and fonts belong to ds.
  if [ "$(cut -d' ' -f2 "$runs" | sort -u)" = ds ] && [ "$(wc -l < "$runs")" -eq 5 ]; then
    ok "every generator ran as ds"
  else
    bad "a generator ran as someone else than ds: $(cut -d' ' -f1,2 "$runs" | sort -u | tr '\n' ' ')"
  fi
  if [ -s "$sids" ] && ! grep -qx "$(cut -d' ' -f6 /proc/$$/stat)" "$sids"; then
    ok "the generators ran in a session of their own"
  else
    bad "a generator ran in the caller's session"
  fi
  if [ -s "$fds" ] && ! grep -qv '^/dev/null pipe:\[[0-9]*\] pipe:\[[0-9]*\] open:$' "$fds"; then
    ok "the generators read /dev/null and write into pipes, not into the caller's files"
  else
    bad "a generator got the caller's files: $(sort -u "$fds" | tr '\n' ' ')"
  fi

  if [ "$(stat -c '%U:%G %a' "$bin/AllFonts.js")" = "root:root 644" ] \
     && [ "$(stat -c '%U:%G %a' "$bin/font_selection.bin")" = "root:root 644" ]; then
    ok "the converter's font files belong to root, readable for all"
  else
    bad "the converter's font files: $(stat -c '%n %U:%G %a' "$bin/AllFonts.js" "$bin/font_selection.bin" | tr '\n' ' ')"
  fi

  # The caller's error output is closed and the environment holds an old
  # status: a step that could not start counts as failed, not as done.
  reset
  status=0
  # Some timeout builds reopen a closed fd 2, so close it after timeout starts.
  ds_status=0 PATH="$root/stubs:$PATH" timeout 120 sh -c 'exec 2>&-; exec sh "$0" "$@"' "$script" true < "$input" > /dev/null || status=$?
  if [ "$status" -ne 0 ] || [ "$(wc -l < "$runs")" -eq 5 ]; then
    ok "error output closed: the run fails or every generator ran (exit $status)"
  else
    bad "error output closed: exit 0 although only $(wc -l < "$runs") generators ran"
  fi

  # sdkjs/common belongs to root, as after copying a new sdkjs over the
  # installed one: allfontsgen cannot write AllFonts.js but ends with 0. The
  # run must fail, an old AllFonts.js must not count as new.
  reset
  echo old-fonts > "$www/sdkjs/common/AllFonts.js"
  touch -d '1 hour ago' "$www/sdkjs/common/AllFonts.js"
  chown -R root:root "$www/sdkjs/common"
  status=0; run || status=$?
  if [ "$status" -ne 0 ]; then
    ok "AllFonts.js not written for the editors: the run fails"
  else
    bad "AllFonts.js not written for the editors: exit 0"
  fi
  rm -f "$www/sdkjs/common/AllFonts.js"

  # An output in sdkjs that is a link to a file of another user: that file keeps
  # its content.
  reset
  other="$root/other"
  echo original > "$other"; chmod 644 "$other"
  rm -f "$www/sdkjs/common/AllFonts.js"; ln -s "$other" "$www/sdkjs/common/AllFonts.js"; chown -h ds:ds "$www/sdkjs/common/AllFonts.js"
  run || true
  if [ "$(cat "$other")" = original ]; then
    ok "a link in sdkjs/common: the file behind it is unchanged"
  else
    bad "the file behind a link in sdkjs/common changed"
  fi
  rm -f "$www/sdkjs/common/AllFonts.js"

  # An output of the generators that is a link to a file of root is not copied,
  # and nothing is left behind.
  reset
  echo "root only" > "$root/root-only"; chmod 600 "$root/root-only"
  : > "$root/link-stage"
  status=0; run || status=$?
  if [ "$status" -eq 1 ] && ! grep -qs 'root only' "$bin/fonts.log"; then
    ok "a link among the generated files is not copied"
  else
    bad "a link among the generated files: exit $status, $(grep -c 'root only' "$bin/fonts.log" 2> /dev/null) copies"
  fi
  if ls -A "$bin" | grep -q '^\.'; then bad "temporary files left after a file was not copied"; else ok "no temporary files left after a file was not copied"; fi
  if [ "$(stages)" = "$stages_before" ]; then ok "the generators' folder was removed after a file was not copied"; else bad "a folder of the generators was left in /tmp"; fi
  rm -f "$root/root-only"

  # An output that is a pipe is not read: the run ends, the file is not copied.
  reset
  : > "$root/pipe-stage"
  status=0; run || status=$?
  if [ "$status" -eq 1 ] && [ ! -e "$bin/fonts.log" ] && [ "$(cat "$bin/AllFonts.js")" = all-fonts ]; then
    ok "a pipe among the outputs is not copied"
  else
    bad "a pipe among the outputs: exit $status"
  fi

  # The old AllFonts.js is a link to a folder: the new file takes its place.
  reset
  mkdir "$root/elsewhere"
  ln -s "$root/elsewhere" "$bin/AllFonts.js"
  status=0; run || status=$?
  if [ "$status" -eq 0 ] && [ -f "$bin/AllFonts.js" ] && [ ! -L "$bin/AllFonts.js" ] && [ -z "$(ls -A "$root/elsewhere")" ]; then
    ok "a link to a folder in place of AllFonts.js is replaced"
  else
    bad "the link to a folder in place of AllFonts.js: exit $status, followed or kept"
  fi
  rm -rf "$root/elsewhere"

  # The converter's folder, or one above it, can be changed by ds: nothing is
  # copied into it, the generators still run as ds.
  for writable in "$bin" "$www/server"; do
    reset
    chown ds "$writable"
    status=0; run || status=$?
    if [ "$status" -eq 1 ] && [ ! -e "$bin/AllFonts.js" ] && [ ! -e "$bin/fonts.log" ] \
       && [ "$(cut -d' ' -f2 "$runs" | sort -u)" = ds ]; then
      ok "nothing copied while ${writable#"$root"/} belongs to ds, exit 1"
    else
      bad "files copied while ${writable#"$root"/} belongs to ds"
    fi
    chown root "$writable"
  done
  for mode in 775 757; do
    reset
    chmod "$mode" "$bin"
    status=0; run || status=$?
    if [ "$status" -eq 1 ] && [ ! -e "$bin/AllFonts.js" ]; then
      ok "nothing copied while the converter's folder has mode $mode, exit 1"
    else
      bad "a folder with mode $mode: exit $status, $(ls -A "$bin" | tr '\n' ' ')"
    fi
    chmod 755 "$bin"
  done

  # The converter's folder reached through a link: the files go to the real
  # folder while every folder on its real path and on the path as written
  # belongs to root alone, and nowhere when one of them belongs to ds.
  for owner in root ds written; do
    reset
    mkdir -p "$root/area/real"
    mv "$www/server" "$root/area/real/server"; ln -s "$root/area/real/server" "$www/server"
    case "$owner" in
      written) chown ds "$www" ;;
      *) chown "$owner" "$root/area" ;;
    esac
    status=0; run || status=$?
    if [ "$owner" = root ]; then
      if [ "$status" -eq 0 ] && [ "$(cat "$root/area/real/server/FileConverter/bin/AllFonts.js" 2> /dev/null)" = all-fonts ]; then
        ok "converter's folder behind a link, real path of root: files copied"
      else
        bad "converter's folder behind a link, real path of root: files not copied"
      fi
    elif [ "$status" -eq 1 ] && [ ! -e "$bin/AllFonts.js" ] && [ ! -e "$bin/fonts.log" ]; then
      ok "exit 1, nothing copied while a folder on the $( [ "$owner" = ds ] && echo real || echo written ) path belongs to ds"
    else
      bad "files copied while a folder on the $( [ "$owner" = ds ] && echo real || echo written ) path belongs to ds"
    fi
    rm "$www/server"; mv "$root/area/real/server" "$www/server"; rm -rf "$root/area"
  done

  # A file larger than the limit is not copied, one of exactly the limit is.
  reset
  : > "$root/big-stage"
  status=0; run "$small" || status=$?
  if [ "$status" -eq 1 ] && [ "$(cat "$bin/AllFonts.js")" = all-fonts ] && [ ! -e "$bin/fonts.log" ] \
     && ! ls -A "$bin" | grep -q '^\.'; then
    ok "a file over the size limit is not copied, one at the limit is"
  else
    bad "size limit: $(ls -A "$bin" | tr '\n' ' ')"
  fi

  # Root cannot write the whole file (here a limit on the file size, as with a
  # full disk): the cut-off file is not put in place, nothing is left behind.
  reset
  : > "$root/full-stage"
  status=0; (ulimit -S -f 1; run) || status=$?
  if [ "$status" -eq 1 ] && [ ! -e "$bin/AllFonts.js" ] && [ "$(cat "$bin/fonts.log")" = fonts-log ] && ! ls -A "$bin" | grep -q '^\.'; then
    ok "a file root could not write completely is not put in place"
  else
    bad "a file root could not write completely: $(ls -lA "$bin" | tr '\n' ' ')"
  fi

  # The new file cannot take the place of the old one (a folder with files in
  # it): nothing temporary is left in the converter's folder.
  reset
  mkdir "$bin/AllFonts.js"; : > "$bin/AllFonts.js/keep"
  status=0; run || status=$?
  if [ "$status" -eq 1 ] && [ -e "$bin/AllFonts.js/keep" ] && [ "$(cat "$bin/fonts.log")" = fonts-log ] && ! ls -A "$bin" | grep -q '^\.'; then
    ok "a file that cannot be put in place leaves nothing behind"
  else
    bad "a file that could not be put in place: $(ls -A "$bin" | tr '\n' ' ')"
  fi
  rm -rf "$bin/AllFonts.js"

  # Without runuser and setpriv, or without setsid, root runs no generator.
  tools_dir="$root/tools-only"
  for missing in "runuser setpriv" "setsid"; do
    rm -rf "$tools_dir"; mkdir "$tools_dir"
    for t in sh id mktemp cat chmod chown mv rm dirname readlink stat head cut ln mkfifo echo find ls timeout runuser setpriv setsid; do
      case " $missing " in *" $t "*) continue ;; esac
      p=$(command -v "$t") && ln -s "$p" "$tools_dir/$t"
    done
    reset
    status=0; PATH="$root/stubs:$tools_dir" timeout 120 sh "$script" true < "$input" > /dev/null 2>&1 || status=$?
    if [ "$status" -ne 0 ] && [ ! -s "$runs" ] && [ ! -e "$bin/AllFonts.js" ]; then
      ok "without $missing: refused, no generator ran"
    else
      bad "without $missing: a generator ran as root (exit $status)"
    fi
  done
  rm -rf "$tools_dir"

  # The packages leave sdkjs and fonts read-only for ds; they are read-only again
  # after the run, with the new files in them.
  reset
  as_ds chmod -R a-w "$www/sdkjs" "$www/fonts"
  if run && [ "$(cat "$www/sdkjs/common/AllFonts.js")" = web-fonts ] && [ -e "$www/fonts/000" ] \
     && [ "$(stat -c %a "$www/sdkjs/common")" = 555 ] && [ "$(stat -c %a "$www/sdkjs/common/AllFonts.js")" = 444 ] \
     && [ "$(stat -c %a "$www/fonts")" = 555 ]; then
    ok "read-only sdkjs and fonts: written, read-only again"
  else
    bad "read-only sdkjs and fonts not handled"
  fi
  chmod -R u+w "$www/sdkjs" "$www/fonts"
else
  echo "skip the root checks: needs root, a ds account and runuser or setpriv"
fi

# ds reaches the script through sudo: the rules for ds are exactly these.
# Comments are left out, but not #include and #includedir, which sudo reads.
sudoers=common/documentserver/sudoers/documentserver
expected='Defaults:ds env_reset,secure_path="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
Defaults:ds !requiretty
Cmnd_Alias DS_ROOT_SCRIPTS = \
  /usr/bin/documentserver-letsencrypt.sh *, \
  /usr/bin/documentserver-generate-allfonts.sh true, \
  /usr/bin/documentserver-flush-cache.sh "", \
  /usr/bin/documentserver-restart.sh ""
ds ALL=(root) NOPASSWD: DS_ROOT_SCRIPTS'
if [ "$(grep -v -E -e '^#([^i]|$)' -e '^[[:space:]]*$' "$sudoers")" = "$expected" ]; then
  ok "sudo rules for ds unchanged: the font script with 'true' only"
else
  bad "the sudo rules for ds changed; update this test only together with a review of them"
fi

exit "$fail"
