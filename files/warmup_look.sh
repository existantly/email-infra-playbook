#!/bin/bash
# What is in the warmup folder of 5 busy mailboxes: folders on the server, and words the warmup emails share. Reads only.
name() { docker ps --format '{{.Names}}' | grep "$1-mailcow" | head -1; }
d=$(name dovecot); db=$(name mysql)
sql() { docker exec -i "$db" sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -N -u"$MYSQL_USER" "$MYSQL_DATABASE"'; }
v=$(docker volume inspect -f '{{.Mountpoint}}' $(docker volume ls -q | grep vmail-vol | grep -v index | head -1))
echo "LOOK folders: $(find "$v" -maxdepth 5 -type d -name '.*' -not -path '*/_*' -printf '%f\n' 2>/dev/null | sort | uniq -c | sort -rn | head -12 | awk '{printf "%s x%s, ",$2,$1}')"
u=$(echo "select q.username from quota2 q join mailbox m on m.username=q.username where m.quota>0 order by q.username='joel.gerhard@getoutboundsystems.com' desc, q.bytes/m.quota desc limit 5" | sql)
for x in $u; do
  n=$(docker exec "$d" doveadm search -u "$x" mailbox PVFolder all </dev/null 2>/dev/null | wc -l)
  o=$(docker exec "$d" doveadm search -u "$x" mailbox PVFolder savedbefore 60d </dev/null 2>/dev/null | wc -l)
  r=$(docker exec "$d" doveadm search -u "$x" mailbox PVFolder before 60d </dev/null 2>/dev/null | wc -l)
  echo "LOOK ${x%@*} warmup folder $n, saved over 60 days ago $o, received over 60 days ago $r"
  docker exec "$d" doveadm -f tab fetch -u "$x" 'hdr.subject' mailbox PVFolder before 60d </dev/null 2>/dev/null | tail -n +2 | shuf -n 6 --random-source=/etc/hostname 2>/dev/null | cut -c1-110 | sed 's/^/LOOK subject /'
done
