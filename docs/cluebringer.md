# cluebringer (policyd v2): review

Review of 2026-11-09, requested after batch 14. Nothing is changed: neither the recipe nor the installer. The decision
is still to be made.

**Sources read**:
- the source our recipe builds (patch 0042), policyd 2.1 at commit `cf484f1b`: `cbp/modules/`,
  `database/*.tsql`;
- zm-build 10.1.21 (`zmsetup.pl`), zm-core-utils 10.1.21 (`zmcbpolicydctl`, `zmcbpolicydinit`);
- zm-mta 10.1.10 (`cbpolicyd.conf.in`, `zmconfigd/*.cf`), zm-ldap-utilities 10.1.0 (`conf/zmconfigd.cf`);
- the `zimbraCBPolicyd*` attributes of `zimbra-attrs.xml` (zm-mailbox 10.1.21);
- our `thirdparty/cluebringer` recipe, and our installer.

## In short

- **Off by default**, at Zimbra as at our side. It is turned on through an LDAP service, not by installation.
- **When on, only one module is active**: Quotas. It only carries limits on the sample policy "Test",
  which targets only `@example.net` senders: in practice, nothing is limited.
- **What it provides** is partly done in Postfix and in SpamAssassin. Only per-sender-account quotas,
  which serve to slow down a stolen account, have no ready-made equivalent.
- **Upstream is archived.** Every fix is ours, over about 4,000 lines of Perl for the modules alone, and over
  its dependencies.
- **Recommendation**: keep it off and do not offer it, keep it for the servers that already use it, and
  prepare a replacement limited to sending quotas. See "Recommendation".

## Is it active by default, and how is it turned on?

- `zmsetup.pl` sets `RUNCBPOLICYD="no"` on every new installation. On an upgrade, it keeps the server's state
  (`isServiceEnabled("cbpolicyd")`).
- Our installer passes `RUNCBPOLICYD="no"` in the `install.sh` answers. An upgrade keeps what the
  server had.
- The package is nonetheless installed wherever the MTA is: `zimbra-mta-components` depends on `zimbra-cluebringer`.
  The code is therefore present, but it does not run.
- To turn it on, `cbpolicyd` must be added to `zimbraServiceEnabled` on the MTA server. Then:
  - `zmcbpolicydctl start` creates the database on first start (`zmcbpolicydinit`). It is SQLite, in
    `/opt/zimbra/data/cbpolicyd/db/cbpolicyd.sqlitedb`, and takes the `database/*.tsql` templates, examples included.
    All Zimbra domains are added to the `internal_domains` group;
  - zmconfigd adds `check_policy_service inet:localhost:10031` to `smtpd_sender_restrictions`,
    `smtpd_recipient_restrictions` and `smtpd_end_of_data_restrictions` of Postfix (`zmconfigd.cf`, section
    `cbpolicyd`). Without the service, these three lists query nothing.
- cbpolicyd only listens on `127.0.0.1:10031` (patch 0003 of zm-mta). The web interface files (`webui/`, in PHP) were
  shipped in `/opt/zimbra/common/share/webui`, but no server served them: they are no longer shipped (patch 0128 of the
  packages).

## Which modules run in the shipped configuration?

`cbpolicyd.conf.in` loads all eight modules: Core, AccessControl, Accounting, Amavis, CheckHelo, CheckSPF,
Greylisting and Quotas. Each is only activated if its LDAP attribute is true:

| Module | Attribute | Default |
|---|---|---|
| AccessControl | `zimbraCBPolicydAccessControlEnabled` | FALSE |
| Accounting | `zimbraCBPolicydAccountingEnabled` | FALSE |
| Amavis | `zimbraCBPolicydAmavisEnabled` | FALSE |
| CheckHelo | `zimbraCBPolicydCheckHeloEnabled` | FALSE |
| CheckSPF | `zimbraCBPolicydCheckSPFEnabled` | FALSE |
| Greylisting | `zimbraCBPolicydGreylistingEnabled` (and `…TrainingEnabled`) | FALSE |
| Quotas | `zimbraCBPolicydQuotasEnabled` | **TRUE** |

**What Quotas does with the shipped database.** The sample database defines five policies:
- Default: all mail;
- Default Outbound, Default Inbound and Default Internal, according to the groups `internal_ips` (`10.0.0.0/8`) and
  `internal_domains` (`@example.org`, `@example.com`, then the Zimbra domains);
- Test: `@example.net` senders.

