#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only
#
# The package scripts give the database schema files in server/schema to psql
# and mysql as root: the deb postinst, the rpm %post on an upgrade and the
# configure scripts of rpm and apt-rpm. An earlier version left these folders
# to ds. Checks that the scripts make the folders root's and closed to others
# before anything is read, that they stop when one of the folders is a link,
# except an install folder that leads through links and folders of root's
# alone, and that they read only plain files of root's, and that the mysql client
# of the rpm %post sends no local files. Takes the code from the
# scripts as they are and runs it with stand-ins for json, psql, mysql and
# service that write down what they read.
set -eu
# -P: the tree is found also when the script is called through a linked
# folder. CDPATH is cleared so that the relative cd stays in this tree.
CDPATH='' cd -P -- "$(dirname -- "$0")/.."

if [ "$(id -u)" != "0" ] || ! id ds > /dev/null 2>&1; then
  echo "skip: needs root and a ds account"
  exit 0
fi

fail=0
error() {
  echo "::error::$1"
  fail=1
}

# The scripts want every folder above the install folder to be root's and
# closed to others, which /tmp is not, so the tree is made in /run.
root=$(mktemp -d /run/schema-files-checked.XXXXXX)
trap 'rm -rf "$root"' EXIT
chmod 755 "$root"
# www stands for /var/www/<prefix>.
www="$root/www"
stubs="$root/stubs"
log="$root/calls"
mkdir -p "$stubs"

# psql writes down its arguments and the content of a file given with -f;
# mysql its arguments and what it gets on stdin. json answers with the
# database type and nothing else. When REPOINT_LINK is set, psql and mysql
# first point that link to REPOINT_TO, as ds may do after the check.
cat > "$stubs/psql" <<'EOF'
#!/usr/bin/env bash
[ -z "$REPOINT_LINK" ] || ln -sfn "$REPOINT_TO" "$REPOINT_LINK"
echo "psql $*" >> "$CALLS"
echo "psql PGPASSFILE=${PGPASSFILE-unset}" >> "$CALLS"
while [ $# -gt 0 ]; do
  if [ "$1" = -f ]; then cat -- "$2" >> "$CALLS"; fi
  shift
done
exit 0
EOF
cat > "$stubs/mysql" <<'EOF'
#!/usr/bin/env bash
[ -z "$REPOINT_LINK" ] || ln -sfn "$REPOINT_TO" "$REPOINT_LINK"
echo "mysql $*" >> "$CALLS"
echo "mysql HOME=${HOME-unset}" >> "$CALLS"
[ -t 0 ] || cat >> "$CALLS"
exit 0
EOF
cat > "$stubs/json" <<'EOF'
#!/usr/bin/env bash
case "${!#}" in
  *sql.type) echo "$STUB_DB_TYPE" ;;
  *sql) echo '{}' ;;
  *sql.*) echo x ;;
esac
exit 0
EOF
printf '#!/bin/sh\nexit 0\n' > "$stubs/service"
chmod 755 "$stubs"/*

# Prints the function named $2 from the file $1, from its first line to the
# first line that is only "}" at the same indent.
function_of() {
  awk -v name="$2" '$0 ~ "^ *" name "\\(\\) ?\\{" {p=1; match($0, /^ */); end = substr($0, 1, RLENGTH) "}"}
    p {print} p && $0 == end {exit}' "$1"
}

postinst=deb/template/postinst.m4
spec=rpm/common.spec
# The spec defines physical_folder in %pre and in %post: take the one of %post.
spec_post=$root/spec-post
awk '/^%post$/ {p=1} p' "$spec" > "$spec_post"
rpm_db=$(awk '/#load_db_params/ {p=1} p {print} p && /Incorrect DB_TYPE value/ {e=1} e && /^    esac$/ {exit}' "$spec")

