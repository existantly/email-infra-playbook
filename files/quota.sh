#!/bin/bash
# How full each mailbox of a domain is: what the server believes, then after counting again.
# quota.sh <domain> look|recount
set -euo pipefail
name() { docker ps --format '{{.Names}}' | grep "$1-mailcow" | head -1; }
export dove=$(name dovecot); db=$(name mysql)
sql() { docker exec -i "$db" sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -N -u"$MYSQL_USER" "$MYSQL_DATABASE"'; }
show() { echo "select concat('$1 boxes ', count(*), ', full ', sum(q.bytes >= m.quota*0.99), ', over 80 percent ', sum(q.bytes >= m.quota*0.8), ', average MB ', round(avg(q.bytes)/1048576,1), ', biggest MB ', round(max(q.bytes)/1048576,1), ', limit MB ', round(max(m.quota)/1048576)) from mailbox m join quota2 q on q.username=m.username where m.domain='$domain'" | sql; }
domain=$1
show "QUOTA before:"
[ "$2" = recount ] || exit 0
echo "select username from mailbox where domain='$domain'" | sql > /tmp/q.$$; xargs -a /tmp/q.$$ -P 4 -I{} docker exec "$dove" doveadm quota recalc -u {}; rm -f /tmp/q.$$
show "QUOTA after:"
