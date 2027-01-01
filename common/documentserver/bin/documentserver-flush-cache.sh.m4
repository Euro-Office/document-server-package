#!/bin/sh
dnl SPDX-FileCopyrightText: Euro-Office contributors
dnl Modified by Euro-Office contributors, see MODIFICATIONS.txt

# root runs this script, and the ds account may start it through sudo. Every
# value from the command line is checked before it is used.

# The character tests below mean ASCII, whatever locale the caller has.
LC_ALL=C
export LC_ALL

usage() {
	echo "Usage: $0 [-h|--hash TAG] [-r|--restart true|false]" >&2
	echo "  TAG may contain letters, digits and '_' only (at most 64)." >&2
	exit 2
}

while [ "$#" -gt 0 ]; do
	case "$1" in

		-h | --hash )
			[ "$#" -ge 2 ] || usage
			HASH=$2
			shift
		;;

		-r | --restart )
			[ "$#" -ge 2 ] || usage
			RESTART_CONDITION=$2
			shift
		;;

		* )
			usage
		;;

	esac
	shift
done

HASH=${HASH:-$(date +'%Y.%m.%d-%H%M' | openssl md5 | awk '{print $2}')}

# The tag is one path segment of the editor URLs, and nginx matches it with \w+.
case "$HASH" in
	"" | *[!A-Za-z0-9_]* ) usage ;;
esac
[ "${#HASH}" -le 64 ] || usage

case "${RESTART_CONDITION:-true}" in
	true | false ) ;;
	* ) usage ;;
esac

# Save the hash to a variable in the configuration file
printf 'set $cache_tag "%s";\n' "$HASH" > /etc/nginx/includes/ds-cache.conf

API_PATH="/var/www/M4_DS_PREFIX/web-apps/apps/api/documents/api.js"

# api.js and its folder belong to ds, so the file is written as ds, in a
# session of its own and with none of the caller's open files up to fd 9: its
# input is /dev/null, its messages go through a pipe that root passes on, and a
# failed write on root's side counts as a failure. Without a ds account (an
# image build stage) or when the caller is not root, the caller writes it.
as_ds() {
	if [ "$(id -u)" != "0" ] || ! id ds > /dev/null 2>&1; then
		"$@"
		return
	elif ! command -v setsid > /dev/null 2>&1; then
		echo "$0: needs setsid (util-linux) to write api.js as ds" >&2
		return 1
	elif command -v runuser > /dev/null 2>&1; then
		set -- setsid -w runuser -u ds -- "$@"
	elif command -v setpriv > /dev/null 2>&1; then
		set -- setsid -w setpriv --reuid ds --regid ds --init-groups -- "$@"
	else
		echo "$0: needs runuser or setpriv (util-linux) to write api.js as ds" >&2
		return 1
	fi
	# fd 3: the caller's output, fd 4: the exit status, fd 5: the caller's errors.
	# The status starts empty: when a redirection below fails, that counts as a failure.
	ds_status=
	{ ds_status=$( { { { "$@" < /dev/null 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; echo "$?" >&4; } 2>&1 >&3 3>&- \
		| cat >&5; } 3>&1 | { cat >&3 || echo 1 >&4; }; } 4>&1 ); } 3>&1 5>&2
	case $ds_status in
		'' | *[!0-9]* ) return 1 ;;
	esac
	return "$ds_status"
}

# Writes into the existing file, so that it keeps its owner and mode. Where the
# file or its folder is read-only for its owner, as the rpm installs them, ds
# opens it for the moment it takes. Without an api.js.gz the folder stays closed
# and rm does not run: gVisor, which some container platforms run on, refuses to
# remove even a missing file from a folder that is not writable.
# shellcheck disable=SC2016
as_ds sh -c '
	dir=$(dirname "$1")
	closed=
	if [ ! -w "$dir" ] && { [ ! -e "$1" ] || [ -e "$1.gz" ]; }; then
		chmod u+w "$dir" && closed=1
	fi
	status=0
	locked=
	if [ -e "$1" ] && [ ! -w "$1" ]; then
		chmod u+w "$1" && locked=1
	fi
	sed "s/{{HASH_POSTFIX}}/$2/g" "$1.tpl" > "$1" || status=1
	[ ! -e "$1.gz" ] || rm -f "$1.gz" || status=1
	[ -z "$locked" ] || chmod u-w "$1"
	[ -z "$closed" ] || chmod u-w "$dir"
	exit "$status"
' sh "$API_PATH" "$HASH" || {
	echo "$0: could not write $API_PATH" >&2
	exit 1
}

# nginx gzip_static serves a .gz as long as it exists, even if the original was
# edited afterwards. Drop the stale ones so edited files are served fresh.
# -execdir runs in the folder find is in and passes ./name, so ds cannot make this
# root script delete elsewhere by swapping a folder for a link meanwhile.
find /var/www/M4_DS_PREFIX -xdev -type f -name '*.gz' -execdir sh -c '
	for GZ; do
		[ "${GZ%.gz}" -nt "$GZ" ] && rm -f -- "$GZ"
	done
' sh {} +

if [ "$RESTART_CONDITION" != "false" ]; then
    if (pgrep -x "systemd" > /dev/null) && systemctl is-active --quiet nginx; then
        systemctl reload nginx
    elif service nginx status > /dev/null 2>&1; then
        service nginx reload
    fi
fi
