#!/bin/bash
# Adds the emails that arrived on the other server since the copy. Never removes anything.
# catch_up.sh <package.tgz>
set -euo pipefail
dove=$(docker ps --format '{{.Names}}' | grep dovecot-mailcow | head -1)
work=$(mktemp -d); trap 'rm -rf "$work"; docker exec -u root "$dove" rm -rf /tmp/move-in' EXIT
tar -C "$work" -xzf "$1"
docker exec -u root "$dove" rm -rf /tmp/move-in; docker cp -q "$work/mail" "$dove:/tmp/move-in"
docker exec -u root "$dove" sh -c 'chown -R vmail:vmail /tmp/move-in && chmod 700 /tmp/move-in'
added=0 there=0 bad=0
while IFS=$'\t' read -r u box guid; do
  has() { docker exec "$dove" doveadm search -u "$u" mailbox "$box" guid "$guid" < /dev/null | wc -l; }
  if [ "$(has)" != 0 ]; then there=$((there + 1)); continue; fi
  docker exec "$dove" doveadm import -u "$u" "maildir:/tmp/move-in/$u" "" mailbox "$box" guid "$guid" < /dev/null && added=$((added + 1)) || bad=$((bad + 1))
done < "$work/late"
echo "CAUGHT UP new $added, already there $there, failed $bad"; [ "$bad" = 0 ]
