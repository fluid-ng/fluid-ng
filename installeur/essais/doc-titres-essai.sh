#!/bin/bash
# Static test (nothing installed, nothing started): the doc titles quoted by the installer, the Ansible role, the
# tests and the docs themselves exist in the docs, in the right language.
#   D1  a title quoted in English ('Title') after docs/X.md exists as a heading of docs/X.md;
#   D2  a title quoted in French (« Titre ») after docs/X.md exists as a heading of docs/fr/X.md;
#   D3  a title quoted after docs/fr/X.md is French and exists there; docs/X.md must exist for any docs/fr/X.md;
#   D4  docs/X.md and docs/fr/X.md have the same sequence of headings (same number, same levels);
#   D6  the relative links of the translated docs, in both languages, lead to files that exist;
#   D7  every installeur/... path quoted by a doc exists in the tree;
#   D8  the code blocks of docs/X.md and docs/fr/X.md match: a sh/bash block (commands) is identical but for its
#       comments, its <placeholders> and the text of its echo; a plain block (an output, a listing) has the same number
#       of lines (the translation touched no command);
#   D10 the docs name the files, units and tables the installer writes now, not those of before the renaming
#       (the *_OLD constants of the installer), in the docs of the installer (both languages) and the answers example;
#   D5  every docs/X.md cited by a file of installeur/ exists (docs/ or docs/fr/);
#   D11 the docs write ALERT, as the installer prints it, not ALERTE (the common word "alerte" stays in the French sentences).
# A cited title matches a heading when equal, or when the heading continues after it with " : ", ": ", ", " or " (" (the
# heading says more than the citation). A paragraph that opens with a bold title ("**Title.** text") counts as a
# heading for the citations (not for D4). Backticks and extra spaces are ignored.
# D2 also refuses a French title « » quoted by code (any file but .md) after a doc that has an English version.
# Out of scope: CHANGELOG.md (keeps its past entries as they were), paquets/ (their own README and unit files, which
# quote the docs under the names they will have after the renaming) and sources/ (the patches of zm-build: a comment
# changed there changes install.sh in the archive, hence the archive's number, and preparer-sources.sh compares the tree
# after git am; its French title stays until the next archive is renumbered for a real reason). D5 looks at the files of installeur/ only.
# Usage: doc-titres-essai.sh [tree]   (default: the tree this script is in). Prints the failures, then "N ok, M FAIL".
set -u
T=${1:-$(cd "$(dirname "$0")/../.." && pwd)}
exec python3 -I - "$T" <<'PY'
import os, re, sys

root = sys.argv[1]
SKIP_DIRS = {'.git', 'node_modules', '__pycache__'}
SKIP_TOP = {'paquets', 'sources'}
SKIP_PATHS = {'installeur/ecrans/vendor'}
SKIP_FILES = {'CHANGELOG.md', 'doc-titres-essai.sh'}

def norm(s):
    s = s.replace('`', '')
    s = re.sub(r'\s+', ' ', s).strip()
    return s

def headings(path):
    out = []
    fence = False
    with open(path, encoding='utf-8') as f:
        for line in f:
            if re.match(r'^\s*(```|~~~)', line):
                fence = not fence
                continue
            if fence:
                continue
            m = re.match(r'^(#{1,6}) +(.*?) *#*$', line.rstrip('\n'))
            if m:
                out.append((len(m.group(1)), norm(m.group(2))))
    return out

def bolds(path):
    out = []
    fence = False
    with open(path, encoding='utf-8') as f:
        for line in f:
            if re.match(r'^\s*(```|~~~)', line):
                fence = not fence
                continue
            if fence:
                continue
            m = re.match(r'^\s*(?:[-*]\s+)?\*\*(.+?)\*\*(.*)$', line.rstrip('\n'))
            if m:
                b = norm(m.group(1)).rstrip('.')
                out.append((0, b))
                if m.group(2).startswith(','):
                    out.append((0, norm(b + m.group(2).split(':')[0]).rstrip('.')))
    return out

