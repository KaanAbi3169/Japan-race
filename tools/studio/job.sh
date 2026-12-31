#!/usr/bin/env bash
# Long commands without long waits. An agent that waits more than 5 minutes in one call pays for its whole context again.
#   tools/studio/job.sh start <name> <command...>   runs in the background, log in build/jobs/<name>.log
#   tools/studio/job.sh wait <name>                 waits at most 4 minutes; exit code of the job, or 75 = still running, call again
set -uo pipefail
dir=${JOBS_DIR:-$(cd "$(dirname "$0")/../.." && pwd)/build/jobs}
action=${1:-}; name=${2:-}
if ! [[ $name =~ ^[A-Za-z0-9_.-]+$ ]]; then sed -n 2,4p "$0"; exit 2; fi
log=$dir/$name.log; code=$dir/$name.code
case $action in
start)
	shift 2; [ $# -gt 0 ] || { echo "no command"; exit 2; }
	mkdir -p "$dir"
	if [ -e "$log" ] && [ ! -e "$code" ]; then echo "$name is still running"; exit 1; fi
	rm -f "$code"; : >"$log"
	export log code
	# shellcheck disable=SC2016
	setsid nohup bash -c '"$@" >"$log" 2>&1; echo $? >"$code.part"; mv "$code.part" "$code"' job "$@" </dev/null >/dev/null 2>&1 &
	echo "started $name" ;;
wait)
	[ -e "$log" ] || { echo "no job $name"; exit 2; }
	end=$((SECONDS + ${JOB_WAIT:-240}))
	while [ ! -e "$code" ] && [ $SECONDS -lt $end ]; do sleep 1; done
	tail -n "${JOB_LINES:-8}" "$log" | cut -c1-200
	if [ -e "$code" ]; then echo "$name finished, exit $(cat "$code")"; exit "$(cat "$code")"; fi
	echo "$name still running"; exit 75 ;;
*) sed -n 2,4p "$0"; exit 2 ;;
esac
