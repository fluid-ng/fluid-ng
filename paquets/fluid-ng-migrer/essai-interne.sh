#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Test of the internal renames of fluid-ng-migrer: interne-avant, interne-apres, interne-fin, interne-retour,
# on a made-up module, fluid-ng-essai, in a container as root, with a systemctl of its own that keeps what is active,
# what is enabled and what was called, in order. No systemd: what is tested is the migrer's reading of the table, its
# moves, links and stops, and their order.
#   FLUIDNG_ESSAI_JETABLE=oui bash essai-interne.sh <fluid-ng-migrer>
# One line per check, "ok …" or "FAIL …", then "essai-interne: N ok, M FAIL"; code 0 only without FAIL.
set -u
SRC=${1:?usage: FLUIDNG_ESSAI_JETABLE=oui essai-interne.sh <fluid-ng-migrer>}
[ "${FLUIDNG_ESSAI_JETABLE:-}" = oui ] || { echo "refused: FLUIDNG_ESSAI_JETABLE=oui is missing"; exit 2; }
[ "$(id -u)" = 0 ] || { echo "refused: must run as root"; exit 2; }
[ ! -e /usr/bin/systemctl ] || { echo "refused: this machine has a systemctl: a container without systemd only"; exit 2; }
[ -x "$SRC" ] || { echo "refused: $SRC is not executable"; exit 2; }
P=fluid-ng-essai
MIG=/usr/lib/fluid-ng/fluid-ng-migrer
MEM=/var/lib/fluid-ng/migrer/$P.interne
SYSD=/etc/systemd/system
U=/usr/lib/systemd/system
S=/var/tmp/sc
T=/usr/lib/fluid-ng/noms-internes.tsv   # where the migrator reads its own table (TABLE_PAQUET)
nb=0; ko=0
ok() { nb=$((nb + 1)); echo "ok    $*"; }
ko() { nb=$((nb + 1)); ko=$((ko + 1)); echo "FAIL  $*"; }
faux() { local d=$1; shift; if "$@" > /dev/null 2>&1; then ko "$d"; else ok "$d"; fi; }
lance() { "$MIG" "$@" > "$S/sortie" 2>&1; echo $? > "$S/code"; }
code() { [ "$(cat "$S/code")" = "$1" ]; }
dit() { grep -qF -- "$1" "$S/sortie"; }
trace() { cat "$S/trace" 2> /dev/null | tr '\n' ';'; }

mkdir -p /run/systemd/system "$(dirname "$MIG")" "$S/actif" "$U" "$SYSD" /usr/lib/$P /var/lib/fluid-ng
install -m 0755 "$SRC" "$MIG"
cat > /usr/bin/systemctl <<'STUB'
#!/bin/bash
# the test's systemctl: $S/actif/<unit> = running; $S/trace = the calls that change something, in order;
# start refuses a unit with no file (exit 5, as systemd does). enable follows WantedBy= of the unit file.
S=/var/tmp/sc
c=$1; shift
[ "${1:-}" != -- ] || shift
case $c in
  is-active) [ -e "$S/actif/$1" ] && echo active || { echo inactive; exit 3; } ;;
  start) for u; do [ -e "/usr/lib/systemd/system/$u" ] || { echo "Unit $u not found." >&2; exit 5; }
      touch "$S/actif/$u"; echo "start $u" >> "$S/trace"; done ;;
  stop) for u; do rm -f "$S/actif/$u"; echo "stop $u" >> "$S/trace"; done ;;
  enable) for u; do w=$(sed -n 's/^WantedBy=//p' "/usr/lib/systemd/system/$u" 2> /dev/null | head -n 1)
      [ -n "$w" ] || exit 1; mkdir -p "/etc/systemd/system/$w.wants"; ln -sf "/usr/lib/systemd/system/$u" "/etc/systemd/system/$w.wants/$u"
      echo "enable $u" >> "$S/trace"; done ;;
  disable) for u; do [ -e "/usr/lib/systemd/system/$u" ] || { echo "Failed to disable unit: Unit file $u does not exist." >&2; exit 1; }
      rm -f /etc/systemd/system/*.wants/"$u"; echo "disable $u" >> "$S/trace"; done ;;
  daemon-reload) echo daemon-reload >> "$S/trace" ;;
  list-units) shift 4; [ "${1:-}" != -- ] || shift; pat=${*:-*}; for f in "$S"/actif/*; do [ -e "$f" ] || continue; n=${f##*/}; case $n in $pat) echo "$n loaded active running x" ;; esac; done ;;
