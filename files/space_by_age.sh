#!/bin/bash
# The 8 fullest mailboxes of this server, summed: which folder, which month, how big. Reads only.
name() { docker ps --format '{{.Names}}' | grep "$1-mailcow" | head -1; }
d=$(name dovecot); db=$(name mysql)
sql() { docker exec -i "$db" sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -N -u"$MYSQL_USER" "$MYSQL_DATABASE"'; }
list() { docker exec "$d" doveadm -f tab fetch -u "$1" 'mailbox date.received size.physical' ALL 2>/dev/null < /dev/null | tail -n +2; }
echo "AGE auto delete rules set: $(docker exec "$d" doveconf 2>/dev/null | grep -c 'autoexpunge = [1-9]')"
echo "select q.username from quota2 q join mailbox m on m.username=q.username where m.quota>0 order by q.bytes/m.quota desc limit 8" | sql > /tmp/a.$$
while read -r u; do list "$u"; done < /tmp/a.$$ > /tmp/b.$$
awk -F'\t' '{f[$1]+=$3; fc[$1]++; m=substr($2,1,7); a[m]+=$3; ac[m]++; t+=$3; if($3>102400){b+=$3; bc++}}
 END{printf "AGE fullest 8 together: %d emails, %d MB, over 100 KB each: %d emails %d MB\n",NR,t/1048576,bc,b/1048576
 for(i in f) printf "AGE folder %s: %d emails, %d MB\n",i,fc[i],f[i]/1048576
 for(i in a) printf "AGE month %s: %d emails, %d MB\n",i,ac[i],a[i]/1048576}' /tmp/b.$$ | sort
j=joel.gerhard@getoutboundsystems.com
if grep -qx "$j" /tmp/a.$$; then
  list "$j" | awk -F'\t' '{k=$1" "substr($2,1,7); s[k]+=$3; c[k]++; if($3>102400){b+=$3;bc++}} END{for(i in s) printf "AGE joel %s: %d emails, %.1f MB\n",i,c[i],s[i]/1048576; printf "AGE joel over 100 KB each: %d emails %.1f MB\n",bc,b/1048576}' | sort
  docker exec "$d" doveadm -f tab fetch -u "$j" 'size.physical hdr.from' ALL < /dev/null 2>/dev/null | tail -n +2 | awk -F'\t' '{n=$2; sub(/.*@/,"",n); sub(/[> ].*/,"",n); s[n]+=$1; c[n]++} END{for(i in s) printf "AGE joel sender domain %s: %d emails, %.1f MB\n",i,c[i],s[i]/1048576}' | sort -t, -k2 -rn | awk '{print}' | sort -t' ' -k8 -rn | head -12
fi
rm -f /tmp/a.$$ /tmp/b.$$
