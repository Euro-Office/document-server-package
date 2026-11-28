#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only
#
# documentserver-generate-allfonts.sh runs as root and ds may start it through
# sudo. Checks that the generators run as ds, that root writes nothing in the
# folders of ds, and that the files of the converter end up owned by root with
# the content ds generated. The generators are stubs that write what the real
# ones write, to the paths they get.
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
for a in "\$@"; do
  case "\$a" in
    --allfonts-web=*) web=\${a#*=} ;;
    --allfonts=*) all=\${a#*=} ;;
    --selection=*) sel=\${a#*=} ;;
    --images=*) img=\${a#*=} ;;
    --output-web=*) out=\${a#*=} ;;
  esac
done
echo web-fonts > "\$web"
echo all-fonts > "\$all"
echo selection > "\$sel"
echo fonts-log > "\$(dirname "\$sel")/fonts.log"
echo thumb > "\$img/fonts_thumbnail.png"
echo font > "\$out/000"
# A ds that controls the generator could put links in the folder of the
# converter's files; the test asks for that through these marker files.
[ ! -e "$root/link-stage" ] || ln -sf "$root/secret" "\$(dirname "\$sel")/fonts.log"
exit 0
EOF
cat > "$tools/allthemesgen" <<EOF
#!/bin/sh
echo "allthemesgen \$(id -un) \$(cat "$bin/AllFonts.js" 2> /dev/null)" >> "$runs"
for a in "\$@"; do
  case "\$a" in --output=*) out=\${a#*=} ;; esac
done
echo theme > "\$out/themes_thumbnail.png"
EOF
cat > "$bin/x2t" <<EOF
#!/bin/sh
echo "x2t \$(id -un) \$*" >> "$runs"
echo cache > "$www/sdkjs/word/sdk-all.cache"
EOF
for stub in pgrep systemctl supervisorctl documentserver-flush-cache.sh; do
  printf '#!/bin/sh\nexit 1\n' > "$root/stubs/$stub"
done
chmod 755 "$tools"/* "$bin/x2t" "$root/stubs"/*

script="$root/generate-allfonts.sh"
sed -e "s|/var/www/M4_DS_PREFIX|$www|g" \
  common/documentserver/bin/documentserver-generate-allfonts.sh.m4 > "$script"
chmod 755 "$script"

fail=0
ok() { echo "ok   $1"; }
bad() { echo "::error::$1"; fail=1; }

reset() {
  rm -f "$runs" "$root/link-stage" "$bin/AllFonts.js" "$bin/font_selection.bin" "$bin/fonts.log"
  : > "$runs"; chmod 666 "$runs"
  if [ -n "$as_root_with_ds" ]; then
    # As the packages install it: the tree and the converter's folder belong to
    # root, sdkjs and fonts to ds.
    chmod 755 "$root"
    chown -R root:root "$root"
    chown -R ds:ds "$www/sdkjs" "$www/fonts" "$root/Data"
  fi
}

run() { PATH="$root/stubs:$PATH" sh "$script" true > /dev/null 2>&1; }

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

# The plain run: every output in place.
reset
if run && [ "$(cat "$bin/AllFonts.js")" = all-fonts ] && [ "$(cat "$bin/font_selection.bin")" = selection ] \
   && [ "$(cat "$bin/fonts.log")" = fonts-log ] && [ "$(cat "$www/sdkjs/common/AllFonts.js")" = web-fonts ] \
   && [ -e "$www/sdkjs/common/Images/themes_thumbnail.png" ] && [ -e "$www/sdkjs/word/sdk-all.cache" ] \
   && grep -q 'all-fonts' <(grep '^allthemesgen' "$runs"); then
  ok "every file generated, themes made with the new fonts"
else
  bad "files missing after a run"
fi
if ls -A "$bin" | grep -q '^\.'; then bad "temporary files left in the converter's folder"; else ok "no temporary files left"; fi

if [ -n "$as_root_with_ds" ]; then
  # Who ran the generators: the editor scripts, themes and fonts belong to ds.
  if [ "$(cut -d' ' -f2 "$runs" | sort -u)" = ds ] && [ "$(wc -l < "$runs")" -eq 5 ]; then
    ok "every generator ran as ds"
  else
    bad "a generator ran as someone else than ds: $(cut -d' ' -f1,2 "$runs" | sort -u | tr '\n' ' ')"
  fi

  if [ "$(stat -c '%U:%G %a' "$bin/AllFonts.js")" = "root:ds 640" ] \
     && [ "$(stat -c '%U:%G %a' "$bin/font_selection.bin")" = "root:ds 640" ]; then
    ok "the converter's font files belong to root, readable for ds"
  else
    bad "the converter's font files: $(stat -c '%n %U:%G %a' "$bin/AllFonts.js" "$bin/font_selection.bin" | tr '\n' ' ')"
  fi

  # A link that ds puts in place of an output must not make root write elsewhere.
  reset
  victim="$root/victim"
  echo original > "$victim"; chmod 644 "$victim"
  rm -f "$www/sdkjs/common/AllFonts.js"; ln -s "$victim" "$www/sdkjs/common/AllFonts.js"; chown -h ds:ds "$www/sdkjs/common/AllFonts.js"
  run || true
  if [ "$(cat "$victim")" = original ]; then
    ok "no write through a link in the folders of ds"
  else
    bad "root wrote through a link in sdkjs/common"
  fi
  rm -f "$www/sdkjs/common/AllFonts.js"

  # A link in the generators' own folder must not hand root's files to anyone.
  reset
  echo "root only" > "$root/secret"; chmod 600 "$root/secret"
  : > "$root/link-stage"
  run || true
  if ! grep -qs 'root only' "$bin/fonts.log"; then
    ok "a link among the generated files does not copy a file of root"
  else
    bad "a file only root may read was copied into the converter's folder"
  fi
  rm -f "$root/secret"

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

# ds reaches the script through sudo: the rule must not let it pass arguments.
sudoers=common/documentserver/sudoers/documentserver
if grep -qF '/usr/bin/documentserver-generate-allfonts.sh true,' "$sudoers"; then
  ok "sudo rule passes 'true' only"
else
  bad "the sudo rule for the font script changed"
fi

exit "$fail"
