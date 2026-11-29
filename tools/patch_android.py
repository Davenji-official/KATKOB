"""Applique les réglages Android requis après `flutter create` (exécuté par GitHub Actions)."""
import glob, re, sys

# 1) AndroidManifest: INTERNET, BIOMETRIC, nom de l'app, requêtes d'URL
mp = 'android/app/src/main/AndroidManifest.xml'
m = open(mp, encoding='utf-8').read()
perms = ('<uses-permission android:name="android.permission.INTERNET"/>\n'
         '    <uses-permission android:name="android.permission.USE_BIOMETRIC"/>\n'
         '    <queries><intent><action android:name="android.intent.action.VIEW"/><data android:scheme="https"/></intent></queries>\n')
if 'android.permission.INTERNET' not in m:
    m = re.sub(r'(<manifest[^>]*>)', r'\1\n    ' + perms, m, count=1)
m = re.sub(r'android:label="[^"]*"', 'android:label="KATKOB"', m, count=1)
open(mp, 'w', encoding='utf-8').write(m)

# 2) MainActivity -> FlutterFragmentActivity (requis par local_auth)
for f in glob.glob('android/app/src/main/kotlin/**/MainActivity.kt', recursive=True) + glob.glob('android/app/src/main/java/**/MainActivity.kt', recursive=True):
    t = open(f, encoding='utf-8').read()
    t = t.replace('FlutterActivity', 'FlutterFragmentActivity')
    open(f, 'w', encoding='utf-8').write(t)

# 3) Thèmes AppCompat pour la boîte biométrique
for f in glob.glob('android/app/src/main/res/values*/styles.xml'):
    t = open(f, encoding='utf-8').read()
    t = t.replace('@android:style/Theme.Light.NoTitleBar', 'Theme.AppCompat.Light.NoActionBar').replace('@android:style/Theme.Black.NoTitleBar', 'Theme.AppCompat.NoActionBar')
    open(f, 'w', encoding='utf-8').write(t)

# 4) Titre web
try:
    w = open('web/index.html', encoding='utf-8').read()
    w = re.sub(r'<title>[^<]*</title>', '<title>KATKOB</title>', w)
    open('web/index.html', 'w', encoding='utf-8').write(w)
except FileNotFoundError:
    pass
         
# 5) Corriger le bug Android Lint de AGP 9.3.0 / 9.3.1 sur JDK 17
for f in glob.glob('android/settings.gradle*'):
    t = open(f, encoding='utf-8').read()

    t = re.sub(
        r'(id\s*\(?["\']com\.android\.application["\']\)?\s+version\s+["\'])9\.3\.[01](["\'])',
        r'\g<1>9.3.2\2',
        t
    )

    t = re.sub(
        r'(id\s*\(?["\']com\.android\.library["\']\)?\s+version\s+["\'])9\.3\.[01](["\'])',
        r'\g<1>9.3.2\2',
        t
    )

    open(f, 'w', encoding='utf-8').write(t)

print('patch ok')
