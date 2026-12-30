#!/bin/bash
# What a relay looks like. Reads only, prints no secrets.
s() { echo "SAME $1 = $2"; }; h() { grep -vE '^\s*(#|$)' "$1" 2>/dev/null | md5sum | cut -c1-8; }
s os "$(. /etc/os-release; echo $PRETTY_NAME)"; s cpus "$(nproc)"; s memory_mb "$(free -m | awk '/Mem/{print $2" used "$3}')"; s disk "$(df -BG / | awk 'NR==2{print $2" used "$3}')"; s swap "$(free -m | awk '/Swap/{print $2}')"; s load "$(cut -d' ' -f1-3 /proc/loadavg)"
for p in nginx certbot postfix opendkim opendkim-tools fail2ban ufw python3-certbot-nginx python3 unattended-upgrades; do s "pkg.$p" "$(dpkg-query -W -f '${Status}' $p 2>/dev/null | grep -c 'ok installed')"; done
for u in nginx postfix opendkim fail2ban certbot.timer ufw; do s "svc.$u" "$(systemctl is-active $u) $(systemctl is-enabled $u 2>/dev/null)"; done
s opendkim_conf "$(h /etc/opendkim.conf)"; s opendkim_owner "$(stat -c '%U:%G %a' /etc/opendkim /etc/opendkim/KeyTable /etc/opendkim/SigningTable /etc/opendkim/TrustedHosts /var/lib/opendkim/keys 2>&1 | tr '\n' ';')"
s postfix "$(postconf -n | grep -vE 'myhostname|mydestination' | sort | tr '\n' ';' | cut -c1-900)"
s postfix_dest "$(postconf -h mydestination | tr ',' ' ' | wc -w)"; s postfix_tls_cert "$(postconf -h smtpd_tls_cert_file)"
s nginx_conf "$(h /etc/nginx/nginx.conf)"; s nginx_confd "$(ls /etc/nginx/conf.d | tr '\n' ' ')"; s nginx_default "$(ls /etc/nginx/sites-enabled | grep -c '^default$')"
s ufw "$(ufw status | grep -v '(v6)' | awk '/ALLOW/{print $1,$2,$3}' | sort | tr '\n' ';')"; s ssh "$(sshd -T | grep -E '^(port|permitrootlogin|passwordauthentication|allowusers) ' | tr '\n' ';')"
s renew "$(grep -hE '^(authenticator|renew_hook|deploy_hook|post_hook)' /etc/letsencrypt/renewal/*.conf 2>/dev/null | sort | uniq -c | tr '\n' ';' | cut -c1-200)"; s renew_hooks "$(ls /etc/letsencrypt/renewal-hooks/*/ 2>/dev/null | grep -vc ':$')"
s sites "$(ls /etc/nginx/sites-enabled | wc -l) certs $(ls /etc/letsencrypt/live 2>/dev/null | wc -l) keys $(ls /var/lib/opendkim/keys | wc -l)"; s soonest_cert_days "$(for c in /etc/letsencrypt/live/*/cert.pem; do e=$(date -d "$(openssl x509 -enddate -noout -in $c | cut -d= -f2)" +%s); echo $(( (e-$(date +%s))/86400 )); done | sort -n | head -1)"
s mail_sent_7d "$(zgrep -h 'status=sent' /var/log/mail.log /var/log/mail.log.1 2>/dev/null | wc -l)"
s cron "$( (crontab -l 2>/dev/null; ls /etc/cron.d) | tr '\n' ';' | cut -c1-200)"; s users "$(awk -F: '$3>=1000&&$3<60000{print $1}' /etc/passwd | tr '\n' ' ')"
