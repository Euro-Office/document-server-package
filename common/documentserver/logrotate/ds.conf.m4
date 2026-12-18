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

# The errors folder belongs to ds. logrotate removes the old files in it
# as ds, and the old folders are removed by a find that runs as ds, so a link
# in that folder leads nowhere ds could not delete anyway. logrotate runs the
# prerotate script as root even with su set, so the script switches to ds on
# its own: in a session of its own, with its input from /dev/null and its
# output passed on through a pipe.
/var/lib/M4_DS_PREFIX/App_Data/cache/files/errors/**/**/* {
        su ds ds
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
            if command -v runuser > /dev/null 2>&1; then
                as_ds="runuser -u ds --"
            else
                as_ds="setpriv --reuid ds --regid ds --init-groups --"
            fi
            setsid -w $as_ds find /var/lib/M4_DS_PREFIX/App_Data/cache/files/errors/ \
                -mindepth 2 -type d -mtime +30 -print -exec rm -rf {} + < /dev/null 2>&1 | cat
        endscript
}
