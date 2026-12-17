#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SPDX-FileCopyrightText: Euro-Office contributors

# Renders debian/copyright and fails if the dropped logo term or the old
# Section 7(a) warranty clause (not in the 9.4 terms) comes back or the 9.4
# additional terms (7(b) notices, 7(e) trademarks) go missing, and renders
# NOTICE with the documentserver recipe's m4 call and fails if it lacks the
# ONLYOFFICE origin notice for the brand, and checks
# the combined MODIFICATIONS.txt the recipe writes and the pointers to it.
set -eu
cd "$(dirname "$0")/.."
make -B deb/build/debian/copyright
copyright=deb/build/debian/copyright
grep -qxF "Upstream-Contact: Euro-Office <euro-office-team@proton.me>" "$copyright" || { echo "::error::debian/copyright lacks the team support mail"; exit 1; }
if grep -nF 'Product logo' "$copyright"; then
  echo "::error::the dropped logo term is back in debian/copyright"
  exit 1
fi
for term in 'Pursuant to Sections 4, 5, and 7(b) of the License, you must retain all' 'In accordance with Section 7(e) this License does not grant any rights to'; do
  tr -s ' \n' '  ' < "$copyright" | grep -qF "$term" || { echo "::error::debian/copyright lacks the 9.4 term '$term'"; exit 1; }
done
if tr -s ' \n' '  ' < "$copyright" | grep -qF -e 'Section 7(a)' -e 'warranty of non-infringement'; then
  echo "::error::the old Section 7(a) warranty clause is back in debian/copyright"
  exit 1
fi
# Our logos get their own stanza after the CC BY-SA images one (the last
# matching stanza wins), so Ascensio's CC BY-SA stanza no longer covers them.
brand_stanza=$(awk -v f='*/web-apps/apps/*/resources/img/header/header-logo_s.svg' 'index($0, "Files: " f) == 1 { p = 1 } p && /^$/ { exit } p' "$copyright")
cc_line=$(grep -n '^Files: \*.gif ' "$copyright" | cut -d: -f1)
brand_line=$(grep -nF "Files: "'*/web-apps/apps/*/resources/img/header/header-logo_s.svg' "$copyright" | cut -d: -f1)
[ -n "$brand_stanza" ] && [ "$brand_line" -gt "$cc_line" ] || { echo "::error::debian/copyright lacks the brand stanza after the CC BY-SA one"; exit 1; }
for want in ' */web-apps/apps/*/resources/img/about/logo.svg' ' */web-apps/apps/documenteditor/embed/resources/img/logo.svg' 'Copyright: Euro-Office contributors' 'License: AGPL-3.0-only'; do
  grep -qxF -e "$want" <<<"$brand_stanza" || { echo "::error::the brand stanza lacks '$want'"; exit 1; }
done
# Logos the brand build replaces: the brand repository's REUSE.toml expression.
logo_stanza=$(awk 'index($0, "Files: */welcome/css/logo.svg") == 1 { p = 1 } p && /^$/ { exit } p' "$copyright")
logo_line=$(grep -nF 'Files: */welcome/css/logo.svg' "$copyright" | cut -d: -f1)
[ -n "$logo_stanza" ] && [ "$logo_line" -gt "$cc_line" ] || { echo "::error::debian/copyright lacks the welcome and AdminPanel logo stanza after the CC BY-SA one"; exit 1; }
for want in ' */server/AdminPanel/client/build/static/logo.svg' ' */server/AdminPanel/client/build/static/dark-logo_s.svg' 'Copyright: Euro-Office contributors' '           Google LLC' 'License: AGPL-3.0-only and Apache-2.0'; do
  grep -qxF -e "$want" <<<"$logo_stanza" || { echo "::error::the welcome and AdminPanel logo stanza lacks '$want'"; exit 1; }
done
for brand in 'Euro-Office' 'Nextcloud Office'; do
  render=$(make -n documentserver COMPANY_NAME="$brand" | sed -n 's/^\(m4 .* NOTICE\.m4\) > .*/\1/p')
  [ -n "$render" ] || { echo "::error::the documentserver recipe no longer renders NOTICE"; exit 1; }
  eval "$render" | tr -s ' \n' '  ' | grep -qF "$brand is based on the original ONLYOFFICE software developed by Ascensio System SIA. $brand is not affiliated with" \
    || { echo "::error::$brand NOTICE lacks the ONLYOFFICE origin notice"; exit 1; }
done
for t in 'Copyright (C) 2025-' '(AGPL-3.0-only) with the additional terms under its Section 7' 'https://creativecommons.org/licenses/by-sa/4.0/legalcode'; do
  eval "$render" | tr -s ' \n' '  ' | grep -qF -e "$t" || { echo "::error::NOTICE lacks '$t'"; exit 1; }
done
# NOTICE names the exact source of a build given its commits, else the org.
eval "$render" | grep -qxF 'https://github.com/Euro-Office' || { echo "::error::NOTICE without BUILD_COMMITS lacks the generic source line"; exit 1; }
a=$(printf '1%.0s' {1..40}) b=$(printf '2%.0s' {1..40})
eval "$(make -n documentserver PRODUCT_VERSION=9.4.0 BUILD_NUMBER=1 BUILD_COMMITS="DocumentServer=$a core=$b " | sed -n 's/^\(m4 .* NOTICE\.m4\) > .*/\1/p')" | tr -s ' \n' '  ' \
  | grep -qF "source code of this version, 9.4.0-1, is commit $a of DocumentServer: https://github.com/Euro-Office/DocumentServer/tree/$a with its components at these commits: core $b" \
  || { echo "::error::NOTICE does not name the source commits of the build"; exit 1; }
