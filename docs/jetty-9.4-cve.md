# The two Jetty 9.4.58 CVEs on mailboxd

Jetty is mailboxd's HTTP server. We build it as **9.4.58.v20250814**, the latest public release of the 9.4
branch (patch `0018` of `sources/packages`). Three "severe" CVEs target this branch; the first, CVE-2025-5115
(HTTP/2, "MadeYouReset"), is fixed by 9.4.58. That leaves the two this study covers:

- **CVE-2026-2332** (7.4): HTTP/1.1 request smuggling through a quoted *chunk* extension;
- **CVE-2026-10050** (v4: 8.7): Digest authentication bypass through ISO-8859-1 encoding.

The fixes for these two flaws are **not public** for the 9.4 branch: 9.4.60 and 9.4.63 are commercial end-of-life
releases (Webtide / HeroDevs NES), absent from Maven Central and from the public git repository
`jetty/jetty.project` (the tags `jetty-9.4.60` and `jetty-9.4.63` do not exist; the head of the `jetty-9.4.x`
branch predates both CVEs). The only public fixes are on Jetty 12 (and, also "see Webtide for availability", on
10.0.x and 11.0.x, also end-of-life). The starting hypothesis, taking over the public commits of 9.4.60 / 9.4.63,
therefore does not hold: there is nothing public to take over on 9.4.

## Recommendation

1. **CVE-2026-10050 does not affect us.** Nothing to fix; we record it. Above all, **do not backport** its fix: it
   is a rewrite of Digest authentication (~2500 lines, client *and* server), disproportionate and irrelevant here.
