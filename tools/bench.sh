#!/bin/bash
device=$1; out=$2; shift 2
A="adb -s $device"; P=com.maxjivi05.nightfelt
i=0
for spec in "$@"; do
	$A shell am force-stop $P
	sleep 1
	python3 -c '
import json,sys
g={}
for kv in ("show_fps=1,"+sys.argv[1]).split(","):
    k,v=kv.split("="); g[k]=float(v)
print(json.dumps({"graphics":g}))' "$spec" > "$out/bench.json"
	$A push "$out/bench.json" /data/local/tmp/nightfelt_bench.json >/dev/null 2>&1
	$A shell "run-as $P cp /data/local/tmp/nightfelt_bench.json files/settings.json"
	$A shell monkey -p $P -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
	sleep "${WAIT:-11}"
	$A exec-out screencap -p > "$out/bench_$i.png"
	echo "$i $spec"
	i=$((i+1))
done
$A shell rm -f /data/local/tmp/nightfelt_bench.json
