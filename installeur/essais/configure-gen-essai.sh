#!/bin/bash
# The generation of configure (docs/installeur.md, 'The services route'): CONFIGURE_SUM computed on the installer's
# text, and checked against the last line of CONFIGURE_GENS. The route services of full-upgrade refuses a server whose
# last configure was of another generation: a change to what configure lays down must add a line to the table.
# What the sum covers: all the text outside the functions, but the table itself; configure, and each function whose name
# shows as a word (letters, digits, « _ », « - », « . ») in the text of one already taken, strings included, from near
# to near. Blank lines and comment-only lines are left out, outside heredocs, whose bodies are kept whole (n8).
# The checks besides:
# - each « name() » line has its « { » on it, and ends on its own line (« ; } ») or on the first « } » alone below;
# - no call by variable in the functions taken (a command word that begins with an expansion), but those of SV_ALLOWED
#   below, each with its reason, and a path under a variable (« "$ZIMBRA/bin/…" »), which cannot name a function; each
#   entry of the list is seen, or it is stale;
# - no path of the installer's tree in the functions taken (« $0 », BASH_SOURCE, FU_SELF, FU_MIG, outside single quotes
#   and in the heredocs that expand), but in those of TREE_ALLOWED below (n9);
# - ANSWER_KEYS is the list of keys load_answers takes.
# Then the same checks on mutants of the installer's text, in memory: each must fail where it is meant to (a call by
# variable, a path of the tree, a new key), or move the sum or not (a comment, a heredoc, a function outside the
# closure, a line of the table).
# Any user, no network, nothing written:
#   bash installeur/essais/configure-gen-essai.sh            the checks, « ok … » or « ÉCHEC … » a line
#   bash installeur/essais/configure-gen-essai.sh --somme    CONFIGURE_SUM alone, for a new line of the table
# Needs bash and python3. Code 0 only without ÉCHEC.
set -u
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${CONFIGURE_GEN_INSTALLER:-$R/installeur/fluid-ng-installer}
[ -f "$INST" ] || { echo "ÉCHEC $INST absent"; exit 1; }
command -v python3 >/dev/null || { echo "ÉCHEC python3 absent"; exit 1; }
python3 -I - "$INST" "${1:-}" <<'EOF'
import hashlib, re, sys

path, mode = sys.argv[1], sys.argv[2]
# Calls by variable that are judged: the variable, and why it names no function of the installer.
SV_ALLOWED = {
    'TFA': "the config of zcs-ng-2fa, a program of its package",
    'c': "« /usr/sbin/<module>-config », a program of the module's package",
    'ON_FAIL': "the failure handler, set by the commands, which lays nothing down",
    'cfg': "the name of Zimbra's own function (zcsngConfigureApt or fluidngConfigureApt), read from its utilfunc.sh and never one of the installer's",
    'MIGRER_BIN': "the migrator's program (/usr/lib/fluid-ng/fluid-ng-migrer), a file of its package, never a function of the installer",
    'pc': "postconf's command line (« $ZIMBRA/common/sbin/postconf -c <conf> »), a program of Zimbra",
}
# Paths of the tree in the functions taken, judged: the function, and why configure does not read the tree there.
TREE_ALLOWED = {
    'self_cmd': "prints the command to type, nothing is read from it",
}
FUN = re.compile(r'^([A-Za-z_][A-Za-z0-9_]*)\(\)')
HEREDOC = re.compile(r'(?<!<)<<(?!<)(-?)\s*(\\?)([\'"]?)([A-Za-z_][A-Za-z0-9_]*)\3')
TREE = re.compile(r'\$0\b|\$\{0[}:#%]|BASH_SOURCE|\bFU_SELF\b|\bFU_MIG\b')

def skip_brace(text, i):
    depth = 1
    while i < len(text) and depth:
        if text[i] == '\\': i += 2; continue
        if text.startswith('${', i): depth += 1; i += 2; continue
        if text[i] == '}': depth -= 1
        i += 1
    return i

def skip_arith(text, i):
    depth = 2
    while i < len(text) and depth:
        if text[i] == '(': depth += 1
        elif text[i] == ')': depth -= 1
        i += 1
    return i

