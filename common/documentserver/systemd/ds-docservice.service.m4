dnl SPDX-FileCopyrightText: Euro-Office contributors
dnl Modified by Euro-Office contributors, see MODIFICATIONS.txt
[Unit]
Description=Docs Docservice
After=network.target syslog.target redis-server.service redis.service valkey.service valkey@default.service postgresql.service postgresql-13.service postgresql-14.service postgresql-15.service postgresql-16.service postgresql-17.service postgresql-18.service postgresql-19.service mariadb.service mysql.service mysqld.service rabbitmq-server.service
Wants=redis-server.service

[Service]
Type=simple
User=ds
Group=ds
WorkingDirectory=/var/www/M4_DS_PREFIX/server/DocService
ExecStart=/bin/sh -c 'exec /var/www/M4_DS_PREFIX/server/DocService/docservice 2>&1 | tee -a /var/log/M4_DS_PREFIX/docservice/out.log'
Environment=NODE_ENV=production-linux NODE_CONFIG_DIR=/etc/M4_DS_PREFIX NODE_DISABLE_COLORS=1 PKG_NATIVE_CACHE_PATH=/tmp/.cache APPLICATION_NAME=M4_COMPANY_NAME

Restart=always
RestartSec=30

# Give up if ping don't get an answer
TimeoutSec=600

[Install]
WantedBy=multi-user.target

