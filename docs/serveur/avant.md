# Before you install

What to have at hand before you run the installer: a machine, a name, and a few open ports. The installation itself takes about 40 minutes.

## The machine

- A **new** server running **Ubuntu 24.04**, 64-bit (amd64), used for nothing else.
- At least **8 GB of memory**.
- Room for the mailboxes: 20 GB free is enough for a trial.
- `root` access, and a fixed IP address.

Fluid-NG installs on a single server. A Zimbra installation spread over several servers is not supported.

## The name and the DNS

Choose the full name of the server, for example `mail.example.org`, and the domain of the addresses, for example `example.org`. Then create these records with your DNS provider:

| Type | Name | Value |
|---|---|---|
| A | `mail.example.org` | the server's IPv4 address |
| AAAA | `mail.example.org` | its IPv6 address, if it has one that works |
| MX | `example.org` | `10 mail.example.org` |
| TXT | `example.org` | `v=spf1 mx ~all` |
| TXT | `_dmarc.example.org` | `v=DMARC1; p=none` |

A and AAAA are for reaching the server, MX for receiving the domain's mail. The first TXT says that this server sends for the domain (SPF); the second, that the domain follows DMARC, without having anything refused for now.

Also ask the machine's provider to make the IP address lead to the name `mail.example.org` (PTR record, or "reverse DNS"). Without it, many servers refuse your mail.

If the domain already receives mail elsewhere, do not change the MX yet: do it when the new server is ready.

From your computer, check that the name leads to the server:

```sh
nslookup mail.example.org
```

### The server is behind a home router or a NAT

The name then leads to the public address, and the server holds another one, private. This is normal: the installer says so and goes on. Forward the ports below from the public address to the server; without this, neither mail nor the webmail reaches it.

## The ports to open from the Internet

The installer closes Zimbra's internal ports by itself. But it can do nothing about a firewall placed **in front of** the server, at your provider's or in your network: open these ports there.

| Port | What for | Needed? |
|---|---|---|
| 25 | receiving mail | yes |
| 80 | getting and renewing the Let's Encrypt certificate | yes, and it must stay open |
| 443 | the webmail, phones, calendar and contacts | yes |
| 465 and 587 | sending from a mail client | yes, if your users have one |
| 993 | reading from a mail client (IMAP) | yes, if your users have one |
| 9071 | the administration console | yes, at least from your own computer |

Outwards, the server must reach the Internet on ports 25, 53, 80 and 443. Some providers block outgoing port 25 until you ask: without it, no message leaves.

## Next

[Install Fluid-NG](../installation.md).