The only quotas defined are on Test: 10 messages and a cumulative size of 8,000 per recipient and per
hour, then 12 messages per sender `/24` and per hour, with REJECT beyond that. The `example.net` domain is reserved
(RFC 2606). Turned on as shipped, cbpolicyd therefore applies no limit to real mail. It only serves once
its policies are written, through `cbpadmin` or in the database.

**An outage matters.** When on, cbpolicyd is on the path of every SMTP transaction. If Postfix cannot reach it, it
answers by default with a temporary rejection (`smtpd_policy_service_default_action`, 451): mail waits. On the
database side, `zimbraCBPolicydBypassMode` is `tempfail` by default.

## What does each module do?

All of them, except Amavis, act at the RCPT stage. Quotas and Accounting also act at the end of the message, for sizes.
Each follows the policy that matches the sender, the recipient and the client address.

| Module | Role | Equivalent outside cbpolicyd |
|---|---|---|
| AccessControl | a fixed verdict per policy (REJECT, DEFER, HOLD, DISCARD, OK…) | Postfix `check_client_access`, `check_sender_access`, `check_recipient_access` tables |
| Accounting | counts messages and sizes by key (sender, recipient, address) and by period, with optional limits | nothing ready-made |
| Amavis | amavis settings (scores, bypasses) per policy, read by amavis from the policyd database | not applicable at Zimbra: amavis is not configured to read it |
| CheckHelo | HELO blacklist and whitelist (the database ships 127.0.0.1, localhost…), RFC-compliant HELO, DNS resolution, and detection of HELOs that change on every connection | Postfix `smtpd_helo_restrictions` (`reject_invalid_helo_hostname`, `reject_non_fqdn_helo_hostname`, `reject_unknown_helo_hostname`), postscreen |
| CheckSPF | checks SPF (Mail::SPF), then rejects or adds a header according to the policy | the SpamAssassin SPF rules, already run through amavis; or policyd-spf |
| Greylisting | greylisting by triplet (address, sender, recipient), with automatic whitelist and blacklist, and a training mode | the postscreen tests after the 220; or postgrey |
| Quotas | limits the number and cumulative size of messages by key (sender, SASL account, recipient, address or network) and by period | partial: Postfix `anvil` limits per client (`smtpd_client_message_rate_limit`), not per account |

## What does an archived upstream cost?

- **No fix will come.** policyd.org says "Historical · read-only". Its last published release is
  2.0.14, and the 2.1 branch that Zimbra ships was never published. The git address of the recipe no longer serves the
  project: the source is now Zimbra's source package (patch 0042).
- **The code becomes ours.** The modules are about 4,000 lines of Perl (Greylisting 1,041, Accounting 818,
  Quotas 769, CheckHelo 726…), plus the core and the awitpt toolbox. A flaw, a change of Perl or of a
  CPAN module: it is up to us to fix, then to test.
- **The dependencies still have to be followed**, and some have no other consumer:
  - Net-Server, Cache-FastMmap, Config-IniFiles;
  - DBI and DBD-SQLite, whose embedded SQLite is a 3.8.10, from 2015;
  - Mail-SPF, Net-DNS, Net-CIDR, TimeDate.

  Family 4 of the inventory already follows part of them.
- **The package is installed everywhere**, even when off: the code is on every MTA, with the PHP web interface, which is not
  served.
- **No test** covers cbpolicyd turned on today, neither in the build chain nor on the VM.

## Recommendation

1. **Keep it off, and do not offer it** on a new installation. This is already the case: nothing to change.
2. **Keep it in the packages** for now. A Zimbra server that uses it, with its policies, must
   keep working after the upgrade to Fluid-NG. Removing it would break its Postfix chain, because of the three
   `check_policy_service` entries.
3. **For common needs, point to Postfix and SpamAssassin**, in the operator's documentation:
   HELO restrictions, access tables, `anvil` for per-client rate, SPF through SpamAssassin, postscreen. These are
   maintained functions, with no extra daemon.
4. **Replace only the per-account sending quotas**, the only need without an equivalent: slowing down a stolen account that
   sends spam. A small policy service of our own, in Go like the fixer, would do this subset. Its
   limits would come from LDAP (per class of service), and it would answer on the same Postfix policy
   protocol. It would do no greylisting, no SPF, no HELO: Postfix and SpamAssassin do them. This is a separate project,
   still to be decided.
5. **Done (patch 0128 of the packages)**: `webui/` is not shipped in the package.

If we prefer to replace nothing, points 1 to 3 are enough. cbpolicyd then remains a frozen component, to be turned on
only knowingly.
