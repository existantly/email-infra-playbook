#!/bin/bash
# Copies one domain out of a mail server. Changes nothing on it.
# move_out.sh <domain> <package.tgz> <owner> [late]
set -euo pipefail
domain=$1 pack=$2 owner=$3
name() { docker ps --format '{{.Names}}' | grep "$1-mailcow" | head -1; }
db=$(name mysql) dove=$(name dovecot)
sql() { docker exec -i "$db" sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -N -u"$MYSQL_USER" "$MYSQL_DATABASE"'; }
work=$(mktemp -d); trap 'rm -rf "$work"; docker exec "$dove" rm -rf /tmp/move-out' EXIT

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

docker exec "$dove" sh -c 'rm -rf /tmp/move-out && install -d -o vmail -g vmail -m 700 /tmp/move-out'
while read -r u; do
  # Saved without this server's own encryption, so the next server can read it
  docker exec "$dove" doveadm -o plugin/mail_crypt_save_version=0 backup -u "$u" "maildir:/tmp/move-out/$u" < /dev/null
done < "$work/users"
# Remembers which emails were copied, so later only the new ones are added
seen=/var/tmp/move-$domain.seen
(umask 077; while read -r u; do docker exec "$dove" doveadm -o "mail_location=maildir:/tmp/move-out/$u" -f tab fetch -u "$u" 'mailbox guid' all < /dev/null | tail -n +2 | sed "s/^/$u\t/"; done < "$work/users" | sort > "$work/now")
if [ "${4:-}" = late ]; then comm -13 "$seen" "$work/now" > "$work/late"; else cp "$work/now" "$seen"; : > "$work/late"; fi
locked=$(docker exec "$dove" sh -c "grep -rlaP '^CRYPTED\x03\x07' /tmp/move-out | wc -l")
[ "$locked" = 0 ] || { echo "STOP $locked emails are still encrypted"; exit 1; }
docker cp -q "$dove:/tmp/move-out" "$work/mail"
(umask 077; tar -C "$work" -czf "$pack" rows.sql shape users mail late now)
chown "$owner" "$pack"
echo "OUT boxes $(wc -l < "$work/users"), emails $(find "$work/mail" -type f \( -path '*/cur/*' -o -path '*/new/*' \) | wc -l), new since the last copy $(wc -l < "$work/late"), size $(du -h "$pack" | cut -f1)"
