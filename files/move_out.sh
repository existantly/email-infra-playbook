#!/bin/bash
# Copies one domain out of a mail server. Changes nothing on it.
# The first run copies everything, the next ones only what changed since.
# move_out.sh <domain> <package.tgz> <owner> [late]
set -euo pipefail
domain=$1 pack=$2 owner=$3
name() { docker ps --format '{{.Names}}' | grep "$1-mailcow" | head -1; }
export dove=$(name dovecot); db=$(name mysql)
sql() { docker exec -i "$db" sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -N -u"$MYSQL_USER" "$MYSQL_DATABASE"'; }
vmail=$(docker inspect "$dove" --format '{{range .Mounts}}{{if eq .Destination "/var/vmail"}}{{.Source}}{{end}}{{end}}')
export copy=/var/vmail/_move/$domain; here=$vmail/_move/$domain
keep=/var/tmp/move-$domain; install -d -m 700 "$keep"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

# Only plain mailboxes: anything else needs a person to look first
odd=$(echo "select count(*) from alias where domain='$domain' and address<>goto" | sql)
[ "$odd" = 0 ] || { echo "STOP $odd forwarding addresses"; exit 1; }

dump() { docker exec "$db" sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" "$(command -v mariadb-dump || command -v mysqldump)" -u"$MYSQL_USER" "$MYSQL_DATABASE" -t --complete-insert --insert-ignore --skip-extended-insert --compact --single-transaction --no-tablespaces --where="$1" '"$2" sh "$1"; }
{ dump "domain='$domain'" domain
  dump "domain='$domain'" mailbox
  dump "username like '%@$domain'" user_acl
  dump "username like '%@$domain'" quota2
  dump "domain='$domain'" _sogo_static_view; } > "$work/rows.sql"
echo "select table_name, group_concat(column_name order by ordinal_position) from information_schema.columns where table_schema=database() and table_name in ('domain','mailbox','user_acl','quota2','_sogo_static_view','alias') group by 1" | sql > "$work/shape"
echo "select username from mailbox where domain='$domain' order by 1" | sql > "$work/users"

docker exec -u root "$dove" install -d -o vmail -g vmail -m 700 /var/vmail/_move "$copy"
one() { # without this server's own encryption, and not counted toward the mailbox limit
  docker exec "$dove" doveadm -o plugin/quota= -o plugin/mail_crypt_save_version=0 -o mail_fsync=never backup -u "$1" "maildir:$copy/$1" < /dev/null || exit 255
  docker exec "$dove" doveadm -o "mail_location=maildir:$copy/$1" -f tab fetch -u "$1" 'mailbox guid' all < /dev/null | tail -n +2 | sed "s/^/$1\t/" > "$lists/$1"
}
export -f one
export lists=$work/lists; mkdir -m 700 "$lists"
xargs -P 4 -I{} bash -c 'one {}' < "$work/users"
(umask 077; find "$lists" -type f -exec cat {} + | sort > "$work/now")
if [ "${4:-}" = late ]; then comm -13 "$keep/seen" "$work/now" > "$work/late"; else cp "$work/now" "$keep/seen"; : > "$work/late"; fi
if grep -rqaP '^CRYPTED\x03\x07' "$here" --include='*' -m1; then echo "STOP some emails are still encrypted"; exit 1; fi
(umask 077; tar -C "$here" --listed-incremental="$keep/snar" -cf "$work/mail.tar" .; tar -C "$work" -czf "$pack" rows.sql shape users mail.tar late now)
chown "$owner" "$pack"
echo "OUT boxes $(wc -l < "$work/users"), emails $(wc -l < "$work/now"), new since the last copy $(wc -l < "$work/late"), size $(du -h "$pack" | cut -f1)"
