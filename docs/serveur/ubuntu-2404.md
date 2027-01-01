# Go from Ubuntu 22.04 to 24.04

You first upgrade Ubuntu, with Fluid-NG in place, then install the version of Fluid-NG made for 24.04. Allow **an hour and a half**: incoming mail waits at the senders' servers.

**Installing a new server? Take Ubuntu 24.04 straight away**: this page is not for you.

| Your server, on Ubuntu 22.04 | When to upgrade |
|---|---|
| GA 154 or older | now: Ubuntu 24.04, then GA 159 |
| GA 158 or newer | not yet: from the next rebuilt Zimbra archive on, announced here |

> **Already on GA 158 with 22.04? Do not try now: stay on 22.04.** Wait for the next rebuilt Zimbra archive, announced here. A new GA is not enough: it may keep the same archive. Once Ubuntu is upgraded, the installer would refuse to install this archive over itself, and forcing it would lose the mail.

Everything is typed as `root`.

## 1. Get ready

- Open **two ssh connections**, and keep access to the machine's console (hypervisor or provider): for about ten minutes, no new ssh connection will get through.
- Note the number of services running, to compare at the end:

  ```sh
  su - zimbra -c 'zmcontrol status' | grep -c Running
  ```

- You need 10 GB free under `/usr` and `/var`, and `screen`. For `/boot`, Ubuntu's own tool checks the space, and stops if there is not enough:

  ```sh
  df -h /usr /var /boot
  command -v screen
  ```

- Set third-party repositories aside (monitoring, backup…): they can block the upgrade. Their programs stay installed. See what is there:

  ```sh
  ls /etc/apt/sources.list.d
  ```

  Leave `fluid-ng.sources`, and `ubuntu.sources` if it exists. Rename every other file, here `other.list`:

  ```sh
  cd /etc/apt/sources.list.d
  mv other.list other.list.disabled
  ```

- Simulate Ubuntu's update. The answer must be `0`; otherwise, stop there.

  ```sh
  apt-get update
  apt-get -s --no-remove dist-upgrade | grep -cE '^Inst (zimbra|fluid-ng|zcs-ng)'
  ```

- Then do it:

  ```sh
  apt-get --no-remove dist-upgrade
  ```

  Windows may open: a new kernel, services to restart. Keep what is offered, and confirm with Ok. Configuration files: `n`, keep yours.

- Restart, even if Ubuntu does not ask for it: what a restart upsets then shows before the upgrade. Then wait until the mail server answers again:

  ```sh
  su - zimbra -c 'zmcontrol stop'
  systemctl stop zimbra
  systemctl reboot
  ```

- Download GA 159 for 24.04. The last command must print `OK`:

  ```sh
  cd /opt
  A=fluid-ng-ga159-ubuntu24-amd64
  wget https://apt.eyona.com/archives/$A.tgz
  wget -qO- https://apt.eyona.com/SHA256SUMS | grep "archives/$A.tgz$" | sed "s#archives/##" | sha256sum -c
  ```

- Run its check, without installing anything yet. It works on 22.04 too, and must end with `checks: ok`. If it speaks of `127.0.1.1`, paste the lines it prints, in order, then run it again ([the detail](mise-a-jour.md#2-check-the-server)). **Do not upgrade Ubuntu before this `checks: ok`.**

  ```sh
  tar xzf $A.tgz && cd $A
  ./fluid-ng-installer check
  ```

## 2. Hold the Fluid-NG packages

Without this, Ubuntu would offer to remove them. Run the preparation from the folder of the **new** version, the one for 24.04, extracted in step 1. It takes a minute, and shows nothing at first:

```sh
cd /opt/fluid-ng-ga159-ubuntu24-amd64
./fluid-ng-installer prepare-release-upgrade
```

Do not run it from the folder of your current version: that one does not check whether the upgrade is possible.

It gives the number of packages `held`. If it prints `ERROR`, stop and read the line. `Stay on this Ubuntu`: the upgrade is not possible yet for your server. Nothing has changed, stay on 22.04.

## 3. Stop the mail server, take the snapshot

```sh
su - zimbra -c 'zmcontrol stop'
systemctl stop zimbra
```

Now take a snapshot of the machine, with **all its disks**, and note its name. It is the only way back.

A snapshot can leave the clock behind. Before you go on, check the time, and that you read `System clock synchronized: yes`:

```sh
timedatectl
```

## 4. Upgrade Ubuntu

15 to 20 minutes. Stay in front of it: the upgrade stops at each question. Run the upgrade inside `screen`, so that a dropped connection does not stop it:

```sh
screen -S montee
```

Then, inside `screen`:

```sh
do-release-upgrade
```

| Question | Answer |
|---|---|
| `Continue [yN]`, after the release notes | `y` |
| `Do you want to start the upgrade?` | `d` to read the list, `q` to leave it. No `zimbra` or `fluid-ng` name under `Remove`: `y`. Otherwise `n`, and stop there |
| `limits.conf`, or another configuration file | `n`, keep yours |
| `Reboot recommended` (resolvconf) | Enter |
| `Remove obsolete packages?` | `d`, the same check, then `y` |
| `Restart required` | `y` |

The lines `Hold prevents MarkGarbage of zimbra-…` are normal: they say that our packages stay.

Connection lost? Wait 15 minutes, connect again, then `screen -x`.

The upgrade gives up at the very start ("install all available updates", a repository that does not answer)? Nothing has changed. Fix it, then run `do-release-upgrade` again. To put it off, start the mail server again: `systemctl start zimbra`.

## 5. Check

```sh
lsb_release -rs
dpkg --audit
su - zimbra -c 'zmcontrol status' | grep -c Running
```

You must read `24.04`, then, with nothing in between, the number noted in step 1. The services take a few minutes to start. If not, go back to the snapshot.

Fluid-NG already runs on 24.04 and receives mail. Go on without waiting.

## 6. Install Fluid-NG for 24.04

The archive is already downloaded:

```sh
cd /opt/fluid-ng-ga159-ubuntu24-amd64
./fluid-ng-installer full-upgrade
```

Then follow [Update](mise-a-jour.md#4-update) from step 4 on, up to `reopen`. The snapshot is already taken: give the name of the one from step 3. The installer releases the held packages by itself.

It stops on the way? Do not delete `/root/fluid-ng-installer`: it notes there where to resume.

After `reopen`, put back the repositories set aside in step 1, in their version for 24.04.

## Going back

**Only until `reopen`.** Go back to the snapshot, check the time with `timedatectl`, then start the mail server again:

```sh
systemctl start zimbra
```

| You go back | Mail lost, received and sent |
|---|---|
| before the restart of step 4 | none |
| before `reopen` | that of the minutes between this restart and the closing of access, in step 6 |
| after `reopen` | all of it, since this restart: do not do it |

The packages stay held; the next update releases them. Also put back the repositories set aside in step 1.
