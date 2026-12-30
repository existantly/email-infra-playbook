#!/bin/bash
# Is this mail server set up like the others? check_mail_server.sh <ip> <main relay ip> <login: yes|no>
# Prints what is wrong in plain words, or ok. login=yes makes a mailbox, signs in to it both ways and removes it: only on a server without domains.
ip=$1; relay=$2; login=$3; bad=()
cd /opt/mailcow-dockerized 2>/dev/null || bad+=("the mail software is not installed")
need() { "${@:2}" > /dev/null 2>&1 || bad+=("$1"); }
c() { docker ps --format '{{.Names}}' | grep "$1-mailcow" | head -1; }
sql() { docker exec -i "$(c mysql)" sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -N -u"$MYSQL_USER" "$MYSQL_DATABASE"' 2>/dev/null; }
if [ ${#bad[@]} = 0 ]; then
host=$(grep '^MAILCOW_HOSTNAME=' mailcow.conf | cut -d= -f2-)
need "fewer than 8 processors" [ "$(nproc)" -ge 8 ]
need "less than 14 GB memory" [ "$(free -g | awk '/Mem/{print $2}')" -ge 14 ]
need "less than 100 GB free disk" [ "$(df -BG --output=avail / | tail -1 | tr -dc 0-9)" -ge 100 ]
need "inotify limit" [ "$(sysctl -n fs.inotify.max_user_instances)" -ge 65536 ]
for l in SKIP_CLAMD=y SKIP_OLEFY=y ENABLE_SSL_SNI=y SKIP_SOGO=n SKIP_FTS=y; do need "setting $l" grep -qx "$l" mailcow.conf; done
for s in nginx mysql redis postfix dovecot php-fpm rspamd sogo acme watchdog unbound memcached; do need "$s is not running" [ "$(docker inspect -f '{{.State.Running}}' "$(c $s)" 2>/dev/null)" = true ]; done
need "netfilter is still on" [ -z "$(c netfilter)" ]
d=$(docker exec "$(c dovecot)" doveconf -n 2>/dev/null | tr -d ' ')
need "login limit per address" grep -q '^mail_max_userip_connections=50' <<< "$d"
need "mail connection limit" grep -q 'process_limit=10000' <<< "$d"
need "log rotation" grep -q 'rotate 30' /etc/logrotate.d/docker-logs
need "password sign-in to the server is on" [ "$(sshd -T | grep -cE '^(passwordauthentication no|permitrootlogin no|port 6666)$')" = 3 ]
need "app key" [ "$(echo "select count(*) from api where access='rw' and active=1 and skip_ip_check=1" | sql)" = 1 ]
need "main relay is not set" [ "$(echo "select count(*) from relayhosts where active=1 and hostname='[$relay]:25'" | sql)" -ge 1 ]
need "domains without the main relay" [ "$(echo "select count(*) from domain where active=1 and (relayhost='0' or relayhost='')" | sql)" = 0 ]
def=$(echo "select password from admin where username='admin'" | sql); need "admin still has the factory password" bash -c "! docker exec '$(c dovecot)' doveadm pw -t '$def' -p moohoo"
for p in 443 465 993; do need "certificate on port $p" bash -c "echo | timeout 20 openssl s_client -connect 127.0.0.1:$p -servername $host -verify_hostname $host -verify_return_error -CApath /etc/ssl/certs"; done
# Asks the main relay if it takes mail from here, hangs up before sending any
need "the main relay refuses this server" bash -c "exec 3<>/dev/tcp/$relay/25; r() { timeout 20 head -1 <&3; }; r | grep -q ^220; printf 'HELO $host\r\n' >&3; r; printf 'MAIL FROM:<check@$host>\r\n' >&3; r; printf 'RCPT TO:<postmaster@gmail.com>\r\n' >&3; a=\$(r); printf 'QUIT\r\n' >&3; [[ \$a == 250* ]]"
if [ "$login" = yes ] && [ ${#bad[@]} = 0 ]; then
  if [ "$(echo 'select count(*) from domain' | sql)" != 0 ]; then bad+=("already holds domains, no test mailbox made"); else
    k=$(echo "select api_key from api where access='rw' limit 1" | sql); t=check.$host; p=$(openssl rand -hex 12)
    api() { curl -sk --max-time 90 --resolve "$host:443:127.0.0.1" -H "X-API-Key: $k" -H 'Content-Type: application/json' "https://$host/api/v1/$1" -d "$2"; }
    api add/domain "{\"domain\":\"$t\",\"mailboxes\":\"2\",\"aliases\":\"2\",\"defquota\":\"50\",\"maxquota\":\"50\",\"quota\":\"100\",\"active\":\"1\"}" > /dev/null
    api add/mailbox "{\"local_part\":\"check\",\"domain\":\"$t\",\"name\":\"check\",\"quota\":\"50\",\"password\":\"$p\",\"password2\":\"$p\",\"active\":\"1\"}" > /dev/null
    sleep 5
    need "sign-in to read mail" curl -s --max-time 40 --resolve "$host:993:127.0.0.1" "imaps://$host/" -u "check@$t:$p"
    need "sign-in to send mail" bash -c "(sleep 2; printf 'EHLO $host\r\n'; sleep 1; printf 'AUTH PLAIN %s\r\n' \$(printf '\0check@$t\0$p' | base64 -w0); sleep 4; printf 'QUIT\r\n') | timeout 30 openssl s_client -quiet -connect 127.0.0.1:465 -servername $host 2>/dev/null | grep -q '^235'"
    api delete/mailbox "[\"check@$t\"]" > /dev/null; sleep 3; api delete/domain "[\"$t\"]" > /dev/null
    need "the test mailbox could not be removed" [ "$(echo 'select count(*) from domain' | sql)" = 0 ]
  fi; fi
fi
IFS=,; a=${bad[*]:-ok}; echo "CHECK $a"; printf '{"%s":"%s"}' "$ip" "$a" | base64 -w0 | sed 's/.*/RESULT & END/'; echo
