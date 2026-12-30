#!/bin/bash
# Is this relay really empty? Reads only. relay_unused.sh <ip>
ip=$1; bad=()
n=$(ls /etc/nginx/sites-enabled 2>/dev/null | grep -vc '^default$'); [ "$n" = 0 ] || bad+=("websites on it: $n")
q=$(postqueue -j 2>/dev/null | wc -l); [ "$q" = 0 ] || bad+=("emails waiting: $q")
s=$(zgrep -h 'status=sent' /var/log/mail.log /var/log/mail.log.1 2>/dev/null | wc -l); [ "$s" = 0 ] || bad+=("emails sent lately: $s")
IFS=,; a=${bad[*]:-ok}; echo "UNUSED $a"; printf '{"%s":"%s"}' "$ip" "$a" | base64 -w0 | sed 's/.*/RESULT & END/'; echo
