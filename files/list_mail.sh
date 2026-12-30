#!/bin/bash
# Read only. One line per email of a domain: mailbox owner, folder, id. list_mail.sh <domain, or several with commas> <file> <owner>
set -euo pipefail
name() { docker ps --format '{{.Names}}' | grep "$1-mailcow" | head -1; }
export dove=$(name dovecot); db=$(name mysql); export lists=$(mktemp -d); trap 'rm -rf "$lists"' EXIT
one() { docker exec "$dove" doveadm -f tab fetch -u "$1" 'mailbox guid' all < /dev/null | tail -n +2 | sed "s/^/$1\t/" > "$lists/$1"; }
export -f one
echo "select username from mailbox where domain in ('${1//,/\',\'}') order by 1" | docker exec -i "$db" sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -N -u"$MYSQL_USER" "$MYSQL_DATABASE"' | xargs -P 4 -I{} bash -c 'one {}'
(umask 077; find "$lists" -type f -exec cat {} + | LC_ALL=C sort > "$2"); chown "$3" "$2"
