#!/bin/bash
# Essay of packages 0132: SpamAssassin of the chain depends on zimbra-perl-mail-spf. With Mail-SPF 3.20261105, its SPF tests
# (SPF_PASS, SPF_FAIL) fire on a message whose last external relay is, or is not, allowed by the SPF record of the sender's domain.
# The essay runs Mail::SpamAssassin of the chain (zimbra-perl-mail-spamassassin, its rules) with the zimbra-perl modules of the chain and
# the package of Mail-SPF the chain built, in the system perl, against a small local name server (the zone has one SPF record).
#   outils/paquets/essais/mail-spf-spamassassin.sh <pool of the chain: .../depot/pool> <the zimbra-perl-mail-spf .deb the chain built>
# Throwaway container, root. A non-regression essay, not a red/green one: SpamAssassin of the chain gives SPF_PASS and SPF_FAIL with the
# package of 2.9.0 (the old .deb as second argument, the one of GA 153) as it does with 3.20261105, and both runs must be green. What is
# red with 2.9.0 is only the version (v2.009 against v3.20261105), checked by mail-spf.sh.
set -u
POOL=$(cd "${1:?pool}" && pwd); DEB=${2:?deb}
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
X="$T/x"; mkdir -p "$X"
for d in "$POOL"/zimbra-perl*; do
  f=$(ls "$d"/*.deb 2>/dev/null | grep -v -e '-dbg' -e '-dev' | sort -V | tail -n 1); [ -n "$f" ] && dpkg-deb -x "$f" "$X"
done
dpkg-deb -x "$(ls "$POOL"/zimbra-spamassassin-rules/*.deb | sort -V | tail -n 1)" "$X"
rm -rf "$X/opt/zimbra/common/lib/perl5/Mail/SPF" "$X/opt/zimbra/common/lib/perl5/Mail/SPF.pm"
dpkg-deb -x "$DEB" "$X"
L="$X/opt/zimbra/common/lib/perl5"; ARCH=$(find "$L" -maxdepth 1 -type d -name '*linux*' | head -n 1)
INC="-I $L -I $ARCH"
cat > "$T/sa.pl" <<'PL'
use strict; use warnings;
use Mail::SpamAssassin; use Mail::SPF; use Net::DNS::Nameserver;
my $port = 15354;
my $zone = qq(\$ORIGIN example.net.\n\@ IN SOA mname rname 2026 2h 1h 2w 1h\n\@ IN TXT "v=spf1 ip4:192.0.2.0/24 -all"\n);
open my $zfh, '<', \$zone or die "zone: $!";
my $ns = Net::DNS::Nameserver->new(LocalAddr => ['127.0.0.1'], LocalPort => $port, Verbose => 0, ZoneFile => $zfh) or die "name server: $!";
$ns->start_server(60); sleep 2;
my $rules = $ARGV[0];
my $sa = Mail::SpamAssassin->new({
  rules_filename => $rules, local_tests_only => 0, dont_copy_prefs => 1, site_rules_filename => '/nonexistent',
  userprefs_filename => '/nonexistent', userstate_dir => $ARGV[1], require_rules => 1,
  pre_config_text => "dns_server 127.0.0.1:$port\ndns_available yes\nskip_rbl_checks 1\nuse_bayes 0\nuse_auto_welcomelist 0\ntrusted_networks 127.0.0.1\nuse_razor2 0\nuse_pyzor 0\nuse_dcc 0\n",
});
$sa->compile_now(0, 1);
my @out;
for my $ip ('192.0.2.5', '198.51.100.9') {
  my $msg = "Return-Path: <user\@example.net>\nReceived: from mail.example.net (mail.example.net [$ip])\n\tby mx.test.invalid with ESMTP id 1 for <dest\@test.invalid>;\n\tFri, 18 Dec 2026 07:00:00 +0000\nFrom: user\@example.net\nTo: dest\@test.invalid\nSubject: essai\nDate: Fri, 18 Dec 2026 07:00:00 +0000\nMessage-ID: <1\@example.net>\n\ncorps\n";
  my $st = $sa->check_message_text($msg);
  my %hit = map { $_ => 1 } split /,/, $st->get_names_of_tests_hit;
  push @out, "$ip=" . join('+', grep { /^SPF_/ } sort keys %hit);
  $st->finish;
}
print "Mail::SPF $Mail::SPF::Server::VERSION SpamAssassin $Mail::SpamAssassin::VERSION: ", join(' ', @out), "\n";
$ns->stop_server;
PL
# the .pre files (the plugins) and the rules are shipped apart: one directory, as SpamAssassin reads it
RULES="$T/rules"; ST="$T/state"; mkdir -p "$ST" "$RULES"
cp "$X"/opt/zimbra/data/spamassassin/rules/* "$X"/opt/zimbra/data/spamassassin/localrules/* "$RULES"/
out=$(timeout 300 perl $INC "$T/sa.pl" "$RULES" "$ST" 2>&1 | tail -n 3)
echo "$out"
nb=1; ko=0
if [[ "$out" =~ 192\.0\.2\.5=[A-Z_+]*SPF_PASS ]] && [[ "$out" =~ 198\.51\.100\.9=[A-Z_+]*SPF_FAIL ]]; then
  echo "ok    SpamAssassin of the chain: SPF_PASS for an allowed relay, SPF_FAIL for another, with this Mail::SPF"
else
  ko=1; echo "ÉCHEC SpamAssassin of the chain: SPF_PASS and SPF_FAIL"
fi
echo "mail-spf-spamassassin : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
