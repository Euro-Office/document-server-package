#!/bin/bash
dnl SPDX-FileCopyrightText: Euro-Office contributors
dnl Modified by Euro-Office contributors, see MODIFICATIONS.txt

[ $(id -u) -ne 0 ] && [ $(id -u) -ne 101 ]  && { echo "Root or UID 101 privileges required"; exit 1; }

while [ "$1" != "" ]; do
	case $1 in

		-r | --restart )
			if [ "$2" != "" ]; then
				RESTART_CONDITION=$2
				shift
			fi
		;;

		-k | --k8s )
			if [ "$2" != "" ]; then
				K8S_CONTAINER=$2
				shift
			fi
		;;
		
		* ) args+=("$1");
	esac
	shift
done

PLUGIN_LIBS="/var/www/M4_DS_PREFIX/server/FileConverter/bin"
PLUGIN_MANAGER="/var/www/M4_DS_PREFIX/server/tools/pluginsmanager"
PLUGIN_DIR="/var/www/M4_DS_PREFIX/sdkjs-plugins/"

# The plugins folder belongs to ds, and so do the plugin list and the
# config.json files that tell the manager what to remove, unpack and copy in
# it. Run as root, the manager would delete and write wherever a link that ds
# put into the folder leads. So when root runs this script, the manager runs
# as ds, in a session of its own and with none of the caller's open files up
# to fd 9: its input is /dev/null, its messages go through a pipe that root
# passes on. Without a ds account (an image build stage) or when the caller is
# not root, the manager runs as the caller, as before.
as_ds() {
	if ! command -v setsid > /dev/null 2>&1; then
		echo "$0: needs setsid (util-linux) to run the plugins manager as ds" >&2
		return 1
	elif command -v runuser > /dev/null 2>&1; then
		set -- setsid -w runuser -u ds -- "$@"
	elif command -v setpriv > /dev/null 2>&1; then
		set -- setsid -w setpriv --reuid ds --regid ds --init-groups -- "$@"
	else
		echo "$0: needs runuser or setpriv (util-linux) to run the plugins manager as ds" >&2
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

# The packages leave the folder read-only for its owner; ds opens it for the
# time the manager runs and closes it again afterwards. What the manager makes
# belongs to ds, so nothing has to be handed over to ds afterwards.
if [ "$(id -u)" = "0" ] && id ds > /dev/null 2>&1; then
	# shellcheck disable=SC2016
	as_ds sh -c '
		closed=
		if [ ! -w "$1" ]; then
			chmod -R u+w -- "$1" && closed=1
		fi
		dir=$1 libs=$2 manager=$3
		shift 3
		status=0
		LD_LIBRARY_PATH="$libs${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" "$manager" --directory=\"$dir\" "$@" || status=$?
		if [ -n "$closed" ]; then
			chmod -R a-w -- "$dir" || status=1
		fi
		exit "$status"
	' sh "${PLUGIN_DIR}" "${PLUGIN_LIBS}" "${PLUGIN_MANAGER}" "${args[@]}"
else
	LD_LIBRARY_PATH="${PLUGIN_LIBS}${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" "${PLUGIN_MANAGER}" --directory=\"${PLUGIN_DIR}\" "${args[@]}"

	if [ "${K8S_CONTAINER}" != "true" ]; then
	  chown -R ds:ds "${PLUGIN_DIR}"
	fi
fi

if [ "$RESTART_CONDITION" != "false" ]; then
	if pgrep -x ""systemd"" >/dev/null; then
		systemctl restart ds-docservice
	elif pgrep -x ""supervisord"" >/dev/null; then
		supervisorctl restart docservice
	fi
	documentserver-flush-cache.sh
fi