_cache = {}
def titles(rel):
    if rel not in _cache:
        p = os.path.join(root, rel)
        _cache[rel] = headings(p) if os.path.isfile(p) else None
    return _cache[rel]

def anchors(rel):
    hs = titles(rel)
    if hs is None:
        return None
    return hs + bolds(os.path.join(root, rel))

def matches(cited, hs):
    c = norm(cited)
    for _, h in hs:
        if h == c or any(h.startswith(c + sep) for sep in (' : ', ': ', ', ', ' (')):
            return True
    return False

ok = 0
fails = []
def check(cond, msg):
    global ok
    if cond:
        ok += 1
    else:
        fails.append(msg)

# sources: every text file of the tree
files = []
for d, ds, fs in os.walk(root):
    ds[:] = [x for x in ds if x not in SKIP_DIRS and not (d == root and x in SKIP_TOP) and os.path.relpath(os.path.join(d, x), root) not in SKIP_PATHS]
    for f in fs:
        if f in SKIP_FILES or f == '.DS_Store':
            continue
        files.append(os.path.join(d, f))
files.sort()

# A: docs/X.md, 'Title' | docs/X.md, « Titre »   B: « Titre » of docs/X.md
RA = re.compile(r"(docs/(?:fr/)?[\w.-]+\.md)\s*,\s*(?:'([^']+?)'(?=[\s),.;:\]]|$)|« ?([^»]+?) ?»)")
RB = re.compile(r"« ?([^»]+?) ?» (?:of|de|du|d') ?(docs/(?:fr/)?[\w.-]+\.md)")
RC = re.compile(r"docs/(?:fr/)?[\w.-]+\.md")
cites = []
mentioned = {}
for p in files:
    try:
        with open(p, encoding='utf-8') as f:
            txt = f.read()
    except (UnicodeDecodeError, OSError):
        continue
    if 'docs/' not in txt:
        continue
    rel = os.path.relpath(p, root)
    # a comment or a quoted text carried over to the next line reads as one line
    flat = re.sub(r'\n[ \t]*(?:#|//|;|\*|-)?[ \t]*', ' ', txt)
    for m in RA.finditer(flat):
        lang = 'en' if m.group(2) is not None else 'fr'
        cites.append((rel, m.group(1), m.group(2) if lang == 'en' else m.group(3), lang))
    for m in RB.finditer(flat):
        cites.append((rel, m.group(2), m.group(1), 'fr'))
    for m in RC.finditer(txt):
        mentioned.setdefault(m.group(0), set()).add(rel)

for rel, doc, title, lang in cites:
    is_fr = doc.startswith('docs/fr/')
    if lang == 'fr' and not is_fr and not rel.endswith('.md') and not rel.startswith('docs/') \
            and os.path.isfile(os.path.join(root, 'docs', 'fr', os.path.basename(doc))):
        fails.append("D2 %s: « %s » after %s is a French title: the code cites the English one, 'Title'" % (rel, title, doc))
        continue
    base = doc[len('docs/fr/'):] if is_fr else doc[len('docs/'):]
    target = ('docs/fr/' + base) if (lang == 'fr') else ('docs/' + base)
    if lang == 'fr' and not is_fr and not os.path.isfile(os.path.join(root, target)):
        target = 'docs/' + base  # a doc with no English version stays French, in docs/
    if is_fr and lang == 'en':
        fails.append("D3 %s: English title '%s' after %s: the French docs quote French titles" % (rel, title, doc))
        continue
    hs = anchors(target)
    if hs is None:
        fails.append("D%s %s: %s is quoted from %s, which does not exist" % ('2' if lang == 'fr' else '1', rel, ("« %s »" % title) if lang == 'fr' else ("'%s'" % title), target))
        continue
    check(matches(title, hs), "D%s %s: %s title '%s' is not a heading of %s" % ('2' if lang == 'fr' else '1', rel, 'French' if lang == 'fr' else 'English', title, target))

