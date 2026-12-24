#!/usr/bin/env bash
# Runs every test at the same time, which takes about 40 seconds.
# Usage: GODOT=/path/to/godot tests/run.sh [folder for logs]
# Set ONLY to the name of a test to run just that one.
cd "$(dirname "$0")/.." || exit 1
GODOT="${GODOT:-godot}"
LOGS="${1:-$(mktemp -d)}"
# Change PORT to run two copies of this script at once.
PORT="${PORT:-24600}"
mkdir -p "$LOGS"

# player MATCH NAME [options]
player() {
	local match=$1 name=$2; shift 2
	timeout 90 "$GODOT" ${WINDOW:---headless} --path . -- --name="$name" --bot "$@" > "$LOGS/$match.$name.log" 2>&1
}

# proxy MATCH PORT DELAY JITTER LOSS
proxy() {
	exec timeout 60 "$GODOT" --headless --path . --script res://tools/lag_proxy.gd -- \
		--listen=$(($2 + 1)) --forward="$2" --delay="$3" --jitter="$4" --loss="$5" > "$LOGS/$1.proxy.log" 2>&1
}

# Waits for every background job except the proxy, then stops the proxy.
wait_for_players() {
	local job
	for job in $(jobs -p); do [ "$job" != "$1" ] && wait "$job"; done
	kill "$1" 2> /dev/null
}

# Godot prints these messages itself when players leave, and they are harmless:
# - "Unable to send packet" when two players quit at the same moment, because it tries
#   to tell each of them that the other has left.
# - "pinfo is null" and "Invalid packet" when a player's last update arrives after the
#   notice that the player has left. If the game sends something to a level that has
#   closed, Godot also prints "Node not found", which still counts as an error.
IGNORED='Unable to send packet on channel 0, max channels: 0|Parameter "pinfo" is null|Invalid packet received. Requested node was not found'

has_errors() {
	cat "$@" | grep -E "ERROR|WARNING" | grep -qvE "$IGNORED"
}

