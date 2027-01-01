# Moving from Zimbra 8.8

`fluid-ng-transfer` moves a Zimbra 8.8 server to a new Fluid-NG server: domains, accounts with their passwords, lists, then the mail. The old server stays in service during the copy; the cut only lasts the last pass and the cutover.

## 1. What is moved

| Moved | Not moved |
|---|---|
| domains, accounts, passwords, aliases, lists | global settings, zimlets |
| mail, contacts, calendars, folders and tags | certificates, DNS, firewall, relay |

> If you install a certificate on the new server, it must also carry the name of this server, otherwise its services no longer start. To go back to an original certificate, as `zimbra`: `zmcertmgr createcrt -new -days 365 && zmcertmgr deploycrt self && zmcontrol restart`

- **Source versions**: Zimbra 8.8.7, 8.8.12 or 8.8.15, patches included. Any other version is refused, with the reason.
- **Target**: a Fluid-NG server [installed from scratch](../installation.md), GA 158 or later, with nothing useful on it.
- **Duration**: it mostly depends on the size of the mailboxes for the first copy, made in service, and on their number for the cut. In our tests with ten small mailboxes, users are cut off for less than four minutes; expect much more on a real server.
- **Going back**: possible, before and after the new server is opened. After the opening, what was done on the new server is lost, and IMAP mail programs resynchronise.
- **ActiveSync phones**: not yet tried with a real device.

> **After the cutover, do not reboot the old server**: it would start its mailboxes again, with its delayed messages and external account polling, and mail would be sent or fetched twice. If it has rebooted, unplug it from the network, or stop its mailboxes at once: `su - zimbra -c 'zmmailboxdctl stop'`

## 2. Download and check

On the **new** server, as `root`. It already holds the key that signs our packages:

```sh
cd /root && V=1.0.0
wget https://apt.eyona.com/archives/fluid-ng-transfer-$V.tar.gz https://apt.eyona.com/archives/fluid-ng-transfer-$V.tar.gz.asc &&
gpg --dearmor < /etc/apt/keyrings/fluid-ng-apt.asc > /root/fluid-ng-apt.gpg &&
gpgv --keyring /root/fluid-ng-apt.gpg fluid-ng-transfer-$V.tar.gz.asc fluid-ng-transfer-$V.tar.gz &&
tar -xzf fluid-ng-transfer-$V.tar.gz && (cd fluid-ng-transfer-$V && sha256sum -c SHA256SUMS)
```

You should read `Good signature`, then `OK` on every line. Otherwise, stop.

## 3. Follow the step by step

The archive holds the full step by step, `step-by-step.en.md`, with every command, what you should see and how to go back. In order:

> **After the cutover, do not reboot the old server**: it would start its mailboxes again, with its delayed messages and external account polling, and mail would be sent or fetched twice. If it has rebooted, unplug it from the network, or stop its mailboxes at once: `su - zimbra -c 'zmmailboxdctl stop'`

1. an SSH access from the old server to the new one, made for this move only;
2. the **precheck**, which changes nothing in the mail: what stands in the way, and what it would take;
3. the preparation of the new server, then the copy of the directory, every account closed;
4. the copy of the mail, run again as often as you like;
5. the cutover, or the way back;
6. the clean-up.

Take a snapshot of the servers at the steps that ask for it, and play the whole move on a copy first.

## 4. With an agent

The archive also holds a skill for a coding agent, in `skills/fluid-ng-transfer`. The agent reads the step by step, runs the precheck, explains the report, and asks for a yes before every gesture that changes a server or cuts the service.
