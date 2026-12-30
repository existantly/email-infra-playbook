#!/bin/bash
# One mailbox per domain: do the emails in the warmup folder over 60 days old all carry that mailbox's own warmup words? Reads only.
d=$(docker ps --format '{{.Names}}' | grep dovecot-mailcow | head -1); T=0; B=0; N=0
while IFS=$'\t' read -r u w; do
  docker exec "$d" doveadm user "$u" </dev/null >/dev/null 2>&1 || continue
  a=$(docker exec "$d" doveadm search -u "$u" mailbox PVFolder before 60d </dev/null 2>/dev/null | wc -l)
  [ "$a" -gt 0 ] || continue
  b=$(docker exec "$d" doveadm search -u "$u" mailbox PVFolder before 60d not text "$w" </dev/null 2>/dev/null | wc -l)
  T=$((T+a)); B=$((B+b)); N=$((N+1))
  if [ "$b" -gt 0 ]; then echo "LOOK $u has $b of $a without the words"
    docker exec "$d" doveadm -f tab fetch -u "$u" 'hdr.subject' mailbox PVFolder before 60d not text "$w" </dev/null 2>/dev/null | sed 1d | head -4 | cut -c1-90 | sed 's/^/LOOK subject /'; fi
done < "$1"
echo "LOOK total: $N mailboxes, $T old warmup emails, $B without the words"
docker exec "$d" doveadm mailbox list -u "$(docker exec "$d" doveadm user '*@getoutboundsystems.com' </dev/null 2>/dev/null | head -1)" </dev/null 2>/dev/null | tr '\n' ',' | sed 's/^/LOOK folder names /'; echo
