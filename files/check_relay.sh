#!/bin/bash
# Is this relay set up like the others? check_relay.sh <ip> <main relay ip> <certificate test: yes|no> <its name>
# Prints what is wrong in plain words, or ok. The test asks Let's Encrypt for a practice certificate, nothing is kept.
ip=$1; relay=$2; try=$3; name=$4; bad=()
need() { "${@:2}" > /dev/null 2>&1 || bad+=("$1"); }
need "less than 1.5 GB memory" [ "$(free -m | awk '/Mem/{print $2}')" -ge 1500 ]
need "less than 15 GB free disk" [ "$(df -BG --output=avail / | tail -1 | tr -dc 0-9)" -ge 15 ]
for s in nginx postfix opendkim fail2ban certbot.timer; do need "$s is not running" systemctl is-active $s; done
need "nginx settings" nginx -t
need "unknown names must show nothing" test -f /etc/nginx/conf.d/00-catch-all.conf
need "the web server's own page is on" test ! -e /etc/nginx/sites-enabled/default
need "signing settings" cmp <(grep -vE '^\s*(#|$)' /etc/opendkim.conf | tr -s ' \t' ' ' | sed 's/ $//') <(tr -s ' ' < /root/opendkim.wanted)
for f in KeyTable SigningTable TrustedHosts; do need "signing file $f" test -f /etc/opendkim/$f; done
need "main relay is not trusted for signing" grep -qxF "$relay" /etc/opendkim/TrustedHosts
need "signing is not listening" bash -c 'exec 3<>/dev/tcp/127.0.0.1/8891'
need "mail is not signed" [ "$(postconf -h smtpd_milters)" = inet:127.0.0.1:8891 ]
need "main relay may not send through it" bash -c "postconf -h mynetworks | grep -qF '$relay'"
need "mail port" bash -c 'exec 3<>/dev/tcp/127.0.0.1/25; timeout 10 head -1 <&3 | grep -q ^220'
u=$(ufw status); for p in '25/tcp' '6666/tcp' 'Nginx Full'; do need "firewall $p" grep -qE "^$p +ALLOW" <<< "$u"; done
need "password sign-in to the server is on" [ "$(sshd -T | grep -cE '^(passwordauthentication no|permitrootlogin no|port 6666)$')" = 3 ]
if [ "$try" = yes ] && [ ${#bad[@]} = 0 ]; then
  mkdir -p /var/www/check; printf 'server {\n listen 80;\n server_name %s;\n root /var/www/check;\n}\n' "$name" > /etc/nginx/conf.d/check.conf; systemctl reload nginx; sleep 2
  need "no certificate from Let's Encrypt" certbot certonly --dry-run --webroot -w /var/www/check -d "$name" --cert-name check --non-interactive --agree-tos --email "admin@$name"
  rm -rf /etc/nginx/conf.d/check.conf /var/www/check; systemctl reload nginx; need "nginx after the test" nginx -t
fi
rm -f /root/opendkim.wanted; IFS=,; a=${bad[*]:-ok}; echo "CHECK $a"; a=${a//\"/}; printf '{"%s":"%s"}' "$ip" "$a" | base64 -w0 | sed 's/.*/RESULT & END/'; echo
