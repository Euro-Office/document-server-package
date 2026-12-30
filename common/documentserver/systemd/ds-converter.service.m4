dnl SPDX-FileCopyrightText: Euro-Office contributors
dnl Modified by Euro-Office contributors, see MODIFICATIONS.txt
[Unit]
Description=Docs Converter
After=network.target syslog.target redis-server.service redis.service valkey.service valkey@default.service postgresql.service postgresql-13.service postgresql-14.service postgresql-15.service postgresql-16.service postgresql-17.service postgresql-18.service postgresql-19.service mariadb.service mysql.service mysqld.service rabbitmq-server.service
Wants=redis-server.service

[Service]
Type=simple
User=ds
Group=ds
WorkingDirectory=/var/www/M4_DS_PREFIX/server/FileConverter
ExecStart=/bin/sh -c 'exec /var/www/M4_DS_PREFIX/server/FileConverter/converter 2>&1 | tee -a /var/log/M4_DS_PREFIX/converter/out.log'
Environment=NODE_ENV=production-linux NODE_CONFIG_DIR=/etc/M4_DS_PREFIX NODE_DISABLE_COLORS=1 APPLICATION_NAME=M4_COMPANY_NAME
Environment=LD_LIBRARY_PATH=/var/www/M4_DS_PREFIX/server/FileConverter/bin

Restart=always
RestartSec=30

# Give up if ping don't get an answer
TimeoutSec=600

[Install]
WantedBy=multi-user.target

