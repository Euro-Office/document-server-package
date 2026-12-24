#!/bin/bash

DIR="/var/www/M4_DS_PREFIX"
NGINX_ONLYOFFICE_PATH="/etc/M4_DS_PREFIX/nginx"

cd ${DIR}
# Make gziped scripts (patterns quoted so the shell never expands them)
find ./sdkjs ./web-apps ./sdkjs-plugins ./dictionaries -type f \( -name '*.js' -o -name '*.json' -o -name '*.htm' -o -name '*.html' -o -name '*.css' -o -name '*.bin' -o -name '*.wasm' -o -name '*.dic' -o -name '*.aff' -o -name '*.svg' \) -print0 \
  | xargs -0 -r -P "$(nproc)" -n 64 gzip -kf9

# Make gziped fonts
find ./fonts -type f ! -name "*.*" -print0 \
  | xargs -0 -r -P "$(nproc)" -n 64 gzip -kf9

# Turn on static gzip for nginx
sed 's/#*\s*\(gzip_static\).*/\1 on;/g' \
  -i ${NGINX_ONLYOFFICE_PATH}/includes/ds-docservice.conf

# Reload nginx config if it is running (it is not during an image build)
if (pgrep -x "systemd" > /dev/null) && systemctl is-active --quiet nginx; then
  systemctl reload nginx
elif service nginx status > /dev/null 2>&1; then
  service nginx reload
fi
