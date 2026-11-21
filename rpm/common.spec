# SPDX-FileCopyrightText: Euro-Office contributors
# Modified by Euro-Office contributors, see MODIFICATIONS.txt

Summary: %{_package_summary}
Name: %{_package_name}
Version: %{_product_version}
Release: %{_build_number}
Group: Applications/Internet
URL: %{_publisher_url}
Vendor: %{_publisher_name}
Packager: %{_publisher_name} <%{_support_mail}>
AutoReq: no
AutoProv: no

%description
%{_package_description}

%prep
rm -rf "%{buildroot}"

%build

%install

DOCUMENTSERVER_BIN=%{_builddir}/../../../common/documentserver/bin
DOCUMENTSERVER_HOME=%{_builddir}/../../../common/documentserver/home
DOCUMENTSERVER_CONFIG=%{_builddir}/../../../common/documentserver/config

DOCUMENTSERVER_EXAMPLE_HOME=%{_builddir}/../../../common/documentserver-example/home
DOCUMENTSERVER_EXAMPLE_CONFIG=%{_builddir}/../../../common/documentserver-example/config

BIN_DIR=%{buildroot}%{_bindir}
DATA_DIR=%{buildroot}%{_localstatedir}/lib/%{_ds_prefix}
CONF_DIR=%{buildroot}%{_sysconfdir}/%{_ds_prefix}
HOME_DIR=%{buildroot}%{_localstatedir}/www/%{_ds_prefix}
LIB_DIR=%{buildroot}%{_libdir}
LOG_DIR=%{buildroot}%{_localstatedir}/log/%{_ds_prefix}

#install documentserver files
mkdir -p "$HOME_DIR/"
cp -r $DOCUMENTSERVER_HOME/* "$HOME_DIR/"

#install documentserver bin
mkdir -p "$BIN_DIR/"
cp -r $DOCUMENTSERVER_BIN/*.sh "$BIN_DIR/"
cp -r %{_builddir}/../../bin/*.sh "$BIN_DIR/"

#install configs
mkdir -p "$CONF_DIR/"
cp -r $DOCUMENTSERVER_CONFIG/* "$CONF_DIR/" 

#make log dir
mkdir -p "$LOG_DIR/docservice"
mkdir -p "$LOG_DIR/converter"
mkdir -p "$LOG_DIR/metrics"
%{?adminpanel:mkdir -p "$LOG_DIR/adminpanel"}

#make cache dir
mkdir -p "$DATA_DIR/App_Data/cache/files"
mkdir -p "$DATA_DIR/App_Data/docbuilder"

#make exchange dir
mkdir -p "$HOME_DIR/fonts"

#Create an empty api.js to fix issues with upgrading to 8.2.0 (Bug #70877)
touch "$HOME_DIR/web-apps/apps/api/documents/api.js"

#deduplicate identical web-apps files (help images repeat per language and editor)
hardlink --ignore-time "$HOME_DIR/web-apps"

#install systemd services
mkdir -p %{buildroot}/usr/lib/systemd/system
cp %{_builddir}/../../../common/documentserver/systemd/ds-docservice.service %{buildroot}/usr/lib/systemd/system
cp %{_builddir}/../../../common/documentserver/systemd/ds-converter.service %{buildroot}/usr/lib/systemd/system
cp %{_builddir}/../../../common/documentserver/systemd/ds-metrics.service %{buildroot}/usr/lib/systemd/system
%{?adminpanel:cp %{_builddir}/../../../common/documentserver/systemd/ds-adminpanel.service %{buildroot}/usr/lib/systemd/system}

#install sudoers file
mkdir -p %{buildroot}/etc/sudoers.d/
cp %{_builddir}/../../../common/documentserver/sudoers/documentserver %{buildroot}/etc/sudoers.d/

#install nginx config
DS_NGINX_CONF=$CONF_DIR/nginx/
mkdir -p "$DS_NGINX_CONF"
mkdir -p "$DS_NGINX_CONF/includes/"

cp -r %{_builddir}/../../../common/documentserver/nginx/*.conf "$DS_NGINX_CONF"
cp -r %{_builddir}/../../../common/documentserver/nginx/*.tmpl "$DS_NGINX_CONF"
cp -r %{_builddir}/../../../common/documentserver/nginx/includes/*.conf "$DS_NGINX_CONF/includes/"

mkdir -p "%{buildroot}%{_localstatedir}/cache/nginx/%{_ds_prefix}/"

mkdir -p "%{buildroot}%{_sysconfdir}/nginx/includes/"
mkdir -p "%{buildroot}%{_sysconfdir}/nginx/%{nginx_conf_d}/"

#install logrotate config
DS_LOGROTATE_CONF=$CONF_DIR/logrotate/
mkdir -p "$DS_LOGROTATE_CONF"
cp -r %{_builddir}/../../../common/documentserver/logrotate/*.conf "$DS_LOGROTATE_CONF"

%if %{defined example}
#install documentserver example files
mkdir -p "${HOME_DIR}-example/"
cp -r $DOCUMENTSERVER_EXAMPLE_HOME/* "${HOME_DIR}-example/"

#install documentserver example configs
mkdir -p "${CONF_DIR}-example/"
cp -r $DOCUMENTSERVER_EXAMPLE_CONFIG/* "${CONF_DIR}-example/" 

#make log dir
mkdir -p "${LOG_DIR}-example"

# create data dir
mkdir -p "${DATA_DIR}-example/files/"

#install example systemd services
cp %{_builddir}/../../../common/documentserver-example/systemd/*.service %{buildroot}/usr/lib/systemd/system

#install nginx config
DSE_NGINX_CONF=${CONF_DIR}-example/nginx/includes/
mkdir -p "$DSE_NGINX_CONF"
cp -r %{_builddir}/../../../common/documentserver-example/nginx/includes/*.conf "$DSE_NGINX_CONF"
%endif

# Make symlinks for nginx configs
find \
  ${CONF_DIR}*/nginx/includes \
  -name *.conf \
  -exec sh -c '%__ln_s {} %{buildroot}%{_sysconfdir}/nginx/includes/$(basename {})' \;

