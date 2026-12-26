# Open the old Zimbra console

The Fluid-NG console (`/ngadmin/`, port 9071) replaces Zimbra's own (`/zimbraAdmin/`, port 7071). The old one is installed with the server, but **closed to the network**. You are used to it, or a setting is missing? Open it to the addresses you work from.

Everything is typed as `root`, in the folder of the archive.

## Open it

Put your address in place of `203.0.113.5`; several addresses are separated by spaces. It is the address your browser uses on the Internet: that of the VPN if you use one, not always that of your ssh connection.

```sh
sed -i '/^ADMIN_NETWORKS=/d' /root/fluid-ng.conf
echo 'ADMIN_NETWORKS=203.0.113.5' >> /root/fluid-ng.conf
./fluid-ng-installer configure
```

`configure` takes about five minutes. Mail and the webmail keep working; the Fluid-NG console answers only these addresses for about three minutes, then everyone again. A line `ALERT console: 9071 was open to the whole network while …` is then normal.

Then open `https://mail.example.org:7071/zimbraAdmin/`, with your server's name. The account and the password are those of the Fluid-NG console. If there is a firewall in front of the server, it must let port 7071 through from these addresses.

**Do not open port 7071 to the whole Internet**: keep it for the addresses that need it.

## Close it again

```sh
sed -i '/^ADMIN_NETWORKS=/d' /root/fluid-ng.conf
./fluid-ng-installer configure
```

The Fluid-NG console closes to the network too for a few minutes, then comes back; you have to sign in again.

## What works there, and what does not

- We checked the login and the state of the services. Its other pages were not tried one by one.
- If you chose to require two-factor authentication of the administrators, turn it on in the webmail first: the old console cannot do it.
- Let's Encrypt certificates and the Fluid-NG modules are set in the Fluid-NG console, not here.

## And the classic webmail?

It is still there. On the webmail's sign-in page, `https://mail.example.org/ng/`, choose "The classic version".

The technical detail is in [the installer reference](../installeur.md#opening-zimbras-old-console).