# code_of <how> <db>: the code that reads the schema files of <db>, as the
# script <how> has it, with the check it defines.
code_of() {
  local file
  case $1 in
    deb)
      printf '%s\n' "$(function_of "$postinst" physical_folder)" \
        "$(function_of "$postinst" check_schema_files)" "$(function_of "$postinst" install_postges)" \
        "$(function_of "$postinst" install_mysql)"
      if [ "$2" = postgresql ]; then echo install_postges; else echo install_mysql; fi ;;
    rpm-post)
      printf '%s\n' "$(function_of "$spec_post" physical_folder)" "$(function_of "$spec_post" check_schema_files)" \
        "$rpm_db" ;;
    *)
      file=$1/bin/documentserver-configure.sh.m4
      printf '%s\n' "$(function_of "$file" physical_folder)" \
        "$(function_of "$file" check_schema_files)" "$(function_of "$file" check_db_schema)" \
        "$(function_of "$file" execute_postgres_scripts)" "$(function_of "$file" execute_mysql_sqript)"
      if [ "$2" = postgresql ]; then echo execute_postgres_scripts; else echo execute_mysql_sqript; fi ;;
  esac
}

# The tree as an earlier version left it: the folders ds's and open to all,
# the files root's as the package installs them.
make_tree() {
  local db f
  rm -rf "$www" "$root/elsewhere" "$root/linked" "$root/data" "$root/rdata" "$root/open"
  chmod 755 "$root"
  mkdir -p "$www/server/schema/postgresql" "$www/server/schema/mysql" "$root/elsewhere"
  for db in postgresql mysql; do
    for f in removetbl createdb; do
      echo "-- package $db $f" > "$www/server/schema/$db/$f.sql"
    done
  done
  chown ds:ds "$www/server" "$www/server/schema" "$www/server/schema/postgresql" "$www/server/schema/mysql"
  chmod 777 "$www/server" "$www/server/schema" "$www/server/schema/postgresql" "$www/server/schema/mysql"
  # A folder of ds and a folder of root elsewhere, both with schema files.
  mkdir -p "$root/elsewhere/ds" "$root/elsewhere/root"
  for f in removetbl createdb; do
    echo "-- not the package $f" > "$root/elsewhere/ds/$f.sql"
    echo "-- not the package $f" > "$root/elsewhere/root/$f.sql"
  done
  chown -R ds:ds "$root/elsewhere/ds"
  chmod 777 "$root/elsewhere/root"
}

# run <how> <db>: runs the code with bash as the scripts do (the deb postinst
# with set -e), and keeps the exit status in $status.
run() {
  local type=postgres e=""
  [ "$2" = postgresql ] || type=mysql
  [ "$1" != deb ] || e="set -e"
  : > "$log"
  set +e
  CALLS=$log STUB_DB_TYPE=$type REPOINT_LINK=${repoint_link:-} REPOINT_TO=${repoint_to:-} PATH="$stubs:$PATH" bash -c "$e
    DIR=$www LOCAL_CONFIG=$root/local.json JSON_BIN=json JSON='json -f $root/local.json'
    PSQL='psql -q' MYSQL='mysql' CLUSTER_MODE=false DB_HOST=localhost DB_NAME=ds DB_USER=ds DB_PWD=pw
    $(code_of "$1" "$2")" < /dev/null > "$root/out" 2>&1
  status=$?
  set -e
}

# refused <how> <db> <case> [<text>]: the script stopped and gave psql and
# mysql nothing from a schema file, and its output holds <text>, which names
# what stops it.
refused() {
  [ "$status" != 0 ] || error "$1 $2, $3: the script went on"
  if [ -n "${4:-}" ] && ! grep -qF -- "$4" "$root/out"; then
    error "$1 $2, $3: the output does not say: $4"
  fi
  if grep -q '^-- ' "$log"; then
    error "$1 $2, $3: a schema file was read: $(grep -m 1 '^-- ' "$log")"
  fi
}

