# Install without screens

For a script, a tool like Ansible, or to choose each setting: the installer reads an answers file and asks no question. With the same modules, the result is the same as with the screens.

First prepare the machine ([Before you install](avant.md)), then download, check and unpack the archive ([Install Fluid-NG](../installation.md)). Everything is typed as `root`, in the folder of the archive.

## 1. Write the answers file

Three lines are enough, with your name and your domain:

```sh
cat > /root/fluid-ng.conf <<'END'
HOSTNAME=mail.example.org
DOMAIN=example.org
FIREWALL=yes
END
```

`FIREWALL=yes` closes Zimbra's internal ports to the network. The administrator will be `admin@example.org`.

## 2. Check, then install Zimbra

```sh
./fluid-ng-installer check
./fluid-ng-installer install
```

The first command changes nothing and says what is missing. The second is the longest: allow about 40 minutes for the whole installation. If it stops, fix the cause and run it again.

## 3. Add the modules

The webmail, the console and two-factor authentication (put in place, but off):

```sh
apt-get update
export NEEDRESTART_SUSPEND=1 DEBIAN_FRONTEND=noninteractive
apt-get install -y --no-install-recommends fluid-ng-2fa fluid-ng-admin fluid-ng-front
```

The `export` line avoids Ubuntu's questions, which would stop a script.

Name them in the answers file, and open the console:

```sh
cat >> /root/fluid-ng.conf <<'END'
MODULES=fluid-ng-2fa fluid-ng-admin fluid-ng-front
OPEN_CONSOLE=ngadmin
END
```

The screens offer four more modules. To have one, add its name to the `apt-get install` command **and** to the `MODULES` line:

| Module | What it brings |
|---|---|
| `fluid-ng-eas` | phones (ActiveSync) |
| `fluid-ng-convert` | the preview of attachments, and search in them |
| `fluid-ng-spell` | the spell checker of the classic webmail |
| `fluid-ng-gateway` | the connection of AI tools (MCP), read only; closed as long as you do not open it |

Then apply, and check:

```sh
./fluid-ng-installer configure
./fluid-ng-installer status
```

What follows is the same as with the screens: [First settings](premiers-reglages.md).

## Restrict the access

With the file above, as with the screens, the console answers everyone, behind the administrator's password. To keep it for some addresses, put these two lines in `/root/fluid-ng.conf`, the first in place of `OPEN_CONSOLE=ngadmin`:

| Line | Effect |
|---|---|
| `OPEN_CONSOLE=no` | the console answers only the addresses of `ADMIN_NETWORKS` |
| `ADMIN_NETWORKS=203.0.113.0/24 198.51.100.7` | these addresses, separated by spaces; they also reach [the old Zimbra console](ancienne-console.md) |

Put the address the Internet sees, that of the VPN if you use one. Then:

```sh
./fluid-ng-installer configure
```

A mistake does not lock you out: ssh is not touched. Fix the file and run it again.

## Change a setting later

Edit `/root/fluid-ng.conf`, then run `configure` again. It can be replayed without harm: what is already in place stays as it is. It may restart the mail server, if a setting asks for it.

## Further reading

- Every setting: [the installer reference](../installeur.md) and [the example file](../../installeur/fluid-ng.conf.example).
- With Ansible: [the role provided](../../installeur/ansible/README.md).
- Building the packages yourself: [the build](../fabrication.md).
