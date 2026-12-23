#!/bin/bash
A="adb -s ${DEVICE:-emulator-5554}"; P=com.maxjivi05.nightfelt; out=$1; shift
n=0; shots=()
while [ $# -gt 0 ]; do
	case $1 in
	start) $A shell monkey -p $P -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1;;
	stop) $A shell am force-stop $P;;
	tap:*) IFS=, read -r x y <<<"${1#tap:}"; $A shell input tap "$x" "$y";;
	drag:*) $A shell input swipe ${1#drag:};;
	key:*) $A shell input keyevent "${1#key:}";;
	rotate) $A emu rotate >/dev/null;;
	shot) $A exec-out screencap -p > "$out/d_$n.png"; n=$((n+1));;
	*) sleep "$1";;
	esac
	shift
done
[ $n -gt 0 ] && .tools/venv/bin/python - "$out" $n <<'P'
import sys
from PIL import Image
d,n=sys.argv[1],int(sys.argv[2])
i=[Image.open(f'{d}/d_{k}.png').convert('RGB') for k in range(n)]
i=[a.resize((round(a.width*1000/a.height),1000),Image.LANCZOS) for a in i]
o=Image.new('RGB',(sum(a.width+8 for a in i),1000),(90,90,90)); x=0
for a in i: o.paste(a,(x,0)); x+=a.width+8
o.save(d+'/drive.png')
P
