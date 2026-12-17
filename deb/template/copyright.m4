dnl SPDX-FileCopyrightText: Euro-Office contributors
dnl Modified by Euro-Office contributors, see MODIFICATIONS.txt
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: M4_PUBLISHER_NAME
Upstream-Contact: M4_PUBLISHER_NAME <M4_SUPPORT_MAIL>
Source: M4_PUBLISHER_URL

Files: *
Copyright: (c) Copyright Ascensio System SIA, 2009-M4_CURRENT_YEAR
           (c) Copyright Euro-Office contributors, M4_CONTRIBUTORS_YEARS
Comment: Bundled third-party components are listed with their licences in
 3rd-Party.txt and license/.
 .
 The changes Euro-Office contributors made to the original software are
 listed in MODIFICATIONS.txt, installed next to NOTICE in M4_DS_ROOT.
 Release builds carry the full dated record, other builds point to the git
 history.
License: AGPL-3.0-only

Files: *.gif *.ico *.jpg *.png *.svg
Copyright: Ascensio System SIA, with modifications by Euro-Office contributors
Comment: Images of bundled third-party components keep their own licences,
 see 3rd-Party.txt and license/.
License: CC-BY-SA-4.0

Files: */core-fonts/* */dictionaries/*
Copyright: various, see accompanying licence files
License: other
 Fonts and dictionaries are third-party works under their own licences.
 Where present, the licence files are installed next to them in
 core-fonts/ and dictionaries/.

Files: */welcome/fonts/*
Copyright: 2020 The Open Sans Project Authors
License: OFL-1.1
 The full licence is included in welcome/fonts/OFL.txt.

Files: */favicon_eo.svg */footer_help_eo.svg */mobile-logo_eo.svg
Copyright: Google LLC
License: Apache-2.0
 Material Symbols by Google, recoloured.
 On Debian systems, the full text of the Apache License 2.0 can be found
 in /usr/share/common-licenses/Apache-2.0.

Files: */web-apps/apps/*/resources/img/header/header-logo_s.svg
 */web-apps/apps/*/resources/img/header/dark-logo_s.svg
 */web-apps/apps/*/resources/img/header/eo_logo_*.svg
 */web-apps/apps/*/resources/img/about/logo.svg
 */web-apps/apps/*/resources/img/embed/logo.svg
 */web-apps/apps/documenteditor/embed/resources/img/logo.svg
 */web-apps/apps/spreadsheeteditor/embed/resources/img/logo.svg
 */web-apps/apps/presentationeditor/embed/resources/img/logo.svg
 */web-apps/apps/visioeditor/embed/resources/img/logo.svg
Copyright: Euro-Office contributors
Comment: The Euro-Office logos of the web-apps theme. They are not
 Ascensio's CC BY-SA images.
License: AGPL-3.0-only

Files: */welcome/css/logo.svg
 */server/AdminPanel/client/build/static/logo.svg
 */server/AdminPanel/client/build/static/dark-logo_s.svg
Copyright: Euro-Office contributors
           Google LLC
Comment: Our logos of the welcome page and the AdminPanel (which also
 bundles them under a content hash in static/). They are not Ascensio's
 CC BY-SA images. Branded builds replace them with the brand's logos,
 which contain the "description" glyph of Material Symbols by Google
 (Apache-2.0), as in the brand repository's REUSE.toml. Apache-2.0: see
 the Material Symbols stanza above.
License: AGPL-3.0-only and Apache-2.0
