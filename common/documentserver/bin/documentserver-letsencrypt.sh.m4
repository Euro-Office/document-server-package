#!/bin/bash
dnl SPDX-FileCopyrightText: Euro-Office contributors
dnl Modified by Euro-Office contributors, see MODIFICATIONS.txt
set -euo pipefail
umask 022

LETSENCRYPT_ROOT_DIR="/etc/letsencrypt/live"
ROOT_DIR="M4_DS_ROOT/letsencrypt"
NGINX_CONF_DIR="/etc/M4_DS_PREFIX/nginx"

# Whether the folder $1 and every folder above it belong to root and only root
# can write them. $2 is -L to follow links; without it links are not followed.
# When not, $path is the folder that failed.
root_only() {
    path=$1
    while :; do
        case "$(stat ${2:+"$2"} -c '%u %A' -- "$path" 2> /dev/null)" in
            0\ d????-??-? | 0\ d????????t ) ;;
            * ) return 1 ;;
        esac
        [ "$path" != / ] || return 0
        path=$(dirname -- "$path")
    done
}

if [ "$#" -ge "2" ]; then
    LETS_ENCRYPT_MAIL="$1"
    LETS_ENCRYPT_DOMAIN="$2"

    if ! [[ "$LETS_ENCRYPT_DOMAIN" =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$ ]]; then
        echo "Bad DOMAIN: $LETS_ENCRYPT_DOMAIN" >&2
        exit 2
    fi

    if ! [[ "$LETS_ENCRYPT_MAIL" =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,63}(,[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,63})*$ ]]; then
        echo "Bad EMAIL list: $LETS_ENCRYPT_MAIL" >&2
        exit 2
    fi

    SSL_CERT="${LETSENCRYPT_ROOT_DIR}/${LETS_ENCRYPT_DOMAIN}/fullchain.pem"
    SSL_KEY="${LETSENCRYPT_ROOT_DIR}/${LETS_ENCRYPT_DOMAIN}/privkey.pem"

    DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"

    # certbot runs as root, writes into the webroot and gives the folders it
    # makes there to the owner of the webroot. So the webroot and every
    # folder above it must belong to root and be writable by root only, by
    # the path as written and by the real path, the webroot is not a link,
    # and certbot gets the webroot by its real path. Folders that only a link
    # in between passes through are not on either path and are not checked.
    WEBROOT="$(readlink -m -- "$ROOT_DIR")"
    if ! root_only "$(dirname -- "$ROOT_DIR")" -L || ! root_only "$(dirname -- "$WEBROOT")"; then
        echo "Not changed: $path must belong to root and be writable by root only" >&2
        exit 6
    fi
    if [ -L "$ROOT_DIR" ]; then
        echo "Not changed: $ROOT_DIR must be a folder, not a link" >&2
        exit 6
    fi
    [ -d "$WEBROOT" ] || mkdir -m 0755 -- "$WEBROOT"
    # The folders above may be sticky, the webroot may not be writable by
    # others at all.
    case "$(stat -c '%u %A' -- "$WEBROOT" 2> /dev/null)" in
        0\ d????-??-? ) ;;
        * )
            echo "Not changed: $WEBROOT must belong to root and be writable by root only" >&2
            exit 6
            ;;
    esac
    # What certbot left in .well-known is made again on the next run. If
    # anything there is a link or not root's own, it goes.
    WELL_KNOWN="$WEBROOT/.well-known"
    if [ -e "$WELL_KNOWN" ] || [ -L "$WELL_KNOWN" ]; then
        if [ -n "$(find -P "$WELL_KNOWN" \( -type l -o ! -user 0 -o -perm /022 \) -print -quit)" ]; then
            rm -rf -- "$WELL_KNOWN"
        fi
    fi

    command -v certbot >/dev/null 2>&1 || { echo "certbot not found" >&2; exit 5; }
    printf 'certbot certonly --expand --webroot -w %q --noninteractive --agree-tos --email %q -d %q\n' "$WEBROOT" "$LETS_ENCRYPT_MAIL" "$LETS_ENCRYPT_DOMAIN" > /var/log/le-start.log
    certbot certonly --expand --webroot -w "$WEBROOT" --noninteractive --agree-tos --email "$LETS_ENCRYPT_MAIL" -d "$LETS_ENCRYPT_DOMAIN" 2>&1 | tee /var/log/le-new.log

    if [ -f "$SSL_CERT" ] && [ -f "$SSL_KEY" ]; then
        if [ -f "${NGINX_CONF_DIR}/ds-ssl.conf.tmpl" ]; then
            SECURE_LINK_SECRET="$(grep -oP '(?<=secure_link_secret ).*(?=;)' "${NGINX_CONF_DIR}/ds.conf" | head -n 1 || true)"
            [ -z "$SECURE_LINK_SECRET" ] && { echo "secure_link_secret not found in ${NGINX_CONF_DIR}/ds.conf" >&2; exit 3; }

            SECURE_LINK_SECRET_ESC="$(printf '%s' "$SECURE_LINK_SECRET" | tr -d '\r\n' | sed 's/^"\(.*\)"$/\1/; s/[\\&|]/\\&/g')"
            SSL_CERT_ESC="$(printf '%s' "$SSL_CERT" | sed 's/[\\&|]/\\&/g')"
            SSL_KEY_ESC="$(printf '%s' "$SSL_KEY" | sed 's/[\\&|]/\\&/g')"  

            cp -f -- "${NGINX_CONF_DIR}/ds-ssl.conf.tmpl" "${NGINX_CONF_DIR}/ds.conf"
            sed -e "s|^[[:space:]]*set[[:space:]]\+\$secure_link_secret[[:space:]]\+.*;|set \$secure_link_secret \"${SECURE_LINK_SECRET_ESC}\";|" \
                -e "s|{{SSL_CERTIFICATE_PATH}}|${SSL_CERT_ESC}|g" \
                -e "s|{{SSL_KEY_PATH}}|${SSL_KEY_ESC}|g" -i "${NGINX_CONF_DIR}/ds.conf" 
        fi
    fi

    command -v nginx >/dev/null 2>&1 && nginx -t
    if pgrep -x systemd >/dev/null 2>&1 && command -v systemctl >/dev/null 2>&1; then
        NGINX_RELOAD_CMD=(systemctl reload nginx)
    elif command -v service >/dev/null 2>&1; then
        NGINX_RELOAD_CMD=(service nginx reload)
    elif command -v nginx >/dev/null 2>&1; then
        NGINX_RELOAD_CMD=(nginx -s reload)
    fi
    [ -n "${NGINX_RELOAD_CMD:-}" ] && "${NGINX_RELOAD_CMD[@]}" || { echo "Failed to determine nginx reload command" >&2; exit 4; }

    cat > "${DIR}/letsencrypt_cron.sh" <<END
#!/usr/bin/env bash
certbot renew --deploy-hook "${NGINX_RELOAD_CMD[*]}" >> /var/log/le-renew.log 2>&1
END

    chmod 0755 -- "${DIR}/letsencrypt_cron.sh"
    cat > /etc/cron.d/letsencrypt <<END
@weekly root ${DIR}/letsencrypt_cron.sh
END

    chmod 0644 -- "/etc/cron.d/letsencrypt"
else
    echo "This script provided to automatically get Let's Encrypt SSL Certificates for Document Server"
    echo "usage:"
    echo "  documentserver-letsencrypt.sh EMAIL DOMAIN"
    echo "      EMAIL       Email used for registration and recovery contact. Use"
    echo "                  comma to register multiple emails, ex:"
    echo "                  u1@example.com,u2@example.com."
    echo "      DOMAIN      Domain name to apply"
fi
