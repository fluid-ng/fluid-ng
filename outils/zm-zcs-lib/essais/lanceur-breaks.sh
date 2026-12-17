cd /srv/travail/essai-breaks
cp /srv/travail/machines-9211/construction/jammy/zm-zcs-lib/build/dist/u22/zimbra-mbox-store-libs_*.deb libs-9211.deb
cp /srv/travail/machines-9212/construction/jammy/zm-zcs-lib/build/dist/u22/zimbra-mbox-store-libs_*.deb libs-9212.deb
NEW=10.1.21.1797591600-1.u22+zcsng1; OLD=10.1.21.1797284117-1.u22+zcsng1
for v in 9211 9212; do
  echo "=================== libs de la $v (sha256 $(sha256sum libs-$v.deb | cut -d' ' -f1))"
  podman run --rm --user root -v /srv/travail/essai-breaks:/t:ro docker.io/library/ubuntu:22.04 true 2>/dev/null
  podman run --rm --user root -v /srv/travail/essai-breaks:/t:ro localhost/zcsng-build-jammy bash /t/breaks-essai.sh /t/libs-$v.deb $NEW $OLD 2>&1
  echo "code $?"
done
