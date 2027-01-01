#!/bin/sh
dnl SPDX-FileCopyrightText: Euro-Office contributors
dnl Modified by Euro-Office contributors, see MODIFICATIONS.txt

ONLYOFFICE_DATA_CONTAINER=false
if [ "$1" != "" ]; then
    ONLYOFFICE_DATA_CONTAINER=$1
fi

# A second argument, which older callers pass, is no longer used.

DIR="/var/www/M4_DS_PREFIX"
BIN="$DIR/server/FileConverter/bin"

# root runs this script, and the ds account may start it through sudo. What the
# generators read and write belongs to ds: the editor scripts in sdkjs, the
# themes, the fonts in Data/custom-fonts and the folders the results go to. So
# they run as ds, and root only puts the three files that the converter reads
# into its own folder, which belongs to root. Without a ds account (an image
# build stage) or when the caller is not root, everything runs as the caller.
# The ds processes get a session of their own and none of the caller's open
# files up to fd 9: their input is /dev/null, their output goes through pipes
# that root passes on. A failed write on root's side counts as a failure.
as_ds() {
	if [ "$(id -u)" != "0" ] || ! id ds > /dev/null 2>&1; then
		"$@"
		return
	elif ! command -v setsid > /dev/null 2>&1; then
		echo "$0: needs setsid (util-linux) to run the generators as ds" >&2
		return 1
	elif command -v runuser > /dev/null 2>&1; then
		set -- setsid -w runuser -u ds -- "$@"
	elif command -v setpriv > /dev/null 2>&1; then
		set -- setsid -w setpriv --reuid ds --regid ds --init-groups -- "$@"
	else
		echo "$0: needs runuser or setpriv (util-linux) to run the generators as ds" >&2
		return 1
	fi
	# fd 3: the caller's output, fd 4: the exit status, fd 5: the caller's errors.
	# The status starts empty: when a redirection below fails, that counts as a failure.
	ds_status=
	{ ds_status=$( { { { "$@" < /dev/null 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; echo "$?" >&4; } 2>&1 >&3 3>&- \
		| cat >&5; } 3>&1 | { pass_on >&3 || echo 1 >&4; }; } 4>&1 ); } 3>&1 5>&2
	case $ds_status in
		'' | *[!0-9]* ) return 1 ;;
	esac
	return "$ds_status"
}

# Root passes the output of ds on, at most $out_max bytes when that is set.
out_max=
pass_on() {
	if [ -n "$out_max" ]; then
		head -c "$out_max"
	else
		cat
	fi
}

# Whether the folder $1 and every folder above it belong to root and only root
# can write them. $2 is -L to follow links. When not, $path is the folder that
# failed.
root_only() {
	path=$1
	while :; do
		case "$(stat ${2:+"$2"} -c '%u %A' "$path" 2> /dev/null)" in
			0\ d????-??-? | 0\ d????????t ) ;;
			* ) return 1 ;;
		esac
		[ "$path" != / ] || return 0
		path=$(dirname "$path")
	done
}

# The largest file that is copied into the converter's folder.
MAX_SIZE=268435456

# A step that fails sets this; the script then ends with exit status 1, after
# the steps that can still run, so that callers such as the admin panel do not
# report success.
failed=

