#!/usr/bin/env bash
# SPDX-FileCopyrightText: Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only

# Checks the rpm against the stock repositories of each distro image given
# (default: all supported ones), in a container each:
# - a stub package with the Requires of rpm/requires.spec resolves with
#   plain dnf or zypper
set -eu
cd "$(dirname "$0")/.."
[ $# -gt 0 ] || set -- fedora:latest almalinux:9 almalinux:10 opensuse/leap:16.0 registry.suse.com/bci/bci-base:16.0

check=$(cat <<'SH'
set -u
if command -v zypper >/dev/null; then
  install() { zypper -nq install "$@" >/dev/null 2>&1; }
  resolves() { zypper -n install --dry-run --allow-unsigned-rpm "$1"; }
else
  install() { dnf -yq install "$@" >/dev/null 2>&1; }
  resolves() { dnf install --assumeno "$1" 2>&1 | tee /dev/stderr | grep -q "Operation aborted"; }
fi
install rpm-build || { echo "::error::$IMAGE: cannot install the test tools"; exit 1; }
fail=0

cat >/tmp/stub.spec <<EOF
Name: ds-requires-stub
Version: 1
Release: 1
Summary: stub
License: AGPL-3.0-only
%include /src/rpm/requires.spec
%description
stub
%files
EOF
rpmbuild -bb --quiet --define "_topdir /tmp/rpmbuild" /tmp/stub.spec >/dev/null || { echo "::error::$IMAGE: rpm/requires.spec does not build"; exit 1; }
resolves /tmp/rpmbuild/RPMS/*/ds-requires-stub-1-1.*.rpm >/tmp/resolve.log 2>&1 || { cat /tmp/resolve.log; echo "::error::$IMAGE: the Requires do not resolve"; fail=1; }

exit $fail
SH
)

fail=0
for image in "$@"; do
  echo "== $image"
  docker run --rm --memory 2g -e IMAGE="$image" -v "$PWD:/src:ro" "$image" bash -c "$check" || fail=1
done
exit $fail