%__ln_s \
  $CONF_DIR/nginx/ds.conf \
  %{buildroot}%{_sysconfdir}/nginx/%{nginx_conf_d}/ds.conf

mkdir -p "%{buildroot}%{_sysconfdir}/logrotate.d/"

# Make symlinks for logrotate configs
find \
  $CONF_DIR/logrotate/ \
  -name *.conf \
  -exec sh -c '%__ln_s {} %{buildroot}%{_sysconfdir}/logrotate.d/$(basename {})' \;

# Convert absolute links to relative links
symlinks -c \
  %{buildroot}%{_sysconfdir}/nginx/%{nginx_conf_d} \
  %{buildroot}%{_sysconfdir}/nginx/includes \
  %{buildroot}%{_sysconfdir}/logrotate.d 

%if %{defined example}
# index.html for rpm
sed 's/linux.html/linux-rpm.html/g' -i "$DSE_NGINX_CONF/ds-example.conf"
%endif

%clean
rm -rf "%{buildroot}"

%files

%defattr(440, ds, ds, 555)
%{_localstatedir}/www/%{_ds_prefix}*/*

%attr(550, root, root) %{_localstatedir}/www/%{_ds_prefix}/npm/json
%attr(550, ds, ds) %{_localstatedir}/www/%{_ds_prefix}/server/node
%attr(550, ds, ds) %{_localstatedir}/www/%{_ds_prefix}/server/DocService/docservice
%attr(550, ds, ds) %{_localstatedir}/www/%{_ds_prefix}/server/FileConverter/converter
%attr(550, ds, ds) %{_localstatedir}/www/%{_ds_prefix}/server/FileConverter/bin/docbuilder
%attr(550, ds, ds) %{_localstatedir}/www/%{_ds_prefix}/server/Metrics/metrics
%{?adminpanel:%attr(550, ds, ds) %{_localstatedir}/www/%{_ds_prefix}/server/AdminPanel/server/adminpanel}
%if %{defined example}
%attr(550, ds, ds) %{_localstatedir}/www/%{_ds_prefix}-example/example
%endif

%config %{_sysconfdir}/%{_ds_prefix}*/*.json
%config %{_sysconfdir}/%{_ds_prefix}*/log4js/*.json

# nginx reads its configuration as root, so these files stay root owned
%config %attr(440, root, root) %{_sysconfdir}/%{_ds_prefix}*/nginx/includes/*
%config %attr(440, root, root) %{_sysconfdir}/%{_ds_prefix}/nginx/*.tmpl

%config(noreplace) %attr(440, root, root) %{_sysconfdir}/%{_ds_prefix}/nginx/ds.conf

%config %attr(644, root, root) %{_sysconfdir}/%{_ds_prefix}/logrotate/*

%attr(755, root, root) %{_localstatedir}/www/%{_ds_prefix}/server/FileConverter/bin/*.so*
%attr(744, root, root) %{_bindir}/documentserver-*.sh
# The scripts installed into /usr/bin are owned by root and run these programs,
# so the programs and every directory on the way down to them are root owned
# too: ds may execute them but neither rewrite them nor rename them, or a
# directory holding them, aside from a writable parent.
%dir %attr(755, root, root) %{_localstatedir}/www/%{_ds_prefix}
%dir %attr(755, root, root) %{_localstatedir}/www/%{_ds_prefix}/server
%dir %attr(755, root, root) %{_localstatedir}/www/%{_ds_prefix}/server/FileConverter
%dir %attr(755, root, root) %{_localstatedir}/www/%{_ds_prefix}/npm
%dir %attr(755, root, root) %{_localstatedir}/www/%{_ds_prefix}/server/tools
%dir %attr(755, root, root) %{_localstatedir}/www/%{_ds_prefix}/server/FileConverter/bin
%attr(755, root, root) %{_localstatedir}/www/%{_ds_prefix}/server/tools/*
%attr(755, root, root) %{_localstatedir}/www/%{_ds_prefix}/server/FileConverter/bin/x2t
# The scriptlets and documentserver-configure.sh feed the database schema
# files to psql and mysql as root, so these files and their folders are root
# owned as well, with the modes of the default attributes above.
%attr(-, root, root) %{_localstatedir}/www/%{_ds_prefix}/server/schema
%attr(-, root, root) %{_sysconfdir}/logrotate.d/*
%attr(-, root, root) %{_sysconfdir}/nginx/%{nginx_conf_d}/*
%attr(-, root, root) %{_sysconfdir}/nginx/includes/*
%attr(644, root, root) /usr/lib/systemd/system/*
%attr(440, root, root) /etc/sudoers.d/documentserver

%dir
%attr(750, %{nginx_user}, %{nginx_user}) %{_localstatedir}/cache/nginx/%{_ds_prefix}
%dir %attr(755, root, root) %{_localstatedir}/log/%{_ds_prefix}
%attr(755, ds, ds) %{_localstatedir}/log/%{_ds_prefix}/*

%attr(750, ds, ds) %{_localstatedir}/lib/%{_ds_prefix}

%if %{defined example}
%attr(755, ds, ds) %{_localstatedir}/log/%{_ds_prefix}-example
%attr(750, ds, ds) %{_localstatedir}/lib/%{_ds_prefix}-example
%endif

%pre
# add group and user for onlyoffice app
getent group ds >/dev/null || groupadd -r ds
getent passwd ds >/dev/null || useradd -r -g ds -d %{_localstatedir}/www/%{_ds_prefix}/ -s /sbin/nologin ds
# add nginx user to onlyoffice group to allow access nginx to onlyoffice log dir
usermod -a -G ds %{nginx_user}

case "$1" in
  1)
    # Initial installation
  ;;
  2)
    # Upgrade
    # disconnect all users and stop running services
    documentserver-prepare4shutdown.sh || true

    echo "Stopping documentserver services..."
    for SVC in %{package_services}; do
      if [ -e /usr/lib/systemd/system/$SVC.service ]; then
        systemctl stop $SVC
      fi
    done

    # Older packages gave the database schema files and their folders to ds.
    # rpm may keep a file that is unchanged on an upgrade and only give it to
    # root, so it stays the same file that ds may still have open for
    # writing. The folders are made root's and closed to others, top down,
    # and the schema files that root reads are deleted, so that rpm installs
    # new ones. The install folder is looked up the same way as the schema
    # check after the install does it. When that fails, or a folder below it
    # is a link, the folders are left as they are; that check then stops.
    DIR="%{_localstatedir}/www/%{_ds_prefix}"
    # Prints the folder that the path $1 leads to, following the links on the
    # way one at a time. Fails when a link is not root's, when a folder on the
    # way, or one that holds a link, is not root's or is open to others, or after
    # 40 links. Call it as $(physical_folder ...): it changes IFS and turns off
    # file name expansion for itself. When it fails, it prints what stops it
    # instead, with the command that would change that.
    physical_folder() {
      set -f
      IFS=/
      set -- $1
      unset IFS
      cur=
      hops=0
      while [ $# -gt 0 ]; do
        name=$1
        shift
        case $name in
          ''|.) continue ;;
          ..) cur=$(dirname -- "${cur:-/}"); [ "$cur" != / ] || cur=; continue ;;
        esac
        if [ -z "$(find -P "${cur:-/}" -maxdepth 0 -type d -user root ! -perm /022)" ]; then
          echo "${cur:-/} must be a folder of root's that only root can write to: chown root:root \"${cur:-/}\"; chmod go-w \"${cur:-/}\""
          return 1
        fi
        if [ -L "$cur/$name" ]; then
          hops=$((hops + 1))
          if [ "$hops" -gt 40 ]; then
            echo "more than 40 links on the way"
            return 1
          fi
          if [ -z "$(find -P "$cur/$name" -maxdepth 0 -user root)" ]; then
            echo "the link $cur/$name must be root's: chown -h root:root \"$cur/$name\""
            return 1
          fi
          link=$(readlink -- "$cur/$name") || return 1
          case $link in /*) cur= ;; esac
          IFS=/
          set -- $link "$@"
          unset IFS
        elif [ -d "$cur/$name" ]; then
          cur=$cur/$name
        else
          echo "$cur/$name is not a folder"
          return 1
        fi
      done
      echo "${cur:-/}"
    }
    lock_folder() {
      [ ! -L "$1" ] && [ -d "$1" ] && chown -h root:root "$1" && chmod go-w "$1"
    }
    if schema_top=$(physical_folder "$DIR") && lock_folder "$schema_top" &&
      lock_folder "$schema_top/server" && lock_folder "$schema_top/server/schema"; then
      for db in postgresql mysql; do
        if lock_folder "$schema_top/server/schema/$db"; then
          find -P "$schema_top/server/schema/$db" -mindepth 1 -maxdepth 1 ! -type d \
            \( -name createdb.sql -o -name removetbl.sql \) -delete || true
        fi
      done
    fi
  ;;
esac
exit 0

%post
DIR="/var/www/%{_ds_prefix}"
# Make symlink to libcurl-gnutls
ln -sf %{_localstatedir}/www/%{_ds_prefix}/server/FileConverter/bin/libcurl.so.4 %{_localstatedir}/www/%{_ds_prefix}/server/FileConverter/bin/libcurl-gnutls.so.4

#make exchange dir
mkdir -pm 755 "%{_localstatedir}/www/%{_ds_prefix}/../Data" && chown ds:ds "$_"
chown -R ds:ds %{_localstatedir}/lib/%{_ds_prefix}

%if %{defined example}
chown -R ds:ds %{_localstatedir}/lib/%{_ds_prefix}-example
%endif

IS_UPGRADE="false"

case "$1" in
  1)
    # Initial installation
  ;;
  2)
    # Upgrade database
    IS_UPGRADE="true"
  ;;
esac

if [ "$IS_UPGRADE" = "true" ]; then
  # Earlier packages gave the nginx configuration to ds, and rpm keeps the
  # owner and the mode of a changed ds.conf, so hand the files back to root,
  # and then, when all in the folders is root's, close them to others: ds
  # may have made a file writable for all while it was its own.
  find %{_sysconfdir}/%{_ds_prefix}*/nginx -xdev ! -type l ! -user root -exec chown -h root:root {} +
  find %{_sysconfdir}/%{_ds_prefix}*/nginx -xdev ! -type l -perm /022 -exec chmod go-w {} +

  NGINX_CONF=%{_sysconfdir}/%{_ds_prefix}/nginx/ds.conf
  if [ -e $NGINX_CONF ] && ! grep -q secure_link_secret $NGINX_CONF; then
	  sed '/server_tokens/a \ \ set $secure_link_secret verysecretstring;' -i $NGINX_CONF
  fi

  # The log folder belongs to root: nginx and logrotate write its files as
  # root. The services write to their own folders in it as ds. Links and
  # files left there by older versions are not followed.
  chown root:root %{_localstatedir}/log/%{_ds_prefix}
  chmod 0755 %{_localstatedir}/log/%{_ds_prefix}
  find -H %{_localstatedir}/log/%{_ds_prefix} -mindepth 1 -maxdepth 1 -type l ! -user root -delete
  find -H %{_localstatedir}/log/%{_ds_prefix} -mindepth 1 -maxdepth 1 ! -type d -exec chown -h root:root {} +
  find -H %{_localstatedir}/log/%{_ds_prefix} -mindepth 1 -maxdepth 1 -type d -exec chown -R ds:ds {} +

  %if %{defined example}
    chown -R ds:ds %{_localstatedir}/log/%{_ds_prefix}-example
  %endif

  LOCAL_CONFIG="/etc/%{_ds_prefix}/local.json"
  JSON_BIN="$DIR/npm/json"
  JSON="$JSON_BIN -f $LOCAL_CONFIG"

  JWT_ENABLED=$($JSON services.CoAuthoring.token.enable.request.inbox)
  if [ $JWT_ENABLED = "false" ]; then
    JWT_MESSAGE="You have JWT disabled. We recommend enabling JWT in ${LOCAL_CONFIG} in services.CoAuthoring.token.enable and configure your custom JWT key in services.CoAuthoring.secret"
  fi

  # v9.1.0 - Adding the missing secret.browser.string field
  if [ -f ${LOCAL_CONFIG} ] && [[ -n "$($JSON services.CoAuthoring.secret.inbox.string)" ]] && [[ -z "$($JSON services.CoAuthoring.secret.browser.string)" ]]; then
    ${JSON} -I -q -e "if(this.services.CoAuthoring.secret.browser===undefined)this.services.CoAuthoring.secret.browser={};"
    # json copies the value within the file, it does not become part of the code that json runs
    ${JSON} -I -q -e "if(this.services.CoAuthoring.secret.browser.string===undefined)this.services.CoAuthoring.secret.browser.string = this.services.CoAuthoring.secret.inbox.string"
  fi

  # Prints the folder that the path $1 leads to, following the links on the
  # way one at a time. Fails when a link is not root's, when a folder on the
  # way, or one that holds a link, is not root's or is open to others, or after
  # 40 links. Call it as $(physical_folder ...): it changes IFS and turns off
  # file name expansion for itself. When it fails, it prints what stops it
  # instead, with the command that would change that.
  physical_folder() {
    set -f
    IFS=/
    set -- $1
    unset IFS
    cur=
    hops=0
    while [ $# -gt 0 ]; do
      name=$1
      shift
      case $name in
        ''|.) continue ;;
        ..) cur=$(dirname -- "${cur:-/}"); [ "$cur" != / ] || cur=; continue ;;
      esac
      if [ -z "$(find -P "${cur:-/}" -maxdepth 0 -type d -user root ! -perm /022)" ]; then
        echo "${cur:-/} must be a folder of root's that only root can write to: chown root:root \"${cur:-/}\"; chmod go-w \"${cur:-/}\""
        return 1
      fi
      if [ -L "$cur/$name" ]; then
        hops=$((hops + 1))
        if [ "$hops" -gt 40 ]; then
          echo "more than 40 links on the way"
          return 1
        fi
        if [ -z "$(find -P "$cur/$name" -maxdepth 0 -user root)" ]; then
          echo "the link $cur/$name must be root's: chown -h root:root \"$cur/$name\""
          return 1
        fi
        link=$(readlink -- "$cur/$name") || return 1
        case $link in /*) cur= ;; esac
        IFS=/
        set -- $link "$@"
        unset IFS
      elif [ -d "$cur/$name" ]; then
        cur=$cur/$name
      else
        echo "$cur/$name is not a folder"
        return 1
      fi
    done
    echo "${cur:-/}"
  }

  # psql and mysql read the database schema files as root. The install folder
  # is looked up one step at a time, following each link on the way: every
  # link must be root's, and every folder on the way, also one that holds a
  # link, must be root's and closed to others, so that nobody else can change
  # where the path leads. The folders below it, down to the schema files, are
  # then made root's and closed to others, top down, so that nothing in them
  # can be moved or replaced any more, and only plain files of root's, as the
  # package installs them, are read, from the folder found, not through the
  # links again. A folder below the install folder that is a link stops the
  # script.
  check_schema_files() {
    if ! schema_top=$(physical_folder "$DIR"); then
      echo "FAILURE: $DIR does not lead to a folder through links and folders of root's alone"
      echo "$schema_top"
      exit 1
    fi
    for f in "$schema_top" "$schema_top/server" "$schema_top/server/schema" "$schema_top/server/schema/$1"; do
      if [ -L "$f" ] || [ ! -d "$f" ]; then
        echo "FAILURE: $f is not a folder"
        exit 1
      fi
      chown -h root:root "$f"
      chmod go-w "$f"
    done
    for f in "$schema_top/server/schema/$1/removetbl.sql" "$schema_top/server/schema/$1/createdb.sql"; do
      if [ -L "$f" ] || [ ! -f "$f" ] || [ ! -O "$f" ]; then
        echo "FAILURE: $f is not a file of root's"
        exit 1
      fi
    done
  }

  if [ -f ${LOCAL_CONFIG} ] && [[ -n "$($JSON services.CoAuthoring.sql)" ]]; then
    #load_db_params
    DB_HOST=$($JSON services.CoAuthoring.sql.dbHost)
    DB_NAME=$($JSON services.CoAuthoring.sql.dbName)
    DB_USER=$($JSON services.CoAuthoring.sql.dbUser)
    DB_PWD=$($JSON services.CoAuthoring.sql.dbPass)
    DB_TYPE=$($JSON services.CoAuthoring.sql.type)
    DB_PORT=$($JSON services.CoAuthoring.sql.dbPort)

    # psql and mysql would read a database name that starts with a dash as an
    # option, and psql one with "=" or a postgres:// prefix as connection
    # settings. Such a name is not taken.
    case "$DB_NAME" in
      -*|*=*|postgres://*|postgresql://*)
        echo "FAILURE: the database name in ${LOCAL_CONFIG} is not supported"
        exit 1
        ;;
    esac

    case $DB_TYPE in
      postgres)
        check_schema_files postgresql
        echo -n "Trying to establish PostgreSQL connection... "
        command -v psql >/dev/null 2>&1 || { echo "PostgreSQL client not found"; exit 1; }
        if [ -n "$DB_PWD" ]; then
          export PGPASSWORD=$DB_PWD
        fi
        # The server comes from local.json: psql sends it no password from
        # root's ~/.pgpass and runs nothing from root's ~/.psqlrc.
        export PGPASSFILE=/dev/null
        # Each value from local.json is one argument of its own, whatever it holds.
        PSQL=(psql -X -q -h"$DB_HOST" ${DB_PORT:+-p"$DB_PORT"} -U"$DB_USER" -w)
        "${PSQL[@]}" -c ";" >/dev/null 2>&1 || { echo "FAILURE"; exit 1; }
        echo "OK"

        echo -n "Updating PostgreSQL database... "
        DB_SCHEMA=${DB_SCHEMA:-$($JSON services.CoAuthoring.sql.pgPoolExtraOptions.options 2>/dev/null | sed -n 's/.*search_path=\([^, ]*\).*/\1/p')}

        # The schema name goes into SQL and into json below, so only plain
        # names are taken: letters, digits and underscores, not starting with a digit.
        case "${DB_SCHEMA}" in
          [0-9]*|*[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_]*)
            echo "FAILURE: the database schema name in search_path is not supported, use letters, digits and underscores only"
            exit 1
            ;;
        esac

        if [ -n "${DB_SCHEMA}" ]; then
          export PGOPTIONS="-c search_path=${DB_SCHEMA}"
          "${PSQL[@]}" -c "CREATE SCHEMA IF NOT EXISTS ${DB_SCHEMA};" >/dev/null 2>&1
          ${JSON} "this.services.CoAuthoring.sql.pgPoolExtraOptions ||= {}; this.services.CoAuthoring.sql.pgPoolExtraOptions.options = '${PGOPTIONS}'"
        fi

        "${PSQL[@]}" -d "$DB_NAME" -f "$schema_top/server/schema/postgresql/removetbl.sql" >/dev/null 2>&1
        "${PSQL[@]}" -d "$DB_NAME" -f "$schema_top/server/schema/postgresql/createdb.sql" >/dev/null 2>&1
        echo "OK"
        ;;

      mysql)
        check_schema_files mysql
        echo -n "Trying to database MySQL connection... "
        command -v mysql >/dev/null 2>&1 || { echo "MySQL client not found"; exit 1; }
        # The server comes from local.json: the client sends it no local files,
        # and no password from root's ~/.my.cnf or ~/.mylogin.cnf; the
        # settings in /etc stay.
        MYSQL=(env HOME=/nonexistent mysql --local-infile=0 -h"$DB_HOST" ${DB_PORT:+-P"$DB_PORT"} -u"$DB_USER")
        if [ -n "$DB_PWD" ]; then
          MYSQL+=(-p"$DB_PWD")
        fi
        "${MYSQL[@]}" -e ";" >/dev/null 2>&1 || { echo "FAILURE"; exit 1; }
        echo "OK"

        echo -n "Updating MYSQL database... "
        "${MYSQL[@]}" --database="$DB_NAME" < "$schema_top/server/schema/mysql/removetbl.sql"
        "${MYSQL[@]}" --database="$DB_NAME" < "$schema_top/server/schema/mysql/createdb.sql"
        echo "OK"
        ;;

      *)
        echo "Incorrect DB_TYPE value! Possible value of DB_TYPE is 'postgres' or 'mysql'."
        exit 1
    esac
  else
    echo ""
    echo "Update of %{_package_name} ended with a problem"
    echo "You should reconfigure the package using script \"/usr/bin/documentserver-configure.sh\""
    echo ""
  fi
  chown ds:ds "${LOCAL_CONFIG}"
