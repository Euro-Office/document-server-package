#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only

# dh_shlibdeps runs with --no-act, so debian/control has to name the libraries
# of the shipped binaries itself: server/node links libatomic.so.1.
set -eu
cd "$(dirname "$0")/.."
make -s -B deb/build/debian/control
sed -n '/^Depends:/,/^Recommends:/p' deb/build/debian/control | grep -qE '^ +libatomic1,?$' \
  || { echo "::error::debian/control does not depend on libatomic1"; exit 1; }
# dh_strip aborts on the addons for other architectures that npm packages
# such as oracledb ship in node_modules.
make -s -B deb/build/debian/rules
grep -qE '^\s*dh_strip .*-Xnode_modules' deb/build/debian/rules \
  || { echo "::error::debian/rules does not leave node_modules out of dh_strip"; exit 1; }
echo "deb build files OK"
