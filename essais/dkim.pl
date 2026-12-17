#!/usr/bin/perl
# Mail::DKIM as amavisd and SpamAssassin use it, for the dkim group of essais/tiers.py. Run with the server's Perl
# modules (PERL5LIB). No network: a fake resolver answers the key queries for example.test.
#   perl dkim.pl amavis                                   what Amavis::DKIM loads
#   perl dkim.pl spamassassin <LOCAL_RULES_DIR> <dir>     the DKIM plugin, as SpamAssassin loads it from there, and
#                                                         whether its ARC checks are on
#   perl dkim.pl rsa <key dir> <bits>                     Mail::DKIM signs with <key dir>/k<bits>.pem, then verifies
#   perl dkim.pl sans-h <key dir>                         signatures made here, without h=, without From in h= or
#                                                         without bh=
# Every mode prints one "label: result" line per check; tiers.py judges them.
use strict;
use warnings;

my ($mode, @args) = @ARGV;
die "expected mode: amavis, spamassassin, rsa or sans-h\n" unless defined $mode;

my $DOMAIN = 'example.test';

sub slurp {
    my ($f) = @_;
    open my $fh, '<:raw', $f or die "$f: $!\n";
    local $/;
    my $d = <$fh>;
    close $fh;
    return $d;
}

sub crlf { my ($t) = @_; $t =~ s/\r?\n/\r\n/g; return $t }