KEYWORDS = ('then', 'do', 'else', 'elif', 'if', 'while', 'until', '!', 'time', '{')
ASSIGN = re.compile(r'^[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?=')
EXPANSION = re.compile(r'\$\{?([A-Za-z_][A-Za-z0-9_]*|[0-9@*#?$!-])\}?"?')

class Reader:
    """Command words that begin with an expansion, in a function's text read line after line: a small reader of the
    shell's quotes, a level per command substitution, subshell or array; the patterns of case and the inside of
    « [[ … ]] » left out. It also gives the text a line expands: single quotes and comments taken away."""
    def __init__(self):
        self.q = ['0']                  # quotes: 0 unquoted, 1 '…', 2 "…", 3 $'…'
        self.lv = [self.level(True)]    # per unquoted level: at a command position, the word, the cases
        self.cont = False
    @staticmethod
    def level(cp):
        return {'cp': cp, 'w': None, 'wt': '', 'case': [], 'dbl': False}
    def pattern(self, lv):
        return bool(lv['case']) and lv['case'][-1] in ('head', 'pat')
    def push(self, cp):
        self.q.append('0'); self.lv.append(self.level(cp))
    def start(self, text, i, found):
        lv = self.lv[-1]
        lv['w'], lv['wt'] = i, ''
        if not lv['cp'] or self.pattern(lv) or lv['dbl']:
            return
        c = text[i]
        if c == '$' or (c == '"' and text.startswith('$', i + 1)):
            j = i + 1 if c == '"' else i
            if text.startswith('$((', j):
                return
            if text.startswith('$(', j):
                found.append('$(…)'); return
            m = EXPANSION.match(text, j)
            if m and not text.startswith('/', m.end()):
                found.append(m.group(1))
    def end(self):
        lv = self.lv[-1]
        if lv['w'] is None:
            return
        w, lv['w'] = lv['wt'], None
        if lv['dbl']:
            if w == ']]': lv['dbl'] = False
            lv['cp'] = False
        elif w == '[[' and lv['cp']:
            lv['dbl'] = True; lv['cp'] = False
        elif w == 'esac' and lv['case']:
            lv['case'].pop(); lv['cp'] = False
        elif lv['case'] and lv['case'][-1] == 'head':
            if w == 'in': lv['case'][-1] = 'pat'
        elif self.pattern(lv):
            pass
        elif w == 'case' and lv['cp']:
            lv['case'].append('head'); lv['cp'] = False
        elif ASSIGN.match(w) or w in KEYWORDS:
            lv['cp'] = True
        else:
            lv['cp'] = False
    def feed(self, text):
        found = []
        self.mask = [True] * len(text)
        lv = self.lv[-1]
        if self.q[-1] == '0' and not self.cont and not self.pattern(lv) and not lv['dbl']:
            lv['cp'] = True
        self.cont = False
        i, n = 0, len(text)
        while i < n:
            c, top, lv = text[i], self.q[-1], self.lv[-1]
            if top == '1':
                if c == "'": self.q.pop()
                else: self.mask[i] = False
                i += 1; continue
            if top == '3':
                if c == '\\': self.mask[i:i + 2] = [False] * len(self.mask[i:i + 2]); i += 2; continue
                if c == "'": self.q.pop()
                else: self.mask[i] = False
                i += 1; continue
            if c == '\\':
                if i == n - 1:
                    if top == '0': self.cont = True
                    i += 1; continue
                if top == '0' and lv['w'] is None: self.start(text, i, found)
                i += 2; continue
            if top == '2':
                if c == '"': self.q.pop(); i += 1; continue
                if text.startswith('$((', i): i = skip_arith(text, i + 3); continue
                if text.startswith('$(', i): self.push(True); i += 2; continue
                if text.startswith('${', i): i = skip_brace(text, i + 2); continue
                i += 1; continue
            if c in ' \t':
                self.end(); i += 1; continue
            if c == '#' and lv['w'] is None:
                self.mask[i:] = [False] * (n - i)
                break
            if lv['dbl'] and c in '&|()<>':
                if lv['w'] is None: lv['w'], lv['wt'] = i, ''
                lv['wt'] += c; i += 1; continue
            if c in ';&|':
                self.end()
                if text.startswith(';;', i) or text.startswith(';&', i):
                    if lv['case']: lv['case'][-1] = 'pat'
                    lv['cp'] = False
                    i += 3 if text.startswith(';;&', i) else 2; continue
                lv['cp'] = True; i += 1; continue
            if c == ')':
                self.end()
                if lv['case'] and lv['case'][-1] == 'pat':
                    lv['case'][-1] = 'cmd'; lv['cp'] = True
                elif len(self.lv) > 1:
                    self.q.pop(); self.lv.pop()
                else:
                    lv['cp'] = True
                i += 1; continue
            if c == '(':
                if text.startswith('((', i) and lv['w'] is None:
                    i = skip_arith(text, i + 2); lv['cp'] = False; continue
                if self.pattern(lv):
                    i += 1; continue
                array = lv['w'] is not None and text[i - 1] == '='
                if not array: self.end()
                self.push(not array); i += 1; continue
            if lv['w'] is None:
                self.start(text, i, found)
            if c == "'": self.q.append('1'); i += 1; continue
            if text.startswith("$'", i): self.q.append('3'); i += 2; continue
            if c == '"': self.q.append('2'); i += 1; continue
            if text.startswith('$((', i): i = skip_arith(text, i + 3); continue
            if text.startswith('$(', i): self.push(True); i += 2; continue
            if text.startswith('${', i): i = skip_brace(text, i + 2); continue
            lv['wt'] += c
            i += 1
        if self.q[-1] == '0' and not self.cont:
            self.end()
        self.live = ''.join(ch for ch, m in zip(text, self.mask) if m)
        return found


