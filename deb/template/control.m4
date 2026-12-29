dnl SPDX-FileCopyrightText: Euro-Office contributors
dnl Modified by Euro-Office contributors, see MODIFICATIONS.txt
include(variables.m4)
Source: M4_PACKAGE_NAME
Section: web
Priority: optional
Maintainer: M4_PUBLISHER_NAME <M4_SUPPORT_MAIL>
Build-Depends: debhelper (>= 8.0.0), util-linux (>= 2.38)

Package: M4_PACKAGE_NAME
Architecture: M4_DEB_ARCH
Depends: ${shlibs:Depends}, ${misc:Depends}, 
  adduser,
  ca-certificates,
  certbot,
  coreutils,
  curl,
  libatomic1,
  libcairo2,
  libcurl3 | libcurl4,
  libcurl3-gnutls,
  libstdc++6 (>= 4.8.4),
  logrotate,
  nginx-extras (>= 1.3.13),
  postgresql-client (>= 9.1) | mysql-client | mysql-community-client | mariadb-client,
  ttf-mscorefonts-installer,
  openssl,
  xxd,
  zlib1g
Recommends:
  sudo,
Description: defn(`DEB[Summary]')
defn(`DEB[Description]')
