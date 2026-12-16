dnl SPDX-FileCopyrightText: Euro-Office contributors
dnl Modified by Euro-Office contributors, see MODIFICATIONS.txt
/var/log/M4_DS_PREFIX/nginx.error.log {
        daily
        missingok
        rotate 30
        compress
        dateext
        delaycompress
        notifempty
        copytruncate
}

/var/log/M4_DS_PREFIX/**/*.log
/var/log/M4_DS_PREFIX-example/*.log {
        daily
        missingok
        rotate 30
        compress
        dateext
        delaycompress
        notifempty
        nocreate
        copytruncate
        su ds ds
}

/var/lib/M4_DS_PREFIX/App_Data/cache/files/errors/**/**/* {
        daily
        missingok
        notifempty
        nocompress
        nodateext
        nocreate
        rotate 0
        nocopytruncate
        sharedscripts

        prerotate
            find /var/lib/M4_DS_PREFIX/App_Data/cache/files/errors/ \
                -mindepth 2 -type d -mtime +30 -print -exec rm -rf {} +
        endscript
}
