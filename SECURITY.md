# Reporting a security flaw (Fluid-NG)

## How

Write to **security@fluid-ng.com**. One message is enough; in English or French.

Please do not publish anything before we have been able to fix it: no public ticket, no forum post, no exploit code.

Tell us, as far as you know:
- what is affected: the component and its version (for example “zimbra-nginx 1.30.8”, “fluid-ng-front 0.x”), and the Fluid-NG version;
- what an attacker gets, and what they need to start with (network access, an account, administrator rights);
- how to reproduce it, in a few lines. Without ready-to-use exploit code, if you can avoid it.

## What we do

- We read every report. We guarantee no deadline: we fix as well as we can, according to severity, and a flaw in an exposed part (proxy, authentication, webmail) goes ahead of any other work.
- We tell you where we stand, and when the fix is released.
- The changelog, published with the sources, will state the fixes. For a flaw in another vendor's component, we report it to that vendor first, then publish 15 days later.

## What is in scope

The code we write (Fluid-NG modules, installer, console), our builds and packages, and our patches to Zimbra's sources.

A flaw in another vendor's component (Zimbra itself, nginx, OpenSSL…): tell us as well. We report it privately to its vendor, with a fix when we have one, and leave time to fix it.

## Encryption

We do not advertise an encryption key for now. If you prefer not to send the details in the clear, write first to say so: we will agree on a way.

This file is also described by [/.well-known/security.txt](https://fluid-ng.com/.well-known/security.txt) (RFC 9116).
