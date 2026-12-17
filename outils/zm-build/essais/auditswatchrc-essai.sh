#!/bin/bash
# auditswatchrc: no line of the file runs a command with a field of the audit log (exec ... \$1 \$2); the four watches keep their mail and threshold lines.
f=$1; fail=0
ok() { echo "ok : $*"; }; ko() { echo "ÉCHEC : $*"; fail=1; }
n=$(grep -cE "^[[:space:]]*exec[[:space:]]" "$f"); [ "$n" = 0 ] && ok "no exec line" || ko "$n exec lines"
[ "$(grep -c "^watchfor" "$f")" = 4 ] && ok "four watchfor kept" || ko "watchfor count"
[ "$(grep -cE "^[[:space:]]*mail addresses=" "$f")" = 4 ] && ok "four mail lines kept" || ko "mail lines"
[ "$(grep -cE "^[[:space:]]*threshold track_by=" "$f")" = 4 ] && ok "four threshold lines kept" || ko "threshold lines"
[ "$(grep -c "^[[:space:]]*continue" "$f")" = 4 ] && ok "four continue kept" || ko "continue lines"
exit $fail
