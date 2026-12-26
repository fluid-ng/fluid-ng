# First settings

The server is installed. Here, in order, is what remains to be done before you give out addresses.

## 1. Enter the console

Open `https://mail.example.org:9071/ngadmin/`, with your server's name.

- Address: `admin@example.org`, with your domain.
- Password: the installer drew it at random. To read it, as `root` on the server:

  ```sh
  cat /root/fluid-ng-installer/admin-password
  ```

The first time, the browser warns that the certificate is not recognised: the server signed it itself. Check that the address is yours, then accept the exception. Step 2 settles this.

The page does not open? See [If something goes wrong](depannage.md#the-console-does-not-open).

## 2. Get a certificate

[Get the certificate](certificat.md): ten minutes, free, and then it renews itself.

## 3. Change the administrator's password

In the console: "Domains", your domain, the `admin` account, then "Change the password". Make it long. The console then takes you back to its sign-in page: sign in with the new one. Ten wrong passwords lock the account for an hour.

The file of step 1 keeps the old password: it no longer opens anything.

## 4. Get your mail accepted

Without a DKIM signature or a reverse name, your messages often land in the spam folder, and nothing tells you. Five steps, to do before you write to the outside: [Get your mail accepted](courrier.md).

## 5. Create an account

In the console: "Domains", your domain, "New account", then "Create the account". The details are in [Accounts](https://fluid-ng.com/en/guides/console/comptes.html).

The person then opens the webmail: `https://mail.example.org/ng/`. At the first login, it asks them to choose their own password: the box that requires it is ticked in advance.

Phones (ActiveSync) are closed at first. To open them for this account: on its page, "Phone synchronisation", "open".

## 6. Try it

The administrator's mailbox already holds dozens of "Service … stopped" and "Service … started" messages: they come from the installation.

1. From the webmail, write to an outside address, then reply from that address.
2. Check that the message you sent is not in the spam folder.
3. In the console, "Services": everything must be running.

## If you want it: two-factor authentication

It is installed, but off, and nothing requires it. To offer it, set it in the console, on an account or on a class of service. Each person then turns it on in their webmail: [Two-factor authentication](https://fluid-ng.com/en/guides/2fa.html).

## Before you receive real mail

Set up a backup of the whole machine, and try to restore it once. The installer does not back up your mailboxes.
