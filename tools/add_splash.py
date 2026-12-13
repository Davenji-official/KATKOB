"""Ajoute un écran de chargement HTML (affiché avant même que Flutter ne démarre) dans build/web/index.html.
Il disparaît tout seul au premier affichage de l'application (événement 'flutter-first-frame')."""
import re, sys

path = 'build/web/index.html'
html = open(path, encoding='utf-8').read()
if 'kk-splash' in html:
    sys.exit(0)

SPLASH = (
    '<div id="kk-splash" style="position:fixed;inset:0;z-index:99999;background:#070b18;display:flex;flex-direction:column;'
    'align-items:center;justify-content:center;color:#fff;font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif">'
    '<div style="font-size:34px;font-weight:800;letter-spacing:3px">KATKOB</div>'
    '<div class="kk-spin"></div>'
    '<div style="margin-top:14px;color:#94a3b8;font-size:13px">Chargement…</div>'
    '<style>@keyframes kkspin{to{transform:rotate(360deg)}}'
    '.kk-spin{width:34px;height:34px;margin-top:20px;border:4px solid #1e293b;border-top-color:#2563eb;border-radius:50%;'
    'animation:kkspin .9s linear infinite}</style></div>'
    '<script>window.addEventListener("flutter-first-frame",function(){var s=document.getElementById("kk-splash");'
    'if(s){s.style.transition="opacity .25s";s.style.opacity="0";setTimeout(function(){s.remove()},300)}});'
    'setTimeout(function(){var s=document.getElementById("kk-splash");if(s){s.remove()}},45000);</script>'
)

m = re.search(r'<body[^>]*>', html)
if not m:
    sys.exit('balise <body> introuvable: écran de chargement non ajouté')
html = html[:m.end()] + SPLASH + html[m.end():]
open(path, 'w', encoding='utf-8').write(html)
print('Écran de chargement ajouté.')