# What is left of a run that stops early is removed: the folder of the
# generators (as ds, it is theirs) and a file root has not moved into place.
STAGE=
tmp=
cleanup() {
	[ -z "$tmp" ] || rm -f "$tmp"
	[ -z "$STAGE" ] || as_ds rm -rf "$STAGE"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

STAGE=$(as_ds mktemp -d /tmp/allfonts.XXXXXXXX) || {
	STAGE=
	echo "$0: could not make a folder for the converter's font files" >&2
	exit 1
}

# The setting fonts.replacements is a list of {"font": ..., "replacement": ...}.
# This makes one "font = replacement" per line of it, for the json tool. A list
# also has a comment line, so that an empty list differs from no list. Items that
# a line cannot hold are left out, as in the admin panel, see getList() in
# AdminPanel/server/sources/routes/fonts/replacements.js of the server.
REPLACEMENTS_JS='
	var list = (this.fonts || {}).replacements;
	if (list !== undefined && list !== null) {
		this.lines = "# font = replacement";
		(Array.isArray(list) ? list : []).forEach(function (item) {
			if (!item || typeof item.font !== "string" || typeof item.replacement !== "string") return;
			var font = item.font.trim(), replacement = item.replacement.trim();
			if (!/[^-, ]/.test(font) || !/[^-, ]/.test(replacement)) return;
			if (/^#|=/.test(font) || /[\p{Cc}\p{Cs}]/u.test(font + " " + replacement)) return;
			this.lines += "\n" + font + " = " + replacement;
		}, this);
	} else {
		delete this.lines;
	}
'

# The packages leave sdkjs and fonts read-only for their owner. ds opens them for
# the run and closes them again afterwards.
# shellcheck disable=SC2016
as_ds sh -c '
	dir=$1
	stage=$2
	[ -w "$dir/sdkjs/common" ] || : > "$stage/.closed"
	chmod -R u+w "$dir/sdkjs" "$dir/fonts"
	export LD_LIBRARY_PATH="$dir/server/FileConverter/bin${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

	web="$dir/sdkjs/common/AllFonts.js"
	: > "$stage/.started"

	# allfontsgen gets the font replacements as a file in the folder of this run.
	# runtime.json, where the admin panel keeps its settings, comes before
	# local.json, as it does for the services. They also go on without a file that
	# cannot be read. Only a warning: the fonts are still needed, and containers do
	# not start when this fails.
	list="$stage/replacements"
	: > "$list"
	for config in "$dir/../Data/runtime.json" "$3"; do
		[ -e "$config" ] || continue
		if ! lines=$("$dir/npm/json" -f "$config" -e "$4" lines 2> /dev/null); then
			echo "$config cannot be read by $(id -un), its font replacements are not used" >&2
		elif [ -n "$lines" ]; then
			printf "%s\n" "$lines" > "$list"
			break
		fi
	done

	echo -n Generating AllFonts.js, please wait...
	status=0
	"$dir/server/tools/allfontsgen" \
	  --input="$dir/core-fonts" \
	  --input="$dir/../Data/custom-fonts" \
	  --replacements="$list" \
	  --allfonts-web="$web" \
	  --allfonts="$stage/AllFonts.js" \
	  --images="$dir/sdkjs/common/Images" \
	  --selection="$stage/font_selection.bin" \
	  --output-web="$dir/fonts" \
	  --use-system="true" \
	  --use-system-user-fonts="false" || status=1
	# allfontsgen ends with 0 also when it could not write a file, and an old
	# AllFonts.js must not pass for a new one: the editors load this file.
	# find compares the times to the nanosecond; the -nt of older shells
	# (dash 0.5.8, bash 4.4) only to the second, so a run that ends within
	# the second it started in would fail.
	if [ ! -s "$web" ] || [ -z "$(find -L "$web" -prune -newer "$stage/.started")" ]; then
		echo
		echo "$web was not written" >&2
		status=1
	fi
	echo Done
	exit "$status"
' sh "$DIR" "$STAGE" "/etc/M4_DS_PREFIX/local.json" "$REPLACEMENTS_JS" || failed=1

# ds wrote these three into its own folder. The converter reads them from its
# folder, which belongs to root, so root copies them there, but only while no
# one else can change that folder or a folder above it. Both paths are checked:
# the one written above and the folder's real path, without links. Folders
# that only a link in between passes through are not on either path and are
# not checked. The copy goes to the real path. Each file is read as ds, must
# be a plain file of a sane size, and replaces the old one by a rename.
dest=$BIN
if [ "$(id -u)" = "0" ] && id ds > /dev/null 2>&1; then
	if ! root_only "$BIN" -L; then
		dest=
	elif ! dest=$(readlink -e -- "$BIN"); then
		dest= ; path=$BIN
	elif ! root_only "$dest"; then
		dest=
	fi
fi
if [ -z "$dest" ]; then
	failed=1
	echo "$0: $path must exist, belong to root and be writable for root only; the converter's font files were not updated" >&2
else
	for name in AllFonts.js font_selection.bin fonts.log; do
		tmp=$(mktemp "$dest/.$name.XXXXXX") || { tmp= ; failed=1; continue; }
		out_max=$((MAX_SIZE + 1))
		# shellcheck disable=SC2016
		if as_ds sh -c '[ -f "$1" ] && head -c "$2" "$1"' sh "$STAGE/$name" "$out_max" > "$tmp" 2> /dev/null \
		   && [ "$(stat -c %s "$tmp")" -le "$MAX_SIZE" ]; then
			chmod 644 "$tmp"
			mv -fT "$tmp" "$dest/$name" || { rm -f "$tmp"; failed=1; }
		else
			rm -f "$tmp"
			failed=1
			echo "$0: $name was not generated" >&2
		fi
		tmp= ; out_max=
	done
fi

# The themes are made with the converter, which reads the new fonts from its
# folder, and the js caches run the editor scripts: both as ds as well.
# shellcheck disable=SC2016
as_ds sh -c '
	dir=$1
	stage=$2
	bin="$dir/server/FileConverter/bin"
	export LD_LIBRARY_PATH="$bin${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
	status=0

	echo -n Generating presentation themes, please wait...
	"$dir/server/tools/allthemesgen" \
	  --converter-dir="$bin" \
	  --src="$dir/sdkjs/slide/themes" \
	  --output="$dir/sdkjs/common/Images" || status=1

	"$dir/server/tools/allthemesgen" \
	  --converter-dir="$bin" \
	  --src="$dir/sdkjs/slide/themes" \
	  --output="$dir/sdkjs/common/Images" \
	  --postfix="ios" \
	  --params="280,224" || status=1

	"$dir/server/tools/allthemesgen" \
	  --converter-dir="$bin" \
	  --src="$dir/sdkjs/slide/themes" \
	  --output="$dir/sdkjs/common/Images" \
	  --postfix="android" \
	  --params="280,224" || status=1
	echo Done

	echo -n Generating js caches, please wait...
	"$bin/x2t" -create-js-cache || status=1
	echo Done

	# Remove gzipped files
	rm -f \
	  "$dir"/fonts/*.gz \
	  "$dir/sdkjs/common/AllFonts.js.gz" \
	  "$dir"/sdkjs/common/Images/*.gz \
	  "$dir/sdkjs/slide/themes/themes.js.gz"

	if [ -e "$stage/.closed" ]; then
		chmod -R a-w "$dir/sdkjs" "$dir/fonts"
	fi
	exit "$status"
' sh "$DIR" "$STAGE" || failed=1

#Restart web-site and converter
if [ "$ONLYOFFICE_DATA_CONTAINER" != "true" ]; then
  if pgrep -x ""systemd"" >/dev/null; then
    systemctl restart ds-docservice
    systemctl restart ds-converter
  elif pgrep -x ""supervisord"" >/dev/null; then
    supervisorctl restart docservice
    supervisorctl restart converter
  fi
  documentserver-flush-cache.sh || failed=1
fi

if [ -n "$failed" ]; then
	echo "$0: a step failed, see the messages above" >&2
	exit 1
fi
