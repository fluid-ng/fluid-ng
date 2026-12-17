#!/bin/bash
# Essays of the Ansible role (installeur/ansible/README.md, « Essais »):
#   installeur/ansible/essais/role.sh <travail>
# 1. The lines of fluid-ng-installer that the role reads to tell a change are still the installer's.
# 2. In a throwaway container of SUITE (noble by default, or jammy), as root, the ansible-core of that release plays
#    every step against faux-installeur (same interface, no Zimbra): guards, refusals, changes, upgrade states, no_log.
# MOTEUR: container (macOS) or podman; IMAGE: the build image of SUITE.
set -uo pipefail
[ $# -eq 1 ] || { sed -n '2,7p' "$0" | sed 's/^# *//'; exit 2; }
E=$(cd "$(dirname "$0")" && pwd); I=$(cd "$E/../.." && pwd)
W=$(mkdir -p "$1" && cd "$1" && pwd)
MOTEUR=${MOTEUR:-$(command -v container > /dev/null && echo container || echo podman)}
SUITE=${SUITE:-noble}
case $SUITE in noble|jammy) ;; *) echo "SUITE : noble ou jammy"; exit 2 ;; esac
IMAGE=${IMAGE:-zcsng-build:$SUITE-amd64}
echec=0

# --- 1. The installer's lines ------------------------------------------------------------------------------------
# Each pattern of fluid_ng__configure_change_lines and fluid_ng__reopen_change_lines, as the installer writes it. The
# firewall loaded says « pare-feu : $fw_said », fw_said being the mail server's rules (all internal ports, or 7073 alone
# with FIREWALL=externe and the MCP gateway, MTA_AUTH_TCP=7073) or the office machine's. The
# access, which step_upgrade relays: « access: » (« accès : » of the installers before) at the start of a line of
# upgrade (or of its summary), and ACCESS in
# etat (ACCES in the French state of the installer of before, which the role reads too).
while IFS= read -r line; do
    if grep -qF -- "$line" "$I/fluid-ng-installer"; then echo "OK    ligne de l'installeur : $line"
    else echo "ÉCHEC ligne de l'installeur absente : $line"; echec=1; fi
done <<'EOF'
say "setting: $attr = ${*:-(empty)}"
say "setting: trusted peers for X-Forwarded-For
say "firewall: $fw_said"
fw_said="internal ports closed to the network
fw_said="internal ports closed to the network, $CONSOLE_TCP open to everyone
fw_said="443 open to OFFICE_CLIENTS only
fw_said="$MTA_AUTH_TCP closed to the network, for the MCP gateway
say "firewall: removed (FIREWALL=no)"
say "firewall: removed (FIREWALL=external)"
say "firewall: removed (FIREWALL=external, no more MCP gateway)
say "module $m: installed"
say "administrators: $((n - l)) account(s) set
say "apt repository: already up to date
say "apt repository: left as it is
say "apt repository: ALERT
say "apt repository: $line"
say "apt repository: $1 written"
say "access: reopened
say "abandoning the upgrade
say "apt timers: put back as before
state_set ACCESS="$s"
say "access: $s"
CHECKS+=("access: $(maintenance_scope)")
EOF

# --- 2. The role in a container --------------------------------------------------------------------------------------
T=$(mktemp -d "$W/role.XXXX")
if [ "$MOTEUR" = container ]; then
  container run --rm --arch amd64 --rosetta -u root --env "SUITE=$SUITE" \
    --volume "$I:/w/installeur:ro" --volume "$T:/w/out" "$IMAGE" /w/installeur/ansible/essais/role-conteneur.sh
else
  podman run --rm --user root --env "SUITE=$SUITE" \
    --volume "$I:/w/installeur:ro" --volume "$T:/w/out" "$IMAGE" /w/installeur/ansible/essais/role-conteneur.sh
fi
rc=$?
echo "journaux : $T"
[ $rc = 0 ] && [ $echec = 0 ]
