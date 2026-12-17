#!/bin/bash
# Essay of packages 0131: zimbra-perl-timedate moves to 2.36 (Date::Parse, Date::Format and Time::Zone: used by
# cbpolicyd, MailTools, swatchdog and the sample scripts of zm-core-utils). Zimbra's patch of two test files is no longer needed: 2.36
# has the same two changes, so the recipe carries no patch any more. The essay reads the version of the recipe and the pin, loads the
# package the chain built, compares with 2.30 what the dates of the formats of mail and of ISO 8601 give, and plays what Time::Zone
# does with a zone name that is a path.
#   outils/paquets/essais/timedate.sh <packages git tree> <zcs-ng tree> <directory with the 2.36 tarball> <directory with the 2.30 tarball> <the .deb the chain built> [revision, default HEAD]
# Red on the series without 0131 (HEAD~1: 2.30 in the recipe).
set -u
P=$(cd "${1:?packages tree}" && pwd); Z=$(cd "${2:?zcs-ng tree}" && pwd); D=$(cd "${3:?tarball dir}" && pwd); O=$(cd "${4:?old tarball dir}" && pwd); DEB=${5:?deb}; REV=${6:-HEAD}
WANT=2.36
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
nb=0; ko=0
t() { nb=$((nb + 1)); if eval "$2"; then echo "ok    $1"; else ko=$((ko + 1)); echo "ÉCHEC $1"; fi; }
have=$(git -C "$P" show "$REV:perl-versions.def" | awk '$1=="TIMEDATE"{print $3}')
t "the recipe takes TimeDate $WANT (it says: ${have:-nothing})" '[ "$have" = "$WANT" ]'
tar="$D/TimeDate-$WANT.tar.gz"; sum=$(sha256sum "$tar" 2>/dev/null | cut -c1-64)
pin=$(python3 -I -c '
import json,sys
for e in json.load(open(sys.argv[1]))["fichiers"]:
    if e["chemin"].endswith("/TimeDate-" + sys.argv[2] + ".tar.gz"): print(e["sha256"]); break' "$Z/outils/miroir/fichiers.json" "$WANT")
t "the tarball is pinned in fichiers.json, with its sha256" '[ -n "$sum" ] && [ "$sum" = "$pin" ]'
t "the recipe carries no patch of the tests any more" '! git -C "$P" ls-tree -r --name-only "$REV" thirdparty/perl-timedate | grep -q "patches/"'
t "the package is $WANT and depends on zimbra-perl-base only" \
  '[ "$(dpkg-deb -f "$DEB" Version | cut -d- -f1)" = "$WANT" ] && dpkg-deb -f "$DEB" Depends | grep -q zimbra-perl-base'
mkdir -p "$T/new" "$T/old"; dpkg-deb -x "$DEB" "$T/new"; tar -xzf "$O/TimeDate-2.30.tar.gz" -C "$T/old"
LN=$(dirname "$(dirname "$(find "$T/new/opt/zimbra/common/lib/perl5" -name Parse.pm -path '*Date*' | head -n 1)")")
LO="$T/old/TimeDate-2.30/lib"
cat > "$T/cmp.pl" <<'PL'
use strict; use warnings;
use Date::Parse; use Date::Format; use Time::Zone;
$ENV{TZ} = 'UTC';
my %s = (
 rfc2822 => ['Thu, 17 Dec 2026 12:34:56 +0100', 'Thu, 17 Dec 2026 12:34:56 GMT', 'Fri, 1 Jan 2021 00:00:00 -0500', 'Wed, 09 Sep 2015 00:00:00 +0000', 'Sun, 29 Feb 2004 23:59:59 +0200'],
 iso8601 => ['2026-12-17T12:34:56Z', '2026-12-17 12:34:56', '2026-12-17T12:34:56+01:00', '2002-07-22 10:00 +0100', '1999-12-31T23:59:59-0800', '20261217T123456Z'],
 other   => ['17 Dec 2026', 'Dec 17 2026 12:34', '12/17/2026', '17-Dec-2026 12:34:56', 'Dec 17', '1/2/70', '3 Mar 2031 4:05 PM'],
);
for my $k (sort keys %s) { for my $d (@{$s{$k}}) { my $t = str2time($d); print "$k\t$d\t", (defined $t ? $t : 'undef'), "\t", (defined $t ? time2str('%Y-%m-%d %H:%M:%S %z', $t, 'UTC') : ''), "\n" } }
print "fmt\t", time2str('%a, %d %b %Y %T %z', 1797510896, '+0100'), "\n";
print "tzoff\t", (defined tz_offset('CET') ? tz_offset('CET') : 'undef'), "\t", (defined tz_offset('EST') ? tz_offset('EST') : 'undef'), "\n";
PL
perl -I "$LO" "$T/cmp.pl" > "$T/out.old" 2>"$T/err.old"
perl -I "$LN" "$T/cmp.pl" > "$T/out.new" 2>"$T/err.new"
t "the package of the chain loads and Date::Parse says $WANT" 'perl -I "$LN" -MDate::Parse -e "exit(\$Date::Parse::VERSION eq \"$WANT\" ? 0 : 1)"'
same_mail=$(grep -E '^(rfc2822|iso8601|fmt|tzoff)' "$T/out.old" | sort > "$T/a"; grep -E '^(rfc2822|iso8601|fmt|tzoff)' "$T/out.new" | sort > "$T/b"; diff -q "$T/a" "$T/b" >/dev/null && echo yes || echo no)
t "mail and ISO 8601 dates, a formatted date and two zone offsets give the same with 2.30 and with $WANT" '[ "$same_mail" = yes ]'
[ "$same_mail" = yes ] || diff "$T/a" "$T/b" | head -10
echo "-- other formats, 2.30 vs $WANT (information, not a test):"; diff <(grep '^other' "$T/out.old") <(grep '^other' "$T/out.new") | head -12; [ -z "$(diff <(grep '^other' "$T/out.old") <(grep '^other' "$T/out.new"))" ] && echo "   no difference"
# a zone name that is a path is not handed to the C library
mkfifo "$T/fifo"
res=$(timeout 5 perl -I "$LN" -MTime::Zone -e 'my $r = tz_offset($ARGV[0]); print defined $r ? "defined" : "undef"' "$T/fifo" 2>&1); rc=$?
t "tz_offset of a zone name that is the path of a FIFO returns at once ($res, rc $rc)" '[ "$rc" = 0 ] && [ "$res" = undef ]'
echo "timedate : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
