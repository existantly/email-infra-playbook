#!/bin/bash
# Lets a mail server pass the logins of moved domains to their new server. Empty list: nothing changes.
# pass_rule.sh check|install
set -euo pipefail
cd /opt/mailcow-dockerized/data/conf/dovecot
dove=$(docker ps --format '{{.Names}}' | grep dovecot-mailcow | head -1)
first() { docker exec "$dove" doveconf -c "/etc/dovecot/$1" passdb 2>/dev/null | grep -m1 'args =' | tr -d ' ' | sed 's/args=//' | cut -c1-60; }
count() { docker exec "$dove" doveconf -c "/etc/dovecot/$1" passdb 2>/dev/null | grep -c '^passdb'; }
before=$(count dovecot.conf)
echo "CHECK version $(docker exec "$dove" dovecot --version | cut -d' ' -f1), login checks $before, first $(first dovecot.conf | xargs -n1 basename | head -1), rule $(grep -c 'moved.conf' dovecot.conf || true)"
[ "$1" = install ] || exit 0
grep -q moved.conf dovecot.conf && { echo "READY already"; exit 0; }
[ "$before" -ge 2 ] || { echo "STOP unexpected login setup"; exit 1; }

mkdir -p moved; : > moved/imap; chmod 755 moved; chmod 644 moved/imap
cat > moved.conf <<'C'
# Domains that moved to another mail server: their mailbox logins are passed along.
# Only for reading mail (imap). Sending keeps checking the password here.
passdb {
  driver = passwd-file
  args = username_format=%d /etc/dovecot/moved/%s
}
C
chmod 644 moved.conf
awk '!done && /^passdb \{/ {print "!include_try /etc/dovecot/moved.conf"; done=1} {print}' dovecot.conf > dovecot.try
[ "$(diff dovecot.conf dovecot.try | grep -c '^[<>]')" = 1 ] || { rm -f dovecot.try; echo "STOP could not place the rule"; exit 1; }
docker exec "$dove" doveconf -n -c /etc/dovecot/dovecot.try > /dev/null || { rm -f dovecot.try; echo "STOP the new setup is not valid, nothing changed"; exit 1; }
[ "$(count dovecot.try)" = $((before + 1)) ] || { rm -f dovecot.try; echo "STOP wrong number of login checks, nothing changed"; exit 1; }
cp -p dovecot.conf dovecot.conf.before-move
chmod --reference=dovecot.conf dovecot.try; chown --reference=dovecot.conf dovecot.try
mv dovecot.try dovecot.conf
docker exec "$dove" doveadm reload
sleep 45
log=$(docker logs --since 40s "$dove" 2>&1)
ok=$(grep -c 'Login: user' <<< "$log" || true) bad=$(grep -ciE 'fatal|panic|passwd-file.*(error|failed)' <<< "$log" || true)
echo "INSTALLED logins in the last 40s $ok, errors $bad"
if [ "$ok" = 0 ] || [ "$bad" != 0 ]; then
  cp -p dovecot.conf.before-move dovecot.conf; docker exec "$dove" doveadm reload
  echo "STOP put back the way it was"; exit 1
fi
