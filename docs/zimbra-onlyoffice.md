# zimbra-onlyoffice (Fluid-NG)

## Why this package

In Zimbra's modern interface, the attachment preview (`view=html`) goes through OnlyOffice
Document Server (DS). Two DS flaws, fixed in version 10.0.0 released on 2026-10-12, force us to
update it or turn it off:

- CVE-2026-110385: Document Builder, exploitable with a valid JWT;
- CVE-2026-110652: unauthenticated SSRF on `/downloadfile/:docid`. The Zimbra proxy publishes the DS
  on the Internet through `/zdocument/…`.

As of 2026-11-02, zcsplus provides only 9.4.0.129. Their repository has been frozen since October 11.

## What the zcsplus 9.4.0.129 package does

Findings from the analysis of 2026-11-02 (official packages 9.4.0 and 10.0.0, zcsplus 9.4.0.129 and
`zimbra-onlyoffice-patch` 10.1.21):

- **Tree**: it is the official tree, with `var/www/onlyoffice` moved to
  `opt/zimbra/onlyoffice`. 22,225 files are identical by md5.
- **Binaries**: `docservice` and `converter` are recompiled. In `docservice`, there is a native HTTPS
  listener (`services.CoAuthoring.ssl.cert/key`), whereas upstream uses `http.createServer`. The Redis
  module is removed from both binaries, with no effect since the configuration uses `editorDataMemory`.
- **Configuration**: `default.json` is modified in place: port 7084, Zimbra's MariaDB on 7306,
  `request-filtering-agent.allowPrivateIPAddress` and `allowMetaIPAddress` set to `true`, which
  disables the anti-SSRF protection. `onlyofficeconfig.json` (NODE_ENV) reuses `production-linux.json` with
  the moved paths.
- **Glue**: `zmonlyofficeconfig` (Synacor GPL v2 header), `createdb.sql`, an embedded static `jq`,
  `process_id.json`, and four adapted `documentserver-*` scripts.
- **Maintenance scripts**: `preinst` runs `zmonlyofficectl stop`, then `rm -r
  /opt/zimbra/onlyoffice`. `postinst` does `chown -R zimbra`, empties the `pkg` cache, then runs
  `zmonlyofficeconfig new` if mailboxd is running.