# A match fails if a log has an error or if the PCs disagree about where a box is.
check() {
	local match=$1; shift
	local files=() name problem=""
	for name in "$@"; do files+=("$LOGS/$match.$name.log"); done
	has_errors "${files[@]}" && problem="errors in the logs"
	[ -z "$problem" ] && problem=$(awk -v players=$# '
		$1 == "REPORT" && $3 == "prop" {
			seen[$4]++
			if (!($4 in x)) { x[$4] = $5; y[$4] = $6 }
			d = sqrt(($5 - x[$4]) ^ 2 + ($6 - y[$4]) ^ 2)
			if (d > worst) worst = d
		}
		END {
			for (id in seen) { total++; if (seen[id] != players) missing++ }
			if (total == 0) print "no boxes reported"
			else if (missing) print missing " boxes missing on some PCs"
			else if (worst > 0.05) print "boxes differ by up to " worst " m"
		}' "${files[@]}")
	[ -z "$problem" ] && echo "PASS $match" || { echo "FAIL $match: $problem"; touch "$LOGS/failed"; }
	grep -h "summary" "${files[@]}" | sed 's/^REPORT /     /'
}

remote_wizard() {
	proxy remote_wizard $((PORT + 0)) 50 10 2 & local proxy=$!
	player remote_wizard Host --host=local --port=$((PORT + 0)) --hero=1 --run-seconds=25 & sleep 2
	WINDOW=$ANN_WINDOW player remote_wizard Ann --join=127.0.0.1 --port=$((PORT + 1)) --hero=0 --run-seconds=25 $ANN_OPTIONS &
	player remote_wizard Bob --join=127.0.0.1 --port=$((PORT + 1)) --hero=2 --run-seconds=25 &
	wait_for_players $proxy; check remote_wizard Host Ann Bob
}

wipe_with_high_lag() {
	proxy wipe_with_high_lag $((PORT + 10)) 100 20 3 & local proxy=$!
	player wipe_with_high_lag Host --host=local --port=$((PORT + 10)) --hero=1 --run-seconds=25 --die-at=6 & sleep 2
	player wipe_with_high_lag Ann --join=127.0.0.1 --port=$((PORT + 11)) --hero=0 --run-seconds=25 --die-at=6 &
	player wipe_with_high_lag Bob --join=127.0.0.1 --port=$((PORT + 11)) --hero=2 --run-seconds=25 --die-at=6 &
	wait_for_players $proxy; check wipe_with_high_lag Host Ann Bob
	grep -q "wipes=[1-9]" "$LOGS/wipe_with_high_lag.Host.log" || { echo "FAIL wipe_with_high_lag: the level never restarted"; touch "$LOGS/failed"; }
}

fourth_player_leaves() {
	proxy fourth_player_leaves $((PORT + 20)) 50 10 2 & local proxy=$!
	player fourth_player_leaves Host --host=local --port=$((PORT + 20)) --players=4 --run-seconds=20 & sleep 2
	player fourth_player_leaves Cat --join=127.0.0.1 --port=$((PORT + 21)) --run-seconds=3 & sleep 1
	player fourth_player_leaves Ann --join=127.0.0.1 --port=$((PORT + 21)) --run-seconds=20 &
	player fourth_player_leaves Bob --join=127.0.0.1 --port=$((PORT + 21)) --run-seconds=20 &
	wait_for_players $proxy; check fourth_player_leaves Host Ann Bob
}

# Bob is busy, so some of his requests always arrive after the host closes the level.
third_player_leaves() {
	proxy third_player_leaves $((PORT + 30)) 100 20 3 & local proxy=$!
	WINDOW=$LOBBY_WINDOW player third_player_leaves Host --host=local --port=$((PORT + 30)) --run-seconds=15 $LOBBY_OPTIONS & sleep 2
	player third_player_leaves Ann --join=127.0.0.1 --port=$((PORT + 31)) --run-seconds=3 &
	player third_player_leaves Bob --join=127.0.0.1 --port=$((PORT + 31)) --run-seconds=15 --busy &
	wait_for_players $proxy
	if [ "$(cat "$LOGS"/third_player_leaves.{Host,Bob}.log | grep -c "no level")" = 2 ] \
		&& ! has_errors "$LOGS"/third_player_leaves.{Host,Bob}.log; then
		echo "PASS third_player_leaves"
	else
		echo "FAIL third_player_leaves"; touch "$LOGS/failed"
	fi
}

# input_test NAME [options]
input_test() {
	local name=$1; shift
	timeout 60 "$GODOT" --headless --path . "res://tests/${name}_test.tscn" "$@" > "$LOGS/$name.log" 2>&1
	if grep -q "TEST PASS" "$LOGS/$name.log" && ! has_errors "$LOGS/$name.log"; then
		echo "PASS $name"
	else
		echo "FAIL $name"; grep -E "FAILED|ERROR" "$LOGS/$name.log"; touch "$LOGS/failed"
	fi
}

controller() { input_test controller; }
alone() { input_test alone -- --alone; }

# Runs the level by itself, as F6 does in the editor.
level_scene() {
	timeout 60 "$GODOT" --headless --path . --quit-after 600 res://scenes/level.tscn > "$LOGS/level_scene.log" 2>&1
	if [ $? = 0 ] && ! has_errors "$LOGS/level_scene.log"; then
		echo "PASS level_scene"
	else
		echo "FAIL level_scene"; grep -E "ERROR" "$LOGS/level_scene.log"; touch "$LOGS/failed"
	fi
}

rm -f "$LOGS/failed"
for match in ${ONLY:-remote_wizard wipe_with_high_lag fourth_player_leaves third_player_leaves controller alone level_scene}; do
	"$match" &
done
wait
echo "Logs are in $LOGS"
[ ! -e "$LOGS/failed" ]