# The documentserver recipe combines the records of the shipped repos into
# one MODIFICATIONS.txt next to NOTICE; the exe ships that whole directory.
# Only release builds carry the full dated record; other builds ship the note.
builds='builds carry the full dated record, other builds point to the git history'
# DS_ROOT ends in a slash on macOS only.
tr -s ' \n' '  ' < "$copyright" | grep -qE "listed in MODIFICATIONS\.txt, installed next to NOTICE in /var/www/euro-office/documentserver/?\. Release $builds" \
  || { echo "::error::debian/copyright does not point to MODIFICATIONS.txt or says every build carries the dated record"; exit 1; }
eval "$render" | tr -s ' \n' '  ' | grep -qF "listed in MODIFICATIONS.txt: release $builds" \
  || { echo "::error::NOTICE does not point to MODIFICATIONS.txt or says every build carries the dated record"; exit 1; }
grep -qF 'Source: ..\common\documentserver\home\*;' exe/common.iss || { echo "::error::the exe no longer ships the documentserver home with NOTICE and MODIFICATIONS.txt"; exit 1; }
parts=$(mktemp -d)
trap 'rm -rf "$parts"' EXIT
repos='core sdkjs web-apps server sdkjs-forms'
for repo in $repos; do
  mkdir "$parts/$repo"
  printf 'This program is based on the original ONLYOFFICE software developed by Ascensio System SIA.\nSee LICENSE for the licence terms.\n\nModifications to %s\nentry\n' "$repo" > "$parts/$repo/MODIFICATIONS.txt"
done
# DocumentServer's own part, at SOURCE_ROOT itself
printf 'Modifications to DocumentServer\nentry\n' > "$parts/MODIFICATIONS.txt"
combine=$(make -n documentserver SOURCE_ROOT="$parts" | sed -n 's/^\(.*combine-modifications\.sh .*\) > common\/documentserver\/home\/MODIFICATIONS\.txt$/\1/p')
[ -n "$combine" ] || { echo "::error::the documentserver recipe no longer writes MODIFICATIONS.txt"; exit 1; }
combined=$(eval "$combine")
[ "$(grep -c '^This program is based on the original ONLYOFFICE software' <<<"$combined")" = 1 ] \
  || { echo "::error::the combined MODIFICATIONS.txt does not have the preamble exactly once"; exit 1; }
for repo in $repos DocumentServer document-server-package; do
  [ "$(grep -cx "Modifications to $repo" <<<"$combined")" = 1 ] \
    || { echo "::error::the combined MODIFICATIONS.txt lacks one section for $repo"; exit 1; }
done
[ "$(grep -c '^Modifications to ' <<<"$combined")" = 7 ] || { echo "::error::the combined MODIFICATIONS.txt has unexpected sections"; exit 1; }
echo 'entry' > "$parts/server/MODIFICATIONS.txt"
if (eval "$combine") >/dev/null 2>&1; then
  echo "::error::combining MODIFICATIONS.txt succeeds with a part that has no section"
  exit 1
fi
rm "$parts/server/MODIFICATIONS.txt"
if (eval "$combine") >/dev/null 2>&1; then
  echo "::error::combining MODIFICATIONS.txt succeeds with a missing part"
  exit 1
fi
# The third-party lists of core, web-apps and sdkjs join 3rd-Party.txt, their
# licence texts license/<repo>/; the packages and the image ship both.
recipe=$(make -n documentserver SOURCE_ROOT="$parts")
for repo in core web-apps sdkjs; do
  grep -qxF "{ echo; sed 's|LICENSES/|license/$repo/|g' $parts/$repo/3DPARTY.md; } >> common/documentserver/home/3rd-Party.txt" <<<"$recipe" \
    || { echo "::error::the documentserver recipe does not add the third-party list of $repo to 3rd-Party.txt"; exit 1; }
  grep -qxF "cp -f -t common/documentserver/home/license/$repo $parts/$repo/LICENSES/*" <<<"$recipe" \
    || { echo "::error::the documentserver recipe does not ship the licence texts of $repo"; exit 1; }
done
# The server build lists its npm packages in license/server/ (server npm-licences.js).
grep -qxF "{ echo; cat common/documentserver/home/license/server/3DPARTY.md; } >> common/documentserver/home/3rd-Party.txt" <<<"$recipe" \
  || { echo "::error::the documentserver recipe does not add the server's npm packages to 3rd-Party.txt"; exit 1; }
# The editors' About links web-apps/LICENSE.txt (web-apps build/about-html.mjs
# LOCAL_LICENCE_URL), served by the web-apps location in ds-docservice.conf.
grep -qxF 'cp -f LICENSE common/documentserver/home/web-apps/LICENSE.txt' <<<"$recipe" \
  || { echo "::error::the documentserver recipe does not ship LICENSE as web-apps/LICENSE.txt"; exit 1; }
grep -qF '(web-apps|sdkjs|sdkjs-plugins|fonts|dictionaries)(\/.*)$' common/documentserver/nginx/includes/ds-docservice.conf.m4 \
  || { echo "::error::nginx no longer serves web-apps/LICENSE.txt"; exit 1; }
# Upstream files the stamp can't parse carry our notice by hand; REUSE.toml lists them.
hand=$(sed -n '/our notice added by hand/,/^]/s/^ *"\(.*\)",*$/\1/p' REUSE.toml)
[ -n "$hand" ] || { echo "::error::REUSE.toml lists no hand-noticed files"; exit 1; }
for f in $hand; do
  grep -qF 'Modified by Euro-Office contributors, see MODIFICATIONS.txt' "$f" || { echo "::error::$f lacks our notice"; exit 1; }
done
echo "licence metadata OK"