- **Dropped**: systemd, the example, the nginx and logrotate configuration, and the AGPL copyright.
- **Defects**:
  - 8-character JWT secret drawn with `$RANDOM`;
  - `STATUS=$R`: errors do not propagate;
  - plugins downloaded from the Internet at installation;
  - secret and MySQL password passed as a command argument;
  - UID 101 check (upstream's `ds` user) left in `pluginsmanager`.

`zmonlyofficectl` comes either from `zimbra-core` or, when installed, from `zimbra-onlyoffice-patch`.
The two versions differ only by the call to `zmonlyofficeconfig update-certificate`, absent from the one in
`zimbra-core`. Its `stop` sets `innodb_max_dirty_pages_pct` to 0 on Zimbra's MariaDB without restoring it,
then waits up to 10 minutes: the Fluid-NG scripts call it only if `docservice` or `converter` are running.

`zimbra-onlyoffice-patch` is a separate package, which Fluid-NG does not replace:
- `zmonlyofficectl` starts `docservice` and `converter` with `NODE_ENV=onlyofficeconfig` and
  `NODE_CONFIG_DIR=…/server/Common/config/`, and keeps the PIDs in `bin/process_id.json`;
- it reads `bin/jq`, a hard-coded path, and calls `zmonlyofficeconfig update-certificate` at
  every start;
- `zmsetup.pl` calls `zmonlyofficeconfig install`;
- the package depends on `zimbra-onlyoffice (>= 1.0.1789472096-1.u24)`.

## What Fluid-NG does

| Item | zcsplus 9.4.0.129 | Fluid-NG 10.0.0.169-zcsng5 |
|---|---|---|
| Binaries | recompiled | official, byte for byte |
| HTTPS on 7084 | native docservice listener (patch) | Zimbra nginx relay → `127.0.0.1:8000` |
| Configuration | modified `default.json` | vendor's `default.json` + generated `onlyofficeconfig.json` + `local.json` (site) |
| JWT secret | 8 characters | 64 hexadecimal; a secret shorter than 32 characters is replaced |
| Anti-SSRF | disabled | vendor's settings |
| Document Builder | enabled | `docbuilderEnable: false`, and 403 in the relay (ZS-177) |
| Tree ownership | zimbra (`chown -R`) | root; zimbra only on `App_Data/cache` and `bin/process_id.json`, `local.json` and the upstream configuration (0640) in root:zimbra; `documentserver-*` scripts reserved to root, without `chown zimbra` (ZS-176, since zcsng4) |
| `jq` | embedded static binary | Ubuntu package, `bin/jq` → `/usr/bin/jq` |
| Plugins | downloaded at installation | no download |
| AGPL copyright | removed | kept |

**TLS relay.** It is HTTP, not TCP (stunnel is not enough). The DS builds the URLs it returns from
`X-Forwarded-Proto`, or failing that from the request's protocol
(`Common/sources/utils.js`, `getBaseUrl`). Behind a TCP relay, it would announce `http://`
on a TLS port. The relay sets `X-Forwarded-Proto: https` and `X-Forwarded-Host` when they
are missing, and passes WebSockets through. It runs as `zimbra` with `/opt/zimbra/common/sbin/nginx`
(`zimbra-nginx` 1.24.0, shipped with the Zimbra proxy) and reads the Zimbra certificate
(`/opt/zimbra/ssl/zimbra/server/server.{crt,key}`, `zimbra:zimbra` 640). DS 10.0 can bind
to `127.0.0.1` (`services.CoAuthoring.server.host`), which 9.4 could not.

**Anti-SSRF.** In 10.0, a URL present in the JWT signed by Zimbra is downloaded directly,
without a filter (`externalRequest.directIfIn.jwtToken: true`, `isAllowDirectRequest`). Other URLs
go through the filter, which refuses private addresses. The zcsplus relaxation should therefore no
longer be needed: we keep the vendor's values. If the test shows otherwise, we add
`services.CoAuthoring.request-filtering-agent.allowIPAddressList` with the server's addresses,
rather than allowing all private ranges.

**Kept from zcsplus**:
- `requestDefaults.rejectUnauthorized: false`: the DS downloads from Zimbra by a name that the
  certificate does not necessarily cover;
- the `onlyoffice` database recreated at every configuration;
- `{{HASH_POSTFIX}}` not substituted in `api.js`.

## Compatibility

- Paths identical to zcsplus: `zmonlyofficectl` and `zmsetup.pl` remain unchanged.
- Version `10.0.0.169-zcsng5`, higher than `9.4.0.129.1779141600-1.u24`. It satisfies the
  `zimbra-onlyoffice-patch` dependency.
- MySQL schema identical between 9.4 and 10.0.
- All the keys that zcsplus wrote exist in 10.0, except `ssl.*`, specific to their patch.
- A zcsplus rebuild of the same upstream version (`10.0.0.169.<timestamp>-1.u24`) would sort
  above ours in dpkg order: `10.0.0.169` < `10.0.0.169.<timestamp>`. Hence the
  `apt-mark hold` at deployment.

## First test: points to check

1. `view=html` preview of a docx, xlsx and pdf attachment (mailboxd formatter → 7084).
2. Opening in the editor through `/zdocument` (proxy): WebSocket, and URLs returned as `https://`.
3. `token.purposeCheck: "validate"`, new in 10.0: accepted with Zimbra's JWT?
4. Vendor's anti-SSRF: no private-address refusal in `/opt/zimbra/log/onlyoffice.log`.
5. Replacement of the 8-character JWT secret, then `zmcontrol restart`: the preview works.
6. Relay: `zmonlyofficeconfig update-certificate` reloads the certificate; with docservice stopped,
   it answers 502 and exposes nothing.
7. Rollback: reinstall the original zcsplus version, `9.4.0.129.1779141600-1.u22` or `-1.u24` depending on the
   distribution (`apt-cache policy zimbra-onlyoffice`), with `--allow-downgrades`. It is better to keep its
   .deb (`apt-get download`) before installing the Fluid-NG one.
   Our `prerm` stops and disables the relay, which frees 7084 for the zcsplus `docservice`.
   Then turn OnlyOffice off if 9.4 must not be put back into service.