esac
exit 0
STUB
chmod 0755 /usr/bin/systemctl

unite() { printf '[Unit]\nDescription=essai\n[Install]\nWantedBy=%s\n' "$2" > "$U/$1"; }
vieux() {
  rm -rf "${S:?}/actif" "${S:?}/trace" /var/lib/fluid-ng/migrer "${SYSD:?}"/*.wants "${SYSD:?}"/*.d "${U:?}"/fluid-ng-essai* "/usr/lib/${P:?}"/fluid-ng-essai*
  mkdir -p "$S/actif" "$SYSD/sockets.target.wants" "$SYSD/multi-user.target.wants"
  unite fluid-ng-essai.service multi-user.target
  unite fluid-ng-essai-defi.socket sockets.target
  unite fluid-ng-essai-gestes.socket sockets.target
  unite fluid-ng-essai-gestes@.service sockets.target
  for u in fluid-ng-essai-defi.socket fluid-ng-essai-gestes.socket; do
    ln -s "$U/$u" "$SYSD/sockets.target.wants/$u"; touch "$S/actif/$u"
  done
  ln -s "$U/fluid-ng-essai.service" "$SYSD/multi-user.target.wants/fluid-ng-essai.service"; touch "$S/actif/fluid-ng-essai.service"
  mkdir -p "$SYSD/fluid-ng-essai-defi.socket.d" "$SYSD/fluid-ng-essai-gestes@.service.d"
  echo "[Socket]" > "$SYSD/fluid-ng-essai-defi.socket.d/admin.conf"
  echo "[Service]" > "$SYSD/fluid-ng-essai-gestes@.service.d/admin.conf"
  printf '#x\n#kind\told\tnew\nunité\tfluid-ng-essai-defi.socket\tfluid-ng-essai-challenge.socket\nunité\tfluid-ng-essai-gestes.socket\tfluid-ng-essai-actions.socket\nunité\tfluid-ng-essai-gestes@.service\tfluid-ng-essai-actions@.service\nbinaire\tfluid-ng-essai-gestes\tfluid-ng-essai-actions\ngarde\tStateDirectory fluid-ng-essai-gestes\tStateDirectory fluid-ng-essai-gestes\nunité\tfluid-ng-autre-x.socket\tfluid-ng-autre-y.socket\n' > "$T"
  chown root:root "$T"; chmod 0644 "$T"
  touch /usr/lib/$P/fluid-ng-essai-gestes
}
# dpkg: the old unit files and binary leave, the new ones arrive
dpkg_pose() {
  rm -f "$U/fluid-ng-essai-defi.socket" "$U/fluid-ng-essai-gestes.socket" "$U/fluid-ng-essai-gestes@.service" /usr/lib/$P/fluid-ng-essai-gestes
  unite fluid-ng-essai-challenge.socket sockets.target
  unite fluid-ng-essai-actions.socket sockets.target
  unite fluid-ng-essai-actions@.service sockets.target
  touch /usr/lib/$P/fluid-ng-essai-actions
}

vieux
lance interne-avant $P $T
code 0 && ok "avant: code 0" || ko "avant: code $(cat "$S/code")"
[ -f "$SYSD/fluid-ng-essai-challenge.socket.d/admin.conf" ] && [ ! -e "$SYSD/fluid-ng-essai-defi.socket.d" ] \
  && ok "avant: the socket's drop-in follows its new name" || ko "avant: socket drop-in"
[ -f "$SYSD/fluid-ng-essai-actions@.service.d/admin.conf" ] && [ ! -e "$SYSD/fluid-ng-essai-gestes@.service.d" ] \
  && ok "avant: the template's drop-in follows its new name" || ko "avant: template drop-in"
grep -qx 'a fluid-ng-essai-defi.socket' "$MEM" && grep -qx 'a fluid-ng-essai-gestes.socket' "$MEM" && ! grep -q 'a fluid-ng-essai.service' "$MEM" \
  && ok "avant: the running old units are noted, and only the renamed ones" || ko "avant: memory $(tr '\n' ';' < "$MEM")"
[ "$(grep -c '^l ' "$MEM")" = 2 ] && ok "avant: the two enablement links are noted" || ko "avant: links"
faux "avant: a unit of another module in the table is not read" grep -q autre "$MEM"
lance interne-avant $P $T
code 0 && [ "$(grep -c '^d ' "$MEM")" = 2 ] && ok "avant, again: nothing is done or lost" || ko "avant, again"

dpkg_pose
lance interne-apres $P $T
code 0 && ok "apres: code 0" || ko "apres: code $(cat "$S/code")"
[ ! -L "$SYSD/sockets.target.wants/fluid-ng-essai-defi.socket" ] && [ ! -L "$SYSD/sockets.target.wants/fluid-ng-essai-gestes.socket" ] \
  && ok "apres: the old enablement links are gone" || ko "apres: old links remain"
[ -L "$SYSD/sockets.target.wants/fluid-ng-essai-challenge.socket" ] && [ -L "$SYSD/sockets.target.wants/fluid-ng-essai-actions.socket" ] \
  && ok "apres: the new units are enabled where the old were" || ko "apres: new links $(trace)"
[ -L "$SYSD/multi-user.target.wants/fluid-ng-essai.service" ] && ok "apres: a unit that keeps its name is not touched" || ko "apres: service link"
[ "$(readlink /usr/lib/$P/fluid-ng-essai-gestes)" = fluid-ng-essai-actions ] && ok "apres: the old binary name is a link to the new one" || ko "apres: binary link"
trace | grep -q 'daemon-reload' && ok "apres: daemon-reload" || ko "apres: no daemon-reload"

# the module's configuration starts the new units; the old ones are still there
touch "$S/actif/fluid-ng-essai-challenge.socket" "$S/actif/fluid-ng-essai-actions.socket"
: > "$S/trace"
lance interne-fin $P $T
code 0 && ok "fin: code 0" || ko "fin: code $(cat "$S/code")"
[ ! -e "$S/actif/fluid-ng-essai-defi.socket" ] && [ ! -e "$S/actif/fluid-ng-essai-gestes.socket" ] && ok "fin: the old sockets are stopped" || ko "fin: old sockets run"
[ -e "$S/actif/fluid-ng-essai-challenge.socket" ] && [ -e "$S/actif/fluid-ng-essai-actions.socket" ] && [ -e "$S/actif/fluid-ng-essai.service" ] \
  && ok "fin: the new sockets and the service that keeps its name still run" || ko "fin: something was stopped that must run"
[ ! -L /usr/lib/$P/fluid-ng-essai-gestes ] && ok "fin: the binary link is removed" || ko "fin: binary link"
grep -qx 'etat fin' "$MEM" && ok "fin: state fin" || ko "fin: state"
: > "$S/trace"
lance interne-fin $P $T
code 0 && dit "nothing to do" && [ -z "$(trace)" ] && ok "fin, again: nothing is done" || ko "fin, again: $(trace)"

# the module's configuration failed: no new socket runs. interne-fin starts nothing, and keeps the old ones, which are the
# ones the proxy's route still reaches (r2 of the review).
vieux; lance interne-avant $P $T; dpkg_pose; lance interne-apres $P $T
: > "$S/trace"
lance interne-fin $P $T
code 2 && ok "fin, no new socket running: code 2" || ko "fin, new sockets off: code $(cat "$S/code")"
[ -e "$S/actif/fluid-ng-essai-defi.socket" ] && [ -e "$S/actif/fluid-ng-essai-gestes.socket" ] && ok "fin, no new socket running: the old ones are kept (the challenge keeps its door)" || ko "fin: an old socket was stopped"
! grep -q '^start' "$S/trace" && ok "fin starts nothing" || ko "fin started: $(trace)"
dit "run again: /usr/lib/fluid-ng/fluid-ng-migrer interne-fin $P $T" && ok "fin, a new unit that does not run: the message gives the whole path of the migrator (it is not in the PATH)" || ko "fin: the message has no whole path"
grep -qx 'etat apres' "$MEM" && ok "fin, refused: still in state apres, to run again" || ko "fin, refused: state"
# the configuration then runs: one of the two new sockets listens
touch "$S/actif/fluid-ng-essai-actions.socket"
lance interne-fin $P $T
code 2 && [ -e "$S/actif/fluid-ng-essai-defi.socket" ] && [ ! -e "$S/actif/fluid-ng-essai-gestes.socket" ] && ok "fin, one pair ready: only that pair's old socket stops" || ko "fin, one pair: code $(cat "$S/code")"
touch "$S/actif/fluid-ng-essai-challenge.socket"
lance interne-fin $P $T
code 0 && [ ! -e "$S/actif/fluid-ng-essai-defi.socket" ] && grep -qx 'etat fin' "$MEM" && ok "fin, both new sockets running: done" || ko "fin, again: code $(cat "$S/code")"

# the way back, after apres
vieux; lance interne-avant $P $T; dpkg_pose; lance interne-apres $P $T
touch "$S/actif/fluid-ng-essai-challenge.socket" "$S/actif/fluid-ng-essai-actions.socket"
lance interne-retour $P $T
code 0 && ok "retour: code 0" || ko "retour: code $(cat "$S/code")"
[ ! -e "$S/actif/fluid-ng-essai-challenge.socket" ] && [ ! -e "$S/actif/fluid-ng-essai-actions.socket" ] && ok "retour: the new sockets are stopped" || ko "retour: new sockets run"
[ -L "$SYSD/sockets.target.wants/fluid-ng-essai-defi.socket" ] && [ ! -e "$SYSD/sockets.target.wants/fluid-ng-essai-challenge.socket" ] \
  && ok "retour: the old links are made again, the new ones gone" || ko "retour: links"
[ -d "$SYSD/fluid-ng-essai-defi.socket.d" ] && [ ! -e "$SYSD/fluid-ng-essai-challenge.socket.d" ] && ok "retour: the drop-ins have their old names again" || ko "retour: drop-ins"
[ ! -L /usr/lib/$P/fluid-ng-essai-gestes ] && ok "retour: the binary link is removed" || ko "retour: binary link"

# 0.1.4 : a reinstallation, with no old unit running, makes no link of the old binary name (and says nothing of an old unit loaded)
vieux; rm -f "$S"/actif/*; touch "$S/actif/fluid-ng-essai.service"
lance interne-avant $P $T; dpkg_pose; lance interne-apres $P $T
code 0 && [ ! -L /usr/lib/$P/fluid-ng-essai-gestes ] && ! dit "still loaded" && ok "apres, nothing of the old running (a reinstallation): no link of the old binary, no message about an old unit" \
  || ko "apres, reinstallation: link or message ($(cat "$S/sortie" | tr '\n' ' '))"
grep -qx 'etat apres' "$MEM" && ok "apres, reinstallation: state apres" || ko "apres, reinstallation: state"

# 0.1.4 : interne-retour, then interne-apres: the new units are enabled again where the old were
vieux; lance interne-avant $P $T; dpkg_pose; lance interne-apres $P $T
touch "$S/actif/fluid-ng-essai-challenge.socket" "$S/actif/fluid-ng-essai-actions.socket"
lance interne-retour $P $T
: > "$S/trace"
lance interne-apres $P $T
code 0 && dit "taken up again" && [ -L "$SYSD/sockets.target.wants/fluid-ng-essai-challenge.socket" ] && [ -L "$SYSD/sockets.target.wants/fluid-ng-essai-actions.socket" ] \
  && [ ! -L "$SYSD/sockets.target.wants/fluid-ng-essai-defi.socket" ] && grep -qx 'etat apres' "$MEM" \
  && ok "retour alone, then apres: the new units are enabled again, the old links gone, state apres" || ko "retour then apres: code $(cat "$S/code") $(trace)"
[ -f "$SYSD/fluid-ng-essai-challenge.socket.d/admin.conf" ] && [ ! -e "$SYSD/fluid-ng-essai-defi.socket.d" ] && [ -f "$SYSD/fluid-ng-essai-actions@.service.d/admin.conf" ] \
  && ok "retour alone, then apres: the administrator's drop-ins are under the new names again" || ko "retour then apres: drop-ins under $(ls "$SYSD" | grep '\.d$' | tr '\n' ' ')"
touch "$S/actif/fluid-ng-essai-challenge.socket" "$S/actif/fluid-ng-essai-actions.socket"
lance interne-fin $P $T
code 0 && grep -qx 'etat fin' "$MEM" && ok "...then fin: done" || ko "retour, apres, fin: code $(cat "$S/code")"

# 0.1.4 : retour, then apres with a new drop-in directory already there: refused, nothing moved
vieux; lance interne-avant $P $T; dpkg_pose; lance interne-apres $P $T; lance interne-retour $P $T
mkdir -p "$SYSD/fluid-ng-essai-challenge.socket.d"
lance interne-apres $P $T
code 1 && [ -d "$SYSD/fluid-ng-essai-defi.socket.d" ] && ok "retour then apres: a new drop-in directory already there: refused, nothing moved" || ko "retour then apres, refusal: code $(cat "$S/code")"

# 0.1.4 : the way back after the old package came back (the new unit files are gone, the new units still loaded, links dangling)
vieux; lance interne-avant $P $T; dpkg_pose; lance interne-apres $P $T
touch "$S/actif/fluid-ng-essai-challenge.socket" "$S/actif/fluid-ng-essai-actions.socket"
rm -f "$U/fluid-ng-essai-challenge.socket" "$U/fluid-ng-essai-actions.socket" "$U/fluid-ng-essai-actions@.service"
unite fluid-ng-essai-defi.socket sockets.target; unite fluid-ng-essai-gestes.socket sockets.target; unite fluid-ng-essai-gestes@.service sockets.target
lance interne-retour $P $T
code 0 && ok "retour, the new unit files gone: code 0" || ko "retour, files gone: code $(cat "$S/code"): $(tail -n 2 "$S/sortie" | tr '\n' ' ')"
[ ! -e "$S/actif/fluid-ng-essai-challenge.socket" ] && [ ! -e "$S/actif/fluid-ng-essai-actions.socket" ] && ok "retour, the new unit files gone: the new units, loaded without their file, are stopped" || ko "retour: new units still running"
[ ! -L "$SYSD/sockets.target.wants/fluid-ng-essai-challenge.socket" ] && [ ! -L "$SYSD/sockets.target.wants/fluid-ng-essai-actions.socket" ] \
  && [ -L "$SYSD/sockets.target.wants/fluid-ng-essai-defi.socket" ] && ok "retour, the new unit files gone: the links of the new names are taken away by their path, those of the old are made again" \
  || ko "retour: links $(ls -l "$SYSD"/sockets.target.wants | tr '\n' ' ')"

# refusals change nothing
vieux
mkdir -p "$SYSD/fluid-ng-essai-challenge.socket.d"
lance interne-avant $P $T
code 1 && [ -d "$SYSD/fluid-ng-essai-defi.socket.d" ] && [ ! -e "$MEM" ] && ok "avant: a new drop-in directory already there: refused, nothing moved, nothing written" || ko "avant: refusal code $(cat "$S/code")"
vieux; chmod 0666 "$T"; chown 1000:1000 "$T"
lance interne-avant $P $T
code 1 && ok "avant: a table that is not root's: refused" || ko "avant: table owner, code $(cat "$S/code")"
vieux; printf 'unité\tfluid-ng-essai-defi.socket\t../x.socket\n' > "$T"
lance interne-avant $P $T
code 1 && ok "avant: a name with a path: refused" || ko "avant: bad name, code $(cat "$S/code")"
vieux; printf 'unité\tfluid-ng-essai-gestes@.service\tfluid-ng-essai-actions.service\n' > "$T"
lance interne-avant $P $T
code 1 && ok "avant: a template renamed to a plain unit: refused" || ko "avant: template, code $(cat "$S/code")"
# first installation: no memory, nothing to do
vieux
lance interne-apres $P $T; code 0 && dit "nothing to do" && ok "apres without avant (first installation): nothing to do" || ko "apres without avant"
lance interne-fin $P $T; code 0 && dit "nothing to do" && ok "fin without avant (first installation): nothing to do" || ko "fin without avant"

# A server that jumps from a GA before #286 (r1 of the review): the module runs under zcs-ng-* names, and global, avant and apres
# of the renaming GA take it to the names of the table, not to the fluid-ng-* names the package no longer ships.
vieux
rm -f "$U"/fluid-ng-essai* "$SYSD"/sockets.target.wants/* "$SYSD"/multi-user.target.wants/* /usr/lib/$P/fluid-ng-essai-gestes
rm -rf "${SYSD:?}"/*.d "${S:?}/actif"; mkdir -p "$S/actif"
for u in zcs-ng-essai.service zcs-ng-essai-defi.socket zcs-ng-essai-gestes.socket; do
  case $u in *.service) w=multi-user.target ;; *) w=sockets.target ;; esac
  unite "$u" "$w"; ln -s "$U/$u" "$SYSD/$w.wants/$u"; touch "$S/actif/$u"
done
lance global
code 0 && ok "jump: global" || ko "jump: global code $(cat "$S/code"): $(tail -n 2 "$S/sortie" | tr '\n' ' ')"
lance avant $P --unite zcs-ng-essai.service --unite zcs-ng-essai-defi.socket --unite zcs-ng-essai-gestes.socket
code 0 && ok "jump: avant" || ko "jump: avant code $(cat "$S/code"): $(tail -n 2 "$S/sortie" | tr '\n' ' ')"
lance interne-avant $P $T
code 0 && ok "jump: interne-avant" || ko "jump: interne-avant code $(cat "$S/code")"
# dpkg: the old units go, the new ones come
rm -f "$U/zcs-ng-essai.service" "$U/zcs-ng-essai-defi.socket" "$U/zcs-ng-essai-gestes.socket"
unite fluid-ng-essai.service multi-user.target; unite fluid-ng-essai-challenge.socket sockets.target; unite fluid-ng-essai-actions.socket sockets.target
: > "$S/trace"
lance apres $P
code 0 && ok "jump: apres (the units it restarts exist)" || ko "jump: apres code $(cat "$S/code"): $(tail -n 3 "$S/sortie" | tr '\n' ' ')"
[ -e "$S/actif/fluid-ng-essai-challenge.socket" ] && [ -e "$S/actif/fluid-ng-essai-actions.socket" ] && [ -e "$S/actif/fluid-ng-essai.service" ] \
  && ok "jump: the three units run under their names of the table" || ko "jump: $(trace)"
[ -L "$SYSD/sockets.target.wants/fluid-ng-essai-challenge.socket" ] && [ -L "$SYSD/sockets.target.wants/fluid-ng-essai-actions.socket" ] \
  && [ ! -e "$SYSD/sockets.target.wants/fluid-ng-essai-defi.socket" ] && [ ! -L "$SYSD/sockets.target.wants/fluid-ng-essai-gestes.socket" ] \
  && ok "jump: the links made again are those of the table, none dead" || ko "jump: links $(ls "$SYSD"/sockets.target.wants | tr '\n' ' ')"
lance interne-apres $P $T; code 0 && ok "jump: interne-apres" || ko "jump: interne-apres code $(cat "$S/code")"
lance interne-fin $P $T
code 0 && ok "jump: interne-fin: nothing was running under the old names of the table, nothing to stop" || ko "jump: interne-fin code $(cat "$S/code")"

echo "essai-interne: $((nb - ko)) ok, $ko FAIL"
[ "$ko" = 0 ]