2. **CVE-2026-2332: no foothold on our side** (checked on the beta: `ss -ltnp`, firewall, nginx config). Behind the
   proxy, nginx rewrites the body and proxies to mailboxd over HTTP/1.0 (so without *chunked*); the only connector
   reachable without the proxy is the administration port 7071, where, with no front end, there is nothing to
   smuggle. **No fix to ship for GA 105**; the backport (option a, a rewrite of ~350 lines of the parser) is not
   needed. One deployment hygiene point remains, not a Jetty one: tighten `ADMIN_NETWORKS` in production (the beta
   opens it to everyone, the maintainer's choice).
3. **Jetty 12 (option b) is the real way to stay up to date**, but it is a separate project (rewritten
   configuration model, Zimbra's servlets/filters/continuations/websocket to rework under `ee8`): to be planned, not
   for GA 105. It fixes both CVEs, and the following ones, at once.

None of these decisions needs outside arbitration: the options stand on their own.

## The two flaws

### CVE-2026-2332: smuggling through a *chunk* extension (CWE-444)

Jetty, in HTTP/1.1, misreads a **quoted *chunk* extension**: a `CRLF` inside a quoted string should be a parse
error, Jetty takes it for an end of line and stops the *chunk* header there (RFC 9112 §7.1.1, RFC 9110 §5.6.4). A
front end and Jetty can then disagree on message boundaries: request smuggling, and bypass of the front end's
controls. It is a variant of the "Funky Chunks" research. Score 7.4, but attack complexity **high** (`AC:H`,
`CVSS:3.1/AV:N/AC:H/PR:N/UI:N/S:U/C:H/I:H/A:N`). Advisory GHSA-355h-qmc2-wpwf.

- **Public fix**: Jetty 12.0.33 (PR #14496, backported as #14570, commit `ff9eb742`). It is not a small fix:
  ~350 lines of production code in `HttpParser.java` (new `ChunkSizeState` state machine,
  `addAndCheckHeadersSize()`, *chunk* length as a `long` with an overflow guard, reworked `reset()`). On 9.4: only
  in the commercial 9.4.60.

### CVE-2026-10050: Digest and ISO-8859-1 encoding

The flaw is in **Jetty's HTTP client**: `org.eclipse.jetty.client.DigestAuthentication.apply()` encodes the password
in **ISO-8859-1**, which replaces any character above U+00FF with `?`. Two passwords that differ only in characters
outside Latin-1 then produce the same hash; an attacker **who knows the victim's identifier** can bypass Digest
authentication by replacing the non-Latin-1 characters with `?`, provided the victim has a password containing at
least one such character. **v4 (CNA) score 8.7** (`CVSS:4.0/AV:N/AC:L/AT:N/PR:N/UI:N/VC:H/...`);
`docs/inventaire-tiers.md` records it as 7.0 in v3.1 (the CNA publishes only a v4 vector). CWE-173, CWE-303.
Advisory GHSA-2fvj-hgj9-j2gr. It is irrelevant for us anyway (see below), so the score does not change the
conclusion.

- **Public fix**: Jetty 12.0.36 / 12.1.10 (issue #15136, "Refresh Digest authentication implementation", commits
  `4bcdbc7d` / `d0bb829c`: ~2500 to 3200 lines touched, on the client side *and* in server-side `jetty-security`).
  On 9.4: only in the commercial 9.4.63.

## What mailboxd exposes, as we configure it

### CVE-2026-10050: not applicable (neither Jetty's Digest server nor client is used)

Reading the `zm-mailbox` source (tag 10.1.20):

- **No server-side Digest authentication.** No webapp descriptor declares `<auth-method>DIGEST</auth-method>` or
  `<login-config>`; no `DigestAuthenticator`. The only complete descriptor, `store/conf/web.xml.production`, has
  only transport `<security-constraint>` entries (forcing HTTPS), with no `<auth-constraint>`. Zimbra's
  authentication is its own: SPNEGO filter (`com.zimbra.cs.servlet.SpnegoFilter`), form, SOAP `AuthRequest`. The
  only Jetty authenticator subclassed is **Basic**, not Digest: `ZimbraAuthenticator extends BasicAuthenticator`.
- **No Jetty HTTP client.** No Java source imports `org.eclipse.jetty.client`; no use of `DigestAuthentication` or
  `AuthenticationStore`. Outgoing HTTP goes through **Apache HttpClient 4.x** (`org.apache.http`, via
  `ZimbraHttpConnectionManager` and `HttpClientUtil`). The exact code where the flaw lives is therefore never
  called.
- **`jetty-client` is not even a declared dependency** of `zm-mailbox` (the declared Jetty jars are
  `jetty-rewrite`, `jetty-util`, `jetty-continuation`, `jetty-security`, `jetty-http`, `jetty-io`,
  `jetty-server`, `jetty-servlet`, `jetty-servlets`). A jar that is never called is not an exposure.

Conclusion: CVE-2026-10050 is reachable on our side neither server-side nor client-side.

### CVE-2026-2332: the proxy rewrites the body; the rest holds thanks to the firewall

The HTTP/1.1 connectors of mailboxd, as read on the beta (`ss -ltnp`, read-only), and not the values of the sample
`jetty.xml` from `zm-jetty-conf` (7070/7443), which production replaces with `zimbraMailPort`=8080 and
`zimbraMailSSLPort`=8443:

- `ssl` **8443** (0.0.0.0) = `zimbraMailSSLPort`: **the target of nginx's `proxy_pass`**;
- `http` **8080** (127.0.0.1 only) = `zimbraMailPort`, in clear text, on the loopback;
- `admin` **7071** (0.0.0.0) = `zimbraAdminPort`;
- `ext` **7072**, `mtaAdmin` **7073**, `docServer` **7074** (0.0.0.0): `docServer` =
  `zimbraDocumentEditingCallbackPort`, the OnlyOffice callback;
- nothing on 7070, 7443 or 9443 (the client-cert connector is off); **no HTTP/2** (confirmed on a VM, and in the
  source every `SslConnectionFactory` chains to `http/1.1`).

nginx listens on **443** (web) and **9071** (admin console), not on these ports. No **compliance mode** is set
(`HttpCompliance` absent); in any case that switch would not change how *chunk* extensions are parsed: the flaw is
in the parser. So there is no countermeasure on the Jetty side: it is a network matter.

**Firewall** (the installer's nft): `iif lo accept`, then an `accept` of `ADMIN_NETWORKS` on {7071, 9071}, then
`tcp dport { …, 7000-8999, 9071, … } drop`. The 7000-8999 range therefore drops 8443, 7072, 7073 and 7074; 8080 is
on the loopback anyway. **Only 7071 stays directly reachable**, from `ADMIN_NETWORKS`, without going through nginx:
the admin console then talks to Jetty with no proxy. (On the beta, `ADMIN_NETWORKS=0.0.0.0/0`, the maintainer's
choice: 7071 is open to everyone there; probed from outside, 443, 7071 and 9071 answer, everything else is closed.)
These listeners on 0.0.0.0 hold only because of this firewall, the same finding as for 7073 in the EAS work
zcsng9 (point 8 of its test: 7073 bound to 0.0.0.0, covered by the `drop` of the 7000-8999 range).

CVE-2026-2332 remains to be weighed on the two cases: behind the proxy, and with direct access to 7071.

**Behind the proxy** (443 → 8443, and 9071 → 7071): smuggling requires a front end to pass on the raw bytes of the
*chunked* body and to read message boundaries differently from Jetty. nginx does the opposite. On both paths,
`proxy_request_buffering` stays at its default `on` (no `proxy_request_buffering off` in the zm-nginx-conf
templates): nginx decodes the client's *chunked* body with its own parser and re-emits it to mailboxd. Better:
`proxy_http_version` is not forced on these locations, so the default **1.0** applies toward the upstream, and
HTTP/1.0 has no *transfer-encoding chunked*: the body that reaches Jetty uses `Content-Length`, **never
*chunked***. The client's *chunk* extensions therefore do not survive. In addition, our `upstream` blocks toward
mailboxd use `keepalive 0` (zm-nginx-conf, see `docs/nginx-1.30.md`): no upstream connection is shared from one
client to another, so there is nothing to poison on a reused connection. The admin path (9071 → 7071) behaves
exactly like the web path (checked: same `location … proxy_pass` in `http{}` context, `proxy_request_buffering` at
its default `on`, no `stream{}` block). Vector removed.

**With direct access to 7071** (without nginx): there is no front end anymore. CVE-2026-2332 is a "divergent
interpretation of HTTP requests" (CWE-444): it only matters for desynchronizing two parsers in a chain. With no
proxy in front, the attacker talks directly to Jetty: smuggling one request inside another gives them nothing they
could not already send in the clear. Fix `ff9eb742` precisely corrects the parsing of *chunk* boundaries; the CVE is
rated `A:N` (no impact on availability), so it is not a denial of service either. **With direct access, there is
nothing to smuggle.** (Reaching 7071 is not being authenticated: 2332 does not bypass Jetty's auth, but a front
end's controls, which are absent here. The console remains guarded by admin authentication and, in production, by
a tightened `ADMIN_NETWORKS`.)

Conclusion: on both paths, CVE-2026-2332 has no foothold on our side.

## The options

### (a) Backport the fix to 9.4.58

- **CVE-2026-2332**: adapt the public Jetty 12 fix (`ff9eb742`) to the `HttpParser` of 9.4.58. Same module
  (`jetty-http`), so feasible, but **not a *cherry-pick***: the parser's state machine differs between 9.4 and 12,
  it is a manual port of ~350 lines in critical code, with its test suite to redo. A porting bug would break
  **every** request. Medium cost, medium risk. It would be added to our series as a build-recipe patch, after
  0018.
- **CVE-2026-10050**: the public fix (~2500-3200 lines, rewrite of Digest auth) is disproportionate, and
  **irrelevant** (flaw not reachable). Not to be done.
- **License**: Jetty is **EPL-2.0 OR Apache-2.0**. Taking and adapting a public commit in our build of 9.4.58 is
  permitted; we note the commit's origin in the patch header.
- **8-day rule**: not applicable here: we are not moving up to a published version (there is no public one beyond
  9.4.58); we backport a commit into a source we already build.

### (b) Jetty 12 (`ee8`, `javax`)

The real update. `ee8` keeps `javax.servlet`, so Zimbra's servlets and filters can run, but the project is heavy.
It mostly concerns `zm-jetty-conf`, a single hand-wired file, `jetty.xml.production` (1042 lines, DTD
`configure_9_3.dtd`), which sets up 9 connectors, two `HttpConfiguration`, two `SslContextFactory`, a
`RewriteHandler` of about 35 rules, a `GzipHandler`, an `NCSARequestLog` and the `SpnegoLoginService`:

- **Rewritten configuration model**: Jetty 12 = `jetty-core` + `ee8` environment modules, new chaining of
  `Handler`s (`Handler.Wrapper`/`Handler.Sequence`), changed startup mechanics (`-Djava.endorsed.dirs` and
  `-DSTART=.../start.config` from `jettyrc` no longer exist).
- **Removed classes and modules**: **continuations** (`org.eclipse.jetty.continuation`, requested by `jettyrc` and
  imported by `zm-mailbox`) are **removed** as of Jetty 10 → to be ported to async servlets; `NCSARequestLog` →
  `CustomRequestLog`; `MsieSslRule` removed; `GzipHandler` repackaged; the websocket and jsp/jstl modules change
  name and API.
- **Zimbra code to recompile**: the in-house classes compiled against the 9.4 APIs,
  `com.zimbra.common.jetty.PortRule` (a rewrite rule that reserves `/service/certauth` for the client-cert port)
  and `JettyMonitor`, plus revalidation of the ~35 rewrite rules.
- **Rebuild**: `zm-mailbox` compiles against the 9.4 jars (`jetty-servlet`, `jetty-servlets`…); it would have to be
  recompiled against `ee8` and every integration point checked (SPNEGO, `BasicAuthenticator`,
  `EwsAuthenticator`). No `DoSFilter` or `ProxyServlet` in use: that much less to port.

High cost, high risk (regressions in authentication, rewriting, websocket), but a lasting gain: both CVEs and the
following ones disappear, and we join a maintained branch. A "mechanical but non-trivial" migration: the bulk of
the manual work is recompiling `PortRule`/`JettyMonitor` and revalidating the rules.

### (c) Countermeasures, in the meantime

- **CVE-2026-2332**: this is the state already in place, not work to do. (i) The firewall already confines the
  connectors on 0.0.0.0 (8443, 7072, 7073, 7074 dropped by the 7000-8999 range), checked on the beta. (ii) nginx
  rewrites the body and proxies to mailboxd over HTTP/1.0 on both paths (web and admin): already the case, to be
  kept. There is **no** lever on the Jetty 9.4 side (no switch changes how *chunk* extensions are parsed). The only
  remaining item is to **tighten `ADMIN_NETWORKS`** in production so that 7071 is not open to everyone as on the
  beta: deployment hygiene, with no effect on 2332 itself (direct access opens nothing to smuggling). Low cost, no
  code fix.
- **CVE-2026-10050**: not applicable (no Digest auth). If a Jetty Digest auth were ever enabled, do not do it while
  we are on 9.4.

## Checked on the beta, and what remains

**Done** (beta survey, read-only): `ss -ltnp` and the firewall confirm the connectors above, and that the
7000-8999 range of the `nft` drops 8443, 7072, 7073 and 7074; probed from outside, only 443, 7071 and 9071
answer. The nginx configuration confirms that both paths (web and admin) rewrite the body and proxy over HTTP/1.0.
The exposure to CVE-2026-2332 is therefore observed, not assumed.

**Remaining**:
- **Deployment hygiene**: tighten `ADMIN_NETWORKS` in production (the beta = `0.0.0.0/0`, the maintainer's choice)
  so that the admin port 7071 is not open to everyone. No effect on 2332, but it is the right door.
- **Only if option (a) were chosen**: size the port by comparing the `HttpParser` of 9.4.58 with that of Jetty 12
  (`ff9eb742`). Not necessary given the above.
