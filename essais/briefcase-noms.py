#!/usr/bin/env python3
"""Essai de l'affichage des noms (propriétaire, auteur de la modification, créateur, auteur du verrou) dans le
porte-documents de Classic : la liste détaillée (ZmDetailListView.js) et l'aperçu (ZmPreviewPaneView.js). Les vrais
fichiers sont chargés sous Nashorn (jjs, présent dans l'image de build, pas ailleurs) avec des doublures vides pour tout
ce qu'ils nomment, puis les fonctions d'affichage sont appelées avec un nom qui porte une balise : rien de ce qui est écrit
dans la page ne doit la contenir.
usage : python3 -I briefcase-noms.py <dossier WebRoot/js/zimbraMail/briefcase/view>   (code 0 : tout est encodé)"""
import os, re, subprocess, sys, tempfile
view = sys.argv[1]
HOSTILE = "</span><img src=x onerror=1><span>"

def prelude(path):
    text = open(path, encoding="utf-8").read()
    names = sorted(set(re.findall(r"\b((?:Zm|Dwt|Aj[xd])[A-Za-z0-9_]*)\b", text)))
    props = {}
    for o, p in re.findall(r"\b((?:Zm|Dwt|Aj[xd])[A-Za-z0-9_]*)\.([A-Za-z_][A-Za-z0-9_]*)", text):
        props.setdefault(o, set()).add(p)
    js = ["var appCtxt = {get: function(k){ return 'moi@exemple.test'; }, getById: function(){ return null; }};"]
    for n in names:
        if n in ("ZmDetailListView", "ZmPreviewView", "ZmPreviewPaneView"):
            continue
        if n == "ZmListView":
            js.append("var ZmListView = function(){}; ZmListView.prototype = {_getCellContents: function(){ return 0; }};")
        elif n == "AjxStringUtil":
            js.append("var AjxStringUtil = {htmlEncode: function(s){ return String(s).replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/\"/g,'&quot;'); }};")
        elif n == "ZmMsg":
            js.append("var ZmMsg = {};")
        elif n in ("ZmBriefcaseBaseView", "DwtComposite", "DwtControl"):
            js.append("var %s = function(){}; %s.prototype = {};" % (n, n))
        else:
            body = ", ".join("%s: '%s_%s'" % (p, n, p) for p in sorted(props.get(n, [])))
            js.append("var %s = {%s};" % (n, body))
    return js

def run(path, after):
    js = prelude(path) + ["load('%s');" % path, after]
    f = tempfile.NamedTemporaryFile("w", suffix=".js", delete=False); f.write("\n".join(js)); f.close()
    r = subprocess.run(["jjs", "--language=es6", f.name], capture_output=True, text=True)
    os.unlink(f.name)
    return r.stdout + r.stderr

bad = []
# la liste détaillée : la colonne « de »
out = run(view + "/ZmDetailListView.js", """
var self = Object.create(ZmDetailListView.prototype), htmlArr = [];
ZmDetailListView.prototype._getCellContents.call(self, htmlArr, 0, {modifier: '%s@exemple.test', creator: 'x@exemple.test'}, ZmItem.F_FROM, 0, {});
print('LISTE=' + htmlArr.join(''));
""" % HOSTILE)
print(out.strip()[-300:])
if "LISTE=" not in out or "<img" in out.split("LISTE=", 1)[1]:
    bad.append("liste : le nom du propriétaire sort avec sa balise")
# l'aperçu : dossier (propriétaire), puis fichier (modifié par, créé par, verrouillé par)
out = run(view + "/ZmPreviewPaneView.js", """
function Z(){ return {innerHTML: '', className: ''}; }
Dwt.setVisible = function(){}; AjxImg = {getImageHtml: function(){ return ''; }};
AjxDateFormat = {LONG: 1, SHORT: 2, getDateTimeInstance: function(){ return {format: function(){ return 'date'; }}; }, getDateInstance: function(){ return {format: function(){ return 'date'; }}; }};
ZmMimeTable = {getInfo: function(){ return null; }};
AjxTemplate = {expand: function(){ return ''; }};
var self = Object.create(ZmPreviewView.prototype);
self._headerName = Z(); self._headerImage = Z(); self._headerModifier = Z(); self._headerCreator = Z(); self._headerModified = Z();
self._headerCreated = Z(); self._lockStatus = Z(); self._headerLockTime = Z(); self._headerLockUser = Z();
self._setIframeContent = function(){}; self.setNotes = function(){}; self._onResize = function(){};
var H = '%s';
ZmPreviewView.prototype._setFolder.call(self, {name: 'dossier', getOwner: function(){ return H; }});
print('DOSSIER_PROPRIETAIRE=' + self._headerModifier.innerHTML);
ZmPreviewView.prototype._setHeader.call(self, {name: 'fichier', contentType: 'text/plain', modifier: H, creator: H, lockUser: H, locked: true, lockTime: 0, contentChangeDate: null, createDate: null});
print('MODIFIE_PAR=' + self._headerModifier.innerHTML);
print('CREE_PAR=' + self._headerCreator.innerHTML);
print('VERROUILLE_PAR=' + self._headerLockUser.innerHTML);
""" % HOSTILE)
print(out.strip()[-700:])
for k in ("DOSSIER_PROPRIETAIRE", "MODIFIE_PAR", "CREE_PAR", "VERROUILLE_PAR"):
    m = re.search(k + r"=(.*)", out)
    if not m:
        bad.append("aperçu : %s non rendu" % k)
    elif "<img" in m.group(1):
        bad.append("aperçu : %s sort avec sa balise" % k)
for b in bad:
    print("ÉCHEC : " + b)
sys.exit(1 if bad else 0)