for how in deb rpm-post rpm apt-rpm; do
  for db in postgresql mysql; do
    # Normal use: the files of the package are read, and the folders are
    # root's and closed to others afterwards.
    make_tree
    run "$how" "$db"
    [ "$status" = 0 ] || error "$how $db, normal use: exit $status: $(tail -n 3 "$root/out")"
    grep -q "^-- package $db createdb" "$log" || error "$how $db, normal use: createdb.sql was not read"
    # The rpm %post takes the database server from local.json, so its mysql
    # client must not send local files to it.
    if [ "$how" = rpm-post ] && [ "$db" = mysql ]; then
      if grep '^mysql ' "$log" | grep -v '^mysql HOME=' | grep -qv -e ' --local-infile=0 '; then
        error "$how $db, normal use: mysql runs without --local-infile=0"
      fi
      # Nor a password from root's ~/.my.cnf.
      if grep '^mysql HOME=' "$log" | grep -qvx 'mysql HOME=/nonexistent'; then
        error "$how $db, normal use: mysql runs with root's home folder"
      fi
    fi
    # Nor may psql send it a password of root's or run root's ~/.psqlrc.
    if [ "$how" = rpm-post ] && [ "$db" = postgresql ]; then
      if grep '^psql ' "$log" | grep -v '^psql PGPASSFILE=' | grep -qv -e ' -X '; then
        error "$how $db, normal use: psql runs without -X"
      fi
      if grep '^psql PGPASSFILE=' "$log" | grep -qvx 'psql PGPASSFILE=/dev/null'; then
        error "$how $db, normal use: psql runs with root's password file"
      fi
    fi
    for d in "$www" "$www/server" "$www/server/schema" "$www/server/schema/$db"; do
      [ "$(stat -c %U:%G "$d")" = root:root ] || error "$how $db, normal use: ${d#"$root"/} is not root's"
      [ -z "$(find "$d" -maxdepth 0 -perm /022)" ] || error "$how $db, normal use: ${d#"$root"/} is open to others"
    done

    # The install folder a link of root's to a folder elsewhere, as an admin
    # may set it up: the files are read, and the folders it leads to are
    # root's and closed to others afterwards.
    make_tree
    mv "$www" "$root/linked"
    ln -s "$root/linked" "$www"
    run "$how" "$db"
    [ "$status" = 0 ] || error "$how $db, install folder a link of root's: exit $status: $(tail -n 3 "$root/out")"
    grep -q "^-- package $db createdb" "$log" || error "$how $db, install folder a link of root's: createdb.sql was not read"
    for d in "$root/linked" "$root/linked/server" "$root/linked/server/schema" "$root/linked/server/schema/$db"; do
      [ "$(stat -c %U:%G "$d")" = root:root ] || error "$how $db, install folder a link: ${d#"$root"/} is not root's"
      [ -z "$(find "$d" -maxdepth 0 -perm /022)" ] || error "$how $db, install folder a link: ${d#"$root"/} is open to others"
    done

    # The install folder a relative link of root's that leads on through a
    # relative link of root's in a folder of root's, as an admin may set it
    # up: the files are read. When that link is pointed elsewhere after the
    # check, psql and mysql still get the files that were checked.
    make_tree
    mkdir -p "$root/rdata" "$root/elsewhere/dstree/server/schema/$db"
    mv "$www" "$root/linked"
    ln -s ../linked "$root/rdata/link"
    ln -s ./rdata/link "$www"
    for f in removetbl createdb; do
      echo "-- not the package $f" > "$root/elsewhere/dstree/server/schema/$db/$f.sql"
    done
    chown -hR ds:ds "$root/elsewhere/dstree"
    repoint_link=$root/rdata/link repoint_to=$root/elsewhere/dstree run "$how" "$db"
    [ "$status" = 0 ] || error "$how $db, link chain of root's: exit $status: $(tail -n 3 "$root/out")"
    grep -q "^-- package $db createdb" "$log" || error "$how $db, link chain of root's: createdb.sql was not read"
    if grep -q '^-- not the package' "$log"; then
      error "$how $db, link chain of root's: a file of ds was read: $(grep -m 1 '^-- not the package' "$log")"
    fi

    # The install folder a link of root's that leads on through a link of ds
    # in a folder of ds: refused, and the folder that link leads to is left
    # as it was.
    make_tree
    mkdir -p "$root/data"
    mv "$www" "$root/elsewhere/dsfolder"
    ln -s "$root/elsewhere/dsfolder" "$root/data/link"
    ln -s "$root/data/link" "$www"
    chown -h ds:ds "$root/data" "$root/data/link" "$root/elsewhere/dsfolder"
    chmod 775 "$root/elsewhere/dsfolder"
    run "$how" "$db"
    refused "$how" "$db" "link chain through a folder of ds"
    [ "$(stat -c %U:%a "$root/elsewhere/dsfolder")" = ds:775 ] ||
      error "$how $db, link chain through a folder of ds: the folder it led to was changed"

    # A link of root's in a folder of root's that is open to others: refused.
    make_tree
    mkdir -p "$root/open"
    chmod 1777 "$root/open"
    mv "$www" "$root/linked"
    ln -s "$root/linked" "$root/open/link"
    ln -s "$root/open/link" "$www"
    run "$how" "$db"
    refused "$how" "$db" "link in a folder open to others"
    [ "$(stat -c %U:%a "$root/linked/server")" = ds:777 ] ||
      error "$how $db, link in a folder open to others: the folder it led to was changed"

    # The install folder a link of root's to a folder in a folder of ds:
    # refused.
    make_tree
    mkdir -p "$root/data"
    mv "$www" "$root/data/real"
    chown ds:ds "$root/data"
    ln -s "$root/data/real" "$www"
    run "$how" "$db"
    refused "$how" "$db" "install folder in a folder of ds" \
      "$root/data must be a folder of root's that only root can write to: chown root:root \"$root/data\"; chmod go-w \"$root/data\""
    [ "$(stat -c %U:%a "$root/data/real/server")" = ds:777 ] ||
      error "$how $db, install folder in a folder of ds: the folder it led to was changed"

    # The folder that holds the install folder open to others: refused.
    make_tree
    chmod 777 "$root"
    run "$how" "$db"
    chmod 755 "$root"
    refused "$how" "$db" "the folder above the install folder open to others" \
      "chown root:root \"$root\"; chmod go-w \"$root\""
    [ "$(stat -c %U:%a "$www/server")" = ds:777 ] ||
      error "$how $db, the folder above open to others: the install folder was changed"

    # A link of root's that leads to itself: refused.
    make_tree
    rm -rf "$www"
    ln -s "$www" "$www"
    run "$how" "$db"
    refused "$how" "$db" "a link that leads to itself" "more than 40 links on the way"

    # The same link, but of ds: refused.
    make_tree
    mv "$www" "$root/linked"
    ln -s "$root/linked" "$www"
    chown -h ds:ds "$www"
    run "$how" "$db"
    refused "$how" "$db" "install folder a link of ds" "the link $www must be root's: chown -h root:root \"$www\""

    # The folder of the database a link of ds to a folder of ds.
    make_tree
    rm -rf "$www/server/schema/$db"
    ln -s "$root/elsewhere/ds" "$www/server/schema/$db"
    chown -h ds:ds "$www/server/schema/$db"
    run "$how" "$db"
    refused "$how" "$db" "schema/$db a link to a folder of ds"

    # The same link to a folder of root: still refused, and the folder it
    # leads to is left as it was.
    make_tree
    rm -rf "$www/server/schema/$db"
    ln -s "$root/elsewhere/root" "$www/server/schema/$db"
    chown -h ds:ds "$www/server/schema/$db"
    run "$how" "$db"
    refused "$how" "$db" "schema/$db a link to a folder of root"
    [ "$(stat -c %a "$root/elsewhere/root")" = 777 ] || error "$how $db: the mode of the folder a link led to was changed"

    # server/schema or server a link of ds.
    for top in server/schema server; do
      make_tree
      mv "$www/$top" "$root/elsewhere/moved"
      ln -s "$root/elsewhere/moved" "$www/$top"
      chown -h ds:ds "$www/$top"
      run "$how" "$db"
      refused "$how" "$db" "$top a link"
      rm -rf "$root/elsewhere/moved"
    done

    # A schema file that ds put in place of the one of the package, a link to
    # a file of root, and a folder in place of a file.
    for f in createdb removetbl; do
      make_tree
      rm "$www/server/schema/$db/$f.sql"
      echo "-- not the package $f" > "$www/server/schema/$db/$f.sql"
      chown ds:ds "$www/server/schema/$db/$f.sql"
      run "$how" "$db"
      refused "$how" "$db" "$f.sql a file of ds"

      make_tree
      rm "$www/server/schema/$db/$f.sql"
      ln -s "$root/elsewhere/root/$f.sql" "$www/server/schema/$db/$f.sql"
      chown -h ds:ds "$www/server/schema/$db/$f.sql"
      run "$how" "$db"
      refused "$how" "$db" "$f.sql a link to a file of root"

      make_tree
      rm "$www/server/schema/$db/$f.sql"
      mkdir "$www/server/schema/$db/$f.sql"
      run "$how" "$db"
      refused "$how" "$db" "$f.sql a folder"
    done
  done
done

if [ "$fail" = 0 ]; then
  echo "ok: all cases passed"
fi
exit "$fail"
