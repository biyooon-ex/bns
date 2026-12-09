#!/bin/sh
# zenohd に指定の ZID のセッションが載っているかを 0.5 秒ごとに調べ、
# 変わったときだけ時刻とともに表示する。CoreS3 の電源を抜いてから
# 「absent」になるまでの時間で、ルーターが死んだセッションに気づく速さを測る。
#
#   ./watch_sessions.sh [ZID] [REST の URL]
ZID=${1:-efcdab8967450301efcdab8967452301}
URL=${2:-http://localhost:8000/@/*/router}
prev=""
while :; do
  if curl -sg "$URL" | grep -q "\"peer\":\"$ZID\""; then cur=present; else cur=absent; fi
  if [ "$cur" != "$prev" ]; then
    printf '%s %s %s\n' "$(perl -MPOSIX=strftime -MTime::HiRes=time -e '$t=time; printf "%s.%03d", strftime("%H:%M:%S", localtime $t), ($t-int $t)*1000')" "$ZID" "$cur"
    prev=$cur
  fi
  sleep 0.5
done
