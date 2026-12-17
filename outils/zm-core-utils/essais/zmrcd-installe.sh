#!/bin/bash
# Control of zm-core-utils 0006 on the INSTALLED zmrcd (GA 93 VM test sheet). zmrcd-noglob.sh of the
# ga93-essai branch models the two shell forms by itself, so it passes on any GA; this one runs the zmrcd the
# packages installed. A copy of it, where only the program of the zmcertmgr command is swapped for a stub that prints
# its arguments, is given "HOST:<this host> zmcertmgr viewdeployedcrt *" from a throwaway directory holding two
# files. Without 0006 the shell expands the '*' to those files (DIFF, rc 1); with it the stub gets a literal '*'
# (PASS, rc 0). Nothing outside the throwaway directory is touched; zmcertmgr is never run.
#
#   su - zimbra -c 'bash zmrcd-installe.sh [<zmrcd>]'        (default /opt/zimbra/libexec/zmrcd)
set -u
Z=${1:-/opt/zimbra/libexec/zmrcd}
[ -r "$Z" ] || { echo "DIFF      $Z unreadable"; exit 1; }
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
: > "$t/alpha.pem"
: > "$t/beta.pem"
printf '#!/bin/sh\nfor a in "$@"; do printf "arg:%%s\\n" "$a"; done\n' > "$t/stub"
chmod 700 "$t/stub"
python3 -I - "$Z" "$t/zmrcd" "$t/stub" <<'EOF' || { echo "DIFF      zmrcd does not have the expected form"; exit 1; }
import sys
src, dst, stub = sys.argv[1:4]
text = open(src, encoding="utf-8").read()
old = 'program => "/opt/zimbra/bin/zmcertmgr"'
if text.count(old) != 1:
    sys.exit("%s: \"%s\" × %d, 1 expected" % (src, old, text.count(old)))
open(dst, "w", encoding="utf-8").write(text.replace(old, 'program => "%s"' % stub))
EOF
h=$(/opt/zimbra/bin/zmlocalconfig -m nokey zimbra_server_hostname)
[ -n "$h" ] || { echo "DIFF      zimbra_server_hostname empty"; exit 1; }
out=$(cd "$t" && printf 'HOST:%s zmcertmgr viewdeployedcrt *\n' "$h" | perl "$t/zmrcd" 2>&1)
printf '%s\n' "$out" | sed "s#$t#<dir>#g"
args=$(printf '%s\n' "$out" | grep '^arg:' | paste -sd' ' -)
if [ "$args" = 'arg:viewdeployedcrt arg:*' ]; then
  echo "PASS      installed zmrcd passes a literal '*' to zmcertmgr (set -f)"
  exit 0
elif printf '%s\n' "$out" | grep -qx 'arg:alpha.pem'; then
  echo "DIFF      installed zmrcd lets the shell expand '*' to the directory's files (without 0006)"
  exit 1
fi
echo "DIFF      unexpected arguments: ${args:-none}"
exit 1
