# Install Fluid-NG

From a fresh Ubuntu to the first login. The installation takes about 40 minutes. Everything is done as `root`, on a single server. Later, to go to a new version: [Update](serveur/mise-a-jour.md). You already have a Zimbra 8.8? Install this new server first, then: [Moving from Zimbra 8.8](serveur/migrer.md).

## 1. What you need

The DNS and the ports to open in front of the server are in [Before you install](serveur/avant.md).

- An **Ubuntu 24.04** server, amd64, with at least **8 GB of memory**. Ubuntu 22.04 works too, but for a new installation, take 24.04: you will not have to [upgrade Ubuntu](serveur/ubuntu-2404.md) later.
- An **up to date** Ubuntu. Otherwise, Ubuntu starts its own updates right after the installation, and they can take half an hour:

  ```sh
  apt update
  apt upgrade
  ```

  If a window opens, keep what it suggests. Then restart, and connect again:

  ```sh
  reboot
  ```
- A **full name** for it, for example `mail.example.org`, that leads to the server's own address. Set it like this, with your name:

  ```sh
  hostnamectl set-hostname mail.example.org
  ```

  Nothing to write in the hosts file: the installer takes care of it, on a cloud image too, and shows the change before "Install".
- A terminal of at least 80 columns by 24 lines.

To become `root` from an ordinary account: `sudo -i`.

## 2. Download, check, unpack

On Ubuntu 22.04, write `ubuntu22` instead of `ubuntu24`. Stay in `/opt`.

```sh
cd /opt && wget https://apt.eyona.com/archives/fluid-ng-ga159-ubuntu24-amd64.tgz
wget -qO- https://apt.eyona.com/SHA256SUMS | grep "archives/fluid-ng-ga159-ubuntu24-amd64.tgz$" | sed "s#archives/##" | sha256sum -c
```

The second command must print `OK`. If it prints anything else, go no further. The sum checks that the download is intact, not where it comes from.

```sh
tar xzf fluid-ng-ga159-ubuntu24-amd64.tgz && cd fluid-ng-ga159-ubuntu24-amd64
```

## 3. Run the installer

```sh
./fluid-ng-installer
```

The screens follow the server's language: English, or French on a server set to French. To have them in English: `LANG=C.UTF-8 ./fluid-ng-installer`.

Everything happens on five screens. The useful keys are recalled at the bottom of each: arrows to choose, Space to tick, Enter to go on, Esc to go back.

| Screen | What it asks |
|---|---|
| Check | It looks at the machine and changes nothing. All is well: Enter. If not, it says what to fix; then the `r` key checks again. |
| Name | The full name of the server (`mail.example.org`), then the mail domain (`example.org`). The administrator will be `admin@` followed by the domain. |
| Modules | All are ticked. Keep at least the webmail and the administration console; untick what you have no use for. |
| Summary | Read it, then "Install". |
| Installation | About 40 minutes, without a question. The bar does not move evenly: this is normal. |

![The modules screen: all six are ticked](images/installeur-modules.png)

![The summary: the server, the domain, the modules, the change in the hosts file, then "Install"](images/installeur-resume.png)

The installer also adds the two-factor authentication module, without turning it on: the choice is yours, later.

![The installation under way: the step, the bar and the time elapsed](images/installeur-suivi.png)

The connection dropped, or the window closed? The installation goes on without it. Connect again and run `./fluid-ng-installer` from the same folder: you follow it again.

The installation stopped? The screen says why and what to do; run again, it takes up where it was. [If something goes wrong](serveur/depannage.md#during-the-installation).

## 4. Log in

The last screen gives the addresses and the account.

![The last screen: the addresses of the webmail and of the console, the account, the file of the password](images/installeur-fin.png)

- Webmail: `https://mail.example.org/ng/` (your name).
- Administrator: `admin@example.org` (your domain). The generated password is never shown; to read it:

  ```sh
  cat /root/fluid-ng-installer/admin-password
  ```
- The server starts with a certificate it signed itself: the browser warns the first time. Check that the address is yours, then accept the exception.
- Ten wrong passwords lock an administrator's account for an hour; to unlock it at once: `su - zimbra -c 'zmprov ma admin@example.org zimbraAccountStatus active'`.
- Administration console: `https://mail.example.org:9071/ngadmin/`, from any address, with the administrator's password. Zimbra's old console (7071) is installed but closed to the network: [open it](serveur/ancienne-console.md).

## 5. Next

[First settings](serveur/premiers-reglages.md): the certificate, a first account. Then [get your mail accepted](serveur/courrier.md): the signature, the DNS, a test message. Something does not answer? [If something goes wrong](serveur/depannage.md).

## Going further

- Without screens, from an answers file: [Install without screens](serveur/sans-ecran.md).
- Every setting, updates, the firewall, the apt repository, the answers file: [the installer's reference](installeur.md).
- The same steps, played by Ansible: [the role's README](../installeur/ansible/README.md).