# D5: every cited file exists
for doc, who in sorted(mentioned.items()):
    who = {w for w in who if w.startswith('installeur/')}
    if not who:
        continue
    exists = os.path.isfile(os.path.join(root, doc))
    check(exists, "D5 %s: cited by %s, does not exist" % (doc, ', '.join(sorted(who)[:3])))

# D3/D4: the French twins
# Three French docs have their English original elsewhere than in docs/ (the repository's own files, the Ansible role's README).
ENGLISH_ORIGINAL = {'CHANGELOG.md': 'CHANGELOG.md', 'SECURITY.md': 'SECURITY.md', 'installeur-ansible.md': 'installeur/ansible/README.md'}
frdir = os.path.join(root, 'docs', 'fr')
if os.path.isdir(frdir):
    for f in sorted(os.listdir(frdir)):
        if not f.endswith('.md'):
            continue
        en = titles('docs/' + f)
        if en is None and f in ENGLISH_ORIGINAL:
            en = titles(ENGLISH_ORIGINAL[f])
        fr = titles('docs/fr/' + f)
        check(en is not None, "D3 docs/fr/%s: docs/%s does not exist" % (f, f))
        if en is None:
            continue
        a = [l for l, _ in en]
        b = [l for l, _ in fr]
        same = a == b
        msg = "D4 docs/%s and docs/fr/%s: headings differ (%d against %d)" % (f, f, len(a), len(b))
        if not same and len(a) == len(b):
            i = next(i for i in range(len(a)) if a[i] != b[i])
            msg = "D4 docs/%s and docs/fr/%s: heading %d has level %d against %d ('%s' / '%s')" % (f, f, i + 1, a[i], b[i], en[i][1], fr[i][1])
        check(same, msg)

# D6: the relative links of the translated docs (both languages) point at files that exist
if os.path.isdir(frdir):
    for f in sorted(os.listdir(frdir)):
        if not f.endswith('.md'):
            continue
        for rel in ('docs/' + f, 'docs/fr/' + f):
            p = os.path.join(root, rel)
            if not os.path.isfile(p):
                continue
            with open(p, encoding='utf-8') as fh:
                body = fh.read()
            body = re.sub(r'(?ms)^(```|~~~).*?^\1', '', body)
            for m in re.finditer(r'\]\(([^)\s]+)\)', body):
                t = m.group(1).split('#')[0]
                if not t or re.match(r'^[a-z]+:', t):
                    continue
                check(os.path.exists(os.path.normpath(os.path.join(os.path.dirname(p), t))), "D6 %s: link to %s leads nowhere" % (rel, t))

# D9: the references from one doc to another, [x.md](x.md), "Title" (English) or « Titre » (French), find their title;
# "(in French)" is said only of a doc that has no English version
RX = re.compile(r'\]\(([^)\s]+?\.md)(?:#[^)]*)?\)((?:\s*\((?:in French|en français)\))?)\s*,?\s*(?:"([^"]+)"|« ?([^»]+?) ?»)')
twins = set(os.listdir(frdir)) if os.path.isdir(frdir) else set()
nref = 0
for d in ('docs', 'docs/fr'):
    dd = os.path.join(root, d)
    if not os.path.isdir(dd):
        continue
    for f in sorted(os.listdir(dd)):
        p = os.path.join(dd, f)
        if not f.endswith('.md') or not os.path.isfile(p):
            continue
        with open(p, encoding='utf-8') as fh:
            flat = re.sub(r'\n[ \t]*(?:[-*>]|\|)?[ \t]*', ' ', fh.read())
        for m in RX.finditer(flat):
            nref += 1
            target = os.path.normpath(os.path.join(d, m.group(1)))
            base = os.path.basename(target)
            lang = 'en' if m.group(3) is not None else 'fr'
            title = m.group(3) if lang == 'en' else m.group(4)
            if lang == 'fr' and d == 'docs' and base in twins:
                target = 'docs/fr/' + base
            a = anchors(target)
            where = "D9 %s/%s" % (d, f)
            if a is None:
                fails.append("%s: reference to %s, which does not exist" % (where, target))
                continue
            check(matches(title, a), "%s: '%s' is not a title of %s" % (where, title, target))
            if m.group(2):
                check(base not in twins or d == 'docs/fr', "%s: %s is said to be in French, but docs/%s is English" % (where, base, base))

