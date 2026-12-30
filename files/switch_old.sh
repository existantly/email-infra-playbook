#!/bin/bash
# On the old server. switch_old.sh on|off <domain> <new server ip> <new server name>
set -euo pipefail
exec 9> /var/lock/moved-domains; flock 9 # one at a time, they share one list
name() { docker ps --format '{{.Names}}' | grep "$1-mailcow" | head -1; }
db=$(name mysql) dove=$(name dovecot) list=/opt/mailcow-dockerized/data/conf/dovecot/moved/imap
sql() { docker exec -i "$db" sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -N -u"$MYSQL_USER" "$MYSQL_DATABASE"'; }
echo "delete from transports where destination='$2'" | sql
grep -v "^$2:" "$list" > "$list.new" || true
if [ "$1" = on ]; then
  echo "insert into transports (destination, nexthop, active) values ('$2', '[$4]:25', 1)" | sql
  echo "$2:::::::nopassword=y proxy=y host=$3 port=993 ssl=any-cert" >> "$list.new"
fi
chmod 644 "$list.new"; mv "$list.new" "$list"
docker exec "$dove" doveadm auth cache flush > /dev/null
echo "OLD SERVER passes along: logins $(grep -c "^$2:" "$list" || true), incoming mail $(echo "select count(*) from transports where destination='$2' and active=1" | sql)"
