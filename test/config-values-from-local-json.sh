#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only
#
# The package scripts run as root and read values from local.json: the name of
# the database schema, and on an rpm upgrade the inbox JWT secret that becomes
# the browser one. Checks that a schema name is taken only when it is a plain
# name, and that the secret is copied by json itself. Takes the code from the
# scripts as they are and runs it with stand-ins for json, psql and service
# that write down how they were called.
#
# With JSON_TOOL=<path to the json tool of the package> the secret copy also
# runs with the real tool on a real file.
set -eu
cd "$(dirname "$0")/.."

fail=0
error() {
  echo "::error::$1"
  fail=1
}

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
mkdir -p "$root/bin"
log="$root/calls"

# json: -e and lookups that are not one of the known fields are written down;
# the known fields answer with what the case sets.
cat > "$root/bin/json" <<'EOF'
#!/usr/bin/env bash
printf 'json' >> "$CALLS"; printf ' <%s>' "$@" >> "$CALLS"; echo >> "$CALLS"
case "${!#}" in
  *pgPoolExtraOptions.options) printf '%s\n' "$STUB_OPTIONS" ;;
  *secret.inbox.string) printf '%s\n' "$STUB_INBOX" ;;
  *secret.browser.string) printf '%s\n' "$STUB_BROWSER" ;;
esac
exit 0
EOF
for tool in psql service; do
  printf '#!/usr/bin/env bash\nprintf %s >> "$CALLS"; printf %s "$@" >> "$CALLS"; echo >> "$CALLS"\n' \
    "'$tool'" "' <%s>'" > "$root/bin/$tool"
done
chmod 755 "$root/bin"/*

# Prints the function named $2 from the file $1, from its first line to the
# first line that is only "}".
function_of() {
  awk -v name="$2" '$0 ~ "^" name "\\(\\) ?\\{" {p=1} p {print} p && /^}/ {exit}' "$1"
}

# Prints the lines of $1 from the first one that matches $2 to the next one
# after it that matches $3.
lines_of() {
  awk -v from="$2" -v to="$3" 'p {print; if ($0 ~ to) exit} !p && $0 ~ from {p=1; print}' "$1"
}

# run <label> <code>: runs the code as the scripts do, with set -e and the
# stand-ins first in PATH, and keeps its exit status in $status.
run() {
  : > "$log"
  set +e
  CALLS=$log PATH="$root/bin:$PATH" bash -c "set -e
    DIR=$root/www LOCAL_CONFIG=$root/local.json JSON_BIN=json JSON='json -I -q -f $root/local.json'
    PSQL='psql -q' CLUSTER_MODE=true DB_HOST=localhost DB_NAME=ds DB_USER=ds
    $2" > /dev/null 2>&1
  status=$?
  set -e
}

# The schema name in search_path, as an admin may have set it, and as the
# scripts find it in local.json.
check_schema() {
  local label=$1 code=$2
  [ -n "$code" ] || { error "$label: code not found"; return; }

  for name in good_schema _s2 DS; do
    STUB_OPTIONS="-c search_path=$name" run "$label" "$code"
    if [ "$status" != 0 ]; then
      error "$label: plain name '$name' refused (exit $status)"
    elif ! grep -q "CREATE SCHEMA IF NOT EXISTS $name;" "$log"; then
      error "$label: plain name '$name' not used"
    fi
  done

  STUB_OPTIONS="" run "$label" "$code"
  [ "$status" = 0 ] || error "$label: no schema set, but exit $status"
  ! grep -q "CREATE SCHEMA" "$log" || error "$label: a schema was made with none set"

  # Each of these ends where search_path stops in the scripts, at the first
  # space or comma.
  for name in "s9x';x" 's9x"x' 's9x;x' 's9x$x' 's9x`x' 's9x\x' 's9x)x' 's9x-x' 's9x.x' 's9xé' 9s9x; do
    STUB_OPTIONS="-c search_path=$name,public" run "$label" "$code"
    if [ "$status" = 0 ]; then
      error "$label: name '$name' taken"
    fi
    if grep -q 's9x' "$log"; then
      error "$label: name '$name' reached json or psql: $(grep 's9x' "$log" | head -n 1)"
    fi
  done
}

postinst=deb/template/postinst.m4
check_schema "deb postinst" "$(function_of "$postinst" install_postges)
install_postges"

spec=rpm/common.spec
check_schema "rpm %post" "JSON='json -f $root/local.json'
$(lines_of "$spec" '^ *DB_SCHEMA=.*pgPoolExtraOptions' '^        fi$')"

for configure in rpm/bin/documentserver-configure.sh.m4 apt-rpm/bin/documentserver-configure.sh.m4; do
  check_schema "$configure" "$(function_of "$configure" check_db_schema)
$(function_of "$configure" execute_postgres_scripts)
execute_postgres_scripts"
done

# The rpm configure script also writes a schema name given with its options.
configure=rpm/bin/documentserver-configure.sh.m4
code="$(function_of "$configure" check_db_schema)
$(function_of "$configure" save_db_params)
save_db_params"
DB_SCHEMA="s9x'x" STUB_OPTIONS="" run "$configure save_db_params" "DB_SCHEMA=\"\$DB_SCHEMA\"; $code"
[ "$status" != 0 ] || error "$configure save_db_params: name s9x'x taken"
! grep -q 's9x' "$log" || error "$configure save_db_params: name s9x'x reached json"
DB_SCHEMA="good_schema" STUB_OPTIONS="" run "$configure save_db_params" "DB_SCHEMA=\"\$DB_SCHEMA\"; $code"
[ "$status" = 0 ] || error "$configure save_db_params: plain name refused (exit $status)"
grep -q 'search_path=good_schema' "$log" || error "$configure save_db_params: plain name not written"

# On an rpm upgrade the browser secret is copied from the inbox one; the
# secret is never part of the code that json runs.
copy=$(lines_of "$spec" 'Adding the missing secret.browser.string' '^  fi$')
if [ -z "$copy" ]; then
  error "rpm %post: secret copy not found"
else
  secret="k9x'a\"b\\c d"
  STUB_INBOX=$secret STUB_BROWSER="" STUB_OPTIONS="" run "rpm %post secret" \
    "JSON='json -f $root/local.json'; touch $root/local.json
$copy"
  [ "$status" = 0 ] || error "rpm %post secret: exit $status"
  ! grep -q 'k9x' "$log" || error "rpm %post secret: the secret is part of the code json runs: $(grep 'k9x' "$log" | head -n 1)"
  grep -q 'browser.string = this.services.CoAuthoring.secret.inbox.string' "$log" \
    || error "rpm %post secret: the browser secret is not copied from the inbox one"

  if [ -n "${JSON_TOOL:-}" ]; then
    printf '{"services":{"CoAuthoring":{"secret":{"inbox":{"string":%s}}}}}\n' \
      "$(printf '%s' "$secret" | sed 's/[\\"]/\\&/g; s/.*/"&"/')" > "$root/local.json"
    set +e
    LOCAL_CONFIG="$root/local.json" JSON="$JSON_TOOL -f $root/local.json" bash -c "$copy" > /dev/null 2>&1
    set -e
    got=$("$JSON_TOOL" -f "$root/local.json" services.CoAuthoring.secret.browser.string)
    [ "$got" = "$secret" ] || error "rpm %post secret, real json: browser secret is '$got'"
  fi
fi

if [ "$fail" = 0 ]; then
  echo "ok: schema names and the secret copy"
fi
exit "$fail"