fi

# generate allfonts.js, thumbnail and cache_tag
rpm_version=$(rpm -q --qf '%%{version}' rpm | awk -F. '{ printf("%%d%%03d%%03d%%03d", $1,$2,$3,$4); }';)
if [[ "$rpm_version" -lt "4013001000" ]]; then
  documentserver-generate-allfonts.sh true
  documentserver-flush-cache.sh -r false
fi

if [ "%{DS_PLUGIN_INSTALLATION}" = "true" ]; then
  if [ "$IS_UPGRADE" = "true" ]; then
    # Get a list of old versions of plugins to ignore
    IGNORED_PLUGINS_LIST=$(rpm -ql $(rpm -q --last %{_package_name} | awk 'NR==2{print $1}') | grep /sdkjs-plugins/*.*/config.json | sed 's|.*/\(.*\)/config.json|\1|' | paste -sd ",")
  fi

  # install/update plugins
  echo -n Installing plugins, please wait...
  documentserver-pluginsmanager.sh -r false --ignore=\"${IGNORED_PLUGINS_LIST[@]}\" --update=\"${DIR}/sdkjs-plugins/plugin-list-default.json\" >/dev/null
  echo Done
fi

#Deleting the cache left before updating the document server (Bug #60628)
# The cache belongs to ds, so ds empties it, in a session of its own,
# with its input from /dev/null, its output passed on through a pipe and
# none of the package script's other open files. What ds cannot delete
# stays and does not stop the installation.
CACHE_PATH="/var/lib/%{_ds_prefix}/App_Data/cache/files/data"
if [ -d "${CACHE_PATH}" ]; then
  if command -v runuser > /dev/null 2>&1; then
    AS_DS="runuser -u ds --"
  else
    AS_DS="setpriv --reuid ds --regid ds --init-groups --"
  fi
  setsid -w $AS_DS sh -c 'rm -rf -- "$1"/*' sh "${CACHE_PATH}" \
    < /dev/null 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- 2>&1 | cat
