#!/usr/bin/env python3
"""Une page par prof visible sur le site : /profs/prenom-langue-xxxxxx/. Un prof suspendu, masqué ou parti perd sa page.
Lancé toutes les heures par .github/workflows/pages.yml, avant outils/pages-langues.py. Lit seulement ce que tout visiteur peut déjà lire.
Tant que le site est en maintenance, aucune page de prof n'est écrite."""
import html, json, pathlib, re, shutil, sys, urllib.request
R=pathlib.Path(__file__).resolve().parent.parent;SITE='https://talk-international.com'
src=(R/'outils/pages-langues.py').read_text(encoding='utf8')
# mêmes styles, mêmes outils que les pages de langue
exec(compile(src[:src.index('urls=[SITE') if 'urls=[SITE' in src else src.index('HOMES=')],'pages-langues','exec'))
URL=re.search(r"SB_URL='([^']+)'",INDEX).group(1);KEY=re.search(r"SB_KEY='([^']+)'",INDEX).group(1)
def lire(chemin,corps=None):
    q=urllib.request.Request(URL+'/rest/v1/'+chemin,data=None if corps is None else json.dumps(corps).encode(),headers={'apikey':KEY,'Content-Type':'application/json'})
    with urllib.request.urlopen(q,timeout=30) as x:return json.load(x)
def fiche(t):
    n,l=t['prenom_affiche'].strip(),t['langue'];de=L[l][0];s=f"{re.sub('[^a-z0-9]+','-',slug(n)).strip('-') or 'prof'}-{slug(l)}-{re.sub('[^a-z0-9]','',t['id'])[:6]}"
    u=f'{SITE}/profs/{s}/';bio=(t.get('presentation') or '').strip();titre=(t.get('titre') or '').strip()
    prix=f"{float(t['prix_heure']):.2f}".replace('.',',').replace(',00','')
    desc=(f'{n}, prof {de} en visio, à partir de {prix} € le cours de 50 minutes. '+re.sub(r'\s+',' ',bio))[:155].rsplit(' ',1)[0]
    img=f"{URL}/storage/v1/object/public/medias/{t['photo_path']}" if t.get('photo_path') else ''
    infos=[(a,b) for a,b in (('Niveaux',t.get('niveaux')),('Langues parlées',t.get('langues_parlees')),('Expérience',t.get('experience')),('Spécialités',', '.join(t.get('specialites') or []))) if b]
    ld=[fil(('Accueil',SITE+'/'),(f'Cours {de}',SITE+adr('fr',l)),(n,u)),{"@context":"https://schema.org","@type":"ProfilePage","url":u,"mainEntity":{"@type":"Person","name":n,"jobTitle":f'Prof {de}',"url":u,**({"image":img} if img else {})}}]
    p=tete('fr',f'{n}, prof {de} en ligne | Talk International',desc,None,ld)
    p=re.sub(r'\n<link rel="alternate"[^>]*>','',p).replace(f'href="{SITE}/cours/"',f'href="{u}"',1).replace(f'content="{SITE}/cours/"',f'content="{u}"')
    if img:p=p.replace(f'{SITE}/img/partage.png',html.escape(img))
    p+=f"""
<div class="h"><h1>{e(n)}, prof {e(de)}</h1>{f'<p>{e(titre)}</p>' if titre else ''}<a class="btn" href="/?fiche={t['id']}">Voir les horaires et réserver</a></div></div></header>
<main><section><div class="w v"><div class="g" {'style="font-size:0"' if img else 'aria-hidden="true"'}>{f'<img src="{html.escape(img)}" alt="{e(n)}, prof {e(de)}" style="width:100%;height:100%;object-fit:cover">' if img else e(n[:1])}</div><div><h2>À propos</h2><p style="margin-top:24px;white-space:pre-line;font-size:20px">{e(bio)}</p><ul class="p">{''.join(f'<li><b>{a}</b><br>{e(str(b))}</li>' for a,b in infos)}<li><b>{prix} €</b> le cours de 50 minutes</li></ul></div></div></section>
<section class="x b"><div class="w"><h2>Un premier échange gratuit</h2><p>Vous parlez 30 minutes avec {e(n)}, en visio, pour expliquer vos attentes. Ensuite, vous décidez.</p></div></section>
<section><div class="w"><a class="btn" href="{adr('fr',l)}">Tout savoir sur les cours {e(de)}</a></div></section></main>
"""+re.sub(r'<br>.*(?=</div></footer>)','',pied('fr'))
    return s,p
# le site s'ouvre et se ferme avec le bouton de l'administration : on demande son état à la base
if '--essai' not in sys.argv:FERME=lire('rpc/site_ferme',{}) is not False
D0=R/'profs'
if FERME:profs=[]
else:
    vis=set(lire('rpc/profs_visibles',{}))
    profs=[t for t in lire('teachers?statut=eq.valide&select=id,prenom_affiche,langue,prix_heure,niveaux,langues_parlees,experience,specialites,titre,presentation,photo_path') if t['id'] in vis and t['langue'] in L]
F=dict(map(fiche,profs))
if '--essai' in sys.argv:
    F=dict([fiche(dict(id='a1b2c3d4-0000',prenom_affiche='Amina',langue='Arabe',prix_heure=18,niveaux='Tous niveaux',langues_parlees='Arabe, français',experience='8 ans',specialites=['Coran','Enfants'],titre="L'arabe pas à pas",presentation="J'enseigne l'arabe <b>littéraire</b>.\nAvec l'écriture dès le premier cours.",photo_path=None))]);print(list(F.values())[0]);sys.exit()
if D0.exists():shutil.rmtree(D0)
D0.mkdir()
for s,p in F.items():(D0/s).mkdir();(D0/s/'index.html').write_text(p,encoding='utf8')
(D0/'liste.json').write_text(json.dumps(sorted(F)),encoding='utf8')
print(len(F),'pages de profs','(site fermé)' if FERME else '')
