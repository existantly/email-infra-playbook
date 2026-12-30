#!/bin/bash
# Everything about a mail server that should be the same on all of them, one "SAME name = value" line each. Reads only, prints no secrets.
cd /opt/mailcow-dockerized || exit 0
s() { echo "SAME $1 = $2"; }
h() { md5sum | cut -c1-8; }
sql() { docker exec -i "$(docker ps --format '{{.Names}}' | grep mysql-mailcow | head -1)" sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -N -u"$MYSQL_USER" "$MYSQL_DATABASE"'; }
s os "$(. /etc/os-release; echo $PRETTY_NAME)"; s cpus "$(nproc)"; s memory_gb "$(free -g | awk '/Mem/{print $2}')"; s disk_gb "$(df -BG --output=size / | tail -1 | tr -dc 0-9)"; s swap_gb "$(free -g | awk '/Swap/{print $2}')"
s mailcow_version "$(git describe --tags 2>/dev/null)"; s docker "$(docker version -f '{{.Server.Version}}')"
for k in $(grep -oE '^[A-Z_0-9]+=' mailcow.conf | tr -d = | grep -vE 'PASS|DBROOT|REDIS|KEY|SECRET|TOKEN|HOSTNAME|SAN|IPV4|IPV6_NETWORK'); do s "conf.$k" "$(grep "^$k=" mailcow.conf | cut -d= -f2- | cut -c1-60)"; done
s api_key_set "$(grep -cE '^API_KEY=.+' mailcow.conf)"; s api_db "$(echo "select concat(access,' active ',active,' skip_ip ',skip_ip_check,' from ',if(allow_from is null or allow_from='','none',md5(allow_from))) from api" | sql | tr '\n' ';')"
s extra_names "$(grep '^ADDITIONAL_SAN' mailcow.conf | tr ',' '\n' | wc -l)"
for f in data/conf/dovecot/extra.conf data/conf/postfix/extra.cf docker-compose.override.yml data/conf/rspamd/local.d/options.inc data/conf/nginx/redirect.conf; do s "file.$f" "$([ -f $f ] && grep -vE '^\s*(#|$)' $f | grep -v 'myhostname' | h || echo missing)"; done
s postfix_extra_lines "$(grep -vE '^\s*(#|$)|myhostname' data/conf/postfix/extra.cf 2>/dev/null | cut -c1-90 | tr '\n' ';')"
s override_services "$(docker compose config --services 2>/dev/null | sort | h)"
s changed_files "$(git status --porcelain 2>/dev/null | grep -vE 'data/assets/ssl|mailcow.conf|\.bak|_backup' | cut -c1-70 | sort | tr '\n' ';' | cut -c1-600)"
s not_running "$(docker ps -a --filter status=exited --filter status=created --format '{{.Names}}' | sed 's/mailcowdockerized-//' | sort | tr '\n' ' ')"
s running "$(docker ps --format '{{.Names}}' | sed 's/mailcowdockerized-//;s/-1$//' | sort | tr '\n' ' ')"
s inotify "$(sysctl -n fs.inotify.max_user_instances)"; s file_max "$(ulimit -n)"
s logs "$([ -f /etc/logrotate.d/docker-logs ] && grep -vE '^\s*$' /etc/logrotate.d/docker-logs | h || echo missing)"; s docker_json "$(cat /etc/docker/daemon.json 2>/dev/null | tr -d ' \n' | cut -c1-200)"
s cron "$( (crontab -l 2>/dev/null; cat /etc/cron.d/* 2>/dev/null) | grep -vE '^\s*(#|$)' | grep -vE 'e2scrub|sysstat|PATH|SHELL' | cut -c1-100 | tr '\n' ';')"
s ufw "$(ufw status 2>/dev/null | grep -v '(v6)' | awk 'NR==1||/ALLOW/{print $1,$2,$3}' | tr '\n' ';' | cut -c1-300)"; s ssh "$(sshd -T 2>/dev/null | grep -E '^(port|permitrootlogin|passwordauthentication|allowusers) ' | tr '\n' ';')"
s relayhosts "$(echo "select concat(hostname,' ',active,' ',(username<>'')) from relayhosts" | sql | tr '\n' ';')"; s fwd_hosts "$(echo "select count(*) from forwarding_hosts" | sql 2>/dev/null)"
s domains_without_relay "$(echo "select count(*) from domain where active=1 and (relayhost='0' or relayhost='')" | sql)"
s domain_limits "$(echo "select group_concat(distinct concat(mailboxes,'/',defquota/1048576,'/',maxquota/1048576,'/',quota/1048576)) from domain" | sql)"
s admin_users "$(echo "select concat(superadmin,' ',active) from admin" | sql | sort | uniq -c | tr '\n' ';')"; s password_policy "$(docker exec "$(docker ps --format '{{.Names}}' | grep redis-mailcow | head -1)" sh -c 'redis-cli --no-auth-warning -a "$REDISPASS" hgetall PASSWD_POLICY' 2>/dev/null | tr '\n' ' ' | cut -c1-200)"
s fail2ban "$(docker exec "$(docker ps --format '{{.Names}}' | grep redis-mailcow | head -1)" sh -c 'redis-cli --no-auth-warning -a "$REDISPASS" get F2B_OPTIONS' 2>/dev/null | cut -c1-300)"
s f2b_white "$(docker exec "$(docker ps --format '{{.Names}}' | grep redis-mailcow | head -1)" sh -c 'redis-cli --no-auth-warning -a "$REDISPASS" hkeys F2B_WHITELIST' 2>/dev/null | sort | tr '\n' ' ' | cut -c1-300)"
s dovecot "$(docker exec "$(docker ps --format '{{.Names}}' | grep dovecot-mailcow | head -1)" doveconf -n 2>/dev/null | grep -E 'process_limit|client_limit|userip|auth_cache|vsz|service_count' | tr -d ' ' | sort | uniq -c | tr -s ' ' | h)"
s timezone "$(timedatectl show -p Timezone --value)"; s updates "$(systemctl is-enabled unattended-upgrades 2>/dev/null)"
s cert_auto "$(docker ps --format '{{.Names}} {{.Status}}' | grep acme | cut -d' ' -f2)"
