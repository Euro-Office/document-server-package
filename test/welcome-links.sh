#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only

set -eu
cd "$(dirname "$0")/../common/documentserver-example/welcome"
for page in docker.html k8s.html linux.html linux-rpm.html win.html; do
  grep -Fq 'href="https://euro-office.github.io/documentation/integration/"' "$page"
  grep -Fq 'href="https://euro-office.github.io/documentation/"' "$page"
  if grep -En 'href="https://(www|api)\.onlyoffice\.com/' "$page"; then
    echo "::error::Unexpected ONLYOFFICE documentation link in $page"
    exit 1
  fi
done