def judge(lines):
    """The sum and the checks of one text of the installer: (sum, [(name, good, details)], what was read)."""
    errors = []
    outside = []          # kept lines outside the functions
    funcs = {}            # name -> kept lines
    order = []            # function names, in the file's order
    scan = {}             # name -> [(line number, text)] to scan for calls (heredoc bodies left out)
    bodies = {}           # name -> [(line number, text)] of the heredocs whose delimiter is not quoted (they expand)
    starts = []           # (function, line number) of each heredoc's first line in a function
    cur = None            # the multi-line function being read
    heredoc = None        # (delimiter, tabs stripped, delimiter quoted)
    table = False

    def keep(sec, text, n, body):
        if sec is None:
            outside.append(text)
        else:
            funcs[sec].append(text)
            if not body:
                scan[sec].append((n, text))
            elif not heredoc[2]:
                bodies[sec].append((n, text))

    for n, line in enumerate(lines, 1):
        sec = cur
        if heredoc:
            t = line.lstrip('\t') if heredoc[1] else line
            keep(sec, line, n, True)
            if t == heredoc[0]:
                heredoc = None
            continue
        if cur is None:
            if line.startswith("CONFIGURE_GENS='"):
                table = True
            if table:
                if line == "'":
                    table = False
                continue
            m = FUN.match(line)
            if m:
                name, rest = m.group(1), line[m.end():]
                if not re.match(r'[ \t]*\{', rest):
                    errors.append(f"l. {n} : « {name}() » sans « {{ » sur sa ligne")
                if name in funcs:
                    errors.append(f"l. {n} : « {name}() » défini deux fois")
                funcs[name] = []; scan[name] = []; bodies[name] = []; order.append(name)
                sec = name
                if not re.search(r';[ \t]*\}[ \t]*(#.*)?$', rest):
                    cur = name
        else:
            if FUN.match(line):
                errors.append(f"l. {n} : « {FUN.match(line).group(1)}() » ouvert dans {cur}, avant son « }} »")
            if line == '}':
                cur = None
        if line.strip() == '' or line.lstrip().startswith('#'):
            continue
        keep(sec, line, n, False)
        m = HEREDOC.search(line)
        if m:
            heredoc = (m.group(4), m.group(1) == '-', bool(m.group(2) or m.group(3)))
            if sec is not None:
                starts.append((sec, n))
    if cur:
        errors.append(f"{cur} : pas de « }} » seul à la fin")
    if heredoc:
        errors.append(f"heredoc {heredoc[0]} sans fin")

    # The closure of configure, by the names in the text.
    names = set(funcs)
    taken, todo = set(), ['configure']
    while todo:
        f = todo.pop()
        if f in taken or f not in funcs:
            continue
        taken.add(f)
        text = '\n'.join(funcs[f])[len(f) + 2:]
        for w in re.findall(r'[A-Za-z0-9_.-]+', text):
            if w in names and w not in taken:
                todo.append(w)

    h = hashlib.sha256()
    h.update(b'== outside\n')
    for t in outside:
        h.update(t.encode('utf-8') + b'\n')
    for f in order:
        if f in taken:
            h.update(f'== {f}\n'.encode('utf-8'))
            for t in funcs[f]:
                h.update(t.encode('utf-8') + b'\n')
    total = h.hexdigest()

    bad_calls, bad_tree, seen_calls, seen_tree = [], [], set(), set()
    for f in order:
        if f not in taken:
            continue
        r = Reader()
        for k, (n, t) in enumerate(scan[f]):
            if k == 0:
                t = t.split('{', 1)[1] if '{' in t else ''
            for v in r.feed(t):
                if v in SV_ALLOWED:
                    seen_calls.add(v)
                else:
                    bad_calls.append(f"{f}, l. {n} : « {v} » : {t.strip()[:120]}")
            if TREE.search(r.live):
                if f in TREE_ALLOWED:
                    seen_tree.add(f)
                else:
                    bad_tree.append(f"{f}, l. {n} : {t.strip()[:120]}")
        for n, t in bodies[f]:
            if TREE.search(t):
                if f in TREE_ALLOWED:
                    seen_tree.add(f)
                else:
                    bad_tree.append(f"{f}, l. {n} (heredoc) : {t.strip()[:120]}")

    # ANSWER_KEYS against load_answers.
    keys_line = next((l for l in lines if l.startswith('ANSWER_KEYS="')), '')
    keys = set(keys_line[len('ANSWER_KEYS="'):].rstrip('"').split())
    case = next((l.strip() for l in funcs.get('load_answers', []) if re.match(r'^\s+HOSTNAME\|', l)), '')
    taken_keys = set(case.rstrip(')').split('|')) if case else set()

    # The table.
    tbl, inside = [], False
    for l in lines:
        if l.startswith("CONFIGURE_GENS='"): inside = True; continue
        if inside:
            if l == "'": break
            if l.strip(): tbl.append(l.split())
    gens = [int(r[0]) for r in tbl if r and r[0].isdigit()]
    stale_calls = sorted(set(SV_ALLOWED) - seen_calls)
    stale_tree = sorted(set(TREE_ALLOWED) - seen_tree)
    res = [
        ("C1 chaque fonction a sa forme : « nom() { » sur sa ligne, finie sur sa ligne ou par « } » seul", not errors, errors),
        (f"C2 aucun appel par variable hors de la liste jugée ({', '.join(sorted(SV_ALLOWED))}), dans les {len(taken)} fonctions prises", not bad_calls, bad_calls),
        ("C2b chaque appel de la liste jugée est vu dans les fonctions prises", not stale_calls, [f"jamais vu : {v}" for v in stale_calls]),
        ("C3 aucun chemin de l'arbre de l'installeur dans les fonctions prises, hors de la liste jugée (n9)", not bad_tree, bad_tree),
        ("C3b chaque fonction de la liste jugée des chemins de l'arbre est prise, et en porte un", not stale_tree, [f"pas prise, ou sans chemin : {v}" for v in stale_tree]),
        ("C4 ANSWER_KEYS est la liste des clés de load_answers", bool(keys) and keys == taken_keys,
         [f"en trop dans ANSWER_KEYS : {' '.join(sorted(keys - taken_keys))}", f"manquent : {' '.join(sorted(taken_keys - keys))}"]),
        ("C5 CONFIGURE_GENS : une ligne « <gen> <somme> » par génération, de 1 à n",
         bool(tbl) and all(len(r) == 2 and re.fullmatch(r'[0-9a-f]{64}', r[1]) for r in tbl) and gens == list(range(1, len(tbl) + 1)),
         [' '.join(r) for r in tbl]),
        (f"C6 CONFIGURE_SUM ({total[:16]}…, {len(taken)} fonctions, {len(outside)} lignes hors des fonctions) est celle de la dernière ligne",
         bool(tbl) and tbl[-1][-1] == total,
         [f"dernière ligne : {' '.join(tbl[-1]) if tbl else 'aucune'}", f"calculée : {total}", "si configure change ce qu'il pose, ajouter une ligne « <gen + 1> <somme> »"]),
    ]
    return total, res, {'order': order, 'taken': taken, 'starts': starts, 'tbl': tbl}

