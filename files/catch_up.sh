#!/bin/bash
# Adds the emails that arrived on the other server since the copy. Never removes anything.
# catch_up.sh <domain> <package.tgz>
set -euo pipefail
domain=$1
dove=$(docker ps --format '{{.Names}}' | grep dovecot-mailcow | head -1)
vmail=$(docker inspect "$dove" --format '{{range .Mounts}}{{if eq .Destination "/var/vmail"}}{{.Source}}{{end}}{{end}}')
copy=/var/vmail/_move/$domain
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
tar -C "$work" -xzf "$2"
docker exec -u root "$dove" install -d -o vmail -g vmail -m 700 /var/vmail/_move "$copy"
tar -C "$vmail/_move/$domain" --listed-incremental=/dev/null -xf "$work/mail.tar"
docker exec -u root "$dove" chown -R vmail:vmail "$copy"
find "$vmail/_move/$domain" -name 'dovecot.index*' -delete # only the working copy's own index, it is rebuilt from the emails
added=0 there=0 bad=0
while IFS=$'\t' read -r u box guid; do
  has() { docker exec "$dove" doveadm search -u "$u" mailbox "$box" guid "$guid" < /dev/null | wc -l; }
  if [ "$(has)" != 0 ]; then there=$((there + 1)); continue; fi
  docker exec "$dove" doveadm import -u "$u" "maildir:$copy/$u" "" mailbox "$box" guid "$guid" < /dev/null && added=$((added + 1)) || bad=$((bad + 1))
done < "$work/late"
xargs -a "$work/users" -P 4 -I{} docker exec "$dove" doveadm quota recalc -u {}
echo "CAUGHT UP new $added, already there $there, failed $bad"; [ "$bad" = 0 ]
