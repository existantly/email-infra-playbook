#!/bin/bash
# Deletes warmup emails older than N days for good, only from the warmup folder (PVFolder). Inbox and every other folder are never touched.
# Only domains in our_domains.txt (the ones in our PlusVibe). Customers' own domains are left alone.
# clean_warmup.sh <days, 60 or more> <one mailbox, one domain, or all> [look]
set -uo pipefail
days=$1; who=$2; look=${3:-}
[[ "$days" =~ ^[0-9]+$ ]] && [ "$days" -ge 60 ] || { echo "CLEAN refused, days must be 60 or more"; exit 1; }
d=$(docker ps --format '{{.Names}}' | grep dovecot-mailcow | head -1); db=$(docker ps --format '{{.Names}}' | grep mysql-mailcow | head -1)
[ -n "$d" ] || { echo "CLEAN no mail server here"; exit 0; }
exec 9> /var/lock/clean-warmup; flock -n 9 || { echo "CLEAN already running"; exit 1; }
sql() { docker exec -i "$db" sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -N -u"$MYSQL_USER" "$MYSQL_DATABASE"'; }
ours=/usr/local/etc/our_domains.txt; [ "$(wc -l < "$ours")" -gt 0 ] || { echo "CLEAN refused, no list of our domains"; exit 1; }
grep -vqE '^[a-z0-9.-]+$' "$ours" && { echo "CLEAN refused, odd line in the list"; exit 1; }
cond="m.domain in ('$(paste -sd, "$ours" | sed "s/,/','/g")')"
if [ "$who" != all ]; then
  [[ "$who" =~ ^([A-Za-z0-9._+-]+@)?[A-Za-z0-9.-]+$ ]] || exit 1
  cond="$cond and '$who' in (m.username, m.domain)"
fi
space() { echo "select concat('CLEAN $1: mailboxes ', count(*), ', MB used ', round(sum(q.bytes)/1048576), ', over 75 percent ', sum(m.quota>0 and q.bytes>=m.quota*0.75), ', biggest MB ', round(max(q.bytes)/1048576,1)) from mailbox m join quota2 q on q.username=m.username where $cond" | sql; }
space before
echo "select m.username from mailbox m where $cond" | sql | docker exec -i "$d" sh -c '
  xargs -P 3 -n 1 sh -c '"'"'
    u=$2; q="mailbox PVFolder before $0d"
    n=$(doveadm search -u "$u" $q 2>/dev/null | wc -l)
    [ "$n" -gt 0 ] || { echo "none 0"; exit 0; }
    [ "$1" = look ] && { echo "old $n"; exit 0; }
    if doveadm expunge -u "$u" $q 2>/dev/null; then echo "gone $n"; else echo "failed $u"; fi
  '"'"' '"$days"' '"${look:-go}"'' > /tmp/clean.$$
awk '$1=="gone"{b++;n+=$2} $1=="old"{o++;p+=$2} $1=="none"{z++} END{printf "CLEAN done: %d mailboxes cleaned, %d emails deleted, %d with nothing old", b,n,z; if(o) printf ", only looked: %d mailboxes, %d old emails",o,p; print ""}' /tmp/clean.$$
grep '^failed' /tmp/clean.$$ | head -10 | sed 's/^/CLEAN /'
bad=$(grep -c '^failed' /tmp/clean.$$); rm -f /tmp/clean.$$
space after
[ "$bad" = 0 ]
