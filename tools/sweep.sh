#!/bin/bash
cd "$(dirname "$0")/.."
out=$1; size=$2; shift 2
i=0
for spec in "$@"; do
	LIMIT=${LIMIT:-60} tools/shot.sh "$size" "$out/sw_$i.png" $spec 2>&1 | grep -E 'ERROR|SCRIPT' | grep -v leaked | head -4 &
	i=$((i+1))
	[ $((i%4)) = 0 ] && wait
done
wait
.tools/venv/bin/python - "$out" $i "$size" "${COLS_N:-4}" "${THUMB:-600}" <<'P'
import sys
from PIL import Image
d,n,s,c,t=sys.argv[1],int(sys.argv[2]),sys.argv[3],int(sys.argv[4]),int(sys.argv[5])
w,h=map(int,s.split('x')); th=round(t*h/w); r=-(-n//c)
o=Image.new('RGB',(c*t+(c-1)*8,r*th+(r-1)*8),(90,90,90))
for i in range(n):
    try: o.paste(Image.open(f'{d}/sw_{i}.png').convert('RGB').resize((t,th),Image.LANCZOS),((i%c)*(t+8),(i//c)*(th+8)))
    except Exception as e: print(i,e)
o.save(d+'/sweep.png')
P
