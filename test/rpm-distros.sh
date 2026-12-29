#!/usr/bin/env bash
# SPDX-FileCopyrightText: Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only

# Checks the rpm against the stock repositories of each distro image given
# (default: all supported ones), in a container each:
# - a stub package with the Requires of rpm/requires.spec resolves with
#   plain dnf or zypper
# - nginx, with the distro's own nginx.conf and the rendered ds.conf in
#   conf.d, sends requests to the server, not to the distro's default site
set -eu
cd "$(dirname "$0")/.."
[ $# -gt 0 ] || set -- fedora:latest almalinux:9 almalinux:10 opensuse/leap:16.0 registry.suse.com/bci/bci-base:16.0

nginx=(common/documentserver/nginx/ds.conf common/documentserver/nginx/includes/{ds-common,ds-docservice,ds-letsencrypt,ds-adminpanel,http-common}.conf)
trap 'rm -f "${nginx[@]}"' EXIT
make -s -B NGINX_CONF=/etc/nginx/includes "${nginx[@]}" >/dev/null

check=$(cat <<'SH'
set -u
if command -v zypper >/dev/null; then
  install() { zypper -nq install "$@" >/dev/null 2>&1; }
  resolves() { zypper -n install --dry-run --allow-unsigned-rpm "$1"; }
else
  install() { dnf -yq install "$@" >/dev/null 2>&1; }
  resolves() { dnf install --assumeno "$1" 2>&1 | tee /dev/stderr | grep -q "Operation aborted"; }
fi
command -v curl >/dev/null || install curl
install rpm-build nginx || { echo "::error::$IMAGE: cannot install the test tools"; exit 1; }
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

mkdir -p /etc/nginx/includes /var/log/euro-office/documentserver
cp /src/common/documentserver/nginx/includes/*.conf /etc/nginx/includes/
# documentserver-flush-cache.sh writes it after the install
echo 'set $cache_tag "0";' >/etc/nginx/includes/ds-cache.conf
cp /src/common/documentserver/nginx/ds.conf /etc/nginx/conf.d/ds.conf
if nginx -t 2>/tmp/nginx.log && nginx; then
  got=$(curl -s -o /dev/null -w "%{http_code} %{redirect_url}" http://127.0.0.1/)
  [ "$got" = "302 http://127.0.0.1/welcome/" ] || { echo "::error::$IMAGE: GET / answered \"$got\", not the server welcome redirect"; fail=1; }
else
  cat /tmp/nginx.log; echo "::error::$IMAGE: nginx rejects ds.conf"; fail=1
fi
exit $fail
SH
)

fail=0
for image in "$@"; do
  echo "== $image"
  docker run --rm --memory 2g -e IMAGE="$image" -v "$PWD:/src:ro" "$image" bash -c "$check" || fail=1
done
exit $fail
