#!/bin/sh
# Treeless clone (commits only) of a Zimbra repository, all branches and tags.
r="$1"
[ -d "$r" ] || git clone -q --filter=tree:0 --no-checkout "https://github.com/Zimbra/$r.git" "$r" 2>/dev/null
git -C "$r" fetch -q --tags origin 2>/dev/null
echo "$r $(git -C "$r" rev-list --all --count 2>/dev/null)"
