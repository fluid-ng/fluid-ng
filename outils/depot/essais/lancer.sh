#!/bin/bash
# Tests of the apt repository without VM (docs/fabrication.md, 'Apt repository'):
#   outils/depot/essais/lancer.sh <work directory> [<Util/ of zm-build with patch 0005>]
# 1. dummy packages, built in the jammy build image (paquets.sh);
# 2. publications with throwaway keys, on this machine (publier.sh: gpg, and Python 3.14+ or dpkg-deb);
# 3. apt in a jammy and a noble container without network (apt.sh); given the Util/ directory, also
#    zcsngConfigureApt and the installer's apt_repository.
# MOTEUR: container (macOS, by default when present) or podman. IMAGE_JAMMY, IMAGE_NOBLE: the build images.
# GNUPG_SOCKETS: a short directory for the gpg-agent sockets (default: a new one under /tmp).
set -uo pipefail
[ $# -ge 1 ] || { sed -n '2,9p' "$0" | sed 's/^# *//'; exit 2; }
E=$(cd "$(dirname "$0")" && pwd); Z=$(cd "$E/../../.." && pwd)
W=$(mkdir -p "$1" && cd "$1" && pwd); U=${2:+$(cd "$2" && pwd)}
MOTEUR=${MOTEUR:-$(command -v container > /dev/null && echo container || echo podman)}
IMAGE_JAMMY=${IMAGE_JAMMY:-fluid-ng-build:jammy-amd64}; IMAGE_NOBLE=${IMAGE_NOBLE:-fluid-ng-build:noble-amd64}

run() { # run <image> <volume>... -- <command>...
  local image=$1 vols=(); shift
  while [ "$1" != -- ]; do vols+=(--volume "$1"); shift; done; shift
  if [ "$MOTEUR" = container ]; then
    container run --rm --arch amd64 --rosetta --network none --memory 2g "${vols[@]}" "$image" "$@"
  else  # rootless podman: the image's build user (1001) is the caller on the host
    podman run --rm --network none --userns=keep-id:uid=1001,gid=1001 "${vols[@]}" "$image" "$@"
  fi
}

[ -d "$W/debs" ] || { mkdir -p "$W/debs"; run "$IMAGE_JAMMY" "$E:/w/scripts:ro" "$W/debs:/w/out" -- /w/scripts/paquets.sh; } \
  || { echo "fake packages: failed"; exit 1; }
bash "$E/publier.sh" "$W"; rc=$?
RUN=$(cat "$W/dernier-essai.txt")
for suite in jammy noble; do
  first=$(python3 -I -c 'import json, sys
for l in open(sys.argv[1]):
    d = json.loads(l)
    if d["suite"] == sys.argv[2]:
        print(d["passe"]); break' "$RUN/depot/journal.jsonl" "$suite")
  image=$IMAGE_JAMMY; [ "$suite" = noble ] && image=$IMAGE_NOBLE
  vols=("$E:/w/scripts:ro" "$RUN/depot:/w/depot:ro" "$RUN/cles:/w/cles:ro" "$Z/installeur:/w/inst:ro" "$Z/essais:/w/essais:ro")
  [ -n "$U" ] && vols+=("$U:/w/util:ro")
  [ -d "$RUN/depot-essai" ] && vols+=("$RUN/depot-essai:/w/depot-essai:ro")
  [ -d "$RUN/depot-origine" ] && vols+=("$RUN/depot-origine:/w/depot-origine:ro")
  run "$image" "${vols[@]}" -- /w/scripts/apt.sh "$suite" "$first" "$(cat "$RUN/instantane-trousseau-v1.txt" 2>/dev/null)" 2>&1 | grep -v '^\[' | tee "$RUN/apt-$suite.txt"
  [ "${PIPESTATUS[0]}" = 0 ] || rc=1
done
[ $rc = 0 ] && echo "REPOSITORY TESTS: pass ($RUN)" || echo "REPOSITORY TESTS: fail ($RUN)"
exit $rc