# D7: every installeur/... path quoted by a doc (docs/ and docs/fr/) exists in the tree
# but the paths the docs quote as the NAME OF BEFORE the renaming (the table of the old names, D10): they do not exist any more.
FORMER_PATHS = {'installeur/ansible/zcs-ng.yml'}
for d in ('docs', 'docs/fr'):
    dd = os.path.join(root, d)
    if not os.path.isdir(dd):
        continue
    for f in sorted(os.listdir(dd)):
        p = os.path.join(dd, f)
        if not f.endswith('.md') or not os.path.isfile(p):
            continue
        with open(p, encoding='utf-8') as fh:
            body = fh.read()
        seen = set()
        for m in re.finditer(r'(?<![\w/.-])installeur/[\w./@+-]*[\w/]', body):
            t = m.group(0)
            if t in seen:
                continue
            seen.add(t)
            if t in FORMER_PATHS:
                continue
            check(os.path.exists(os.path.join(root, t)), "D7 %s/%s: path %s does not exist" % (d, f, t))

# D8: the code blocks of docs/X.md and docs/fr/X.md are the same but for comments and <placeholders> (the translation touched no command)
def skel(line):
    # what a translation may change: the comment (from a "#" preceded by a blank, or at the start of the line) and the
    # words of a <placeholder>; everything else, the commands and their arguments, must stay as it was
    line = re.sub(r'(^|\s)#.*$', r'\1#', line.rstrip('\n'))
    line = re.sub(r'(echo|printf) +"[^"]*"', r'\1 ""', line)
    return re.sub(r'<[^<>\n]*>', '<>', line)

def blocks(path):
    out = []
    cur = None
    with open(path, encoding='utf-8') as fh:
        for n, line in enumerate(fh, 1):
            mm = re.match(r'^\s*(```|~~~)\s*(\w*)', line)
            if mm:
                if cur is None:
                    cur = (n, [], mm.group(2))
                else:
                    out.append(cur)
                    cur = None
                continue
            if cur is not None:
                cur[1].append(line)
    return out

if os.path.isdir(frdir):
    for f in sorted(os.listdir(frdir)):
        if not f.endswith('.md'):
            continue
        pe = os.path.join(root, 'docs', f)
        if not os.path.isfile(pe) and f in ENGLISH_ORIGINAL:
            pe = os.path.join(root, ENGLISH_ORIGINAL[f])
        pf = os.path.join(root, 'docs', 'fr', f)
        if not os.path.isfile(pe):
            continue
        be, bf = blocks(pe), blocks(pf)
        check(len(be) == len(bf), "D8 docs/%s: %d code blocks against %d in docs/fr/%s" % (f, len(be), len(bf), f))
        for (ne, le, ie), (nf, lf, if_) in zip(be, bf):
            # a block with a language (sh, bash...) holds commands: compared line by line; a plain block is an output
            # or a listing that the translation says in its own words: same number of lines
            if ie in ('sh', 'bash', 'shell'):
                same = [skel(x) for x in le] == [skel(x) for x in lf]
            else:
                same = len(le) == len(lf)
            msg = "D8 docs/%s block at line %d differs from docs/fr/%s block at line %d" % (f, ne, f, nf)
            if not same:
                diff = [i for i in range(max(len(le), len(lf))) if (le[i] if i < len(le) else None) != (lf[i] if i < len(lf) else None)]
                i = diff[0]
                msg += " (%d lines differ, first: %r / %r)" % (len(diff), (le[i] if i < len(le) else '').rstrip()[:70], (lf[i] if i < len(lf) else '').rstrip()[:70])
            check(same, msg)