lines = open(path, encoding='utf-8').read().split('\n')
if lines and lines[-1] == '':
    lines.pop()
total, res, seen = judge(lines)
if mode == '--somme':
    print(total)
    sys.exit(0 if res[0][1] else 1)

ok = ko = 0
def say(name, good, detail=()):
    global ok, ko
    if good:
        print(f"ok {name}"); ok += 1
    else:
        print(f"ÉCHEC {name}"); ko += 1
        for d in list(detail)[:20]:
            print(f"      {d}")
for name, good, detail in res:
    say(name, good, detail)

# The mutants: each one a change of the text, and what the checks must say of it.
def at(prefix):
    return next(i for i, l in enumerate(lines) if l.startswith(prefix))
def insert(index, text):
    return lines[:index + 1] + [text] + lines[index + 1:]
cfg = at('configure() {')
other = next(f for f in seen['order'] if f not in seen['taken'] and lines[at(f + '()')].rstrip().endswith('{'))
hd = next(n for f, n in seen['starts'] if f in seen['taken'])
case_i = next(i for i, l in enumerate(lines) if re.match(r'^\s+HOSTNAME\|', l))
last_tbl = at("CONFIGURE_GENS='") + len(seen['tbl'])
MUT = [
    ("M1 un appel par variable dans configure : C2 échoue", insert(cfg, '    "$ESSAI_X" go'), 'C2', False),
    ("M2 un appel par variable après « && » : C2 échoue", insert(cfg, '    true && "$ESSAI_X"'), 'C2', False),
    ("M3 un appel par variable dans « $( ) » : C2 échoue", insert(cfg, '    x=$("$ESSAI_X" go)'), 'C2', False),
    ("M4 « $0 » dans configure : C3 échoue", insert(cfg, '    cat "$0" > /dev/null'), 'C3', False),
    ("M5 FU_MIG dans configure : C3 échoue", insert(cfg, '    bash "$FU_MIG" check'), 'C3', False),
    ("M6 « $0 » d'un programme awk entre apostrophes : C2 et C3 passent", insert(cfg, "    awk '{ print $0 }' /dev/null"), 'C3', True),
    ("M7 une clé neuve dans load_answers : C4 échoue",
     lines[:case_i] + [lines[case_i].replace('HOSTNAME|', 'HOSTNAME|ESSAI_CLE|', 1)] + lines[case_i + 1:], 'C4', False),
    ("M8 un commentaire seul dans configure : la somme ne bouge pas", insert(cfg, '    # essai'), 'sum', True),
    ("M9 une ligne de code dans configure : la somme bouge", insert(cfg, '    : essai'), 'sum', False),
    (f"M10 une ligne de code dans {other}, hors de la fermeture : la somme ne bouge pas", insert(at(other + '()'), '    : essai'), 'sum', True),
    (f"M11 une ligne de commentaire dans un heredoc d'une fonction prise (l. {hd}) : la somme bouge (n8)", insert(hd - 1, '# essai'), 'sum', False),
    ("M12 une ligne hors des fonctions : la somme bouge", lines[:at('ANSWER_KEYS="')] + ['ESSAI_X=1'] + lines[at('ANSWER_KEYS="'):], 'sum', False),
    ("M13 une ligne neuve de la table, même somme : la somme ne bouge pas, C5 passe",
     lines[:last_tbl + 1] + [f"{len(seen['tbl']) + 1} {total}"] + lines[last_tbl + 1:], 'C5', True),
]
for name, text, which, want in MUT:
    t2, r2, _ = judge(text)
    by = {n.split(' ')[0]: g for n, g, _ in r2}
    if which == 'sum':
        good = (t2 == total) == want
        detail = [f"somme : {t2}"]
    else:
        good = by[which] == want and (which != 'C3' or by['C2'])
        if which == 'C5':
            good = good and t2 == total
        detail = [f"{n} : {'ok' if g else 'ÉCHEC'}" for n, g, _ in r2]
    say(name, good, detail)
print(f"configure-gen-essai : {ok} ok, {ko} ÉCHEC")
sys.exit(1 if ko else 0)
EOF
