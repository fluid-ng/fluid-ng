# After the installation: get your mail accepted

A message can leave without an error and still land in the spam folder. The large providers look at four things: the signature (DKIM), who may send (SPF), the domain's rule (DMARC) and the reverse name of the address. The installation does none of this by itself.

Everywhere, replace `example.org` with your domain, `mail.example.org` with the server's name and `203.0.113.10` with its public address. The `nslookup` commands are typed from your computer. A DNS change takes from a few minutes to a few hours to show.

## 1. Sign the mail (DKIM)

As `root` on the server, create the domain's key:

```sh
su - zimbra -c '/opt/zimbra/libexec/zmdkimkeyutil -a -d example.org'
```

The command prints a TXT record. Copy it to your DNS provider:

- the **name**, which ends with `._domainkey`;
- the **value**, which begins with `v=DKIM1`. It is cut into several quoted pieces: join them end to end, without the quotes or the brackets.

The server signs within a few minutes, without a restart. To see the record again later, without creating another key:

```sh
su - zimbra -c 'zmprov gd example.org DKIMPublicKey'
```

Check what is published; in place of `SELECTOR`, put what comes before `._domainkey` in the name:

```sh
nslookup -type=txt SELECTOR._domainkey.example.org
```

To read: the same value, `v=DKIM1` at the start. `NXDOMAIN`, or "Non-existent domain" on Windows: the record is not published, or not yet. Each mail domain has its own key.

## 2. Say who sends for the domain (SPF)

```sh
nslookup -type=txt example.org
```

To read: a line `v=spf1 mx ~all`, and **only one** that begins with `v=spf1`. It allows the server the MX points to. If another service also sends for your domain, a newsletter for example, add what it asks for to this same line.

## 3. Publish the domain's rule (DMARC)

```sh
nslookup -type=txt _dmarc.example.org
```

To read: `v=DMARC1; p=none`. Start this way: nothing is refused. Once everything you send has passed for a few weeks, `p=quarantine` asks for what pretends to be you to go to the spam folder.

## 4. Give the address its name (reverse name)

```sh
nslookup 203.0.113.10
```

To read: `mail.example.org`, the exact name of the server. Another name, or none? This is set with the hosting provider **of the server**, which owns the address, and not in your DNS: look for "reverse DNS" or "PTR" in its interface, or ask for it.

## 5. Send a test message

From the webmail, write to an address you have at a large provider. There, open the message and show its original: in Gmail, the message's menu, "Show original". Look for the `Authentication-Results` header:

| To read | Otherwise |
|---|---|
| `dkim=pass` | `none`: the message is not signed, go back to step 1. `fail`: the published value is not that of the key |
| `spf=pass` | step 2, or the server sends from another address than the MX's |
| `dmarc=pass` | step 3; it needs `dkim` or `spf` at `pass`, for your domain |

Not every server writes this header, and the form varies. In its place, you may find `Received-SPF: pass`, and in the spam filter's lines words such as `DMARC_PASS`, or `RDNS_NONE`: no reverse name. If nothing there mentions DKIM, try another provider too.

Among the `Received` lines, the one with your server's address also says under which name it was seen: it must be `mail.example.org`. `unknown` in place of the name, or another name inside the brackets: go back to step 4.

Everything is at `pass` and the message is still in the spam folder? A new address has no reputation yet: mark it as legitimate, and start with small volumes.