# the error text without Perl's " at FILE line N." tail
sub reason { my ($e) = @_; $e = '' unless defined $e; $e =~ s/\s+at \S+ line \d+.*//s; $e =~ s/\s+/ /g; return $e }

# the version amavisd and SpamAssassin check
sub version_of { my $v = eval { Mail::DKIM::Verifier->VERSION }; return defined $v ? $v : 'absent' }

sub loaded_pk { my @m = sort grep { m{^Crypt/PK/} } keys %INC; return @m ? join(' ', @m) : 'none' }

if ($mode eq 'amavis') {
    # the use Mail::DKIM lines from Amavis::DKIM, with the same minimum versions, then Amavis::DKIM itself (which also
    # needs the rest of amavisd)
    my $lines = eval q{
        use Mail::DKIM::Verifier 0.31;
        use Mail::DKIM::Signer   0.31;
        use Mail::DKIM::TextWrap;
        use Mail::DKIM::Signature;
        use Mail::DKIM::DkSignature;
        1;
    };
    print 'Amavis::DKIM\'s use Mail::DKIM lines: ', ($lines ? 'loaded' : 'error: ' . reason($@)), "\n";
    my $ok = eval { require Amavis::DKIM; 1 };
    print 'Amavis::DKIM: ', ($ok ? 'loaded' : 'error: ' . reason($@)), "\n";
    print 'Mail::DKIM::Verifier: ', version_of(), "\n";
    print 'Crypt::PK loaded: ', loaded_pk(), "\n";
    exit 0;
}

if ($mode eq 'spamassassin') {
    my ($site, $dir) = @args;
    die "spamassassin <LOCAL_RULES_DIR> <dir>\n" unless defined $dir && -d $site && -d $dir;
    mkdir "$dir/regles";
    require Mail::SpamAssassin;
    # the .pre files of $site load the plugins, as for amavisd; no rule file, nothing read from the state directory
    my $sa = Mail::SpamAssassin->new({
        LOCAL_RULES_DIR      => $site,
        LOCAL_STATE_DIR      => $dir,
        rules_filename       => "$dir/regles",
        userprefs_filename   => "$dir/user_prefs",
        home_dir_for_helpers => $dir,
        dont_copy_prefs      => 1,
        local_tests_only     => 1,
    });
    $sa->init(0);
    my ($plugin) = grep { ref($_) eq 'Mail::SpamAssassin::Plugin::DKIM' } @{ $sa->{plugins}{plugins} || [] };
    print 'DKIM plugin: ', ($plugin ? 'loaded' : 'absent'), "\n";
    if ($plugin) {
        # the plugin's own loader: on failure it only logs at debug level and turns the DKIM checks off
        my $on = eval { $plugin->_dkim_load_modules };
        print 'DKIM service: ', (defined $on ? ($on ? 'active' : 'off') : 'error: ' . reason($@)), "\n";
        # the same loader then requires Mail::DKIM::ARC::Verifier: its ARC_* rules hit only when it loads
        print 'ARC: ', ($plugin->{arc_available} ? 'loaded' : 'absent'), "\n";
        print 'Mail::DKIM::Verifier: ', version_of(), "\n";
    }
    $sa->finish;
    exit 0;
}

require Mail::DKIM::DNS;
require Mail::DKIM::PrivateKey;
require Mail::DKIM::Signer;
require Mail::DKIM::Verifier;
require Crypt::OpenSSL::RSA;
require Digest::SHA;
require MIME::Base64;
require Net::DNS;

# publishes s<bits>._domainkey.example.test for each key k<bits>.pem of $dir
sub publish {
    my ($dir, @bits) = @_;
    my %txt;
    for my $b (@bits) {
        my $pem = Crypt::OpenSSL::RSA->new_private_key(slurp("$dir/k$b.pem"))->get_public_key_x509_string;
        $pem =~ s/-----[^-]+-----|\s+//g;
        $txt{"s$b._domainkey.$DOMAIN"} = "v=DKIM1; k=rsa; p=$pem";
    }
    Mail::DKIM::DNS::resolver(FakeResolver->new(\%txt));
}

sub verify {
    my ($message) = @_;
    my $v = Mail::DKIM::Verifier->new;
    $v->PRINT($message);
    $v->CLOSE;
    return $v->result . ' (' . $v->result_detail . ')';
}

print 'Mail::DKIM::Verifier: ', version_of(), "\n";

if ($mode eq 'rsa') {
    my ($dir, $b) = @args;
    publish($dir, $b);
    my $msg = crlf("From: a\@$DOMAIN\nTo: b\@$DOMAIN\nSubject: dkim $b\nDate: Mon, 30 Nov 2026 08:00:00 +0000\n"
        . "Message-ID: <dkim-$b\@$DOMAIN>\n\nBody of the test.\n");
    my $signed = eval {
        my $s = Mail::DKIM::Signer->new(Algorithm => 'rsa-sha256', Method => 'relaxed', Domain => $DOMAIN,
                                        Selector => "s$b", KeyFile => "$dir/k$b.pem");
        $s->PRINT($msg);
        $s->CLOSE;
        $s->signature->as_string . "\r\n" . $msg;
    };
    unless (defined $signed) { print "signed: error (", reason($@), ")\n"; exit 0 }
    print "signed: ", verify($signed), "\n";
    (my $altered = $signed) =~ s/^Body of the test\./Body of the TEST./m;
    print "body altered: ", verify($altered), "\n";
    print 'Crypt::PK loaded: ', loaded_pk(), "\n";
    exit 0;
}

if ($mode eq 'sans-h') {
    my ($dir) = @args;
    publish($dir, 2048);
    my $key  = Mail::DKIM::PrivateKey->load(File => "$dir/k2048.pem");
    my $body = "Body of the test.\r\n";

    # relaxed canonicalization of one unfolded header field (RFC 6376, 3.4.2)
    my $relaxed = sub {
        my ($name, $value) = split /:/, $_[0], 2;
        $name =~ s/[ \t]+$//;
        $value =~ s/[ \t]+/ /g;
        $value =~ s/^ | $//g;
        return lc($name) . ":$value";
    };
    # a relaxed/relaxed rsa-sha256 signature of the fields of $header that $h names; no h= tag when $h is undef, no
    # bh= tag when $no_bh is true
    my $sign = sub {
        my ($header, $h, $no_bh) = @_;
        my %field = map { lc((split /:/, $_, 2)[0]) => $_ } split /\r\n/, $header;
        my $tags = "v=1; a=rsa-sha256; c=relaxed/relaxed; d=$DOMAIN; s=s2048;";
        $tags .= " h=$h;" if defined $h;
        $tags .= ' bh=' . MIME::Base64::encode_base64(Digest::SHA::sha256($body), '') . ';' unless $no_bh;
        $tags .= ' b=';
        my $data = '';
        for my $n (split /:/, defined $h ? lc $h : '') {
            $n =~ s/^\s+|\s+$//g;
            $data .= $relaxed->($field{$n}) . "\r\n" if exists $field{$n};
        }
        $data .= $relaxed->("DKIM-Signature: $tags");
        my $b = MIME::Base64::encode_base64($key->sign_digest('SHA-256', Digest::SHA::sha256($data)), '');
        return "DKIM-Signature: $tags$b\r\n";
    };

    my $header = "From: alice\@$DOMAIN\r\nSubject: hello\r\n";
    my $other  = "From: mallory\@$DOMAIN\r\nSubject: hello\r\n";
    my @cases = (
        ['h=from:subject, signed header',        'from:subject', $header, 0],
        ['h=from:subject, From changed',         'from:subject', $other,  0],
        ['no h=, From changed',                  undef,          $other,  0],
        ['h=subject without From, From changed', 'subject',      $other,  0],
        ['no bh=, signed header',                'from:subject', $header, 1],
    );
    for my $c (@cases) {
        my ($label, $h, $sent, $no_bh) = @$c;
        print "$label: ", verify($sign->($header, $h, $no_bh) . $sent . "\r\n" . $body), "\n";
    }
    exit 0;
}

die "unknown mode: $mode\n";

# Answers TXT queries from a table, NXDOMAIN otherwise (Mail::DKIM::DNS calls the resolver's send).
package FakeResolver;

sub new { my ($class, $txt) = @_; return bless { txt => $txt }, $class }

sub send {
    my ($self, $name, $type) = @_;
    my $p = Net::DNS::Packet->new($name, $type, 'IN');
    $p->header->qr(1);
    my $data = $self->{txt}{ lc $name };
    if (defined $data && $type eq 'TXT') {
        my @strings = unpack '(a250)*', $data;  # TXT strings are at most 255 bytes
        $p->push(answer => Net::DNS::RR->new(name => $name, type => 'TXT', ttl => 300, txtdata => \@strings));
        $p->header->rcode('NOERROR');
    } else {
        $p->header->rcode('NXDOMAIN');
    }
    return $p;
}

sub errorstring { return 'NOERROR' }
