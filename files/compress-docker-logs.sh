#!/bin/bash
set -uo pipefail
P=${1:-/var/lib/docker/containers};D=${2:-/root/oldlogs};M=${3:-500000000}
mkdir -p $D;chmod 700 $D
for f in $(ls -rS $P/*/*-json.log);do
s=$(stat -c %s $f);[ $s -lt $M ]&&continue
o=$D/$(basename $f).zst;[ -e $o ]&&{ echo EXISTS $o;continue;}
r=$(( ($(df --output=avail -B1 / |tail -1)-2500000000)/1024 ))
[ $r -lt 100000 ]&&{ echo LOWSPACE;exit 1;}
(ulimit -f $r;head -c $s $f|nice -n19 ionice -c3 zstd -q -T3 -3 >$o)&&zstd -tq $o||{ echo FAIL $f;rm -f $o;exit 1;}
tail -c +$((s+1)) $f|zstd -q >>$o||{ echo FAIL2 $f;exit 1;}
truncate -s 0 $f
echo OK $(basename $f|cut -c1-12) $s to $(stat -c %s $o)
done
df -h /
echo FINISHED
