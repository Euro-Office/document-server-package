dnl SPDX-FileCopyrightText: Euro-Office contributors
dnl Modified by Euro-Office contributors, see MODIFICATIONS.txt
include M4_NGINX_CONF/http-common.conf;
server {
  listen 0.0.0.0:80 default_server;
  listen [::]:80 default_server;
  server_tokens off;
  
  set $secure_link_secret verysecretstring;
  include M4_NGINX_CONF/ds-*.conf;
}