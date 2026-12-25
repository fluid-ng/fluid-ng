# Install Fluid-NG

From a fresh Ubuntu to the first login. The installation of Zimbra takes 25 to 30 minutes. Everything is done as `root`, on a single server. Advanced settings, updates and Ansible are in [the installer reference](installeur.md).

## 1. What you need

- An **Ubuntu 24.04** (or 22.04) server, amd64, with at least **8 GB of memory**.
- A **full name** for it, for example `mail.example.org`, that leads to the server's own address. Set it like this, with your name:

  ```sh
  hostnamectl set-hostname mail.example.org
  ```

  Then open `nano /etc/hosts` and replace the line that starts with `127.0.1.1` by the server's address followed by the name, for example `203.0.113.10 mail.example.org`. Check with `hostname -f`: if it already gives the right name, go on.
- A terminal of at least 80 columns by 24 lines.

To become `root` from an ordinary account: `sudo -i`.

## 2. Download, check, unpack

On Ubuntu 22.04, write `ubuntu22` instead of `ubuntu24`. Stay in `/opt`.

```sh
cd /opt && wget https://apt.eyona.com/archives/fluid-ng-ga154-ubuntu24-amd64.tgz
wget -qO- https://apt.eyona.com/SHA256SUMS | grep "archives/fluid-ng-ga154-ubuntu24-amd64.tgz$" | sed "s#archives/##" | sha256sum -c
tar xzf fluid-ng-ga154-ubuntu24-amd64.tgz && cd fluid-ng-ga154-ubuntu24-amd64
```

The second command must print `OK`. If it prints anything else, go no further. The sum checks that the download is intact, not where it comes from.

## 3. Run the installer

```sh
./fluid-ng-installer
```

With no argument, it asks its questions on screens. Arrows to choose, Tab to change button, Enter to confirm, Space to tick.

| Screen | What it asks |
|---|---|
| Check of the machine | It installs nothing. It shows the result; Enter to go on. If it refuses, what it says is to be fixed (most often the name, step 1), then "Retry". |
| Name of the server | The full name (`mail.example.org`), then the mail domain (`example.org`). The administrator will be `admin@` followed by the domain. |
| Modules | Webmail, administration console and two-factor authentication are ticked. Keep all three; the console requires two-factor authentication. |
| Firewall | Keep "Yes". Then the networks that may reach the console: your address is proposed (under `tmux` or `screen`, type it); empty, only the server itself reaches it. |
| Summary | Read it, then "Install". |
| Installation and end | Zimbra (25 to 30 minutes), then the modules and a check; do not close the window. At the end, the screen gives the addresses. |

If the installation stops, the screen says why; run `./fluid-ng-installer` again, it takes up. Ports, `whiptail`, answers file: [the reference](installeur.md).

## 4. Log in

- Webmail: `https://mail.example.org/ng/` (your name).
- Administrator: `admin@example.org` (your domain). The generated password is never shown; to read it:

  ```sh
  cat /root/fluid-ng-installer/admin-password
  ```
- The server starts with a certificate it signed itself: the browser warns the first time. Check that the address is yours, then accept the exception.
- **The second factor is asked at the administrator's first login.** Have a code application (TOTP) ready on your phone. The webmail gives ten backup codes: keep them. The console then asks for the code again.
- Administration console: `https://mail.example.org:9071/ngadmin/`. It answers only from the networks given on the "Firewall" screen; empty, only from the server.

Everything else (answers file, Ansible, updates, firewall, apt repository): [the reference](installeur.md).
