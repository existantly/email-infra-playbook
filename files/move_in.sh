#!/bin/bash
# Puts a copied domain on a mail server, switched off, and checks every mailbox.
# move_in.sh <domain> <package.tgz> <main relay ip>
set -euo pipefail
domain=$1 pack=$2 relay=$3
name() { docker ps --format '{{.Names}}' | grep "$1-mailcow" | head -1; }
db=$(name mysql) dove=$(name dovecot)
sql() { docker exec -i "$db" sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -N -u"$MYSQL_USER" "$MYSQL_DATABASE"'; }
work=$(mktemp -d); trap 'rm -rf "$work"; docker exec -u root "$dove" rm -rf /tmp/move-in' EXIT
tar -C "$work" -xzf "$pack"

echo "select table_name, group_concat(column_name order by ordinal_position) from information_schema.columns where table_schema=database() and table_name in ('domain','mailbox','user_acl','quota2','_sogo_static_view','alias') group by 1" | sql | cmp -s - "$work/shape" || { echo "STOP the two servers keep their data differently"; exit 1; }
route=$(echo "select id from relayhosts where hostname='[$relay]:25' and active=1 limit 1" | sql)
[ -n "$route" ] || { echo "STOP no route to the main relay"; exit 1; }
on=$(echo "select count(*) from domain where domain='$domain' and active=1" | sql)
[ "$on" = 0 ] || { echo "STOP $domain is already live here"; exit 1; }

# All or nothing. Switched off, so this server does not take its email yet.
{ echo "start transaction;"; cat "$work/rows.sql"
  echo "update domain set active=0, relayhost='$route' where domain='$domain';"
  echo "insert into alias (address, goto, domain, active) select username, username, domain, 1 from mailbox m where domain='$domain' and not exists (select 1 from alias a where a.address=m.username);"
  echo "commit;"; } | sql

docker exec -u root "$dove" rm -rf /tmp/move-in
docker cp -q "$work/mail" "$dove:/tmp/move-in"
docker exec -u root "$dove" sh -c 'chown -R vmail:vmail /tmp/move-in && chmod 700 /tmp/move-in'
state='messages uidvalidity uidnext vsize unseen'
same=0 differ=0
while read -r u; do
  docker exec "$dove" doveadm backup -R -u "$u" "maildir:/tmp/move-in/$u" < /dev/null
  a=$(docker exec "$dove" doveadm -o "mail_location=maildir:/tmp/move-in/$u" mailbox status -u "$u" "$state" '*' < /dev/null | sort)
  b=$(docker exec "$dove" doveadm mailbox status -u "$u" "$state" '*' < /dev/null | sort)
  if [ -n "$a" ] && [ "$a" = "$b" ]; then same=$((same + 1)); else differ=$((differ + 1)); fi
done < "$work/users"
(umask 077; cp "$work/now" "/var/tmp/move-$domain.seen")
boxes=$(echo "select count(*) from mailbox where domain='$domain'" | sql)
echo "IN boxes $boxes, same mail $same, different $differ, addresses $(echo "select count(*) from alias where domain='$domain'" | sql)"
[ "$differ" = 0 ] && [ "$boxes" = "$(wc -l < "$work/users")" ]
