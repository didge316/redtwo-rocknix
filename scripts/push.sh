#!/bin/bash
# push.sh — deploy the Red Two port to the Flip 2 (ROCKNIX side).
# Usage: ./push.sh [user@host]   (default root@192.168.1.145)
set -e
cd "$(dirname "$0")"
HOST="${1:-root@192.168.1.145}"
DST=/storage/roms/ports/redtwo

echo "== mkdir"
ssh "$HOST" "mkdir -p $DST"

echo "== scp binary + launcher + metadata + art"
scp red_two RedTwo.sh port.json gameinfo.xml cover.png initial_pipeline_cache.db "$HOST:$DST/"

echo "== scp disc (1.3 GB)"
scp rogue_leader.rvz "$HOST:$DST/"

echo "== top-level ES launcher + gamelist merge (idempotent)"
ssh "$HOST" "
  cp $DST/RedTwo.sh /storage/roms/ports/RedTwo.sh
  chmod +x $DST/red_two $DST/RedTwo.sh /storage/roms/ports/RedTwo.sh
  if ! grep -q RedTwo.sh /storage/roms/ports/gamelist.xml; then
    cp /storage/roms/ports/gamelist.xml /storage/roms/ports/gamelist.xml.bak-redtwo
    python3 - <<'EOF'
import re
gl = open('/storage/roms/ports/gamelist.xml').read()
gi = open('$DST/gameinfo.xml').read()
m = re.search(r'<game>.*?</game>', gi, re.S)
gl = gl.replace('</gameList>', '\n\t' + m.group(0) + '\n</gameList>')
open('/storage/roms/ports/gamelist.xml','w').write(gl)
print('gamelist: merged RedTwo entry')
EOF
  else
    echo 'gamelist: RedTwo entry already present'
  fi
"

echo "== settings seed (16:9 on handheld panels; only if absent)"
ssh "$HOST" "
  if [ ! -f '$DST/data/Red Two/settings.ini' ]; then
    mkdir -p '$DST/data/Red Two'
    printf '# Red Two port seed — 16:9 fills the panel instead of the native 4:3 pillarbox\naspect=1\n' > '$DST/data/Red Two/settings.ini'
    echo 'settings.ini seeded'
  fi
"

echo "== verify"
ssh "$HOST" "ls -la $DST; ls -la /storage/roms/ports/RedTwo.sh; grep -c '<game>' /storage/roms/ports/gamelist.xml; df -h /storage | tail -1"
echo PUSH_DONE
