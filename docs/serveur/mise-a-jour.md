# Update

To go to a new version (a "GA"), a single command: `full-upgrade`. You then check, and `reopen` opens the access again. Allow an hour, at a quiet time: the full updates we measured took 23 to 33 minutes.

During the update, nobody can sign in. The mail that arrives is not lost: the servers that send it keep it and try again.

> **On GA 154 with Ubuntu 22.04, and you want to go to 24.04?** Do not install 158 or 159 first: follow [its own page](ubuntu-2404.md), which does both. **Already on GA 158 with 22.04? Do not upgrade Ubuntu now**: it will be possible from the next rebuilt Zimbra archive on, announced on that page.

## 1. Download the new version

As `root`. On the second line, put the number of the new version, and `ubuntu22` if the server runs Ubuntu 22.04.

```sh
cd /opt
A=fluid-ng-ga159-ubuntu24-amd64
wget https://apt.eyona.com/archives/$A.tgz
wget -qO- https://apt.eyona.com/SHA256SUMS | grep "archives/$A.tgz$" | sed "s#archives/##" | sha256sum -c
```

The last command must print `OK`. If not, go no further.

```sh
tar xzf $A.tgz && cd $A
```

## 2. Check the server

```sh
./fluid-ng-installer check
```

It changes nothing. At the end, it must say `checks: ok`.

**It says that the server's name leads to `127.0.1.1`?** This is common on a machine rented from a provider: at each restart, it rewrites its hosts file. Under this message, the installer prints two or three lines to paste, made for your server. Paste them in order. The last one restarts the mail server: allow two to three minutes without it. Then run `check` again.

## 3. Take a snapshot of the machine

In your hypervisor or at your provider's, take a snapshot of the whole machine, with its memory or with the machine powered off, and note its name. **It is the only complete way back.** The installer cannot take it for you. Then check the time with `timedatectl`: a snapshot can leave the clock behind.

## 4. Update

```sh
./fluid-ng-installer full-upgrade
```

1. It checks the server, and changes nothing.
2. It asks for the name of the snapshot, then for `yes`.
3. It closes the access, updates, and prints a report.

If only the webmail, the console or other separate services change, it says so: it then does not stop the mail server, asks for no snapshot and does not close the access. There is nothing to reopen: skip step 5.

Your connection drops? The update goes on. Connect again, go back to the folder of step 1, then:

```sh
./fluid-ng-installer full-upgrade --suivre
```

It stops on the way? It says why, and what to type. Most often, you fix the cause and run the same command again.

If it answers `services route refused … configure … then … full-upgrade`: nothing has been changed. Type the two commands it shows, in order; `configure` may restart a few services, without closing access.

## 5. Check, then reopen

The access is still closed. Read the report, then:

```sh
./fluid-ng-installer status
```

It must say `services: all running`. Two lines are normal: `access: upgrade closure`, the access is still closed, and the `ALERT` that reminds you that the console (9071) is open to the whole network. Any other `ALERT` line: read it before you reopen.

- All is well: reopen.

  ```sh
  ./fluid-ng-installer reopen
  ```

- Something is wrong: **do not reopen**, and go back to the snapshot.

**After `reopen`, there is no way back** without losing the mail received since.

To try the webmail yourself before reopening, add the IP address of your computer to `/root/fluid-ng.conf` before step 4, for example `ADMIN_NETWORKS=203.0.113.25`. The access then stays open to that address after the update. It can also reach the old Zimbra console.

## Going back

- **Before `reopen`**: go back to the snapshot. You lose what happened between the snapshot and the closing of the access; so take it just before step 4.
- **After `reopen`**: fix forward, without going back.

## Between two versions

Ubuntu's own updates are done as on any server, with `apt-get update` then `apt-get upgrade`. A Fluid-NG fix published for the same GA comes the same way. The Zimbra packages delivered in the archive stay at their version until the next `full-upgrade`: [the reference](../installeur.md#ga-packages-held-at-their-version) says which ones, and why.

## Further reading

- What changes in each version: [the release log](../../CHANGELOG.md).
- Going from Ubuntu 22.04 to 24.04: [its own page](ubuntu-2404.md).
- Each step and each stop: [the installer reference](../installeur.md#upgrading-an-installation).
