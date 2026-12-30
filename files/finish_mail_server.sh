#!/bin/bash
# Last part of setting up a NEW mail server: same password rule, key for the app and admin password as the others.
# finish_mail_server.sh <ip> <file with the app's public key>. The key only leaves the server encrypted for the app.
set -euo pipefail
cd /opt/mailcow-dockerized
c() { docker ps --format '{{.Names}}' | grep "$1-mailcow" | head -1; }
sql() { docker exec -i "$(c mysql)" sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -N -u"$MYSQL_USER" "$MYSQL_DATABASE"'; }
for i in $(seq 60); do [ "$(echo 'select count(*) from admin' | sql 2>/dev/null)" ] && break; sleep 5; done
[ "$(echo 'select count(*) from domain' | sql)" = 0 ] || { echo "NEW refused, this server already holds domains"; exit 1; }
rnd() { openssl rand -hex "$1"; }
pass=$(rnd 24); hash=$(docker exec "$(c dovecot)" doveadm pw -s SSHA256 -p "$pass" | tr -d '\r')
echo "update admin set password='$hash' where username='admin'" | sql; unset pass
docker exec -e REDISCLI_AUTH="$(grep '^REDISPASS=' mailcow.conf | cut -d= -f2-)" "$(c redis)" redis-cli hmset PASSWD_POLICY length 6 chars 0 special_chars 0 lowerupper 0 numbers 0 > /dev/null
key=$(echo "select api_key from api where access='rw' and active=1 limit 1" | sql)
if [ -z "$key" ]; then key=$(rnd 5 | sed 's/$/-/')$(rnd 5)-$(rnd 5)-$(rnd 5); key=$(tr a-f A-F <<< "$key")
  echo "delete from api where access='rw'; insert into api (api_key, active, allow_from, skip_ip_check, access) values ('$key', 1, '', 1, 'rw')" | sql; fi
echo "NEW ready for the app"
printf '%s' "$key" | openssl pkeyutl -encrypt -pubin -inkey "$2" -pkeyopt rsa_padding_mode:oaep -pkeyopt rsa_oaep_md:sha256 | base64 -w0 | sed "s/.*/{\"$1\":\"&\"}/" | base64 -w0 | sed 's/.*/RESULT & END/'; echo
