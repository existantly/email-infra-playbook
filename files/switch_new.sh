#!/bin/bash
# On the new server. switch_new.sh on|off <domain> <old server ip>
set -euo pipefail
name() { docker ps --format '{{.Names}}' | grep "$1-mailcow" | head -1; }
db=$(name mysql) redis=$(name redis) pass=$(grep '^REDISPASS=' /opt/mailcow-dockerized/mailcow.conf | cut -d= -f2-)
sql() { docker exec -i "$db" sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -N -u"$MYSQL_USER" "$MYSQL_DATABASE"'; }
r() { docker exec -e REDISCLI_AUTH="$pass" "$redis" redis-cli "$@" > /dev/null; }
if [ "$1" = on ]; then
  r hset F2B_WHITELIST "$3" 1; r hset WHITELISTED_FWD_HOST "$3" "moved domains"; r hset DOMAIN_MAP "$2" 1
  echo "update domain set active=1 where domain='$2'" | sql
else
  echo "update domain set active=0 where domain='$2'" | sql; r hdel DOMAIN_MAP "$2"
fi
echo "NEW SERVER $2 active $(echo "select active from domain where domain='$2'" | sql)"
[ "$1" != on ] || [ "$(echo "select active from domain where domain='$2'" | sql)" = 1 ] || { echo "STOP not switched on"; exit 1; }
