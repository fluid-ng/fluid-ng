#!/bin/bash
# Essay of how the essays start commands, when they themselves run in a terminal (screen, tmux, ssh -t): in a
# throwaway jammy container, as root, under script(1), which gives them a pseudo-terminal of their own.
#   essais/sans-terminal.sh <travail>
# A fake zmprov stands for Zimbra's as far as the terminal goes: without a command, it takes the controlling terminal
# when there is one (stty -icanon min 1 < /dev/tty, as its line editing does) and waits there; with « -l da », it
# asks for a confirmation on stdin. The helpers of serveur.py, tiers.py and apt.py must never wait.
# MOTEUR: container (macOS) or podman; IMAGE_JAMMY: a jammy image with python3, sudo and script.
set -uo pipefail
[ $# -eq 1 ] || { sed -n '2,8p' "$0" | sed 's/^# *//'; exit 2; }
E=$(cd "$(dirname "$0")" && pwd)
W=$(mkdir -p "$1" && cd "$1" && pwd)
MOTEUR=${MOTEUR:-$(command -v container > /dev/null && echo container || echo podman)}
IMAGE_JAMMY=${IMAGE_JAMMY:-zcsng-build:jammy-amd64}
T=$(mktemp -d "$W/terminal.XXXX")

cat > "$T/zmprov" <<'EOF'
#!/bin/bash
a=("$@"); ldap=0
[ "${a[0]:-}" = -l ] && { ldap=1; a=("${a[@]:1}"); }
if [ ${#a[@]} = 0 ]; then
  if stty -icanon min 1 < /dev/tty 2> /dev/null; then
    read -r line < /dev/tty; echo "lu au terminal : $line"; exit 0
  fi
  while read -r line; do echo "prov> $line"; done
  exit 0
fi
if [ "${a[0]}" = da ] && [ $ldap = 1 ]; then
  printf 'Continue? [Y]es, [N]o: '; read -r r; echo "réponse : ${r:-aucune}"; exit 0
fi
echo "commande : ${a[*]}"
EOF

cat > "$T/essai.py" <<'EOF'
import os, subprocess, sys
sys.path.insert(0, "/w/essais")
import apt, serveur, tiers  # noqa: E402

ok = True
def check(label, cond, detail=""):
    global ok
    print(("ok    " if cond else "ÉCHEC ") + label + ("" if cond else " : " + detail), flush=True)
    ok = ok and cond

check("témoin : l'essai a un terminal", os.isatty(0))
# Control, as deux-facteurs.py started it: sudo -i keeps a terminal (use_pty), and the fake waits there.
try:
    subprocess.run(["sudo", "-u", "zimbra", "-i", "zmprov"], input="ca a@x b\n", capture_output=True, text=True,
                   timeout=8)
    check("témoin : zmprov par sudo -i, sans session à lui, attend au terminal", False, "il a répondu")
except subprocess.TimeoutExpired:
    check("témoin : zmprov par sudo -i, sans session à lui, attend au terminal", True)
cases = [
    ("serveur.zm : zmprov, ses commandes sur l'entrée standard",
     lambda: serveur.zm("zmprov -l", stdin="ca a@x b\n", timeout=8), "prov> ca a@x b"),
    ("serveur.sh en root : zmprov, ses commandes sur l'entrée standard",
     lambda: serveur.sh(["zmprov"], stdin="da a@x\n", timeout=8), "prov> da a@x"),
    ("serveur.zm : une question de zmprov -l da, sans entrée : /dev/null, pas le clavier",
     lambda: serveur.zm("zmprov -l da a@x", timeout=8), "réponse : aucune"),
    ("tiers.run : zmprov, ses commandes sur l'entrée standard",
     lambda: tiers.run(["zmprov"], user="zimbra", stdin="da a@x\n", timeout=8), "prov> da a@x"),
    ("tiers.run en root : une question sans entrée",
     lambda: tiers.run(["zmprov", "-l", "da", "a@x"], timeout=8), "réponse : aucune"),
    ("apt.run : ni terminal, ni clavier",
     lambda: apt.run(["bash", "-c", "( : < /dev/tty ) 2> /dev/null && echo terminal; [ -t 0 ] && echo clavier; echo fin"]),
     "fin"),
]
for label, call, want in cases:
    try:
        code, out = call()
    except subprocess.TimeoutExpired:
        check(label, False, "bloqué, sans réponse en 8 s")
        continue
    lines = out.splitlines()
    good = code == 0 and want in out and not any(l.startswith("lu au terminal") or l in ("terminal", "clavier")
                                                 for l in lines)
    check(label, good, "code %s, %r" % (code, out[-200:]))
print("RÉSULTAT : conforme" if ok else "RÉSULTAT : en échec")
sys.exit(0 if ok else 1)
EOF

cat > "$T/conteneur.sh" <<'EOF'
#!/bin/bash
useradd -m -s /bin/bash zimbra
install -m 755 /w/t/zmprov /usr/local/bin/zmprov
# script's input must not end: at its end, script hands the terminal an end of file. Nobody types: a pipe that stays
# open the time of the essay.
sleep 60 | script -qec "python3 -I /w/t/essai.py" /dev/null
EOF
chmod 755 "$T/conteneur.sh"

if [ "$MOTEUR" = container ]; then
  container run --rm --arch amd64 -u root --volume "$E:/w/essais:ro" --volume "$T:/w/t" "$IMAGE_JAMMY" /w/t/conteneur.sh
else
  podman run --rm --user root --volume "$E:/w/essais:ro" --volume "$T:/w/t" "$IMAGE_JAMMY" /w/t/conteneur.sh
fi 2>&1 | grep -v 'unable to resolve host' | tee "$T/essai.log"
grep -q '^RÉSULTAT : conforme' "$T/essai.log"
