# Get the certificate

After the installation, the server has a certificate it signed itself, and browsers warn. The console gets a real one from Let's Encrypt, free of charge, and renews it by itself.

## 1. First, port 80

Let's Encrypt checks that the name is yours by calling your server on **port 80, from the Internet**. This is the first cause of failure, and **the console cannot see it**: its checks start from the server itself and may say "ok" while a firewall blocks the way in front.

Try it yourself, from a phone **on 4G or 5G, with no Wi-Fi and no VPN**: open `http://mail.example.org`, with your name.

- The page goes to `https` and the browser warns: port 80 is open, go on.
- The page does not answer: open port 80 in the firewall placed in front of the server, then try again.

Leave it open afterwards: the renewal needs it.

## 2. Ask for the certificate

In the console: "Certificates", then "Let's Encrypt" on your server. The "Domains" page leads there too, as long as the certificate is the one the server signed itself.

1. Wait for "Reading the certificates…" to end, about twenty seconds, then "Obtain a certificate".
2. Read Let's Encrypt's terms, then tick "I have read these terms, and I accept them for this server." They are asked only the first time.
3. Leave "Options" closed: there is nothing to change there for a first certificate.
4. "Continue". The console asks for your password again if you signed in more than five minutes ago, then checks the names. This changes nothing on the server and takes up to a minute.

## 3. Read the summary

The console gives each name, "proposed" or "dismissed".

- Your server's name must be "proposed", and its probes at "ok".
- "public: no": the server did not reach itself by its public address. Do the phone test of step 1 again. If it fails, open port 80 before going further. If it passes, go on: behind a NAT, a server cannot always call itself.
- `autodiscover` and `autoconfig` are dismissed if they are not in your DNS: this is normal, and prevents nothing.

## 4. Obtain

At the bottom of the summary, leave "Automatic renewal", then "Obtain". After five minutes, the console asks for your password again.

## 5. See that it is done

At the top of the page, "Operation under way" shows the steps, for a minute at most. Then the "Certificate obtained" card gives the ports that already serve the new certificate. If nothing moves, reload the page.

## 6. What changes, and when

- **Right away**: the webmail, the console, and mail clients, for reading and for sending.
- **The next night, between 3 and 4 a.m.**: the rest, through a restart of about a minute. Not to wait: "Restart now". The hour is changed in "Window, restart, reload".

Open the webmail again: the browser no longer warns. To check the sending of mail too, as `root` on the server, with your name:

```sh
openssl s_client -connect mail.example.org:25 -starttls smtp </dev/null 2>/dev/null | openssl x509 -noout -issuer -enddate
```

The answer must name Let's Encrypt and give an end date still to come.

## 7. Open the profiles for iPhone, iPad and Mac

The webmail can give each person a profile that sets up their Apple device by itself, but only with a recognised certificate. It does not find out on its own: once the certificate is obtained, type as `root` on the server:

```sh
fluid-ng-front-config install
fluid-ng-front-config status
```

The second command gives the state: it must no longer show `no profile`.

## If it fails

- **"Let's Encrypt could not reach this server on port 80"**: go back to step 1, then "Start the checks again". The certificate in service has not changed.
- **The server's name is "dismissed"**: the reason is written below it. Most often, the DNS does not lead to the server, or an AAAA record leads elsewhere.
- **"Certificate in place…"**, but a service still serves the old one: "Reload the proxy and the MTA", on the same card. Do not order again.
- **Several failures in a row**: stop and look for the cause. Let's Encrypt limits the number of attempts. "Try first" is a rehearsal that does not count; it needs the "Trial account".

## A certificate from another authority

In the console: "Certificates", then "Commercial certificate" on your server. The console prepares the request, then puts in place the certificate your authority gives you.
