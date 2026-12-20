# SPDX-FileCopyrightText: Euro-Office contributors
# Modified by Euro-Office contributors, see MODIFICATIONS.txt

# Sonames, paths and names that Fedora, EL and SUSE all provide.
# psql: SUSE and PGDG only link /usr/bin/psql through alternatives, which no package owns.
Requires: nginx >= 1.3.13, (/usr/bin/psql or postgresql), curl, wget, libstdc++.so.6(GLIBCXX_3.4.19)(64bit), libatomic.so.1()(64bit), libcurl.so.4()(64bit), zlib, libselinux-utils, liberation-fonts, logrotate, ca-certificates, openssl, /usr/bin/xxd, util-linux
# certbot: only documentserver-letsencrypt.sh needs it, and SLES has none.
# msttcore-fonts-installer: not in any Fedora/RHEL repository, so the Liberation fonts above stand in for it.
Recommends: certbot, msttcore-fonts-installer