# D11: the docs, in both languages, write ALERT where they name what the installer prints (its messages are English,
# "ALERT firewall: ..."); the common word "alerte" stays in the French sentences. The CHANGELOG keeps its past entries as they were.
for dirpath, dirnames, filenames in os.walk(os.path.join(root, 'docs')):
    dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
    for f in sorted(filenames):
        if not f.endswith('.md') or f in SKIP_FILES:
            continue
        p = os.path.join(dirpath, f)
        with open(p, encoding='utf-8') as fh:
            n = len(re.findall(r'\bALERTE\b', fh.read()))
        check(n == 0, "D11 %s: %d times ALERTE, the installer prints ALERT" % (os.path.relpath(p, root), n))

# D10: the docs say the names the installer writes now, not those of before the renaming (the *_OLD constants of the
# installer): a line that talks of the renaming may name them
inst = os.path.join(root, 'installeur', 'fluid-ng-installer')
if os.path.isfile(inst):
    with open(inst, encoding='utf-8') as fh:
        code = fh.read()
    olds = []
    for var, mode in (('STATE_OLD', 'path'), ('NGINX_D_OLD', 'path'), ('FIREWALL_RULES_OLD', 'path'),
                      ('FIREWALL_UNIT_OLD', 'base'), ('GA_PIN_OLD', 'base'), ('ABOVE_PIN_OLD', 'base'),
                      ('MAINT_RULES_OLD', 'path'), ('MAINT_UNIT_OLD', 'base'), ('OFFICE_EGRESS_DROPIN_OLD', 'base'),
                      ('NFT_TABLE_OLD', 'table'), ('NFT_MAINT_OLD', 'table')):
        m = re.search(r'^%s=(\S+)$' % var, code, re.M)
        if not m:
            fails.append("D10 installeur/fluid-ng-installer: %s not found" % var)
            continue
        v = m.group(1)
        if mode == 'table':
            olds.append((var, re.compile(r'inet ' + re.escape(v) + r'(?![\w])')))
        elif mode == 'base':
            olds.append((var, re.compile(r'(?<![\w-])' + re.escape(os.path.basename(v)) + r'(?![\w-])')))
        else:
            olds.append((var, re.compile(re.escape(v) + r'(?![\w-])')))
    # the docs of the installer (installeur, fabrication, migration-zcsplus, migration-mariadb-11.4), in both languages,
    # and the answers example. The docs of the modules (zcs-ng-front, -admin, -eas, -office, webmail/) still describe zcs-ng-* modules with their own route files: they go over to the
    # new names as a whole, at the renaming. A line that talks of the renaming, or whose neighbour does, may name
    # the names of before.
    targets = []
    for d in ('docs', 'docs/fr'):
        for f in sorted(twins):
            if not f.startswith('zcs-ng-'):
                targets.append(d + '/' + f)
    targets.append('installeur/fluid-ng.conf.example')
    for rel in targets:
        p = os.path.join(root, rel)
        if not os.path.isfile(p):
            continue
        with open(p, encoding='utf-8') as fh:
            lines = fh.read().split('\n')
        said = [bool(re.search(r'renam|renomm', l)) for l in lines]
        # the section « Former names » / « Anciens noms » lists the names of before the renaming: it may name them all
        inold = False
        for n, l in enumerate(lines):
            if l.startswith('#'):
                inold = bool(re.match(r'#+\s*(Former names|Anciens noms)\b', l))
            if inold:
                said[n] = True
        for var, rx in olds:
            bad = [n for n, l in enumerate(lines, 1) if rx.search(l) and not (said[n - 1] or (n > 1 and said[n - 2]) or (n < len(lines) and said[n]))]
            check(not bad, "D10 %s: %d line(s) name %s of before the renaming (%s), first at line %d, all: %s" % (rel, len(bad), rx.pattern.replace('\\', ''), var, bad[0] if bad else 0, ' '.join(map(str, bad[:12]))))

# floors: a test that reads nothing proves nothing
for what, n, low in (("citations", len(cites), 60), ("doc-to-doc references", nref, 20)):
    check(n >= low, "floor: %d %s read, at least %d expected" % (n, what, low))

for m in fails:
    print("FAIL " + m)
print("doc-titres-essai: %d ok, %d FAIL" % (ok, len(fails)))
sys.exit(1 if fails else 0)
PY