fi

# check whethere enabled
shopt -s nocasematch
PORTS=()
case $(%{getenforce}) in
  enforcing|permissive)
    PORTS+=('8000')
    PORTS+=('3000')
    %{setsebool} -P httpd_can_network_connect on
  ;;
  disabled)
    :
  ;;
esac

# add selinux extentions
for PORT in ${PORTS[@]}; do
  %{semanage} port -a -t http_port_t -p tcp $PORT >/dev/null 2>&1 || \
    %{semanage} port -m -t http_port_t -p tcp $PORT >/dev/null 2>&1 || \
    true
done

#restart dependent services
systemctl daemon-reload
for SVC in %{package_services}; do
  if [ -e /usr/lib/systemd/system/$SVC.service ]; then
    systemctl enable $SVC
    if [ "$IS_UPGRADE" = "true" ]; then
      systemctl restart $SVC
    fi
  fi
done

for SVC in ds-metrics ds-example %{?adminpanel:ds-adminpanel}; do
  if [ -e /usr/lib/systemd/system/$SVC.service ]; then
    systemctl is-active --quiet "$SVC" && systemctl restart "$SVC"
  fi
done

if systemctl is-active --quiet nginx; then
  systemctl reload nginx >/dev/null 2>&1
fi

echo "$JWT_MESSAGE"

