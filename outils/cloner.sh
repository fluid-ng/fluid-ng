#!/bin/sh
# Clone sans arbres (commits seuls) d'un dépôt Zimbra, toutes branches et tags.
r="$1"
[ -d "$r" ] || git clone -q --filter=tree:0 --no-checkout "https://github.com/Zimbra/$r.git" "$r" 2>/dev/null
git -C "$r" fetch -q --tags origin 2>/dev/null
echo "$r $(git -C "$r" rev-list --all --count 2>/dev/null)"
