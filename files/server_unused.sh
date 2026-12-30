#!/bin/bash
# Is this mail server really empty? Reads only. server_unused.sh <ip>
ip=$1; bad=(); c() { docker ps --format '{{.Names}}' | grep "$1-mailcow" | head -1; }
sql() { docker exec -i "$(c mysql)" sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -N -u"$MYSQL_USER" "$MYSQL_DATABASE"' 2>/dev/null; }
n=$(echo 'select count(*) from domain' | sql); [ "$n" = 0 ] || bad+=("domains on it: ${n:-unknown}")
n=$(echo 'select count(*) from mailbox' | sql); [ "$n" = 0 ] || bad+=("mailboxes on it: ${n:-unknown}")
l=$(docker logs --since 72h "$(c dovecot)" 2>&1) || bad+=("no login log"); n=$(grep -c 'Login: user=<[^>]*@' <<< "$l"); [ "$n" = 0 ] || bad+=("sign-ins in 3 days: $n")
n=$(docker exec "$(c postfix)" postqueue -j < /dev/null 2>/dev/null | wc -l); [ "$n" = 0 ] || bad+=("emails waiting: $n")
IFS=,; a=${bad[*]:-ok}; echo "UNUSED $a"; printf '{"%s":"%s"}' "$ip" "$a" | base64 -w0 | sed 's/.*/RESULT & END/'; echo
