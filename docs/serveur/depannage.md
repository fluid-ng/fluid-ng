# If something goes wrong

The problems really met, each with its solution. The commands are typed as `root` on the server; those that begin with `./fluid-ng-installer`, in the folder of the archive.

## Where to start

```sh
./fluid-ng-installer status
```

It changes nothing. Read the `ALERT` lines: they say what is wrong and, often, the command that fixes it. Only one is normal: the one that recalls that the console (9071) is open to the whole network. Right after the installation, `GA pin: not checked, apt is busy` may come with it: Ubuntu is updating itself. Run `status` again once it is done.

The installer's log is in `/var/log/fluid-ng-installer.log`.

## During the installation

### The window closed, or the connection dropped

The installation goes on without the window. Connect again and, in the folder of the archive, run the installer again to follow it:

```sh
./fluid-ng-installer
```

### The installation stopped

The screen says why and what to do; the `l` key shows the detail. Fix the cause, then press `r`, or run `./fluid-ng-installer` again and choose "Take them up": your answers are kept, and the installation takes up where it stopped. **Do not delete** `/root/fluid-ng-installer` in between: it holds the passwords and the state of the installation.

Until then, the scheduled tasks (`cron`) and Ubuntu's automatic updates stay suspended: the installer puts them back when it reaches the end.

### The server's name is refused

Most often, a line of the hosts file, `/etc/hosts`, gives the name an address the machine does not hold. The screen shows that address. Ask for the real ones:

```sh
hostname -I
```

In `/etc/hosts`, replace the wrong line with the server's address, its full name and its short name, for example `203.0.113.10 mail.example.org mail`. Then press `r`.

**Fluid-NG is already installed?** Do not fix the line by hand: `./fluid-ng-installer check` prints the lines to paste, and the mail server must restart afterwards ([Update](mise-a-jour.md#2-check-the-server)).

The machine has several addresses? Put the one that receives mail. If the name leads elsewhere in the DNS, fix the DNS too ([Before you install](avant.md#the-name-and-the-dns)).

### The software source does not answer

The server must reach our package repository:

```sh
wget -qO- https://apt.eyona.com/SHA256SUMS | head -n 1
```

- A line appears: the repository answers, run the installer again.
- Nothing appears: look at the server's DNS, then at the outgoing firewall (ports 80 and 443).

## The console does not open

First ask the server itself:

```sh
curl -sk -o /dev/null -w '%{http_code}\n' https://localhost:9071/ngadmin/
```

- **`303`**: the console works. A firewall in front of the server blocks port **9071**: open it.
- **Anything else**: run `./fluid-ng-installer status`.

Also look at `OPEN_CONSOLE` in `/root/fluid-ng.conf`. With `ngadmin`, the console answers everyone. With `no`, it answers only the addresses of `ADMIN_NETWORKS`: if your browser goes through a VPN, its address is not that of your ssh connection. After a change:

```sh
./fluid-ng-installer configure
```

## The administrator's account is locked

Ten wrong passwords lock it for an hour. To open it again at once, with your domain:

```sh
su - zimbra -c 'zmprov ma admin@example.org zimbraAccountStatus active'
```

## The certificate does not come

Almost always port 80, closed from the Internet: [Get the certificate](certificat.md#if-it-fails).

## The console shows every service stopped, but mail works

Two possible causes.

**The scheduled task service (`cron`) is stopped**: the state of the services is no longer recorded. Check:

```sh
systemctl is-active cron
```

If the answer is not `active`, the installer starts it again, or gives in an `ALERT` line the command to type:

```sh
./fluid-ng-installer configure
```

**The logs have changed their date format**, after an Ubuntu upgrade for example. Check:

```sh
tail -n 1 /var/log/zimbra-stats.log | cut -c1-25
```

The line must begin like `Dec 26 02:10:00`. If it begins like `2026-12-26T02:10:00`, put the former format back:

```sh
/opt/zimbra/libexec/zmsyslogsetup
```

In both cases, the state of the services comes back within a few minutes.

## Mail does not leave

Look at the queue:

```sh
/opt/zimbra/common/sbin/postqueue -p
```

- **`Connection timed out` to port 25**: your provider blocks sending. Ask them to open outgoing port 25.
- **A refusal from the other server**: read its reason. What is missing is often the reverse name, the SPF or the DKIM signature: [Get your mail accepted](courrier.md).

## Mail does not arrive

- Does the domain's MX lead to the server? From your computer: `nslookup -type=mx example.org`.
- Is port 25 open from the Internet?
- Is an update under way? The access stays closed until `reopen`; `./fluid-ng-installer status` says so.

## An "UNCHECKED contents" message after a restart

The administrator may receive one, while the antivirus loads its signatures. Nothing to do, if no more come afterwards.

## Ask for help

Open a ticket on [the project's repository](https://github.com/fluid-ng/fluid-ng/issues), with your version of Ubuntu, that of Fluid-NG, and the output of `status`. Read it over first: it contains your server's name and addresses.

For a security flaw, no ticket: write to [security@fluid-ng.com](mailto:security@fluid-ng.com).
