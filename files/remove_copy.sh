#!/bin/bash
# remove_copy.sh <domain>
set -euo pipefail
domain=$1
name() { docker ps --format '{{.Names}}' | grep "$1-mailcow" | head -1; }
db=$(name mysql) dove=$(name dovecot)
sql() { docker exec -i "$db" sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -N -u"$MYSQL_USER" "$MYSQL_DATABASE"'; }
state=$(echo "select active from domain where domain='$domain'" | sql)
[ "$state" = 0 ] || { echo "STOP $domain is not a switched-off copy (active: ${state:-none})"; exit 1; }
sql <<Q
start transaction;
delete from alias where domain='$domain';
delete from user_acl where username like '%@$domain';
delete from quota2 where username like '%@$domain';
delete from _sogo_static_view where domain='$domain';
delete from mailbox where domain='$domain';
delete from domain where domain='$domain' and active=0;
commit;
Q
docker exec -u root "$dove" sh -c "rm -rf '/var/vmail/$domain' /var/vmail_index/*'@$domain'"
echo "LEFT rows $(echo "select (select count(*) from domain where domain='$domain')+(select count(*) from mailbox where domain='$domain')+(select count(*) from alias where domain='$domain')" | sql), files $(docker exec "$dove" sh -c "ls -d '/var/vmail/$domain' 2>/dev/null | wc -l")"