%transfiletriggerin -- /usr/share/fonts /usr/share/ghostscript/fonts /usr/share/texmf/fonts
%{_bindir}/documentserver-generate-allfonts.sh true
%{_bindir}/documentserver-flush-cache.sh

%transfiletriggerun -- /usr/share/fonts /usr/share/ghostscript/fonts /usr/share/texmf/fonts
%{_bindir}/documentserver-generate-allfonts.sh true
%{_bindir}/documentserver-flush-cache.sh

%preun
case "$1" in
  0)
    # Uninstall
    # disconnect all users and stop running services
    documentserver-prepare4shutdown.sh
    for SVC in %{package_services} ds-metrics ds-example %{?adminpanel:ds-adminpanel}; do
      if [ -e /usr/lib/systemd/system/$SVC.service ]; then
        systemctl stop $SVC
      fi
    done
  ;;
  1)
    # Upgrade
    :
  ;;
esac

%postun
DIR="%{_localstatedir}/www/%{_ds_prefix}"

# remove v8 cache
# sdkjs is a folder of ds: find deletes the generated files in place and
# does not follow links (-P), also not into folders.
if [ -d "$DIR/sdkjs" ]; then
  find -P "$DIR/sdkjs" -mindepth 2 -maxdepth 2 ! -type d -name sdk-all.cache -delete || true
fi

case "$1" in
  0)
    # Uninstall
    if [ -d "$DIR/sdkjs" ]; then
      find -P "$DIR/sdkjs" -mindepth 2 -maxdepth 3 ! -type d \( \
        -path "$DIR/sdkjs/common/AllFonts.js" -o \
        -path "$DIR/sdkjs/common/Images/fonts_thumbnail*" \) -delete || true
    fi
    rm -f $DIR/server/FileConverter/bin/font_selection.bin
    rm -f $DIR/server/FileConverter/bin/AllFonts.js
    rm -f $DIR/fonts/*
    # Without a trailing slash, so that a link is removed itself and not what
    # is in the folder it leads to.
    [ -d "$DIR/sdkjs-plugins" ] && rm -rf -- "$DIR/sdkjs-plugins"
  ;;
  1)
    # Upgrade
    :
  ;;
esac

if systemctl is-active --quiet nginx; then
  systemctl reload nginx >/dev/null 2>&1
fi

%changelog
