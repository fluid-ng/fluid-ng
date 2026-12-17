# Install Fluid-NG

From a new Ubuntu server to your first sign-in, in seven steps. Each step is one sentence and the few commands
to type. Everything is done as `root`, on one server. The installation takes about 30 minutes.

This page is the short way. The whole detail (every setting, upgrades, firewall, apt) is in
[the installer's reference](installeur.md).

## Before you start

- A server with **Ubuntu 24.04** (or 22.04), amd64, and **8 GB of memory** or more.
- To become `root` from an ordinary account, the first thing to do: `sudo -i`. `wget` may be missing on a minimal
  Ubuntu: `apt-get install -y wget`.
- A **full host name** for it (for example `mail.example.org`), which must lead to the server's own address.
  On a new Ubuntu, set it like this, with your name and your server's address (here `203.0.113.10`):

  ```sh
  hostnamectl set-hostname mail.example.org
  nano /etc/hosts
  ```

  In that file, replace the line that starts with `127.0.1.1` by the address followed by the name:
  `203.0.113.10 mail.example.org`. The installer refuses the `127.0.1.1` line. Check with `hostname -f`.
- Ports 25, 80, 110, 143, 389, 443, 465, 587, 993, 995 and 7071 free (a new server has them free).

## 1. Download the archive

The archive holds Zimbra 10.1, built from its sources, and the installer. On Ubuntu 22.04, write `ubuntu22` where
the commands say `ubuntu24`.

The download goes into `/opt`, not into `/root`: the installer's package tool cannot read the archive's folder under
`/root`, and the check fails.

```sh
cd /opt
wget https://apt.eyona.com/archives/fluid-ng-ga150a-ubuntu24-amd64.tgz
```

## 2. Check it

The checksum comes from the list on the same site; the command prints `OK`, or stops with an error.

```sh
wget -qO- https://apt.eyona.com/SHA256SUMS | grep "archives/fluid-ng-ga150a-ubuntu24-amd64.tgz$" | sed "s#archives/##" | sha256sum -c
```

## 3. Unpack it, and go into its folder

```sh
tar xzf fluid-ng-ga150a-ubuntu24-amd64.tgz && cd fluid-ng-ga150a-ubuntu24-amd64
```

## 4. Answer the questions

The installer asks four short questions and writes your settings file, `/root/fluid-ng.conf`:

```sh
./fluid-ng-installer init
```

- **The full name of the server**, for example `mail.example.org`: the one you gave in "Before you start" is offered,
  press Enter to keep it.
- **The mail domain**, for example `example.org`: the administrator is `admin@` that domain. The end of the name above
  is offered.
- **The firewall**: press Enter (`yes`), the installer closes Zimbra's internal ports to the network.
- **The networks that may reach the administration consoles**: your own address, or your office's range
  (`203.0.113.0/24`). Left empty, the consoles answer only on the server itself.

`init` never overwrites a file: to answer again, edit `/root/fluid-ng.conf` or delete it.

The installer adds its own package repository: there is nothing to add by hand. To write the file yourself, for a
script or a tool such as Ansible, copy `fluid-ng.conf.example`: [the reference](installeur.md) lists every line.

## 5. Check the server, then install

The first command changes nothing and says what is missing; the second installs Zimbra (25 to 30 minutes).

```sh
./fluid-ng-installer check
./fluid-ng-installer install
```

At this point `check` may say that the spell checker and the attachment preview are not installed: this is
expected, and step 6 adds them if you want them (`fluid-ng-spell` and `fluid-ng-convert`).

## 6. Add the modules

The modules are the console, the two-factor authentication and the webmail. Install their packages, name them
in the settings file, then apply.

```sh
apt-get update && apt-get install --no-install-recommends fluid-ng-2fa fluid-ng-admin fluid-ng-front
echo "MODULES=fluid-ng-2fa fluid-ng-admin fluid-ng-front" >> /root/fluid-ng.conf
./fluid-ng-installer configure
./fluid-ng-installer status
```

The installer refuses the console without the two-factor module: keep the three together.

## 7. Sign in

Open the webmail at `https://mail.example.org/ng/` (your host name). The administrator is `admin@example.org`
(your domain); the generated password is in a file that is never printed or logged:

```sh
cat /root/fluid-ng-installer/admin-password
```

The server starts with a certificate it signed itself, so your browser will warn the first time: check that the address
is yours, then accept the exception. A certificate from an authority can replace it later.

**Set up the second factor right away** for this administrator, in the webmail: until it is set, anyone who knows
the password could set it up in your place ([the reference](installeur.md), "Second factor for administrators").
Until then, `status` says that this administrator has no second factor: it is expected, and it is the one thing
to do now.

The administration console is at `https://mail.example.org:9071/ngadmin/`. By default it answers only on the server
itself, unless you gave a network at step 4: to add one later, put `ADMIN_NETWORKS=<your network>` in
`/root/fluid-ng.conf` and run `./fluid-ng-installer configure` again. The console asks for the second factor.

**For the other accounts.** `configure` opens the second factor on the administrator's account. If the Security section of
the webmail says "Your administrator has not opened it for this account." for the administrator, run `configure` again. For
the other accounts, open it for everyone (it is not required, only offered):
`su - zimbra -c "zmprov mc default zimbraFeatureTwoFactorAuthAvailable TRUE"`.

## Coming from GA 150

A server already in GA 150, brought there by the previous installer, takes the installer of this page (steps 1 to 3). Then
`./fluid-ng-installer full-upgrade` says "nothing to update", since Zimbra is the same, but `status` stays red (the firewall, the
console limit) until `configure` has been run: run it with your answers file, `/root/fluid-ng.conf` (or the former
`/root/zcs-ng.conf`, which the installer still reads when it is alone):

```sh
./fluid-ng-installer configure
./fluid-ng-installer status
```

On the trial server it took 160 seconds, nothing was cut, the firewall stayed active throughout, and `status` was green
afterwards. With the same answers file as before, the service does not stop (`configure` restarts the mail service only when a setting changes). The rest of the upgrades: [the reference](installeur.md), "Upgrading an installation".

## Going further

- Everything the installer does, and every setting: [the installer's reference](installeur.md).
- Updating to a new version: the same reference, "Upgrading an installation".
- The same steps, played by Ansible: [`installeur/ansible/README.md`](../installeur/ansible/README.md).
