#!/bin/bash
# Puts a copied domain on a mail server, switched off, and checks every mailbox.
# move_in.sh <domain> <package.tgz> <main relay ip>
set -euo pipefail
domain=$1 pack=$2 relay=$3
name() { docker ps --format '{{.Names}}' | grep "$1-mailcow" | head -1; }
export dove=$(name dovecot); db=$(name mysql)
sql() { docker exec -i "$db" sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -N -u"$MYSQL_USER" "$MYSQL_DATABASE"'; }
vmail=$(docker inspect "$dove" --format '{{range .Mounts}}{{if eq .Destination "/var/vmail"}}{{.Source}}{{end}}{{end}}')
export copy=/var/vmail/_move/$domain; here=$vmail/_move/$domain
keep=/var/tmp/move-$domain; install -d -m 700 "$keep"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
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

docker exec -u root "$dove" install -d -o vmail -g vmail -m 700 /var/vmail/_move "$copy"
tar -C "$here" --listed-incremental=/dev/null -xf "$work/mail.tar"
docker exec -u root "$dove" chown -R vmail:vmail "$copy"
export state='messages uidvalidity uidnext vsize unseen'
one() { # a sync can ask to be run again, so up to three tries before it counts as different
  for try in 1 2 3; do
    docker exec "$dove" doveadm -o mail_fsync=never backup -R -u "$1" "maildir:$copy/$1" < /dev/null 2>/dev/null
    a=$(docker exec "$dove" doveadm -o "mail_location=maildir:$copy/$1" mailbox status -u "$1" "$state" '*' < /dev/null | sort)
    b=$(docker exec "$dove" doveadm mailbox status -u "$1" "$state" '*' < /dev/null | sort)
    [ -n "$a" ] && [ "$a" = "$b" ] && break; sleep 2
  done
  docker exec "$dove" doveadm quota recalc -u "$1" < /dev/null
  if [ -n "$a" ] && [ "$a" = "$b" ]; then echo "same $try"; else echo "differ $(comm -3 <(echo "$a") <(echo "$b") | tr -s '\t ' ' ' | sed 's/[A-Za-z0-9._+-]*@[^ ]*//g' | head -2 | tr '\n' '~')"; fi
}
export -f one
xargs -P 4 -I{} bash -c 'one {}' < "$work/users" > "$work/result"
same=$(grep -c same "$work/result" || true) differ=$(grep -c differ "$work/result" || true)
(umask 077; cp "$work/now" "$keep/seen")
boxes=$(echo "select count(*) from mailbox where domain='$domain'" | sql)
grep differ "$work/result" | head -3 | sed 's/^/DIFFERENT /' || true
echo "IN tries needed: $(grep -o 'same [23]' "$work/result" | wc -l) boxes more than one"
echo "IN boxes $boxes, same mail $same, different $differ, addresses $(echo "select count(*) from alias where domain='$domain'" | sql)"
[ "$same" = "$(wc -l < "$work/users")" ] && [ "$boxes" = "$same" ]
